_: {
  # PolyStrata (github.com/simplexai-labs/PolyStrata): MoE LLM server that keeps the most used experts in VRAM.
  # It is not packaged for nix: its setup.sh downloads and checksums the model, compiles the engine (--build) and
  # makes a venv. So `polystrata-setup` (started by hand) runs it in a writable copy of the pinned source, with the
  # toolchain of the repo's own tools/nix devShell, and `polystrata` serves what it wrote: setup's run config, plus
  # the engine args and config keys declared here.
  flake.nixosModules.features-nixos-polystrata =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.polystrata;

      stateDir = "/var/lib/polystrata";
      # not in the setup stamp: a new download base re-downloads nothing and restarts nothing
      hfEndpoint = config.features.nixos.system.huggingfaceEndpoint;
      srcDir = "${stateDir}/src";
      dataDir = "${stateDir}/data";

      src = pkgs.fetchFromGitHub {
        owner = "simplexai-labs";
        repo = "PolyStrata";
        inherit (cfg.source) rev hash;
      };

      cuda = cfg.cudaPackages.cudatoolkit;
      inherit (cfg.cudaPackages) backendStdenv;
      # the version upstream's installers and uv setup use
      python = pkgs.python312;

      # the engine and the venv are built outside nix and link against these store paths; polystrata-setup roots
      # them, so nix GC keeps them until the next setup run, whatever nixpkgs bumps meanwhile
      runtimeRefs = pkgs.writeText "polystrata-runtime-refs" (
        lib.concatLines [
          "${cuda}"
          "${python}"
          "${backendStdenv.cc.cc.lib}"
          "${pkgs.zlib}"
        ]
      );

      environment = {
        HOME = stateDir;
        CUDA_HOME = "${cuda}";
        CUDA_PATH = "${cuda}";
        CUDAHOSTCXX = "${backendStdenv.cc}/bin/c++";
        STRATA_NVCC = "${cuda}/bin/nvcc";
        # pip wheels in the venv need libstdc++ and zlib, the engine needs the driver's libcuda
        LD_LIBRARY_PATH =
          "/run/opengl-driver/lib:"
          + lib.makeLibraryPath [
            backendStdenv.cc.cc.lib
            pkgs.zlib
          ];
        PYTHONNOUSERSITE = "1";
      };

      commonSetupArgs = [
        "--context"
        (toString cfg.context)
        "--vision"
        cfg.vision
        "--data-dir"
        dataDir
        "--build"
        "--no-start"
        "--yes"
      ]
      ++ lib.optionals (cfg.kv != null) [
        "--kv"
        cfg.kv
      ]
      ++ cfg.extraSetupArgs;

      mkModel =
        name: m:
        let
          custom = m.customGguf;
          family = if m.family != null then m.family else cfg.family;
          files = lib.mapAttrsToList (path: sha256: {
            inherit path sha256;
            name = baseNameOf path;
          }) (if custom == null then { } else custom.files);
          # setup names the run config, packs and logs after the GGUF's base name (shard suffix and extension
          # stripped), or after the size for a catalog model
          tag =
            if custom == null then
              m.model
            else
              let
                shard = lib.head (
                  lib.sort (a: b: a < b) (
                    map (f: f.name) (
                      # as setup: not the image encoder, nor a draft model beside it (mtp-*, dspark-*, *dflash*)
                      lib.filter (
                        f:
                        let
                          n = lib.toLower f.name;
                        in
                        lib.hasSuffix ".gguf" n
                        && !lib.hasInfix "mmproj" n
                        && !lib.hasPrefix "mtp-" n
                        && !lib.hasPrefix "dspark-" n
                        && !lib.hasInfix "dflash" n
                      ) files
                    )
                  )
                );
              in
              lib.head (
                lib.defaultTo (builtins.match "(.*)\\.gguf" shard) (
                  builtins.match "(.*)-[0-9]{5}-of-[0-9]{5}\\.gguf" shard
                )
              );
          dir = "${dataDir}/custom/${tag}";
        in
        rec {
          inherit custom;
          setupArgs =
            (
              if custom == null then
                [
                  "--family"
                  family
                  "--model"
                  m.model
                ]
              else
                [
                  "--custom-gguf"
                  dir
                ]
            )
            ++ commonSetupArgs;
          configName = "strata-${family}-${lib.toLower tag}.json";
          # the name the server gives the model in the API
          id = if custom == null then "${family}-${lib.toLower tag}" else lib.toLower tag;
          overlay = pkgs.writeText "polystrata-overlay-${name}.json" (
            builtins.toJSON {
              inherit settings;
              extraArgs = cfg.extraArgs ++ m.extraArgs;
            }
          );
          # downloads and checks the pinned files (`fetch` in the setup script)
          setup =
            lib.optionalString (custom != null) (
              ''
                mkdir -p ${dir}
              ''
              + lib.concatMapStrings (f: ''
                fetch ${
                  lib.escapeShellArgs [
                    dir
                    "${hfEndpoint}/${custom.repo}/resolve/${custom.rev}/${f.path}"
                    f.name
                    f.sha256
                  ]
                }
              '') files
            )
            + ''
              (cd ${srcDir} && ./setup.sh ${lib.escapeShellArgs setupArgs})
            '';
        };

      models = lib.mapAttrs mkModel cfg.models;
      anyCustom = lib.any (m: m.custom != null) (lib.attrValues models);

      # what the last successful setup ran with: the server refuses to start on anything else, because its run
      # configs and engine come from that run
      stamp = builtins.hashString "sha256" (
        builtins.toJSON {
          inherit (cfg.source) rev;
          models = lib.mapAttrs (_: m: { inherit (m) setupArgs custom; }) models;
        }
      );

      # with several models a request naming another one loads it (the loaded one is stopped first); llama-swap does
      # that when it is in front
      settings =
        cfg.settings
        // lib.optionalAttrs (lib.length (lib.attrNames cfg.models) > 1 && !swap) {
          switch_on_request = true;
        }
        // lib.optionalAttrs cfg.apiMonitor { api_monitor = true; };

      setupScript = pkgs.writeShellApplication {
        name = "polystrata-setup";
        runtimeInputs = [
          backendStdenv.cc
          cuda
          # nixpkgs' ninja runs its commands with `sh` from PATH (not /bin/sh), and a unit's PATH has no shell
          pkgs.bash
          pkgs.cmake
          pkgs.coreutils
          pkgs.curl
          pkgs.git
          pkgs.gnugrep
          pkgs.ninja
          pkgs.rsync
          python
        ];
        text = ''
          # setup writes its venv, engines, run configs and logs into terminal/, so it needs a writable tree; files
          # removed upstream stay behind, nothing setup made is deleted. Not the store's 1970 times (-t): a changed
          # file is rewritten now (--checksum skips the others), so the engine build recompiles exactly those
          rsync -rlpD --checksum --chmod=Du+w,Fu+w ${src}/ ${srcDir}/
        ''
        + lib.optionalString anyCustom ''
          shopt -s nullglob
          # a file an earlier install already verified (same SHA-256 in its `.done` mark) is hard-linked instead
          fetch() {
            local dst=$1/$3 url=$2 sha=$4 mark
            if [ -f "$dst.done" ] && [ "$(cat "$dst.done")" = "sha256 $sha" ]; then return; fi
            rm -f "$dst" "$dst.done"
            for mark in ${dataDir}/models/*/*.done ${dataDir}/custom/*/*.done; do
              if [ "$(cat "$mark")" = "sha256 $sha" ] && [ -f "''${mark%.done}" ]; then
                echo "polystrata: $3 is ''${mark%.done}, linked"
                ln "''${mark%.done}" "$dst"
                printf 'sha256 %s' "$sha" > "$dst.done"
                return
              fi
            done
            echo "polystrata: downloading $3"
            curl -fL --retry 5 -C - -o "$dst.part" "$url"
            if ! echo "$sha  $dst.part" | sha256sum -c --quiet; then
              rm -f "$dst.part"
              exit 1
            fi
            mv "$dst.part" "$dst"
            printf 'sha256 %s' "$sha" > "$dst.done"
          }
        ''
        + lib.concatMapStrings (m: m.setup) (lib.attrValues models);
      };

      # as root (the nix daemon only takes allowed-users), after a successful setup
      setupDoneScript = pkgs.writeShellApplication {
        name = "polystrata-setup-done";
        runtimeInputs = [
          config.nix.package
          pkgs.coreutils
        ];
        text = ''
          mkdir -p ${stateDir}/gcroots
          nix-store --add-root ${stateDir}/gcroots/runtime --realise ${runtimeRefs} >/dev/null
          echo ${stamp} > ${stateDir}/setup.stamp
        '';
      };

      startScript = pkgs.writeShellApplication {
        name = "polystrata-start";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          if [ "$(cat ${stateDir}/setup.stamp 2>/dev/null || true)" != "${stamp}" ]; then
            echo "polystrata: the pinned source or the setup options changed since the last setup run, run:" >&2
            echo "  systemctl start polystrata-setup   (stops this server and starts it again when done)" >&2
            exit 78
          fi

        ''
        + (
          if swap then
            ''
              exec ${lib.getExe pkgs.llama-swap} --listen ${lib.escapeShellArg "${cfg.host}:${toString cfg.port}"} --config ${swapConfig}
            ''
          else
            ''
              exec ${lib.getExe serveScript} ${
                lib.escapeShellArgs [
                  cfg.defaultModel
                  cfg.host
                  (toString cfg.port)
                ]
              }
            ''
        );
      };

      # the server reads the chat template from the tokenizer directory its run config names: this points the config at
      # a copy of that directory (links) with trim-thinking.jinja in front of the template
      trimThinkingScript = pkgs.writeShellApplication {
        name = "polystrata-trim-thinking";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          config=$1 to=$1.tokenizer
          from=$(jq -r .tokenizer "$config")
          rm -rf "$to"
          mkdir "$to"
          ln -s "$from"/* "$to"
          rm "$to/chat_template.jinja"
          cat ${
            pkgs.writeText "trim-thinking.jinja" (
              lib.replaceStrings
                [ "@efforts@" "@chars@" ]
                [ (builtins.toJSON cfg.trimThinkingAt) (toString cfg.trimThinkingTo) ]
                (builtins.readFile ./trim-thinking.jinja)
            )
          } "$from/chat_template.jinja" > "$to/chat_template.jinja"
          jq --arg dir "$to" '.tokenizer = $dir' "$config" > "$config.new"
          mv "$config.new" "$config"
        '';
      };

      # serve <name in cfg.models> <host> <port>
      serveScript = pkgs.writeShellApplication {
        name = "polystrata-serve";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          # each model's run config with the options declared here; the server finds the models it can switch to
          # beside the config it starts with
          ${lib.concatMapStrings (m: ''
            jq -s '.[0] as $c | .[1] as $o | ($c * $o.settings) | .args += $o.extraArgs' \
              ${srcDir}/terminal/${m.configName} ${m.overlay} > "$RUNTIME_DIRECTORY/${m.configName}"
            ${lib.optionalString (
              cfg.trimThinkingAt != [ ]
            ) ''${lib.getExe trimThinkingScript} "$RUNTIME_DIRECTORY/${m.configName}"''}
          '') (lib.attrValues models)}

          case "$1" in
          ${lib.concatStrings (
            lib.mapAttrsToList (name: m: ''
              ${lib.escapeShellArg name}) config=${m.configName} ;;
            '') models
          )}
          *) echo "polystrata: no model $1" >&2; exit 64 ;;
          esac

          exec ${srcDir}/terminal/.venv/bin/python ${srcDir}/terminal/serve/server.py \
            --engine strata \
            --config "$RUNTIME_DIRECTORY/$config" \
            --host "$2" \
            --port "$3"
        '';
      };

      # llama.cpp models beside PolyStrata's: llama-swap then owns the port and the API key, and runs the engine a
      # request needs, one at a time (each wants the whole GPU). The engines listen on loopback only
      swap = cfg.llamaCpp.models != { };
      strataPort = cfg.port + 1;
      ggufDir = "${dataDir}/llama-cpp";

      llamaCpp =
        (pkgs.llama-cpp.override {
          cudaSupport = true;
          inherit (cfg) cudaPackages;
        }).overrideAttrs
          (old: {
            # the last -D wins: only this card's kernels instead of every generation's, a much shorter build
            cmakeFlags = old.cmakeFlags ++ [
              (lib.cmakeFeature "CMAKE_CUDA_ARCHITECTURES" cfg.llamaCpp.cudaArchitectures)
            ];
          });

      # the answers of `markdown` models go through it; it runs llama-server itself, on the port after PolyStrata's
      markdownPort = cfg.port + 2;
      chandraMarkdown = pkgs.writers.writePython3Bin "chandra-markdown" {
        libraries = ps: [
          ps.beautifulsoup4
          ps.markdownify
        ];
        flakeIgnore = [ "E501" ];
      } (builtins.readFile ./chandra-markdown.py);

      swapConfig = (pkgs.formats.yaml { }).generate "llama-swap.yaml" {
        apiKeys = lib.optional cfg.apiKey "\${env.STRATA_API_KEY}";
        healthCheckTimeout = 300;
        # PolyStrata has tens of GB of pinned RAM to let go of
        unloadTimeout = 30;
        logToStdout = "both";
        # its monitor runs nvidia-smi every few seconds while a model is loaded, which keeps the GPU from idling
        performance.disabled = true;
        helpagent.disable = true;
        # requests and answers kept in memory for the web UI
        captureBuffer = if cfg.apiMonitor then 5 else 0;
        hooks.on_startup.preload = [ models.${cfg.defaultModel}.id ];
        models =
          lib.mapAttrs' (
            name: m:
            lib.nameValuePair m.id {
              cmd = "${lib.getExe' pkgs.coreutils "env"} -u STRATA_API_KEY ${lib.getExe serveScript} ${name} 127.0.0.1 ${toString strataPort}";
              proxy = "http://127.0.0.1:${toString strataPort}";
              # only llama-swap reaches it, with whatever Host its client used
              env = [ "STRATA_ALLOWED_HOSTS=*" ];
              # queue instead of the default 429 from the 11th parallel request on
              concurrencyLimit = 100;
            }
          ) models
          // lib.mapAttrs (_: m: {
            # LD_LIBRARY_PATH is PolyStrata's
            cmd = lib.concatStringsSep " " (
              [
                "${lib.getExe' pkgs.coreutils "env"} -u STRATA_API_KEY -u LD_LIBRARY_PATH"
              ]
              ++ lib.optionals m.markdown [
                "${lib.getExe chandraMarkdown} \${PORT} ${toString markdownPort}"
                # llama-server must not outlive it and keep the GPU
                "${lib.getExe' pkgs.util-linux "setpriv"} --pdeathsig KILL"
              ]
              ++ [
                (lib.getExe' llamaCpp "llama-server")
                "--host 127.0.0.1 --port ${if m.markdown then toString markdownPort else "\${PORT}"}"
                "--model ${ggufDir}/${m.model}"
              ]
              ++ lib.optional (m.mmproj != null) "--mmproj ${ggufDir}/${m.mmproj}"
              ++ [
                "--ctx-size ${toString m.context}"
                "--gpu-layers all --parallel 1 --no-ui"
              ]
              ++ map lib.escapeShellArg m.extraArgs
            );
            inherit (m) ttl;
            concurrencyLimit = 100;
          }) cfg.llamaCpp.models;
      };

      # like polystrata-setup's fetch; a file no model lists any more is deleted
      ggufScript = pkgs.writeShellApplication {
        name = "polystrata-llama-cpp-models";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
        ];
        text = ''
          shopt -s nullglob
          mkdir -p ${ggufDir}
          cd ${ggufDir}
          fetch() {
            local name=$1 url=$2 sha=$3
            if [ -f "$name" ] && [ "$(cat "$name.done" 2>/dev/null)" = "sha256 $sha" ]; then return; fi
            rm -f "$name" "$name.done"
            echo "downloading $name"
            curl -fL --no-progress-meter --retry 5 -C - -o "$name.part" "$url"
            if ! echo "$sha  $name.part" | sha256sum -c --quiet; then
              rm -f "$name.part"
              echo "$name failed its checksum" >&2
              exit 1
            fi
            mv "$name.part" "$name"
            printf 'sha256 %s' "$sha" > "$name.done"
          }
          ${lib.concatMapStrings (
            m:
            lib.concatStrings (
              lib.mapAttrsToList (path: sha256: ''
                fetch ${
                  lib.escapeShellArgs [
                    (baseNameOf path)
                    "${hfEndpoint}/${m.repo}/resolve/${m.rev}/${path}"
                    sha256
                  ]
                }
              '') m.files
            )
          ) (lib.attrValues cfg.llamaCpp.models)}
          declare -A keep=(${
            lib.concatMapStrings (
              m: lib.concatMapStrings (f: "[${lib.escapeShellArg (baseNameOf f)}]=1 ") (lib.attrNames m.files)
            ) (lib.attrValues cfg.llamaCpp.models)
          })
          for mark in *.done; do
            if [ -z "''${keep[''${mark%.done}]:-}" ]; then rm -fv "''${mark%.done}" "$mark"; fi
          done
        '';
      };

      # some engine restarts (a model switch, a crash) leave the GPU at ~28 W in P8 instead of ~17 W until a reboot;
      # this reboots only when every sample shows exactly that while the server has nothing to do
      gpuStuckRebootScript = pkgs.writeShellApplication {
        name = "polystrata-gpu-stuck-reboot";
        runtimeInputs = [
          (lib.getBin config.hardware.nvidia.package)
          pkgs.coreutils
          pkgs.curl
          pkgs.gawk
          pkgs.jq
          pkgs.systemd
        ];
        text = ''
          systemctl is-active --quiet polystrata.service || { echo "polystrata is not running, nothing to judge"; exit 0; }
          auth=()
          if [ -n "''${STRATA_API_KEY:-}" ]; then auth=(-H "Authorization: Bearer $STRATA_API_KEY"); fi
          watts=${toString cfg.gpuStuckRebootWatts}
          # the stuck state must last this long with no request; a request (or the GPU still out of P8 after one)
          # starts the wait again. Given up after 6 hours of traffic, until the next run.
          quiet_need=''${QUIET_S:-300}
          deadline=$(( $(date +%s) + 6 * 3600 ))
          quiet_since="" state=""
          while [ "$(date +%s)" -lt "$deadline" ]; do
            gpu=$(nvidia-smi --query-gpu=pstate,power.draw --format=csv,noheader,nounits | head -1)
            ${
              if swap then
                ''
                  # nothing loaded is idle too; a llama.cpp model counts as busy until its ttl unloads it
                  status=$(curl -sf "''${auth[@]}" http://127.0.0.1:${toString cfg.port}/running || echo '{}')
                  case "$(jq -r 'if .running == null then "?" else (.running[0].proxy // "none") end' <<<"$status")" in
                    none) status='{"busy":false}' ;;
                    *:${toString strataPort}) status=$(curl -sf http://127.0.0.1:${toString strataPort}/status || echo '{}') ;;
                  esac
                ''
              else
                ''
                  status=$(curl -sf "''${auth[@]}" http://127.0.0.1:${toString cfg.port}/status || echo '{}')
                ''
            }
            # (`phase` is the last request's, kept after it ends; the GPU stays in P2 a few seconds after one)
            idle=$(jq -r 'if .busy == false and (.queued // 0) == 0 then "yes" else "no" end' <<<"$status")
            pstate=''${gpu%%,*} draw=''${gpu##*, }
            if [ "$idle" != yes ] || [ "$pstate" != P8 ]; then
              new="busy (GPU $gpu, server $status)"
              quiet_since=""
            elif awk -v d="$draw" -v w="$watts" 'BEGIN { exit !(d + 0 < w) }'; then
              echo "GPU idles at $draw W (< $watts W) with an idle server: not stuck, no reboot"
              exit 0
            else
              new="stuck at $draw W, server idle"
              quiet_since=''${quiet_since:-$(date +%s)}
            fi
            if [ "''${new%% *}" != "''${state%% *}" ]; then echo "$new"; state=$new; fi
            if [ -n "$quiet_since" ] && [ $(( $(date +%s) - quiet_since )) -ge "$quiet_need" ]; then
              echo "GPU stuck at >= $watts W in P8 and no request for $quiet_need s: rebooting"
              if [ -n "''${DRY_RUN:-}" ]; then exit 0; fi
              systemctl reboot
              exit 0
            fi
            sleep 10
          done
          echo "requests kept coming for 6 hours: no reboot until the next run"
        '';
      };

      # nvidia-smi: setup reads the card from it, the server its VRAM and load
      path = [ (lib.getBin config.hardware.nvidia.package) ];

      serviceConfig = {
        User = "polystrata";
        Group = "polystrata";
        StateDirectory = "polystrata";
        StateDirectoryMode = "0750";

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
      };
    in
    {
      options.features.nixos.polystrata = {
        enable = lib.mkEnableOption ''
          PolyStrata. Disabling it keeps ${stateDir} (models, engine build): enabling it again needs no setup run
        '';

        source = {
          rev = lib.mkOption {
            type = lib.types.str;
            description = ''
              PolyStrata git revision. Pinned here (not a flake input) on purpose: a bump needs a `polystrata-setup`
              run (engine rebuild), so it must not come with the weekly flake update.
            '';
          };
          hash = lib.mkOption {
            type = lib.types.str;
            description = "Hash of the source at `rev` (`nix flake prefetch github:simplexai-labs/PolyStrata/<rev>`).";
          };
        };

        cudaPackages = lib.mkOption {
          type = lib.types.attrs;
          default = pkgs.cudaPackages_13_0;
          defaultText = lib.literalExpression "pkgs.cudaPackages_13_0";
          description = "CUDA used to compile the engine. Upstream wants 13.0: 13.2.x miscompiles for sm_120.";
        };

        family = lib.mkOption {
          type = lib.types.str;
          default = "qwen4";
          description = "Model family (`setup.sh --family`).";
        };

        models = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                family = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                  example = "qwen4-gsq";
                  description = "Model family (`setup.sh --family`) of this model; null: `family`. Not with `customGguf`.";
                };

                extraArgs = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  example = [
                    "--window"
                    "2"
                  ];
                  description = "Engine options for this model, after the shared `extraArgs`.";
                };

                model = lib.mkOption {
                  type = lib.types.nullOr lib.types.str;
                  default = null;
                  example = "UD-Q4_K_XL";
                  description = "Model size of the family (`setup.sh --model`). Not with `customGguf`.";
                };

                customGguf = lib.mkOption {
                  type = lib.types.nullOr (
                    lib.types.submodule {
                      options = {
                        repo = lib.mkOption {
                          type = lib.types.str;
                          example = "SC117/Qwen4-35B-A3B-abliterated-UD-GGUF";
                          description = "Hugging Face repository.";
                        };
                        rev = lib.mkOption {
                          type = lib.types.str;
                          description = "Commit of the repository the files are downloaded from.";
                        };
                        files = lib.mkOption {
                          type = lib.types.attrsOf lib.types.str;
                          example = {
                            "UD-Q4_K_XL/Model-UD-Q4_K_XL-00001-of-00002.gguf" = "<sha256>";
                          };
                          description = ''
                            Path in the repository -> SHA-256: every shard, plus `mmproj-*.gguf` for vision. Downloaded into
                            one folder, which setup installs with `--custom-gguf`; files an earlier install already holds
                            are hard-linked instead.
                          '';
                        };
                      };
                    }
                  );
                  default = null;
                  description = "A GGUF of the family from another repository (setup matches it by its header).";
                };
              };
            }
          );
          example = {
            official.model = "UD-Q4_K_XL";
          };
          description = ''
            Models to install, by any name. With more than one, the server lists them all in `/v1/models` and a
            request naming another one loads it (one model in memory at a time; the switch waits for running
            requests). `extraArgs` and `settings` apply to every model.
          '';
        };

        defaultModel = lib.mkOption {
          type = lib.types.str;
          description = "The name in `models` the server loads at start.";
        };

        context = lib.mkOption {
          type = lib.types.ints.positive;
          default = 65536;
          description = "Context window in tokens (`setup.sh --context`).";
        };

        kv = lib.mkOption {
          type = lib.types.nullOr (
            lib.types.enum [
              "fp16"
              "q8_0"
              "q4_0"
            ]
          );
          default = "q8_0";
          description = "Attention cache format (`setup.sh --kv`), null for the default (fp16). Not with --basinkv.";
        };

        vision = lib.mkOption {
          type = lib.types.enum [
            "none"
            "cpu"
            "gpu"
          ];
          default = "cpu";
          description = ''
            Image encoder (`setup.sh --vision`). On strata-poly the GPU encoder holds its VRAM for the whole run;
            the CPU one starts with the first picture and stops when idle.
          '';
        };

        extraSetupArgs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "--basinkv" ];
          description = "More `setup.sh` options. A change needs a `polystrata-setup` run.";
        };

        extraArgs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [
            "--vram-pool"
            "--lock-experts"
          ];
          description = "Engine options appended to the `args` setup wrote, for every model. Applied at the next server start.";
        };

        settings = lib.mkOption {
          inherit (pkgs.formats.json { }) type;
          default = { };
          example = {
            reasoning_effort = "low";
          };
          description = ''
            Keys merged (recursively) into the run config setup wrote: `reasoning_effort`, `sampling`,
            `mcp_servers`, ... (docs/DETAILS.md). Not for secrets: it ends up in the nix store.
          '';
        };

        trimThinkingAt = lib.mkOption {
          type = lib.types.listOf (
            lib.types.enum [
              "low"
              "high"
              "xhigh"
            ]
          );
          default = [ ];
          example = [
            "high"
            "xhigh"
          ];
          description = ''
            Qwen4 reasoning efforts at which the thinking of earlier replies is cut to its end (`trimThinkingTo`) in the
            prompt, also inside a chain of tool calls: a client that sends it all back (Hermes) otherwise has the model
            reread its own second thoughts until it loops. `medium` counts as `high`. Applied at the next server start.
          '';
        };

        trimThinkingTo = lib.mkOption {
          type = lib.types.ints.positive;
          default = 600;
          description = ''
            Characters of each earlier reply's thinking that `trimThinkingAt` keeps: its last whole paragraphs that fit.
          '';
        };

        apiMonitor = lib.mkEnableOption ''
          the web UI's API monitor: the server keeps the last 100 requests' prompts and answers in memory and shows
          them at /api-monitor
        '';

        rebootGpuStuckAt = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "*-*-* 03:00:00";
          example = "Sun 04:30";
          description = ''
            When (systemd OnCalendar) to reboot if the GPU is stuck in its high idle state (P8 at
            `gpuStuckRebootWatts` or more, which some engine restarts such as a model switch leave until a reboot).
            The reboot waits until the server has had no request for 5 minutes (giving up after 6 hours of
            traffic). null disables it.
          '';
        };

        gpuStuckRebootWatts = lib.mkOption {
          type = lib.types.numbers.positive;
          default = 25;
          description = "GPU draw in P8 from which `rebootGpuStuckAt` counts it as stuck (normal idle is ~17-20 W).";
        };

        llamaCpp = {
          cudaArchitectures = lib.mkOption {
            type = lib.types.str;
            default = "86";
            example = "86;89";
            description = "CUDA architectures llama.cpp is built for (86: RTX 30, 89: RTX 40).";
          };
          models = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule {
                options = {
                  repo = lib.mkOption {
                    type = lib.types.str;
                    description = "Hugging Face repo of the GGUF files.";
                  };
                  rev = lib.mkOption {
                    type = lib.types.str;
                    description = "Commit of the repo.";
                  };
                  files = lib.mkOption {
                    type = lib.types.attrsOf (lib.types.strMatching "[0-9a-f]{64}");
                    description = "Path in the repo -> SHA-256 (hex).";
                  };
                  model = lib.mkOption {
                    type = lib.types.str;
                    description = "File name of the model (the first shard of a split one).";
                  };
                  mmproj = lib.mkOption {
                    type = lib.types.nullOr lib.types.str;
                    default = null;
                    description = "File name of the image encoder.";
                  };
                  context = lib.mkOption {
                    type = lib.types.ints.positive;
                    default = 16384;
                    description = "Context size in tokens.";
                  };
                  markdown = lib.mkEnableOption "Markdown answers from Chandra OCR, which writes HTML whatever the prompt";
                  ttl = lib.mkOption {
                    type = lib.types.ints.unsigned;
                    default = 900;
                    description = "Seconds without a request after which it is unloaded; 0 never.";
                  };
                  extraArgs = lib.mkOption {
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                    description = "More llama-server options.";
                  };
                };
              }
            );
            default = { };
            description = ''
              Models PolyStrata can't run (dense ones that fit the GPU), served by llama.cpp under their attribute
              name. With any of them llama-swap answers on `port` and swaps the engines: one model at a time, loaded
              by the first request naming it. Downloaded by the `polystrata-llama-cpp-models` service, not by
              polystrata-setup. PolyStrata's own pages move to `/upstream/<model>/`.
            '';
          };
        };

        host = lib.mkOption {
          type = lib.types.str;
          default = "0.0.0.0";
          description = "Address the API listens on.";
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 8080;
          description = "Port of the API (OpenAI and Anthropic compatible) and the Monitor page.";
        };

        openFirewall = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Open `port` in the firewall.";
        };

        apiKey = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Require the `features/nixos/polystrata/apiKey` secret as the API key (bearer or x-api-key).";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = lib.hasAttr cfg.defaultModel cfg.models;
            message = "features.nixos.polystrata: defaultModel `${cfg.defaultModel}` is not in `models`";
          }
        ]
        ++ lib.mapAttrsToList (name: m: {
          assertion = (m.model == null) != (m.customGguf == null);
          message = "features.nixos.polystrata.models.${name}: set exactly one of `model` and `customGguf`";
        }) cfg.models
        ++ lib.mapAttrsToList (name: m: {
          assertion = lib.all (f: f == null || lib.elem f (map baseNameOf (lib.attrNames m.files))) [
            m.model
            m.mmproj
          ];
          message = "features.nixos.polystrata.llamaCpp.models.${name}: `model` and `mmproj` must be in `files`";
        }) cfg.llamaCpp.models;

        users = {
          users.polystrata = {
            isSystemUser = true;
            group = "polystrata";
            home = stateDir;
          };
          groups.polystrata = { };
        };

        sops = lib.mkIf cfg.apiKey {
          secrets."features/nixos/polystrata/apiKey" = { };
          templates."polystrata.env" = {
            content = "STRATA_API_KEY=${config.sops.placeholder."features/nixos/polystrata/apiKey"}";
            owner = "polystrata";
            restartUnits = [ "polystrata.service" ];
          };
        };

        networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [ cfg.port ];

        systemd.timers.polystrata-gpu-stuck-reboot = lib.mkIf (cfg.rebootGpuStuckAt != null) {
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = cfg.rebootGpuStuckAt;
        };

        systemd.services = {
          # ~40 GB of downloads and a 20-40 min engine build on the first run: started by hand, never by a deploy
          polystrata-setup = {
            description = "PolyStrata setup: model download, engine build, run config";
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            # frees the RAM and VRAM for the build, then serves the new build
            conflicts = [ "polystrata.service" ];
            onSuccess = [ "polystrata.service" ];
            # the toolkit's headers and libraries: upstream's devShell gets them from mkShell's compiler hooks
            environment = environment // {
              CPATH = "${cuda}/include";
              LIBRARY_PATH = "${cuda}/lib";
              # what setup itself downloads (none of it while every model is a `customGguf`)
              HF_ENDPOINT = hfEndpoint;
            };
            inherit path;
            serviceConfig = serviceConfig // {
              Type = "oneshot";
              ExecStart = lib.getExe setupScript;
              ExecStartPost = "+${lib.getExe setupDoneScript}";
              TimeoutStartSec = "infinity";
            };
          };

          polystrata-gpu-stuck-reboot = lib.mkIf (cfg.rebootGpuStuckAt != null) {
            description = "Reboot when the GPU is stuck in its high idle state";
            serviceConfig = {
              Type = "oneshot";
              ExecStart = lib.getExe gpuStuckRebootScript;
              # it may wait hours for a quiet moment
              TimeoutStartSec = "infinity";
              EnvironmentFile = lib.mkIf cfg.apiKey config.sops.templates."polystrata.env".path;
            };
          };

          # on its own: a deploy doesn't wait for it, and the PolyStrata models are served meanwhile
          polystrata-llama-cpp-models = lib.mkIf swap {
            description = "Model downloads for llama.cpp";
            wantedBy = [ "multi-user.target" ];
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            serviceConfig = serviceConfig // {
              Type = "exec";
              RemainAfterExit = true;
              ExecStart = lib.getExe ggufScript;
              Restart = "on-failure";
              RestartSec = "5min";
            };
          };

          polystrata = {
            description = "PolyStrata LLM server";
            wantedBy = [ "multi-user.target" ];
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            # a fresh host has nothing to serve before the first polystrata-setup run
            unitConfig.ConditionPathExists = "${stateDir}/setup.stamp";
            inherit environment path;
            serviceConfig = serviceConfig // {
              ExecStart = lib.getExe startScript;
              EnvironmentFile = lib.mkIf cfg.apiKey config.sops.templates."polystrata.env".path;
              RuntimeDirectory = "polystrata";
              WorkingDirectory = "${srcDir}/terminal";
              # --lock-experts pins the experts outside VRAM, or locks the model file's pages
              LimitMEMLOCK = "infinity";
              Restart = "on-failure";
              RestartSec = 30;
              # no setup run yet: don't retry
              RestartPreventExitStatus = 78;
            };
          };
        };
      };
    };
}
