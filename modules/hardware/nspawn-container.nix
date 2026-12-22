_: {
  flake.nixosModules.hardware-nspawn-container =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      options.features.nixos.hostProxies = lib.mkOption {
        type = lib.types.listOf lib.types.port;
        description = "Loopback ports proxied by the host (filled from `hosts.<name>.container.proxies`).";
        default = [ ];
        example = [ 8480 ];
      };

      config = {
        # the host's proxy sockets (bind-mounted) as ports on the loopback
        systemd.sockets = lib.listToAttrs (
          map (
            port:
            lib.nameValuePair "host-proxy-${toString port}" {
              wantedBy = [ "sockets.target" ];
              listenStreams = [ "127.0.0.1:${toString port}" ];
            }
          ) config.features.nixos.hostProxies
        );
        systemd.services = lib.listToAttrs (
          map (
            port:
            lib.nameValuePair "host-proxy-${toString port}" {
              serviceConfig = {
                ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd /var/lib/host-proxy/${toString port}.sock";
                DynamicUser = true;
              };
            }
          ) config.features.nixos.hostProxies
        );

        boot.isNspawnContainer = true;

        features.nixos.docker.enable = lib.mkDefault false;

        # its first boot comes before its first secrets push, and mutable users keep the locked password they got
        # then; declarative ones take the hash from hashedPasswordFile on every activation
        users.mutableUsers = false;

        networking = {
          # eth0 gets its address and default route from the container init (containers.<name>.localAddress)
          useDHCP = false;
          useHostResolvConf = false;
        };
        services.resolved.enable = true;

        nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

        # the host builds the container system (containers.<name>.path) and updates it with its own; the store is
        # the host's, a GC from here would collect it
        system.autoUpgrade.enable = lib.mkForce false;
        nix.gc.automatic = lib.mkForce false;
      };
    };
}
