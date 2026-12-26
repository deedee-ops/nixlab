_: {
  # ASUS TUF Gaming X570-PLUS (AM4, Ryzen 3000/5000), NVMe + SATA, Realtek NIC
  flake.nixosModules.hardware-tuf-x570-plus = _: {
    config = {
      boot = {
        initrd = {
          availableKernelModules = [
            "nvme"
            "xhci_pci"
            "ahci"
            "usbhid"
            "usb_storage"
            "sd_mod"
          ];
          kernelModules = [ ];
        };
        kernelModules = [ "kvm-amd" ];
        extraModulePackages = [ ];
      };

      nixpkgs.hostPlatform = "x86_64-linux";

      hardware = {
        cpu.amd.updateMicrocode = true;
        # Realtek NIC firmware
        enableRedistributableFirmware = true;
      };

      services.fstrim.enable = true;
    };
  };
}
