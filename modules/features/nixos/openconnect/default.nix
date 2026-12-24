_: {
  flake.nixosModules.features-nixos-openconnect =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.openconnect;
      configFile = config.sops.secrets."features/nixos/openconnect/config".path;
      unit = "openconnect.service";

      # Every login asks for a phone push, so a reconnect loop floods the phone. systemd's start limit caps the
      # attempts; a connected tunnel resets it, so only consecutive failed logins count.
      vpncScript = pkgs.writeShellScript "openconnect-vpnc-script" ''
        if [ "$reason" = connect ]; then
          ${lib.getExe' pkgs.systemd "systemctl"} reset-failed ${unit}
        fi
        exec ${lib.getExe' pkgs.vpnc-scripts "vpnc-script"} "$@"
      '';

      # Waiting for the gateway is not a login attempt: block here (not in ExecStartPre, which would hold up
      # boot) until it answers, then connect.
      start = pkgs.writeShellApplication {
        name = "openconnect-start";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnused
        ];
        text = ''
          server=$(sed -n 's|^server=[a-z]*://\([^/]*\).*|\1|p' ${configFile})
          host=''${server%:*}
          port=443
          [ "$host" != "$server" ] && port=''${server##*:}
          # resolve=<host>:<ip> pins the gateway address
          ip=$(sed -n "s|^resolve=$host:||p" ${configFile})
          target=''${ip:-$host}:$port
          # $BASH: the unit's PATH has no bash
          until timeout 5 "$BASH" -c "exec 3<>/dev/tcp/''${target%:*}/$port" 2>/dev/null; do
            [ -n "''${waiting-}" ] || echo "waiting for the gateway ($target) to answer"
            waiting=1
            sleep 15
          done
          [ -z "''${waiting-}" ] || echo "gateway answers, connecting"
          exec ${lib.getExe pkgs.openconnect} --config=${configFile} --script=${vpncScript}
        '';
      };
    in
    {
      options.features.nixos.openconnect = {
        keepaliveHost = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          description = "Host to curl periodically to keep connection alive. Disabled if null.";
          default = null;
          example = "http://10.42.67.69";
        };
        maxAttempts = lib.mkOption {
          type = lib.types.ints.positive;
          description = ''
            Consecutive failed logins before the service gives up until `vpn-up` (each login sends a phone push).
          '';
          default = 3;
        };
        retryDelay = lib.mkOption {
          type = lib.types.str;
          description = "Delay before reconnecting after the tunnel or a login fails.";
          default = "60s";
        };
      };

      config = {
        sops.secrets = lib.genAttrs [
          "features/nixos/openconnect/config"
          "features/nixos/openconnect/password"
        ] (_: { });

        environment.systemPackages = [
          (pkgs.writeShellApplication {
            name = "vpn-up";
            text = ''
              sudo systemctl reset-failed ${unit}
              sudo systemctl restart ${unit}
            '';
          })
        ];

        systemd = {
          services.openconnect = {
            description = "OpenConnect Interface";
            requires = [ "network-online.target" ];
            after = [
              "network.target"
              "network-online.target"
            ];
            wantedBy = [ "multi-user.target" ];
            startLimitBurst = cfg.maxAttempts;
            startLimitIntervalSec = 12 * 60 * 60;
            serviceConfig = {
              Type = "simple";
              ExecStart = lib.getExe start;
              StandardInput = "file:${config.sops.secrets."features/nixos/openconnect/password".path}";
              ProtectHome = true;
              Restart = "always";
              RestartSec = cfg.retryDelay;
            };
          };

          # poor mans keepalive
          services.openconnect-keepalive = lib.mkIf (cfg.keepaliveHost != null) {
            script = ''
              ${lib.getExe pkgs.curl} -s --max-time 10 -o /dev/null ${cfg.keepaliveHost} || true
            '';
            serviceConfig = {
              Type = "oneshot";
              User = "root";
            };
          };
          timers.openconnect-keepalive = lib.mkIf (cfg.keepaliveHost != null) {
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = "*:0/5";
              Persistent = true;
              Unit = "openconnect-keepalive.service";
            };
          };
        };
      };
    };
}
