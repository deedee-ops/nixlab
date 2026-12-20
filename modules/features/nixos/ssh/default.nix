_: {
  flake.nixosModules.features-nixos-ssh =
    { config, lib, ... }:
    let
      cfg = config.features.nixos.ssh;
    in
    {
      options.features.nixos.ssh = {
        authorizedKeys = lib.mkOption {
          type = lib.types.attrsOf (lib.types.listOf lib.types.str);
          default = { };
          example = {
            "user1" = [ "ssh-ed25519 abcdef laptop" ];
          };
          description = "Per user list of authorized keys";
        };
        server.enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Run sshd. Without it the host is managed only from itself: `nh os switch`, autoUpgrade, and
            `nix run .#secrets -- push <host>` run on the host.
          '';
        };
      };

      config = {
        services.openssh = {
          inherit (cfg.server) enable;
          startWhenNeeded = false;
          openFirewall = lib.mkDefault true;
          settings = {
            PermitRootLogin = lib.mkForce "no";
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;

            # Automatically remove stale sockets
            StreamLocalBindUnlink = "yes";
            # Allow forwarding ports to everywhere
            GatewayPorts = "clientspecified";
          };
        };

        # pass ssh-agent socket when using sudo
        security.sudo.extraConfig = lib.mkAfter ''
          Defaults:root,%wheel env_keep+=SSH_AUTH_SOCK
        '';

        users.users = builtins.mapAttrs (_: value: {
          openssh = {
            authorizedKeys = {
              keys = value;
            };
          };
        }) cfg.authorizedKeys;
      };
    };
}
