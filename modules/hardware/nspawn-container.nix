_: {
  flake.nixosModules.hardware-nspawn-container =
    { lib, ... }:
    {
      config = {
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
