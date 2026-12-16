{ self, ... }:
{
  flake.homeModules.features-home-keepassxc =
    {
      config,
      options,
      pkgs,
      lib,
      ...
    }:
    let
      cfg = config.features.home.keepassxc;
      unit = "keepassxc-autolock";

      # wall-clock (OnCalendar), not monotonic: monotonic timers stop while the laptop sleeps, and time asleep is
      # exactly what has to count. Overdue on resume, it fires right away. `--lock` only passes the request to the
      # running instance (and does nothing when there is none), but as a Qt GUI binary it dies without a display.
      arm = pkgs.writeShellApplication {
        name = "keepassxc-autolock-arm";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ];
        text = ''
          systemctl --user stop ${unit}.timer ${unit}.service 2>/dev/null || true
          systemd-run --user --quiet --collect --unit=${unit} \
            --on-calendar="$(date -d '+${toString cfg.lockAfterScreenLock} min' '+%F %T')" \
            --timer-property=AccuracySec=1s \
            --setenv=QT_QPA_PLATFORM=offscreen \
            ${lib.getExe pkgs.keepassxc} --lock
        '';
      };
      disarm = pkgs.writeShellApplication {
        name = "keepassxc-autolock-disarm";
        runtimeInputs = [ pkgs.systemd ];
        text = "systemctl --user stop ${unit}.timer ${unit}.service 2>/dev/null || true";
      };
    in
    {
      options.features.home.keepassxc.lockAfterScreenLock = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        example = 30;
        description = ''
          Minutes after the screen locks (noctalia) to lock the KeePassXC databases, asleep or not; unlocking the
          screen earlier cancels it. KeePassXC's own LockDatabaseScreenLock would also lock on every sleep.
        '';
      };

      config =
        let
          secretsDbPath = "${config.home.homeDirectory}/Sync/keepassxc/Passwords.kdbx";
        in
        {
          programs.keepassxc.enable = true;

          home.activation.init-keepassxc = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            if [ ! -f "${config.xdg.configHome}/keepassxc/keepassxc.ini" ]; then
              mkdir -p "${config.xdg.configHome}/keepassxc"
              cat > "${config.xdg.configHome}/keepassxc/keepassxc.ini" << 'EOF'
            [General]
            AutoOpenLastDatabases=true
            LastDatabases=${secretsDbPath}

            [Browser]
            AlwaysAllowAccess=true
            AlwaysAllowUpdate=true
            Enabled=true

            [FdoSecrets]
            ConfirmAccessItem=true
            Enabled=true

            [GUI]
            ApplicationTheme=${self.theme.polarity}
            MinimizeToTray=true
            ShowTrayIcon=true
            MinimizeOnStartup=true
            MinimizeOnClose=true
            QuietSuccess=true

            [Security]
            IconDownloadFallback=true
            LockDatabaseIdle=false
            LockDatabaseScreenLock=false

            EOF
            fi
          '';

          systemd.user.services = lib.mkGuiStartupService {
            package = pkgs.keepassxc;
            command = "${lib.getExe pkgs.keepassxc} --minimized ${secretsDbPath}";
            # the ini above is written once; these must hold on every start. ConfirmAccessItem: an app reading an
            # entry over Secret Service needs a click, remembered while both it and KeePassXC run - without it any
            # process of the user gets every exposed entry silently.
            preStart =
              let
                ini = "${config.xdg.configHome}/keepassxc/keepassxc.ini";
              in
              map (setting: ''${lib.getExe pkgs.crudini} --set "${ini}" FdoSecrets ${setting} true'') [
                "Enabled"
                "ConfirmAccessItem"
              ];
          };

          xdg = {
            dataFile."dbus-1/services/org.freedesktop.secrets.service".text = ''
              [D-BUS Service]
              Name=org.freedesktop.secrets
              Exec=${lib.getExe pkgs.keepassxc}
              SystemdService=keepassxc.service
            '';
          };

          features.home = lib.mkIf (cfg.lockAfterScreenLock != null) (
            lib.optionalAttrs (options.features.home ? noctalia-shell) {
              noctalia-shell.hooks = {
                session_locked = [ (lib.getExe arm) ];
                session_unlocked = [ (lib.getExe disarm) ];
              };
            }
          );
        };
    };
}
