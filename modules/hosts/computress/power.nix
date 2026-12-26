_: {
  # idle power (measured at the wall, 2026-12-08): 54 W -> ~43.5 W, generation speed unchanged
  flake.nixosModules.hosts-computress-power =
    { config, lib, ... }:
    {
      # LLMs: peak GPU draw 265 -> 200 W for ~-5% prefill, decode unchanged (sweep in README.md; 160 W: -13% prefill,
      # least energy per token). ComfyUI is pure GPU compute: stock 290 W
      features.nixos.nvidia.powerLimit = lib.mkDefault (
        if config.features.nixos.comfyui.enable then 290 else 200
      );

      # the BIOS leaves every link without ASPM; L1/L1.1 on GPU, NVMe, NIC and chipset links: -6.5 W
      boot.kernelParams = [ "pcie_aspm.policy=powersupersave" ];

      services.udev.extraRules = ''
        # runtime suspend for idle PCI devices (USB/SATA controllers, audio, ...): -0.6 W
        ACTION=="add", SUBSYSTEM=="pci", ATTR{power/control}="auto"
        # r8169 turns ASPM off on its link at probe, which also keeps the chipset awake: -3 W
        ACTION=="bind", SUBSYSTEM=="pci", DRIVER=="r8169", ATTR{link/l1_aspm}="1", ATTR{link/l1_1_aspm}="1"
        # USB autosuspend; the keyboard and the board's AURA USB controller otherwise keep their xHCI awake: -0.4 W
        ACTION=="add", SUBSYSTEM=="usb", TEST=="power/control", ATTR{power/control}="auto"
      '';
    };
}
