{ inputs, ... }:
{
  flake.homeModules.features-home-claude =
    {
      config,
      lib,
      osConfig ? null,
      pkgs,
      ...
    }:
    let
      cfg = config.features.home.claude;
    in
    {
      options.features.home.claude = {
        container = lib.mkOption {
          type = lib.types.bool;
          description = "Provide the dockerised Claude Code (`claude` alias) with the read-only cluster configs.";
          default = true;
        };
        defaultContext = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "You are claude, do claude stuff";
        };
        extraArgs = lib.mkOption {
          type = lib.types.str;
          description = "List of extra arguments passed to docker runner";
          default = "";
          example = "--network=host";
        };
        extraMounts = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = "List of extra directories to be mounted";
          default = [ ];
          example = "/home/example/dir:/dir";
        };
        includeDesktop = lib.mkOption {
          type = lib.types.bool;
          description = "Install the official Claude Desktop app (Linux beta).";
          default = false;
        };
      };
      config =
        let
          # no Cowork: it pulls a custom QEMU build that isn't in any cache we use
          claudePkg = inputs.claude-desktop.packages."${pkgs.stdenv.hostPlatform.system}".default.override {
            withCowork = false;
          };
        in
        {
          sops.secrets = lib.mkIf cfg.container {
            "features/home/claude/configs/kubeconfig" = { };
            "features/home/claude/configs/talosconfig" = { };
          };

          home = {
            activation = lib.mkIf cfg.container {
              claude-config = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                run ln -sfT ${config.home.homeDirectory}/Sync/sync/claude ${config.xdg.configHome}/claude || true
              '';
            };

            packages = lib.optionals cfg.includeDesktop [ claudePkg ];
          };

          systemd.user.services = lib.optionalAttrs cfg.includeDesktop (
            lib.mkGuiStartupService { package = claudePkg; }
          );

          home.shellAliases.claude = lib.mkIf cfg.container (
            let
              extraMounts =
                if builtins.length cfg.extraMounts > 0 then
                  "-v ${builtins.concatStringsSep " -v " cfg.extraMounts}"
                else
                  "";
              # rootless Docker maps container root to the user and uid 1000 (the image's user) to a subuid that
              # can't write the mounts; as root claude refuses --dangerously-skip-permissions unless IS_SANDBOX is set
              rootlessArgs = lib.optionalString (
                osConfig != null && osConfig.features.nixos.docker.rootless
              ) "--user 0:0 -e IS_SANDBOX=1";
              defaultContext =
                if cfg.defaultContext != null then
                  "-v ${pkgs.writeText "CLAUDE.md" cfg.defaultContext}:/home/ubuntu/CLAUDE.md:ro"
                else
                  "";
            in
            lib.getExe (
              pkgs.writeShellApplication {
                name = "claude.sh";
                text = ''
                  CFGDIR="$(mktemp -d)"
                  cleanup() {
                      [[ -n "$CFGDIR" ]] && rm -rf -- "$CFGDIR"
                  }

                  trap cleanup EXIT HUP INT TERM
                  mkdir -p "$CFGDIR/kube" "$CFGDIR/talos"
                  cp -a "${config.sops.secrets."features/home/claude/configs/kubeconfig".path}" "$CFGDIR/kube/config"
                  cp -a "${
                    config.sops.secrets."features/home/claude/configs/talosconfig".path
                  }" "$CFGDIR/talos/config"
                  chmod 600 "$CFGDIR/kube/config"
                  chmod 600 "$CFGDIR/talos/config"

                  docker pull registry.ajgon.casa/tools/claude
                  docker run --rm -it \
                             ${rootlessArgs} ${extraMounts} ${defaultContext} ${cfg.extraArgs} \
                             -v "${config.xdg.configHome}/claude:/home/ubuntu/.config/claude" \
                             -v "$(pwd):$(pwd)" \
                             -v "$CFGDIR/kube:/home/ubuntu/.config/kube" \
                             -v "$CFGDIR/talos:/home/ubuntu/.config/talos" \
                             -w "$(pwd)" \
                             registry.ajgon.casa/tools/claude "$@"
                '';
              }
            )
          );
        };
    };
}
