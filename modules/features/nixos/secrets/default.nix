_: {
  flake.nixosModules.features-nixos-secrets =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.secrets;

      # only keys read from the host file count, a secret pointing at another sops file is not ours to fill
      keysOf =
        secrets:
        lib.map (secret: secret.key) (
          lib.filter (secret: toString secret.sopsFile == cfg.file) (lib.attrValues secrets)
        );
    in
    {
      options.features.nixos.secrets = {
        file = lib.mkOption {
          type = lib.types.str;
          default = "/var/lib/nixlab/secrets.sops.yaml";
          description = ''
            Encrypted sops file on the host, shared by NixOS and home-manager secrets. It is never part of the
            repo or the nix store: `nix run .#secrets -- push <host>` renders it from KeePassXC.
          '';
        };
        ageKeyFile = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "/var/lib/nixlab/age.key";
          description = ''
            Dedicated age identity (post-quantum, `age-keygen -pq`) that decrypts `file`, readable by wheel because
            home-manager decrypts as the user. `nix run .#secrets` installs it from the host's KeePassXC `ageKey`
            entry. null falls back to the SSH host key, which then has to be wheel-readable, so sshd refuses it
            ("too open") and serves only its other host keys.
          '';
        };
        useShared = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Fill keys missing from the host's KeePassXC group from the `shared` group.
            Off for hosts that must never receive shared secrets.
          '';
        };
        sharedAllow = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "features/home/shell/nix/accessTokens" ];
          description = ''
            Keys that still come from the `shared` group with `useShared = false`, for shared values a host
            without shared secrets may hold (tokens without permissions). The host's own entry still wins.
          '';
        };
        manifest = lib.mkOption {
          type = lib.types.attrs;
          readOnly = true;
          internal = true;
          description = "What `nix run .#secrets` needs to know about this host.";
        };
      };

      config = {
        sops = {
          defaultSopsFile = cfg.file;
          validateSopsFiles = false;
          age = {
            sshKeyPaths = if cfg.ageKeyFile == null then [ "/etc/ssh/ssh_host_ed25519_key" ] else [ ];
            keyFile = lib.mkIf (cfg.ageKeyFile != null) cfg.ageKeyFile;
          };
          # nothing is encrypted with gpg, don't let sops-nix pick up the RSA host key
          gnupg.sshKeyPaths = [ ];
        };

        system.activationScripts.ssh-host-key-perms = {
          supportsDryActivation = false;
          text =
            if cfg.ageKeyFile == null then
              # home-manager decrypts with it as the user (qemu-local VMs also need it readable)
              ''
                ${lib.getExe' pkgs.coreutils "chgrp"} wheel /etc/ssh/ssh_host_ed25519_key
                ${lib.getExe' pkgs.coreutils "chmod"} 640 /etc/ssh/ssh_host_ed25519_key
              ''
            else
              # undo the wheel-readable mode older generations set, sshd refuses to load the key with it
              ''
                if [ -e /etc/ssh/ssh_host_ed25519_key ]; then
                  ${lib.getExe' pkgs.coreutils "chown"} root:root /etc/ssh/ssh_host_ed25519_key
                  ${lib.getExe' pkgs.coreutils "chmod"} 600 /etc/ssh/ssh_host_ed25519_key
                fi
              '';
        };
        # sshd loads host keys at startup; restart it once so it picks up the 0600 key
        systemd.services.sshd = lib.mkIf (config.services.openssh.enable && cfg.ageKeyFile != null) {
          restartTriggers = [ "ed25519-host-key-0600" ];
        };

        # home-manager decrypts the same file as the user
        systemd.tmpfiles.rules = [
          "z ${cfg.file} 0440 root wheel -"
        ]
        ++ lib.optional (cfg.ageKeyFile != null) "z ${cfg.ageKeyFile} 0440 root wheel -";

        features.nixos.secrets.manifest = {
          inherit (cfg)
            ageKeyFile
            file
            useShared
            sharedAllow
            ;
          diskPassword = config.features.nixos.disks.encryption.enable;
          keys = lib.unique (
            lib.sort lib.lessThan (
              keysOf config.sops.secrets
              ++ lib.concatMap (user: keysOf user.sops.secrets) (lib.attrValues config.home-manager.users)
            )
          );
        };
      };
    };
}
