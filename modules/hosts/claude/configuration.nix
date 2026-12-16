{ self, ... }:
{
  flake.nixosModules.hosts-claude-configuration =
    { config, ... }:
    {
      imports = [
        self.nixosModules.hardware-nuc-8i3beh

        self.nixosModules.features-nixos-networking
      ];

      features = {
        nixos = {
          # passwordless sudo makes the docker group no extra privilege here; kind/dind tests want the root daemon
          docker.rootless = false;

          disks = {
            enable = true;
            filesystem = "ext4";
            legacyThinPool = true; # TODO: drop on reinstall
            swapSize = "8G";
            systemDiskDevs = [ "/dev/nvme0n1" ];
          };

          # the box is fully controlled by an agent, so it must never receive shared secrets: every secret its
          # modules use (e.g. its own ssh key with per-repo forgejo access) comes from its own KeePassXC group
          home-manager.modules = [
            self.homeModules.features-home-bat
            self.homeModules.features-home-btop
            self.homeModules.features-home-direnv
            self.homeModules.features-home-git
            self.homeModules.features-home-kubernetes
            self.homeModules.features-home-shell
            self.homeModules.features-home-ssh
            self.homeModules.features-home-yazi
            self.homeModules.features-home-zellij
            self.homeModules.features-home-zsh
          ];

          secrets.useShared = false;

          networking = {
            hostname = "claude";
            mainInterface.name = "eno1";
          };
        };
      };

      boot.loader = {
        systemd-boot.enable = true;
        efi.canTouchEfiVariables = true;
      };

      hardware.bluetooth.enable = true;

      home-manager.users.${config.features.nixos.user.name} = {
        features.home = {
          zsh.promptColor = "red";
        };
      };

      system.stateVersion = "26.11";
    };
}
