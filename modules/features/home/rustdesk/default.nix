_: {
  flake.homeModules.features-home-rustdesk =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.home.rustdesk;

      connectionWindow = pkgs.writeShellApplication {
        name = "rustdesk-connection-window";
        runtimeInputs = [
          config.programs.nsticky.package
          pkgs.jq
          pkgs.niri
        ];
        text = ''
          declare -A seen
          niri msg --json event-stream \
            | jq --unbuffered -r '.WindowOpenedOrChanged.window // empty | select(.app_id == "rustdesk") | "\(.id) \(.pid)"' \
            | while read -r id pid; do
              [ -z "''${seen[$id]:-}" ] || continue
              seen[$id]=1
              if tr '\0' ' ' 2>/dev/null < "/proc/$pid/cmdline" | grep -q -- ' --cm '; then
                # RustDesk's own size; niri picks the position on floating, from the size the window has by then
                niri msg action set-window-width --id "$id" 300 || true
                niri msg action set-window-height --id "$id" 490 || true
                for _ in {1..30}; do
                  niri msg --json windows \
                    | jq -e --argjson id "$id" 'any(.[]; .id == $id and .layout.window_size == [300, 490])' > /dev/null \
                    && break
                  sleep 0.1
                done
                niri msg action move-window-to-floating --id "$id" || true
                nsticky sticky add "$id" || true
              fi
            done
        '';
      };
    in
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

        systemd.user.services = {
          init-rustdesk = lib.mkHomeActivationAfterSops {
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

          # The window of an incoming connection, floating (position: niri's window rule) and on every workspace.
          # A window rule can't do it: all RustDesk windows open as "rustdesk" and get their titles later.
          rustdesk-connection-window = lib.mkIf cfg.service.enable {
            Unit = {
              Description = "Float the RustDesk connection window";
              After = [ "graphical-session.target" ];
              PartOf = [ "graphical-session.target" ];
            };
            Service = {
              ExecStart = lib.getExe connectionWindow;
              Restart = "always";
              RestartSec = 3;
            };
            Install.WantedBy = [ "graphical-session.target" ];
          };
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
