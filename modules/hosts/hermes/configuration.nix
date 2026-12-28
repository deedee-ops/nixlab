{ self, ... }:
{
  flake.nixosModules.hosts-hermes-configuration =
    { config, ... }:
    {
      imports = [
        self.nixosModules.hardware-qemu-guest

        self.nixosModules.features-nixos-caddy
        self.nixosModules.features-nixos-networking
      ];

      features = {
        nixos = {
          # Hermes' web app; it only accepts this name with `webapp.public_url` set in ~/.hermes/config.yaml
          caddy = {
            host = "hermes.ajgon.casa";
            target = "127.0.0.1:9120";
          };

          disks = {
            enable = true;
            filesystem = "ext4";
            swapSize = "8G";
            # PVE scsi0 (virtio-scsi-single), stable across controller changes
            systemDiskDevs = [ "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0" ];
          };

          networking = {
            hostname = "hermes";
            mainInterface.name = "eno1";
          };
        };
      };

      boot.loader = {
        systemd-boot.enable = true;
        efi.canTouchEfiVariables = true;
      };

      # VM 101 on PVE (home-ops pve_vm), MACs fixed there; same interface name as on the claude host. The second NIC
      # (02:00:0a:00:00:02, all VLANs of the isolated `lab` bridge) is left unmanaged, for the agent's own test networks
      systemd.network.links."10-eno1" = {
        matchConfig.PermanentMACAddress = "02:00:c0:a8:03:15";
        linkConfig.Name = "eno1";
      };

      services = {
        fstrim.enable = true;
        qemuGuest.enable = true;
      };

      home-manager.users.${config.features.nixos.user.name} = {
        features.home = {
          zsh.promptColor = "yellow";
        };
      };

      system.stateVersion = "26.11";
    };
}
