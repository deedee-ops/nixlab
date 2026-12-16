_: {
  flake.nixosModules.hardware-zenbook-14 =
    { lib, pkgs, ... }:
    let
      sleepTargets = [
        "suspend.target"
        "hibernate.target"
        "hybrid-sleep.target"
        "suspend-then-hibernate.target"
      ];
    in
    {
      config = {
        # Resuming from s2idle sometimes leaves amdgpu dead: compute ring IB tests time out and the SMU stops
        # answering (6 of ~190 resumes in Nov-Dec 2026, UM3402YAR BIOS 302, kernel 6.18; ~15% after >12h asleep, ~1%
        # after shorter sleeps). The screen stays black and drm_sched_job_arm oopses follow, every time it happened
        # the session was gone. Reboot cleanly instead of waiting for a long power-button press; --force skips
        # stopping units (they hang on the GPU) but still kills processes and unmounts file systems.
        systemd.services.amdgpu-resume-guard = {
          description = "Reboot when amdgpu failed to resume";
          after = sleepTargets;
          wantedBy = sleepTargets;
          serviceConfig.Type = "oneshot";
          script = ''
            if ${lib.getExe' pkgs.util-linux "dmesg"} | grep -q 'amdgpu.*IB test failed on comp'; then
              echo "amdgpu failed to resume, rebooting"
              systemctl reboot --force
            fi
          '';
        };

        features.nixos.system.gpu = "radeon";

        boot = {
          initrd = {
            availableKernelModules = [
              "nvme"
              "xhci_pci"
              "usb_storage"
              "sd_mod"
              "rtsx_pci_sdmmc"
            ];
            kernelModules = [ ];
          };
          kernelModules = [
            "amdgpu"
            "kvm-amd"
          ];
          kernelParams = [
            "amd_iommu=on"
            "iommu=pt"
          ];
          extraModulePackages = [ ];
          blacklistedKernelModules = [ "uvcvideo" ]; # disable webcam
        };

        nixpkgs.hostPlatform = "x86_64-linux";

        hardware = {
          cpu.amd.updateMicrocode = true;
          enableRedistributableFirmware = true;
          usb-modeswitch.enable = true;
        };
      };
    };
}
