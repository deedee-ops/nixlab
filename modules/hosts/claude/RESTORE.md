# Restoring the claude box

With the NAS alive, restore VM 100 from PBS instead. These steps are for losing the whole site.

Only one copy may run at a time: two boxes renewing the same Claude login can invalidate it. Power the old VM off first.

1. From a desktop with KeePassXC: `nix run .#bootstrap -- claude <ip>`.

   In a fire `nix.ajgon.casa` is gone, so switch to `cache.nixos.org` first. In the nixlab checkout, for the new box (no
   commit needed, covers claude and hermes):

   ```sh
   sed -i 's/homelabCache = true/homelabCache = false/' modules/features/nixos/agent/default.nix
   ```

   And for the desktop itself, if it runs one of our NixOS configs (its nix accepts no other cache from a normal user):

   ```sh
   sudo sed -i -e 's|^substituters = .*|substituters = https://cache.nixos.org|' \
     -e 's|^trusted-public-keys = .*|trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=|' \
     /etc/nix/nix.conf
   sudo systemctl restart nix-daemon
   ```

   Undo on the desktop: `sudo ln -sfn /etc/static/nix/nix.conf /etc/nix/nix.conf`, then restart `nix-daemon` again.

2. On the new box, stop everything that touches the home:

   ```sh
   systemctl --user stop claude-remote-control
   sudo systemctl stop 'restic-backups-home-borgbase-*.timer'
   ```

3. Pick the newest snapshot from either region (`-eu` or `-us`) and restore it in place (owners, modes and times come
   back too):

   ```sh
   sudo restic-home-borgbase-eu snapshots --latest 5
   sudo restic-home-borgbase-eu restore <id> --target /
   ```

4. Make the Remote Control pointer look fresh (Claude checks its age), note the environment it names, and relink
   home-manager, whose restored links point into the old store:

   ```sh
   p=~/.claude/projects/-home-ajgon-workspace/bridge-pointer.json
   touch "$p" ~/.local/state/claude-remote-control/bridge-pointer.json
   jq -r .environmentId "$p"
   sudo systemctl restart home-manager-ajgon.service
   ```

5. Start and check that the same environment is registered:

   ```sh
   systemctl --user start claude-remote-control
   grep 'Registered, server' ~/.local/state/claude-remote-control/debug.log
   ```

6. If the login is rejected, stop the service, run `claude` and `/login` with the same account, then repeat from the
   `touch` in step 4.
7. `sudo systemctl start restic-backups-home-borgbase-{eu,us}.timer`

## Pruning

Both BorgBase repositories are append-only, a switch for the whole repository. To prune, one region at a time: stop its
timer on this box, turn append-only off in the BorgBase panel, run this from a trusted machine, then turn append-only
and the timer back on.

```sh
restic forget --prune --keep-hourly 24 --keep-daily 7 --keep-weekly 4 --keep-monthly 3
```
