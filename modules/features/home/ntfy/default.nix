_: {
  flake.homeModules.features-home-ntfy =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.home.ntfy;

      ntfy-notify = pkgs.writeShellApplication {
        name = "ntfy-notify";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.gnugrep
          pkgs.jq
          pkgs.libnotify
        ];
        text = builtins.readFile ./ntfy-notify.sh;
      };
    in
    {
      options.features.home.ntfy.topicUrl = lib.mkOption {
        type = lib.types.str;
        description = "ntfy topic shown as desktop notifications.";
        default = "https://ntfy.ajgon.casa/alerts";
      };

      config = {
        sops.secrets."features/home/ntfy/token" = { };

        systemd.user.services.ntfy-notify = {
          Unit = {
            Description = "Desktop notifications from ntfy";
            After = [
              "graphical-session.target"
              "sops-nix.service"
            ];
            PartOf = [ "graphical-session.target" ];
          };
          Service = {
            Environment = [
              "NTFY_TOKEN_FILE=${config.sops.secrets."features/home/ntfy/token".path}"
              "NTFY_URL=${cfg.topicUrl}"
            ];
            ExecStart = lib.getExe ntfy-notify;
            Restart = "always";
            RestartSec = 10;
            StateDirectory = "ntfy-notify";
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
