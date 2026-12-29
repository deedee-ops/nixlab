import { getPreferenceValues, showToast, Toast } from "@vicinae/api";
import { execFile, spawn } from "child_process";
import { promisify } from "util";
import { homedir, userInfo } from "os";

const execFileAsync = promisify(execFile);

export interface ItemDate {
  Year?: number | null;
  Month?: number | null;
  Day?: number | null;
}

export interface Album {
  ID: string;
  Name: string;
  SortName?: string;
  CoverArtID?: string;
  Duration?: number;
  ArtistIDs?: string[];
  ArtistNames?: string[];
  Date?: ItemDate;
  ReissueDate?: ItemDate;
  Genres?: string[];
  TrackCount?: number;
  Favorite?: boolean;
  ReleaseTypes?: number;
}

export interface Track {
  ID: string;
  Title: string;
  Album?: string;
  AlbumID?: string;
  ArtistIDs?: string[];
  ArtistNames?: string[];
  Duration?: number;
  TrackNumber?: number;
  DiscNumber?: number;
  Year?: number;
  Rating?: number;
  Favorite?: boolean;
  PlayCount?: number;
  CoverArtID?: string;
}

export interface Playlist {
  ID: string;
  Name: string;
  Description?: string;
  Owner?: string;
  Public?: boolean;
  Duration?: number;
  TrackCount?: number;
  CoverArtID?: string;
}

function resolvePath(p: string): string {
  return p
    .replace(/\$\{USER\}|\$USER\b/g, userInfo().username)
    .replace(/^~(?=\/|$)/, homedir());
}

function binaryPath(): string {
  const { supersonicPath } = getPreferenceValues<Preferences>();
  return resolvePath(supersonicPath || "supersonic");
}

function isNoIpcError(err: unknown): boolean {
  const e = err as { stderr?: string; message?: string };
  const haystack = `${e.stderr ?? ""} ${e.message ?? ""}`;
  return /no IPC connection/i.test(haystack);
}

async function notRunningToast(): Promise<void> {
  await showToast({
    style: Toast.Style.Failure,
    title: "Supersonic is not running",
    message: "Launch Supersonic and try again",
  });
}

const ENV_VARS_TO_LOG = [
  "XDG_RUNTIME_DIR",
  "WAYLAND_DISPLAY",
  "DISPLAY",
  "DBUS_SESSION_BUS_ADDRESS",
  "HOME",
  "USER",
];

function logEnv(): void {
  const env = Object.fromEntries(
    ENV_VARS_TO_LOG.map((k) => [k, process.env[k] ?? "(unset)"]),
  );
  console.debug("[supersonic:env]", JSON.stringify(env));
}

async function captureStdout(args: string[]): Promise<string> {
  const bin = binaryPath();
  console.debug("[supersonic]", bin, ...args);
  logEnv();
  try {
    const { stdout, stderr } = await execFileAsync(bin, args, {
      maxBuffer: 16 * 1024 * 1024,
    });
    if (stderr) console.debug("[supersonic:stderr]", stderr.trim());
    return stdout;
  } catch (err) {
    const e = err as { stdout?: string; stderr?: string; code?: number; message?: string };
    console.debug("[supersonic:error]", JSON.stringify({ code: e.code, stderr: e.stderr, message: e.message }));
    throw err;
  }
}

async function fireAndForget(args: string[]): Promise<void> {
  const bin = binaryPath();
  console.debug("[supersonic]", bin, ...args);
  logEnv();
  try {
    const { stdout, stderr } = await execFileAsync(bin, args, { maxBuffer: 1024 * 1024 });
    if (stdout) console.debug("[supersonic:stdout]", stdout.trim());
    if (stderr) console.debug("[supersonic:stderr]", stderr.trim());
  } catch (err) {
    const e = err as { stdout?: string; stderr?: string; code?: number; message?: string };
    console.debug("[supersonic:error]", JSON.stringify({ code: e.code, stderr: e.stderr, message: e.message }));
    throw err;
  }
}

// --play-album-by-id / --play-track-by-id / --play-playlist-by-id are bool flags
// when stdin is not a tty; the actual ID must be written to stdin.
async function fireWithIdOnStdin(idFlag: string, id: string, extraArgs: string[] = []): Promise<void> {
  const bin = binaryPath();
  const args = [idFlag, ...extraArgs];
  console.debug("[supersonic]", bin, ...args, `(stdin: ${id})`);
  logEnv();
  return new Promise<void>((resolve, reject) => {
    const child = spawn(bin, args, { stdio: ["pipe", "pipe", "pipe"] });
    let stderr = "";
    child.stderr?.on("data", (d: Buffer) => { stderr += d.toString(); });
    child.stdin?.write(`${id}\n`);
    child.stdin?.end();
    child.on("close", (code) => {
      if (stderr) console.debug("[supersonic:stderr]", stderr.trim());
      if (code !== 0) {
        const err = Object.assign(new Error(`exited with code ${code}`), { stderr, code });
        reject(err);
      } else {
        resolve();
      }
    });
    child.on("error", reject);
  });
}

function artistLabel(names?: string[]): string {
  return (names ?? []).join(", ");
}

export function durationSeconds(nanoseconds?: number): number {
  if (!nanoseconds) return 0;
  return Math.round(nanoseconds / 1e9);
}

export function formatDuration(seconds: number): string {
  if (!seconds) return "";
  const mins = Math.floor(seconds / 60);
  const secs = seconds % 60;
  return `${mins}:${secs.toString().padStart(2, "0")}`;
}

export function albumArtistLabel(album: Album): string {
  return artistLabel(album.ArtistNames);
}

export function trackArtistLabel(track: Track): string {
  return artistLabel(track.ArtistNames);
}

export function albumYear(album: Album): number | undefined {
  return album.Date?.Year ?? album.ReissueDate?.Year ?? undefined;
}

async function searchOne<T>(flag: string, query: string): Promise<T[]> {
  const raw = await captureStdout([flag, query]);
  const trimmed = raw.trim();
  if (!trimmed) return [];
  try {
    const parsed = JSON.parse(trimmed) as T[] | null;
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
}

export interface SearchResult {
  albums: Album[];
  tracks: Track[];
  playlists: Playlist[];
}

export async function search(query: string): Promise<SearchResult> {
  const q = query.trim();
  if (!q) return { albums: [], tracks: [], playlists: [] };
  try {
    const [albums, tracks, playlists] = await Promise.all([
      searchOne<Album>("--search-album", q),
      searchOne<Track>("--search-track", q),
      searchOne<Playlist>("--search-playlist", q),
    ]);
    return { albums, tracks, playlists };
  } catch (err) {
    if (isNoIpcError(err)) {
      await notRunningToast();
      return { albums: [], tracks: [], playlists: [] };
    }
    throw err;
  }
}

async function dispatch(args: string[], successTitle: string): Promise<void> {
  try {
    await fireAndForget(args);
    await showToast({ style: Toast.Style.Success, title: successTitle });
  } catch (err) {
    if (isNoIpcError(err)) {
      await notRunningToast();
      return;
    }
    await showToast({
      style: Toast.Style.Failure,
      title: "Supersonic command failed",
      message: (err as Error).message,
    });
  }
}

async function dispatchWithId(
  idFlag: string,
  id: string,
  extraArgs: string[],
  successTitle: string,
): Promise<void> {
  try {
    await fireWithIdOnStdin(idFlag, id, extraArgs);
    await showToast({ style: Toast.Style.Success, title: successTitle });
  } catch (err) {
    if (isNoIpcError(err)) {
      await notRunningToast();
      return;
    }
    await showToast({
      style: Toast.Style.Failure,
      title: "Supersonic command failed",
      message: (err as Error).message,
    });
  }
}

export async function playAlbum(
  albumId: string,
  opts: { shuffle?: boolean; firstTrack?: number } = {},
): Promise<void> {
  const extra: string[] = [];
  if (opts.firstTrack != null && opts.firstTrack >= 0) extra.push("--first-track", String(opts.firstTrack));
  if (opts.shuffle) extra.push("--shuffle");
  await dispatchWithId("--play-album-by-id", albumId, extra, opts.shuffle ? "Shuffling album" : "Playing album");
}

export async function playTrack(trackId: string): Promise<void> {
  await dispatchWithId("--play-track-by-id", trackId, [], "Playing track");
}

export async function playPlaylist(
  playlistId: string,
  opts: { shuffle?: boolean } = {},
): Promise<void> {
  const extra = opts.shuffle ? ["--shuffle"] : [];
  await dispatchWithId("--play-playlist-by-id", playlistId, extra, opts.shuffle ? "Shuffling playlist" : "Playing playlist");
}


export async function playPause(): Promise<void> {
  await dispatch(["--play-pause"], "Toggled playback");
}

export async function nextTrack(): Promise<void> {
  await dispatch(["--next"], "Next track");
}

export async function previousTrack(): Promise<void> {
  await dispatch(["--previous"], "Previous track");
}

export async function stop(): Promise<void> {
  await dispatch(["--stop"], "Playback stopped");
}
