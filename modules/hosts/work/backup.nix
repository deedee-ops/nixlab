_: {
  flake.nixosModules.hosts-work-backup =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      hmConfig = config.home-manager.users."${config.features.nixos.user.name}";
      home = hmConfig.home.homeDirectory;
      atuinDir = "${hmConfig.xdg.dataHome}/atuin";
      # consistent copies: atuin's daemon keeps the live databases open; restore them into atuinDir with the
      # daemon stopped. The key decrypts records.db.
      atuinSnapshot = "/var/backups/atuin";
      commonBackupOpts = {
        backupPrepareCommand = ''
          # remove stale locks - this avoids some occasional annoyance
          ${lib.getExe pkgs.restic} unlock || true

          install -d -m 0700 ${atuinSnapshot}
          for db in history.db records.db; do
            if [ -e ${atuinDir}/$db ]; then
              ${lib.getExe pkgs.sqlite} ${atuinDir}/$db ".backup '${atuinSnapshot}/$db'"
            fi
          done
          if [ -e ${atuinDir}/key ]; then install -m 0600 ${atuinDir}/key ${atuinSnapshot}/key; fi
        '';
        initialize = true;
        paths = [ "${home}/Projects" ];
        # Claude Code's sessions and prompt history, and the shell history, once they exist (restic fails on a
        # missing path)
        dynamicFilesFrom = ''
          for path in ${home}/.claude/projects ${home}/.claude/history.jsonl ${atuinSnapshot}; do
            if [ -e "$path" ]; then echo "$path"; fi
          done
        '';
        pruneOpts = [
          "--keep-daily 7"
          "--keep-weekly 5"
          "--keep-monthly 12"
          "--keep-yearly 10"
        ];
        timerConfig = {
          OnCalendar = "Mon..Fri 09..17:00:00 ${config.features.nixos.time.timeZone}";
          Persistent = true;
        };
      };
    in
    {
      sops.secrets = {
        "features/backups/repo-borgbase-eu/password" = { };
        "features/backups/repo-borgbase-eu/env" = { };
      };

      services.restic.backups = {
        projects-remote-borgbase-eu = {
          environmentFile = config.sops.secrets."features/backups/repo-borgbase-eu/env".path;
          passwordFile = config.sops.secrets."features/backups/repo-borgbase-eu/password".path;
          repository = "rest:https://ddqn91y5.repo.borgbase.com/projects";
        }
        // commonBackupOpts;
      };
    };
}
