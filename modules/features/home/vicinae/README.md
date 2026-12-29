# Vicinae extensions

Own extensions live in `extensions/<name>` as TypeScript and are built by `mkVicinaeExtension` (from the vicinae
flake). Extensions from the community repo come from the `vicinae-extensions` input.

Vicinae uses the directory name as the extension ID. It is part of the deeplinks
(`vicinae://launch/@ajgon/<extension>/<command>`) and of the stored preferences, so renaming an extension loses them.

## Changing an extension

- A command is an entry in `commands` of `package.json` plus `src/<command>.ts` (`no-view`) or `.tsx` (`view`).
  Register a new extension with `mkLocalExtension` in `default.nix`.
- After changing dependencies run `npm install --package-lock-only`; the Nix build reads `package-lock.json`.
- Build: `nix build .#nixosConfigurations.<host>.config.system.build.toplevel`. It type-checks the sources too.
- An extension can't add actions or shortcuts to its entry in the root list. A second action one Enter away needs a
  second `no-view` command.
- Plain Enter submits in a `List`, but not in a `Form`.

## helpers

| Command | What it does |
|---|---|
| `power-off-monitors`, `caffeinate`, `tailscale-toggle` | run the command from their `command` preference |
| `ytcast` | casts a YouTube URL to a device from the `devices` preference (`Name:device-id`, comma-separated) |

`command` is split on whitespace and run without a shell: no quoting, expansion or pipes.

## supersonic

Started from the Raycast `navidrome` extension, now a wrapper around the `supersonic` CLI. It never talks to the music
server, and every command needs Supersonic running (IPC socket).

- `--play-{album,track,playlist}-by-id` read the ID from **stdin** when stdin is not a terminal, which is always the
  case here. In a terminal they take it as an argument.
- `--first-track` is an index into the album, while search returns the track number from the tags. They differ on
  multi-disc albums and oddly numbered releases, so Enter on a track plays the whole album and starting from the track
  is a separate "Try to..." action.
- Search prints JSON arrays of Go structs without JSON tags: PascalCase fields, durations in nanoseconds.
- The CLI has no artist search, cover art, recently added or most played.
- `@raycast/utils` is there for `useCachedPromise`; it had no Vicinae equivalent when this was written.
