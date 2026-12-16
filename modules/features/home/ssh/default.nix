_: {
  flake.homeModules.features-home-ssh =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      # Once AddKeysToAgent has loaded a security key, ssh-agent signs with it and asks for the touch through
      # SSH_ASKPASS (with SSH_ASKPASS_PROMPT=none), the only way it has without a terminal; ssh-agent kills it once
      # touched. Anything wanting an answer (ssh-add -c confirmations, passphrases) is refused.
      touchNotify = pkgs.writeShellApplication {
        name = "ssh-askpass-touch-notify";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.glib
          pkgs.libnotify
        ];
        text = ''
          [ "''${SSH_ASKPASS_PROMPT:-}" = none ] || exit 1
          id="$(notify-send --print-id --app-name=ssh --icon=dialog-password --urgency=critical \
            "Touch the security key" "$1")"
          close() {
            kill "''${sleeper:-}" 2>/dev/null || true
            gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
              --method org.freedesktop.Notifications.CloseNotification "$id" >/dev/null || true
            exit 0
          }
          trap close TERM INT
          # the security key gives up waiting for a touch long before this
          sleep 60 &
          sleeper=$!
          wait
          close
        '';
      };
    in
    {
      config = {
        sops.secrets."features/home/ssh/privateKey" = { };

        programs = {
          ssh = {
            enable = true;
            enableDefaultConfig = false;
            package = pkgs.symlinkJoin {
              name = "ssh";
              paths = [
                (pkgs.writeShellScriptBin "ssh" ''
                  exec ${lib.getExe pkgs.openssh} -F ${config.xdg.configHome}/ssh/config "$@"
                '')
                (pkgs.writeShellScriptBin "scp" ''
                  exec ${lib.getExe' pkgs.openssh "scp"} -F ${config.xdg.configHome}/ssh/config "$@"
                '')
                (pkgs.writeShellScriptBin "sftp" ''
                  exec ${lib.getExe' pkgs.openssh "sftp"} -F ${config.xdg.configHome}/ssh/config "$@"
                '')
                (pkgs.writeShellScriptBin "ssh-copy-id" ''
                  exec ${lib.getExe' pkgs.openssh "ssh-copy-id"} -F ${config.xdg.configHome}/ssh/config "$@"
                '')
                pkgs.openssh
              ];
            };

            settings = {
              "Host *" = {
                AddKeysToAgent = "8h";
                ControlPath = "${config.xdg.stateHome}/ssh/master-%r@%n:%p";
                IdentityFile = [ config.sops.secrets."features/home/ssh/privateKey".path ];
                UserKnownHostsFile = "${config.xdg.stateHome}/ssh/known_hosts";
              };
            };
          };
        };

        services.ssh-agent = {
          enable = true;
        };
        # REQUIRE=force: the agent's environment has no DISPLAY/WAYLAND_DISPLAY, which ssh wants before using askpass
        systemd.user.services.ssh-agent.Service.Environment = [
          "SSH_ASKPASS=${lib.getExe touchNotify}"
          "SSH_ASKPASS_REQUIRE=force"
        ];

        home = {
          activation = {
            ssh-state = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              run mkdir -p ${config.xdg.stateHome}/ssh || true
            '';
          };
        };

        # hack to move ssh config from ~/.ssh/config to ~/.config/ssh/config
        home.file.".ssh/config".enable = false;
        xdg.configFile."ssh/config".text = config.home.file.".ssh/config".text;
      };
    };
}
