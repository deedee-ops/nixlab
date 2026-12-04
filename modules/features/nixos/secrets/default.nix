_: {
  flake.nixosModules.features-nixos-secrets =
    { config, lib, ... }:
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
          default = null;
          example = "/var/lib/nixlab/age.key";
          description = ''
            Dedicated (e.g. post-quantum, `age-keygen -pq`) age identity to decrypt `file` with, instead of the
            SSH host key. Must be readable by wheel, home-manager decrypts with it as the user.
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
            sshKeyPaths = lib.mkIf (cfg.ageKeyFile == null) [ "/etc/ssh/ssh_host_ed25519_key" ];
            keyFile = lib.mkIf (cfg.ageKeyFile != null) cfg.ageKeyFile;
          };
        };

        # home-manager decrypts the same file as the user
        systemd.tmpfiles.rules = [
          "z ${cfg.file} 0440 root wheel -"
        ]
        ++ lib.optional (cfg.ageKeyFile != null) "z ${cfg.ageKeyFile} 0440 root wheel -";

        features.nixos.secrets.manifest = {
          inherit (cfg) ageKeyFile file useShared;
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
