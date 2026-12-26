{ self, ... }:
{
  flake.nixosModules.hosts-liadtop-configuration =
    {
      config,
      lib,
      ...
    }:
    let
      primaryUser = config.features.nixos.user.name;
    in
    {
      imports = [
        self.nixosModules.hardware-zenbook-14

        self.nixosModules.hosts-common-desktop

        self.nixosModules.features-nixos-persistence-check
        self.nixosModules.features-nixos-secure-boot
        self.nixosModules.features-nixos-tailscale
      ];

      features = {
        nixos = {
          system.homelabCache = true;

          home-manager.modules = [
            self.homeModules.features-home-hermes-desktop
            self.homeModules.features-home-ntfy
          ];

          disks = {
            enable = true;
            encryption.enable = true;
            espSize = "1G";
            filesystem = "ext4";
            swapSize = "24G";
            systemDiskDevs = [ "/dev/nvme0n1" ];
          };

          # a laptop is managed from itself; nothing to listen for on hotel Wi-Fi
          ssh.server.enable = false;

          # home Wi-Fi (Home VLAN) and the tailnet, not every network the laptop joins
          kdeconnect = {
            allowedSources = [ "192.168.2.0/24" ];
            allowedInterfaces = [ "tailscale0" ];
          };

          tailscale.acceptRoutes = true;
        };
      };

      # zenbook only does s2idle, so the panel stays lit unless niri powers it off first. sleep.target exists only
      # in the system manager, hence a system unit running as the user. Locking is left to noctalia
      # (lockscreen.lock_before_suspend, a logind delay inhibitor that completes before sleep.target starts).
      systemd.services.niri-pre-sleep = {
        description = "Turn off niri displays before sleep";
        before = [ "sleep.target" ];
        wantedBy = [ "sleep.target" ];
        serviceConfig = {
          Type = "oneshot";
          User = primaryUser;
          TimeoutStartSec = 5;
        };
        script = ''
          for sock in /run/user/"$(id -u)"/niri.*.sock; do
            [ -S "$sock" ] || continue
            NIRI_SOCKET="$sock" ${lib.getExe config.programs.niri.package} msg action power-off-monitors || true
          done
        '';
      };

      home-manager.users."${primaryUser}" = {
        features.home = {
          # the laptop sleeps a few minutes after locking; a short break shouldn't cost a master password
          keepassxc.lockAfterScreenLock = 30;

          # Same monitors as dexter (left XV273K, right XV275K), matched by make/model/serial because USB-C
          # connector names depend on the port used. Named workspaces open on the last display and niri moves
          # them back to it whenever it reconnects; without monitors everything stays on eDP-1.
          niri =
            let
              left = "Acer Technologies XV273K 0x9481111C";
              right = "Acer Technologies XV275K V 9312029A02X00";
            in
            {
              # niri would suspend without the hibernation step; logind's HandlePowerKey follows the lid action
              handlePowerKey = false;
              displays = [
                "eDP-1"
                left
                right
              ];
              # scale stays automatic: 1.5 on the 4K monitors (2560x1440 logical), 1.5 on the 2560x1600 panel
              # (1706x1066 logical), which sits centered below them
              outputs = {
                ${left}.position = {
                  x = 0;
                  y = 0;
                };
                ${right}.position = {
                  x = 2560;
                  y = 0;
                };
                eDP-1.position = {
                  x = 2560 - 1706 / 2;
                  y = 1440;
                };
              };
            };

          noctalia-shell = {
            # its idle and session-menu suspend runs `systemctl suspend` unless overridden; follow the lid action
            extraSettings = lib.recursiveUpdate (builtins.fromTOML (builtins.readFile ./noctalia.toml)) {
              shell.session.power.suspend = "systemctl ${config.services.logind.settings.Login.HandleLidSwitch}";
              # GTT is tight with two 4K screens (see hardware-zenbook-14): one random pick shared by all outputs
              # (one cached texture), and no transition, which holds the old and new image per output meanwhile
              # automation would rotate at most daily (interval_seconds caps at 86400); a random pick per login
              # comes from the started hook instead
              wallpaper = {
                per_monitor_directories = false;
                transition = [ ];
                automation.enabled = false;
              };
            };
            # the hook can fire before the wallpaper surfaces exist, which the switch needs
            hooks.started = [
              "sleep 3; ${
                lib.getExe config.home-manager.users.${primaryUser}.programs.noctalia.package
              } msg wallpaper-random"
            ];
            extraPlugins = [ "davemhammer/tailscale" ];
          };

          rustdesk.service.enable = true;
        };
      };

      system.stateVersion = "25.11";
    };
}
