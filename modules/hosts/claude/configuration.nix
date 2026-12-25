{ self, ... }:
{
  flake.nixosModules.hosts-claude-configuration =
    { config, ... }:
    {
      imports = [
        self.nixosModules.hardware-qemu-guest

        self.nixosModules.features-nixos-networking
      ];

      features = {
        nixos = {
          disks = {
            enable = true;
            filesystem = "ext4";
            swapSize = "8G";
            # PVE scsi0 (virtio-scsi-single), stable across controller changes
            systemDiskDevs = [ "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0" ];
          };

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

      # VM 100 on PVE (home-ops pve_vm), MAC fixed there; keeps the NUC's interface name so the agent's scripts
      # and notes still apply
      systemd.network.links."10-eno1" = {
        matchConfig.PermanentMACAddress = "02:00:c0:a8:03:14";
        linkConfig.Name = "eno1";
      };

      # MT7922 Bluetooth and one host USB port passed through by home-ops pve_vm; mediatek BT firmware
      hardware = {
        bluetooth.enable = true;
        enableRedistributableFirmware = true;
      };

      services = {
        fstrim.enable = true;
        qemuGuest.enable = true;
      };

      home-manager.users.${config.features.nixos.user.name} = {
        features.home = {
          zsh.promptColor = "red";
        };
      };

      system.stateVersion = "26.11";
    };
}
