_: {
  flake.nixosModules.hosts-liadtop-battery =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      chargeLimit = 80; # Li-ion wears faster kept full; the laptop sits on the dock most of the time
      warnAt = 25;
      hibernateAt = 20;

      sleepTargets = [
        "suspend.target"
        "hibernate.target"
        "hybrid-sleep.target"
        "suspend-then-hibernate.target"
      ];

      batteryGuard = pkgs.writeShellApplication {
        name = "battery-guard";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.libnotify
          pkgs.systemd
        ];
        text = ''
          bat=$(echo /sys/class/power_supply/BAT*)
          # notify-send --print-id --wait: first line the notification id, second the action, once acted on
          note="''${XDG_RUNTIME_DIR:?}/battery-guard"

          dismiss() {
            local id
            id=$(sed -n 1p "$note" 2>/dev/null || true)
            if [ -n "$id" ]; then
              busctl --user call org.freedesktop.Notifications /org/freedesktop/Notifications \
                org.freedesktop.Notifications CloseNotification u "$id" || true
            fi
            rm -f "$note"
          }

          skipped() {
            [ "$(sed -n 2p "$note" 2>/dev/null || true)" = skip ]
          }

          dismiss
          warned=0
          grace=0 # minutes between the warning and the earliest hibernation, so Skip is always reachable
          while sleep 60; do
            status=$(cat "$bat/status")
            capacity=$(cat "$bat/capacity")
            if [ "$status" != Discharging ]; then
              # a skip lasts until the charger is plugged in
              dismiss
              warned=0
              continue
            fi
            if [ "$capacity" -le ${toString warnAt} ] && [ "$warned" -eq 0 ]; then
              warned=1
              grace=2
              notify-send --app-name=battery --urgency=critical --icon=battery-caution --print-id --wait \
                --action=skip=Skip "Battery at $capacity%" "Hibernating at ${toString hibernateAt}%." >"$note" &
            fi
            if [ "$grace" -gt 0 ]; then
              grace=$((grace - 1))
            elif [ "$capacity" -le ${toString hibernateAt} ] && ! skipped; then
              dismiss
              systemctl hibernate || echo "hibernate failed"
              # back from hibernation still on battery: warn again, with the grace period
              warned=0
            fi
          done
        '';
      };
    in
    {
      # charge_control_end_threshold is the generic power_supply ABI (asus-wmi on this laptop); re-applied after
      # sleep in case the firmware forgets it
      systemd.services.battery-charge-limit = {
        description = "Stop charging the battery at ${toString chargeLimit}%";
        wantedBy = [ "multi-user.target" ] ++ sleepTargets;
        after = sleepTargets;
        serviceConfig.Type = "oneshot";
        script = ''
          for f in /sys/class/power_supply/BAT*/charge_control_end_threshold; do
            if [ -w "$f" ]; then
              echo ${toString chargeLimit} > "$f"
            fi
          done
        '';
      };

      # last resort if battery-guard was skipped; hibernate, not hybrid sleep: its suspend half is the s2idle
      # resume that sometimes kills amdgpu
      services.upower.criticalPowerAction = "Hibernate";

      home-manager.users.${config.features.nixos.user.name}.systemd.user.services.battery-guard = {
        Unit = {
          Description = "Warn at ${toString warnAt}% battery, hibernate at ${toString hibernateAt}% unless skipped";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = lib.getExe batteryGuard;
          Restart = "on-failure";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
}
