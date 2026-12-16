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
        # after shorter sleeps). A hibernation rolled back after the image was written (a wakeup event just before
        # power-off) ends the same way, only the sdma ring times out ~10 s after the resume. The screen stays black,
        # every time it happened the session was gone. Reboot cleanly instead of waiting for a long power-button
        # press; --force skips stopping units (they hang on the GPU) but still kills processes and unmounts file
        # systems. Not oneshot: watching for a minute must not hold up anything ordered after the sleep.
        systemd.services.amdgpu-resume-guard = {
          description = "Reboot when amdgpu failed to resume";
          after = sleepTargets;
          wantedBy = sleepTargets;
          serviceConfig.Type = "exec";
          path = [ pkgs.gnugrep ];
          script = ''
            failed='amdgpu.*(IB test failed on comp|ring [^ ]+ timeout)'
            for _ in $(seq 12); do
              if journalctl -k --since=-90s -o cat | grep -qE "$failed"; then
                echo "amdgpu failed to resume, rebooting"
                systemctl reboot --force
              fi
              sleep 5
            done
          '';
        };

        # amd_pmc on Cezanne/Barcelo passes the firmware a wake time for s0i3 taken from the RTC alarm set through
        # /sys/class/rtc (rtc_read_alarm reads aie_timer only), not from the alarmtimer systemd-sleep arms for
        # suspend-then-hibernate: the laptop sleeps on past HibernateDelaySec= until a key press, which systemd then
        # takes for its timer and hibernates. Mirror the delay in wakealarm for the suspend step, a few seconds late
        # so systemd's timer has expired by then; clear it for everything else, so it can't wake the laptop from
        # hibernation. The delay comes from the live config, /run/systemd/sleep.conf.d overrides included.
        environment.etc."systemd/system-sleep/s2h-wakealarm".source = lib.getExe (
          pkgs.writeShellApplication {
            name = "s2h-wakealarm";
            # systemd-sleep runs hooks with an almost empty PATH
            runtimeInputs = [
              pkgs.coreutils
              pkgs.gnused
              pkgs.systemd
            ];
            text = ''
              [ "$2" = suspend-then-hibernate ] || exit 0
              alarm=/sys/class/rtc/rtc0/wakealarm
              echo 0 > "$alarm"
              [ "$1" = pre ] && [ "''${SYSTEMD_SLEEP_ACTION:-}" = suspend ] || exit 0
              key='s/^[[:space:]]*HibernateDelaySec=//p'
              delay="$(systemd-analyze cat-config systemd/sleep.conf | sed -n "$key" | tail -n 1)"
              [ -n "$delay" ] || exit 0
              usec="$(systemd-analyze timespan "$delay" | sed -nE 's/^[[:space:]]*(μs|us): //p')"
              echo "+$((usec / 1000000 + 5))" > "$alarm"
            '';
          }
        );

        # Hibernation copies the image in RAM before writing it, and memory grows after the kernel reserved that
        # space (amdgpu moving VRAM out while it suspends): with the default image_size (2/5 of RAM) the copy
        # sometimes doesn't fit ("Not enough free memory", systemd falls back to suspend). 0 = smallest image the
        # kernel can make, at the cost of a slightly slower hibernation and cold file caches after resume.
        systemd.tmpfiles.rules = [ "w /sys/power/image_size - - - - 0" ];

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
