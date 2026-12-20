_: {
  flake.nixosModules.features-nixos-docker =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.features.nixos.docker;
    in
    {
      options.features.nixos.docker = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Install Docker (off where it can't run, e.g. inside an unprivileged nspawn container).";
        };
        rootless = lib.mkOption {
          type = lib.types.bool;
          description = ''
            Run Docker as the user (rootless) instead of a root daemon. With a root daemon the docker group is root
            without a password: any process of the user can `docker run -v /:/host`. Rootless containers can't do
            more than the user, need no IP forwarding, but can't run `virtualisation.oci-containers`.
          '';
          default = true;
        };
        username = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          description = "User to be added to the docker group (root daemon only)";
          default = null;
        };
      };
      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = !cfg.rootless || config.virtualisation.oci-containers.containers == { };
            message = "virtualisation.oci-containers needs the root Docker daemon: set features.nixos.docker.rootless = false";
          }
        ];

        virtualisation = {
          oci-containers.backend = "docker";
          docker = {
            enable = !cfg.rootless;
            package = pkgs.docker;
            autoPrune = {
              enable = true;
              dates = "daily";
            };
            storageDriver = lib.mkIf (
              config.features.nixos ? disks
              && config.features.nixos.disks.enable
              && (
                config.features.nixos.disks.filesystem == "zfs" || config.features.nixos.disks.filesystem == "btrfs"
              )
            ) config.features.nixos.disks.filesystem;

            rootless = {
              enable = cfg.rootless;
              package = pkgs.docker;
              setSocketVariable = true;
              autoPrune = {
                enable = true;
                dates = "daily";
              };
            };
          };
        };

        environment.systemPackages = [ pkgs.docker-sbx ];

        networking.firewall = lib.mkIf (!cfg.rootless) {
          trustedInterfaces = [ "docker0" ];
          interfaces."docker0".allowedUDPPorts = [ 53 ];
        };
        users.users = lib.mkIf (!cfg.rootless && cfg.username != null) {
          "${cfg.username}".extraGroups = [ "docker" ];
        };
      };
    };
}
