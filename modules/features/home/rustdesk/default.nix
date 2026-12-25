_: {
  flake.homeModules.features-home-rustdesk =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      options.features.home.rustdesk = {
        service.enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = ''
            Run the root RustDesk service, needed to be controlled remotely on niri. Works only on NixOS, on hosts
            with `features-nixos-rustdesk-client`.
          '';
        };
      };

      config = {
        sops.secrets = lib.genAttrs [ "features/home/rustdesk/key" "features/home/rustdesk/relayHost" ] (
          _: { }
        );

        home.packages = [ pkgs.rustdesk-flutter ];

        systemd.user.services.init-rustdesk = lib.mkHomeActivationAfterSops {
          name = "init-rustdesk";
          script = ''
            if [ ! -f "${config.xdg.configHome}/rustdesk/RustDesk2.toml" ]; then
              mkdir -p "${config.xdg.configHome}/rustdesk"
              RELAY_HOST="$(cat "${config.sops.secrets."features/home/rustdesk/relayHost".path}")"
              cat > "${config.xdg.configHome}/rustdesk/RustDesk2.toml" << EOF
            [options]
            key = '$(cat "${config.sops.secrets."features/home/rustdesk/key".path}")'
            api-server = 'https://$RELAY_HOST'
            relay-server = '$RELAY_HOST'
            custom-rendezvous-server = '$RELAY_HOST'
            EOF
            fi
          '';
        };
      };
    };

  flake.nixosModules.features-nixos-rustdesk-client =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      config =
        lib.mkIf
          (lib.any (user: user.features.home.rustdesk.service.enable) (
            builtins.attrValues config.home-manager.users
          ))
          {
            boot.kernelModules = [ "uinput" ];

            systemd.services.rustdesk = {
              description = "RustDesk";
              wantedBy = [ "multi-user.target" ];
              after = [ "systemd-user-sessions.service" ];
              path = [
                "/run/wrappers"
                pkgs.gawk
                pkgs.getent
                # without ps rustdesk doesn't notice its own service and uses the RemoteDesktop portal, missing on niri
                pkgs.procps
                pkgs.which
              ];
              environment = {
                PIPEWIRE_LATENCY = "1024/48000";
                PULSE_LATENCY_MSEC = "60";
              };
              serviceConfig = {
                ExecStart = "${lib.getExe pkgs.rustdesk-flutter} --service";
                KillMode = "mixed";
                LimitNOFILE = 100000;
                TimeoutStopSec = 30;
              };
            };

            # the service copies WAYLAND_DISPLAY from the running portal, once: a server started before the portal
            # can't share the screen, so it's killed and the service starts another
            systemd.user.services.rustdesk-portal = {
              description = "Desktop portal for RustDesk";
              wantedBy = [ "graphical-session.target" ];
              wants = [ "xdg-desktop-portal.service" ];
              after = [
                "graphical-session.target"
                "xdg-desktop-portal.service"
              ];
              path = [ pkgs.procps ];
              serviceConfig.Type = "oneshot";
              script = ''
                for pid in $(pgrep -u "$(id -u)" -f '^[^ ]*/rustdesk --server'); do
                  if ! grep -qz '^WAYLAND_DISPLAY=' "/proc/$pid/environ"; then
                    kill "$pid" || true
                  fi
                done
              '';
            };
          };
    };
}
