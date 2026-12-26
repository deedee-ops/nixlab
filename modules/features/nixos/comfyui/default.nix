_: {
  # ComfyUI from nixpkgs (`services.comfyui`; models, port and the rest are set there). nixpkgs' torch is CPU-only
  # without cudaSupport, and its CUDA build is in no binary cache (hours of compiling), so ComfyUI runs on
  # PyTorch's own prebuilt CUDA wheels (torch-bin).
  flake.nixosModules.features-nixos-comfyui =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.comfyui;

      python = pkgs.python3.override {
        self = python;
        packageOverrides = final: prev: {
          # nixpkgs adds torch/lib to auto-patchelf's search path in postFixup, after the patching: _C.so then
          # misses libtorch_python.so (cp314 wheel). Fixed in torch-bin itself, which the -bin packages depend on
          torch-bin = prev.torch-bin.overridePythonAttrs (old: {
            preFixup = (old.preFixup or "") + ''
              addAutoPatchelfSearchPath "$out/${python.sitePackages}/torch/lib"
            '';
          });
          torch = final.torch-bin;
          torchaudio = final.torchaudio-bin;
          torchvision = final.torchvision-bin;
        };
      };

      modelsDir = "${config.services.comfyui.dataDir}/models";

      # a file whose `.done` mark holds its SHA-256 is skipped; one that left the list (it has a mark) is deleted
      modelsScript = pkgs.writeShellApplication {
        name = "comfyui-models";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
        ];
        text = ''
          shopt -s nullglob
          fetch() {
            local dst="${modelsDir}/$1/$2" url=$3 sha=$4
            if [ -f "$dst" ] && [ "$(cat "$dst.done" 2>/dev/null)" = "sha256 $sha" ]; then return; fi
            mkdir -p "${modelsDir}/$1"
            # also a link into the nix store left by `services.comfyui.models`
            rm -f "$dst" "$dst.done"
            echo "comfyui-models: downloading $1/$2"
            curl -fL --no-progress-meter --retry 5 -C - -o "$dst.part" "$url"
            if ! echo "$sha  $dst.part" | sha256sum -c --quiet; then
              rm -f "$dst.part"
              echo "comfyui-models: $1/$2 failed its checksum" >&2
              exit 1
            fi
            mv "$dst.part" "$dst"
            printf 'sha256 %s' "$sha" > "$dst.done"
          }
          ${lib.concatMapStrings (m: ''
            fetch ${
              lib.escapeShellArgs [
                m.dir
                m.name
                m.url
                m.sha256
              ]
            }
          '') cfg.models}
          declare -A keep=(${
            lib.concatMapStrings (m: "[${lib.escapeShellArg "${m.dir}/${m.name}"}]=1 ") cfg.models
          })
          for mark in "${modelsDir}"/*/*.done; do
            f=''${mark%.done}
            rel=''${f#"${modelsDir}/"}
            if [ -z "''${keep[$rel]:-}" ]; then
              echo "comfyui-models: removing $rel"
              rm -f "$f" "$mark"
            fi
          done
        '';
      };
    in
    {
      options.features.nixos.comfyui = {
        enable = lib.mkEnableOption "ComfyUI with CUDA";

        lan = lib.mkEnableOption ''
          listening on every address with the port open in the firewall. ComfyUI has no authentication: anyone who
          reaches the port runs workflows (and, with `manager`, installs custom nodes, i.e. runs code)
        '';

        manager = lib.mkEnableOption ''
          ComfyUI-Manager (installs custom nodes from the web UI into the data dir; nodes needing extra Python
          packages can't pip-install them into the Nix environment, add those to `services.comfyui.extraPackages`)
        '';

        models = lib.mkOption {
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                name = lib.mkOption {
                  type = lib.types.str;
                  description = "File name in `models/<dir>`.";
                };
                url = lib.mkOption {
                  type = lib.types.str;
                  description = "Download URL; pin it to a commit, a moving file fails its checksum.";
                };
                sha256 = lib.mkOption {
                  type = lib.types.strMatching "[0-9a-f]{64}";
                  description = "SHA-256 of the file, hex (as Hugging Face lists it).";
                };
                dir = lib.mkOption {
                  type = lib.types.str;
                  description = "Directory below `models/`.";
                  example = "diffusion_models";
                };
              };
            }
          );
          default = [ ];
          description = ''
            Models downloaded by the `comfyui-models` service into `models/<dir>/<name>` of ComfyUI's data dir and
            checked against their SHA-256. Unlike `services.comfyui.models` they stay out of the nix store, so out
            of the system closure and the binary cache. A model removed from the list is deleted; files put there by
            hand or by ComfyUI-Manager are left alone.
          '';
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = config.services.comfyui.models == [ ];
            message = "use features.nixos.comfyui.models: services.comfyui.models puts every model in the nix store (and the binary cache)";
          }
        ];

        # runs on its own (not before ComfyUI, which picks up new files as they land), so a deploy doesn't wait
        # for downloads; restarted by a deploy that changes the list
        systemd.services.comfyui-models = {
          description = "ComfyUI model downloads";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          serviceConfig = {
            Type = "exec";
            RemainAfterExit = true;
            ExecStart = lib.getExe modelsScript;
            Restart = "on-failure";
            RestartSec = "5min";
            User = "comfyui";
            Group = "comfyui";
            StateDirectory = lib.mkIf (config.services.comfyui.dataDir == "/var/lib/comfyui") "comfyui";
            StateDirectoryMode = "700";
          };
        };

        services.comfyui = {
          enable = true;
          package = pkgs.comfyui.override { python3 = python; };
          listen = lib.mkIf cfg.lan [
            "0.0.0.0"
            "::"
          ];
          extraPackages = lib.mkIf cfg.manager (ps: [ ps.comfyui-manager ]);
          extraArgs = lib.mkIf cfg.manager [ "--enable-manager" ];
        };

        networking.firewall.allowedTCPPorts = lib.mkIf cfg.lan [ config.services.comfyui.port ];
      };
    };
}
