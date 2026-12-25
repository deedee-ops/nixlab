_: {
  flake.nixosModules.features-nixos-persistence-check =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.nixos.persistence-check;
      user = config.features.nixos.home-manager.username;
      tokenSecret = "features/nixos/persistence-check/ntfyToken";

      persistence-check = pkgs.writeShellApplication {
        name = "persistence-check";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.findutils
          pkgs.getent
          pkgs.gnused
          pkgs.libnotify
          pkgs.util-linux
        ];
        text = builtins.readFile ./persistence-check.sh;
      };
    in
    {
      options.features.nixos.persistence-check = {
        allowed = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "~/.config/autostart/some-app.desktop" ];
          description = "Globs of files to accept although home-manager doesn't manage them; `*` also matches `/`.";
        };
        interval = lib.mkOption {
          type = lib.types.str;
          default = "10min";
          description = "Time between checks.";
        };
        ntfyUrl = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "https://ntfy.ajgon.casa/alerts";
          description = ''
            ntfy topic to report to as well, for malware that hides the desktop notification. Needs a token with
            write access in the `${tokenSecret}` secret.
          '';
        };
      };

      config = {
        sops.secrets = lib.mkIf (cfg.ntfyUrl != null) { ${tokenSecret} = { }; };

        # a system service: malware running as the user can't stop or edit it
        systemd.services.persistence-check = {
          description = "Look for autostart files not managed by home-manager";
          after = [ "home-manager-${user}.service" ];
          environment = {
            ALLOWED = lib.concatStringsSep "\n" cfg.allowed;
            CHECK_USER = user;
            HOME_FILES = "${config.home-manager.users.${user}.home-files}";
            RECHECK_DELAY = "60";
          }
          // lib.optionalAttrs (cfg.ntfyUrl != null) {
            NTFY_TOKEN_FILE = config.sops.secrets.${tokenSecret}.path;
            NTFY_URL = cfg.ntfyUrl;
          };
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe persistence-check;
            TimeoutStartSec = "5min";
            RuntimeDirectory = "persistence-check";
            RuntimeDirectoryPreserve = true;

            CapabilityBoundingSet = [
              "CAP_DAC_READ_SEARCH"
              "CAP_SETGID"
              "CAP_SETUID"
            ];
            NoNewPrivileges = true;
            PrivateDevices = true;
            PrivateTmp = true;
            ProtectHome = "read-only";
            ProtectSystem = "strict";
          };
        };

        systemd.timers.persistence-check = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "2min";
            OnUnitInactiveSec = cfg.interval;
          };
        };
      };
    };
}
