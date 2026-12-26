_: {
  flake.nixosModules.hosts-liadtop-yubikey =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      user = config.features.nixos.user.name;
      home = config.home-manager.users.${user};
      u2fMappings = "features/nixos/yubikey/u2fMappings";

      # sudo's timestamp and ssh's multiplexing masters are flags and open sockets, never the PIN; drop them when
      # the session locks or sleeps. `-O stop` refuses new mux clients, open sessions run on until they end.
      forgetAuth = pkgs.writeShellApplication {
        name = "forget-auth";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.openssh
        ];
        text = ''
          if [ "$(id -u)" -eq 0 ]; then
            rm -f /run/sudo/ts/${user}
          else
            /run/wrappers/bin/sudo -K
          fi
          for socket in ${home.xdg.stateHome}/ssh/master-*; do
            [ -S "$socket" ] && ssh -F none -S "$socket" -O stop mux >/dev/null 2>&1 || true
          done
        '';
      };
    in
    {
      # the daily YubiKey (nano, never leaves the port): touch + PIN for sudo, password stays the fallback.
      # Greeter, lock screen and polkit keep the password: pam_u2f is on for sudo alone.
      # The mappings (`pamu2fcfg -N -o pam://liadtop -i pam://liadtop`) are root-owned: a user-writable
      # ~/.config/Yubico/u2f_keys would let anything running as the user enroll its own authenticator.
      sops.secrets.${u2fMappings} = { };
      security = {
        pam = {
          services.sudo.u2f.enable = true;
          u2f = {
            control = "sufficient";
            settings = {
              authfile = config.sops.secrets.${u2fMappings}.path;
              cue = true;
              pinverification = 1;
              origin = "pam://${config.networking.hostName}";
              appid = "pam://${config.networking.hostName}";
            };
          };
        };
        # one touch + PIN per terminal, for 8 h or until lock/sleep (forget-auth). Not timestamp_type=global: that
        # would let any process of the user, with no terminal of its own, `sudo -n` for free.
        sudo.extraConfig = lib.mkAfter ''
          Defaults:${user} timestamp_type=tty, timestamp_timeout=480
        '';
      };

      # noctalia locks before sleep too, this is the fallback when it doesn't
      systemd.services.forget-auth = {
        description = "Forget sudo and ssh authentication before sleep";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe forgetAuth;
        };
      };

      home-manager.users.${user} = {
        # SSH key: `ssh-keygen -t ed25519-sk`, touch only (no `-O verify-required`: malware is the threat, the
        # touch stops it), its handle in KeePassXC `liadtop/features/home/ssh/privateKey`, which replaces the
        # shared file key on this host.
        # Multiplexing saves touches in bursts (git fetch + push, deploy-rs).
        # Keepalives: a master whose connection died (network change) hangs every new session until it notices.
        programs.ssh.settings."Host *" = {
          ControlMaster = "auto";
          ControlPersist = "10m";
          ServerAliveCountMax = 3;
          ServerAliveInterval = 15;
        };

        features.home.noctalia-shell.hooks.session_locked = [ (lib.getExe forgetAuth) ];
      };
    };
}
