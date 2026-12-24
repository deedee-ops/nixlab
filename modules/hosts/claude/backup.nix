_: {
  # Offsite copy of the agent's home for a full loss of the site; the VM image itself is backed up by PBS on the NAS.
  # Everything else on the box comes from this flake and KeePassXC. Restore steps: ./RESTORE.md
  flake.nixosModules.hosts-claude-backup =
    { config, lib, ... }:
    let
      home = "/home/${config.features.nixos.user.name}";
      # independent repositories, half an hour apart: one region failing doesn't affect the other
      regions = {
        eu = "*:00";
        us = "*:30";
      };
      forEachRegion = f: lib.mapAttrs' f regions;
    in
    {
      sops.secrets = {
        # encrypts both repositories
        "features/backups/password" = { };
      }
      # RESTIC_REPOSITORY=rest:https://<user>:<password>@<id>.repo.borgbase.com
      // forEachRegion (region: _: lib.nameValuePair "features/backups/repo-borgbase-${region}/env" { });

      # big or regenerable files that must not go offsite
      systemd.tmpfiles.rules = [ "d ${home}/scratch 0755 ${config.features.nixos.user.name} users -" ];

      services.restic.backups = forEachRegion (
        region: onCalendar:
        lib.nameValuePair "home-borgbase-${region}" {
          environmentFile = config.sops.secrets."features/backups/repo-borgbase-${region}/env".path;
          passwordFile = config.sops.secrets."features/backups/password".path;
          initialize = true;

          # the whole home minus excludes, so state in new places is not missed
          paths = [ home ];
          exclude = [
            "${home}/scratch"
            "${home}/core.*"
            "${home}/.cache"
            "${home}/.npm"
            "${home}/.config/ansible/tmp"
            "${home}/.config/krew"
            "${home}/.local/share/go"
            "${home}/.local/share/uv"
            "${home}/workspace/ProsperoStore/.deps"
            "${home}/workspace/ProsperoStore/build"
            "${home}/workspace/ProsperoStore/dist"
            "${home}/workspace/forks/quik/*/build"
            # rendered by sops-nix on each host
            "${home}/.config/sops-nix"
            # sockets of live ssh logins
            "${home}/.ssh/agent"
            "__pycache__"
            ".devenv"
            ".direnv"
            ".venv"
            "node_modules"
          ];
          extraBackupArgs = [
            "--exclude-caches"
            "--exclude-if-present=.nobackup"
            "--one-file-system"
            "--skip-if-unchanged"
          ];

          # no pruneOpts: the repositories are append-only (BorgBase rejects deletes), so the agent can't destroy its own
          # backups; old snapshots are pruned by hand from a trusted machine

          timerConfig = {
            # hourly keeps the Claude login and the Remote Control environment pointer fresh, both go stale in hours
            OnCalendar = onCalendar;
            RandomizedDelaySec = "5m";
            Persistent = true;
          };
        }
      );

      systemd.services = forEachRegion (
        region: _:
        lib.nameValuePair "restic-backups-home-borgbase-${region}" {
          # a freshly bootstrapped box must not push an empty home as the latest snapshot before the restore
          unitConfig.ConditionPathExists = "${home}/.claude/.credentials.json";
          serviceConfig = {
            # 3 = snapshot saved, but some file vanished while reading (sessions write all the time)
            SuccessExitStatus = [ 3 ];
            Nice = 10;
            IOSchedulingClass = "idle";
          };
        }
      );
    };
}
