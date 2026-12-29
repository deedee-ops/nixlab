{ inputs, ... }:
{
  flake.homeModules.features-home-vicinae =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (inputs.vicinae.lib.${pkgs.stdenv.hostPlatform.system}) mkVicinaeExtension;

      # The store name is the directory Vicinae loads the extension from, and so part of its deeplinks and
      # stored preferences: keep it equal to the manifest name, without a version.
      mkLocalExtension =
        name:
        mkVicinaeExtension {
          inherit name;
          version = "0";
          src = ./extensions + "/${name}";
        };
    in
    {

      config = {
        sops.secrets = lib.genAttrs [ "features/home/vicinae/ytcast.json" ] (_: {
          path = "${config.xdg.cacheHome}/ytcast/ytcast.json";
        });

        stylix.targets.vicinae.enable = !config.programs.noctalia.enable;
        programs.noctalia.settings.theme.templates.community_ids = [ "vicinae" ];

        home = {
          activation = {
            # Extensions used to be copied here; home-manager can't replace a real directory with a link.
            remove-copied-vicinae-extensions = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
              for name in helpers supersonic; do
                dir="${config.xdg.dataHome}/vicinae/extensions/$name"
                if [ -d "$dir" ] && [ ! -L "$dir" ]; then
                  run rm -rf "$dir"
                fi
              done
            '';
            restart-vicinae = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
              run ${lib.getExe' pkgs.systemd "systemctl"} --user restart vicinae
            '';
          };
          packages = [
            pkgs.keepassxc
            pkgs.libqalculate
            pkgs.ytcast
          ];
        };

        programs.vicinae = {
          enable = true;
          extensions = with inputs.vicinae-extensions.packages.${pkgs.stdenv.hostPlatform.system}; [
            keepassxc
            (mkLocalExtension "helpers")
            (mkLocalExtension "supersonic")
          ];
          systemd = {
            enable = true;
            autoStart = true;
            environment = {
              # workaround against service limitations
              PATH = "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin";
            };
          };

          settings = {
            close_on_focus_loss = true;
            escape_key_behavior = "close_window";
            pop_to_root_on_close = true;
            launcher_window.opacity = 1.0;
            providers = {
              calculator.preferences = {
                backend = "qalculate";
              };
            };
            telemetry = {
              system_info = false;
            };
            theme = {
              dark.name = if config.programs.noctalia.enable then "noctalia" else "stylix";
              light.name = if config.programs.noctalia.enable then "noctalia" else "stylix";
            };
          };
        };

      };
    };
}
