# Restoring the hermes box

With the NAS alive, restore VM 101 from PBS instead. These steps are for losing the whole site.

Only one copy may run at a time: two gateways would answer on the same messaging accounts. Power the old VM off first.

1. From a desktop with KeePassXC: `nix run .#bootstrap -- hermes <ip>`.
   In a fire `nix.ajgon.casa` is gone: switch to `cache.nixos.org` first, see step 1 of
   [the claude host's RESTORE.md](../claude/RESTORE.md).
2. On the new box, stop everything that touches the home. Don't run `hermes` before the restore:

   ```sh
   systemctl --user stop hermes-agent
   sudo systemctl stop 'restic-backups-home-borgbase-*.timer'
   ```

3. Pick the newest snapshot from either region (`-eu` or `-us`) and restore it in place (owners, modes and times come
   back too):

   ```sh
   sudo restic-home-borgbase-eu snapshots --latest 5
   sudo restic-home-borgbase-eu restore <id> --target /
   ```

4. Relink home-manager, whose restored links point into the old store, then start everything again:

   ```sh
   sudo systemctl restart home-manager-ajgon.service
   systemctl --user start hermes-agent
   sudo systemctl start restic-backups-home-borgbase-{eu,us}.timer
   ```

## Pruning

Same as on the claude host, see [its RESTORE.md](../claude/RESTORE.md#pruning).
