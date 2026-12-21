_: {
  flake.nixosModules.hardware-zenbook-14 =
    {
      config,
      lib,
      pkgs,
      ...
    }:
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
        # after shorter sleeps). The screen stays black, every time it happened the session was gone. Reboot cleanly
        # instead of waiting for a long power-button press; --force skips stopping units (they hang on the GPU) but
        # still kills processes and unmounts file systems. Not oneshot: watching for a minute must not hold up
        # anything ordered after the sleep.
        # A hibernation rolled back after the devices were frozen ("Error -12 creating image", see image_size below)
        # leaves it half dead instead (BIOS 306, Dec 2026): every TLB flush through the KIQ times out ("failed to
        # write reg", thousands per boot, each one a stall) or the sdma ring stops ("Fence fallback timer expired"),
        # and the next sleep or resume may hang without a log line. The desktop keeps working, so only ask for a
        # reboot; the state lasts until one, hence the whole boot is searched.
        systemd.services.amdgpu-resume-guard = {
          description = "Reboot when amdgpu failed to resume, warn when it is degraded";
          after = sleepTargets;
          wantedBy = sleepTargets;
          serviceConfig.Type = "exec";
          path = [
            pkgs.gnugrep
            pkgs.systemd
          ];
          script = ''
            failed='amdgpu.*(IB test failed on comp|ring [^ ]+ timeout)'
            degraded='amdgpu.*(failed to write reg|Fence fallback timer expired)|PM: hibernation: Error -[0-9]+ creating image'
            warned=0
            for _ in $(seq 12); do
              if journalctl -k --since=-90s -o cat | grep -qE "$failed"; then
                echo "amdgpu failed to resume, rebooting"
                systemctl reboot --force
              fi
              if [ "$warned" -eq 0 ] && journalctl -k -b -o cat | grep -qE "$degraded"; then
                warned=1
                echo "amdgpu is degraded, asking for a reboot"
                systemd-run --machine=${config.features.nixos.user.name}@.host --user --quiet --collect \
                  ${lib.getExe' pkgs.libnotify "notify-send"} --app-name=amdgpu --urgency=critical --icon=dialog-warning \
                  "GPU degraded" "amdgpu logged errors after a failed resume or hibernation. Save your work and reboot before the next sleep." \
                  || echo "notification failed"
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
        # space: while the devices freeze, amdgpu backs its GTT buffers (GPU memory in system RAM, 512M of real VRAM
        # only; ~6G with two 4K screens, niri alone ~2G) up into shmem. With the default image_size (2/5 of RAM) the
        # copy often doesn't fit ("Not enough free memory", systemd falls back to suspend). 0 = smallest image the
        # kernel can make, at the cost of a slightly slower hibernation and cold file caches after resume.
        systemd.tmpfiles.rules = [ "w /sys/power/image_size - - - - 0" ];

        # image_size=0 alone still failed 3 of ~6 hibernations in Dec 2026, rolling back after the devices froze,
        # which degrades amdgpu (see amdgpu-resume-guard). GTT can't be swapped, so swap out as much of everything
        # else first, to leave the backup room. Processes are frozen by then; what they need comes back from swap
        # after the resume. Logs memory before and after to judge whether the amount is enough.
        environment.etc."systemd/system-sleep/hibernate-reclaim".source = lib.getExe (
          pkgs.writeShellApplication {
            name = "hibernate-reclaim";
            # systemd-sleep runs hooks with an almost empty PATH
            runtimeInputs = [
              pkgs.coreutils
              pkgs.gnugrep
            ];
            text = ''
              [ "$1" = pre ] && [ "''${SYSTEMD_SLEEP_ACTION:-$2}" = hibernate ] || exit 0
              gtt=0
              for f in /sys/class/drm/card*/device/mem_info_gtt_used; do
                if [ -r "$f" ]; then gtt=$((gtt + $(cat "$f"))); fi
              done
              meminfo() { grep -E '^(MemFree|Shmem|SwapFree):' /proc/meminfo | tr -s ' ' | tr '\n' ' '; echo; }
              echo "gtt used: $((gtt / 1048576))M; before: $(meminfo)"
              # twice the GTT: room for the backup plus the image copy of it; EAGAIN when less could be reclaimed
              echo $((gtt * 2)) > /sys/fs/cgroup/memory.reclaim || true
              echo "after: $(meminfo)"
            '';
          }
        );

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
