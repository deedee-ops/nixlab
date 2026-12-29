import {
  ActionPanel,
  Action,
  List,
  Icon,
  Color,
  LocalStorage,
  showToast,
  Toast,
  closeMainWindow,
} from "@vicinae/api";
import { useCachedPromise } from "@raycast/utils";
import { useState, useEffect, useCallback } from "react";
import {
  search,
  playAlbum,
  playTrack,
  playPlaylist,
  albumArtistLabel,
  trackArtistLabel,
  albumYear,
  durationSeconds,
  formatDuration,
  type Album,
  type Track,
  type Playlist,
} from "./supersonic";

const RECENT_SEARCHES_KEY = "recent-searches";
const MAX_RECENT_SEARCHES = 10;

async function loadRecentSearches(): Promise<string[]> {
  const raw = await LocalStorage.getItem<string>(RECENT_SEARCHES_KEY);
  if (!raw) return [];
  try {
    return JSON.parse(raw);
  } catch {
    return [];
  }
}

async function saveRecentSearches(searches: string[]): Promise<void> {
  await LocalStorage.setItem(RECENT_SEARCHES_KEY, JSON.stringify(searches));
}

export default function SearchCommand() {
  const [query, setQuery] = useState("");
  const [recentSearches, setRecentSearches] = useState<string[]>([]);

  useEffect(() => {
    loadRecentSearches().then(setRecentSearches);
  }, []);

  const addRecentSearch = useCallback(
    async (q: string) => {
      const trimmed = q.trim();
      if (!trimmed) return;
      const updated = [
        trimmed,
        ...recentSearches.filter((s) => s !== trimmed),
      ].slice(0, MAX_RECENT_SEARCHES);
      setRecentSearches(updated);
      await saveRecentSearches(updated);
    },
    [recentSearches],
  );

  const removeRecentSearch = useCallback(
    async (q: string) => {
      const updated = recentSearches.filter((s) => s !== q);
      setRecentSearches(updated);
      await saveRecentSearches(updated);
    },
    [recentSearches],
  );

  const clearRecentSearches = useCallback(async () => {
    setRecentSearches([]);
    await LocalStorage.removeItem(RECENT_SEARCHES_KEY);
  }, []);

  const { data, isLoading } = useCachedPromise(
    async (q: string) => {
      if (!q.trim()) return null;
      return await search(q);
    },
    [query],
    {
      keepPreviousData: true,
      onError: (err) => {
        showToast({
          style: Toast.Style.Failure,
          title: "Search failed",
          message: err.message,
        });
      },
    },
  );

  const hasResults =
    data &&
    (data.albums.length > 0 ||
      data.tracks.length > 0 ||
      data.playlists.length > 0);

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Search albums, tracks, and playlists..."
      onSearchTextChange={setQuery}
      throttle
    >
      {!query.trim() ? (
        recentSearches.length > 0 ? (
          <List.Section
            title="Recent Searches"
            subtitle={`${recentSearches.length}`}
          >
            {recentSearches.map((recent) => (
              <List.Item
                key={recent}
                icon={Icon.Clock}
                title={recent}
                actions={
                  <ActionPanel>
                    <Action
                      title="Search Again"
                      icon={Icon.MagnifyingGlass}
                      onAction={() => setQuery(recent)}
                    />
                    <Action
                      title="Remove from Recent Searches"
                      icon={Icon.Trash}
                      style={Action.Style.Destructive}
                      shortcut={{ modifiers: ["ctrl"], key: "x" }}
                      onAction={() => removeRecentSearch(recent)}
                    />
                    <Action
                      title="Clear All Recent Searches"
                      icon={Icon.XMarkCircle}
                      style={Action.Style.Destructive}
                      shortcut={{ modifiers: ["ctrl", "shift"], key: "x" }}
                      onAction={clearRecentSearches}
                    />
                  </ActionPanel>
                }
              />
            ))}
          </List.Section>
        ) : (
          <List.EmptyView
            icon={Icon.MagnifyingGlass}
            title="Search Your Library"
            description="Type to search albums, tracks, and playlists"
          />
        )
      ) : !hasResults && !isLoading ? (
        <List.EmptyView
          icon={Icon.MagnifyingGlass}
          title="No Results"
          description={`No results found for "${query}"`}
        />
      ) : null}

      {data && data.albums.length > 0 && (
        <List.Section title="Albums" subtitle={`${data.albums.length}`}>
          {data.albums.map((album) => (
            <AlbumItem
              key={album.ID}
              album={album}
              onAction={() => addRecentSearch(query)}
            />
          ))}
        </List.Section>
      )}

      {data && data.tracks.length > 0 && (
        <List.Section title="Tracks" subtitle={`${data.tracks.length}`}>
          {data.tracks.map((track) => (
            <TrackItem
              key={track.ID}
              track={track}
              onAction={() => addRecentSearch(query)}
            />
          ))}
        </List.Section>
      )}

      {data && data.playlists.length > 0 && (
        <List.Section title="Playlists" subtitle={`${data.playlists.length}`}>
          {data.playlists.map((playlist) => (
            <PlaylistItem
              key={playlist.ID}
              playlist={playlist}
              onAction={() => addRecentSearch(query)}
            />
          ))}
        </List.Section>
      )}
    </List>
  );
}

function AlbumItem({
  album,
  onAction,
}: {
  album: Album;
  onAction: () => void;
}) {
  const subtitleParts: string[] = [];
  const artist = albumArtistLabel(album);
  if (artist) subtitleParts.push(artist);
  const year = albumYear(album);
  if (year) subtitleParts.push(String(year));

  return (
    <List.Item
      icon={Icon.Music}
      title={album.Name}
      subtitle={subtitleParts.join(" · ")}
      accessories={[
        ...(album.Favorite
          ? [{ icon: { source: Icon.Star, tintColor: Color.Yellow } }]
          : []),
        ...(album.TrackCount
          ? [{ text: `${album.TrackCount} tracks` }]
          : []),
        { tag: { value: "Album", color: Color.Blue } },
      ]}
      actions={
        <ActionPanel>
          <Action
            title="Play Album"
            icon={Icon.Play}
            onAction={() => {
              closeMainWindow();
              onAction();
              playAlbum(album.ID);
            }}
          />
          <Action
            title="Shuffle Album"
            icon={Icon.Shuffle}
            shortcut={{ modifiers: ["cmd", "shift"], key: "return" }}
            onAction={() => {
              closeMainWindow();
              onAction();
              playAlbum(album.ID, { shuffle: true });
            }}
          />
          <Action.CopyToClipboard
            title="Copy Album Name"
            content={album.Name}
            shortcut={{ modifiers: ["cmd"], key: "c" }}
          />
        </ActionPanel>
      }
    />
  );
}

function TrackItem({
  track,
  onAction,
}: {
  track: Track;
  onAction: () => void;
}) {
  const subtitleParts: string[] = [];
  const artist = trackArtistLabel(track);
  if (artist) subtitleParts.push(artist);
  if (track.Album) subtitleParts.push(track.Album);

  const seconds = durationSeconds(track.Duration);

  return (
    <List.Item
      icon={Icon.Music}
      title={track.Title}
      subtitle={subtitleParts.join(" · ")}
      accessories={[
        ...(track.Favorite
          ? [{ icon: { source: Icon.Star, tintColor: Color.Yellow } }]
          : []),
        ...(seconds ? [{ text: formatDuration(seconds) }] : []),
        { tag: { value: "Track", color: Color.Green } },
      ]}
      actions={
        <ActionPanel>
          <Action
            title="Play Album"
            icon={Icon.Play}
            onAction={() => {
              closeMainWindow();
              onAction();
              track.AlbumID ? playAlbum(track.AlbumID) : playTrack(track.ID);
            }}
          />
          <Action
            title="Play Track"
            icon={Icon.Music}
            shortcut={{ modifiers: ["cmd"], key: "return" }}
            onAction={() => {
              closeMainWindow();
              onAction();
              playTrack(track.ID);
            }}
          />
          {track.AlbumID && track.TrackNumber != null && track.TrackNumber > 0 && (
            <Action
              title="Try to Play Album from Track"
              icon={Icon.ArrowRight}
              shortcut={{ modifiers: ["cmd", "opt"], key: "return" }}
              onAction={() => {
                closeMainWindow();
                onAction();
                playAlbum(track.AlbumID!, { firstTrack: track.TrackNumber! - 1 });
              }}
            />
          )}
          {track.AlbumID && (
            <Action
              title="Shuffle Album"
              icon={Icon.Shuffle}
              shortcut={{ modifiers: ["cmd", "shift"], key: "return" }}
              onAction={() => {
                closeMainWindow();
                onAction();
                playAlbum(track.AlbumID!, { shuffle: true });
              }}
            />
          )}
          <Action.CopyToClipboard
            title="Copy Track Title"
            content={track.Title}
            shortcut={{ modifiers: ["cmd"], key: "c" }}
          />
        </ActionPanel>
      }
    />
  );
}

function PlaylistItem({
  playlist,
  onAction,
}: {
  playlist: Playlist;
  onAction: () => void;
}) {
  const subtitleParts: string[] = [];
  if (playlist.Owner) subtitleParts.push(playlist.Owner);
  if (playlist.Description) subtitleParts.push(playlist.Description);

  return (
    <List.Item
      icon={Icon.List}
      title={playlist.Name}
      subtitle={subtitleParts.join(" · ")}
      accessories={[
        ...(playlist.TrackCount
          ? [{ text: `${playlist.TrackCount} tracks` }]
          : []),
        { tag: { value: "Playlist", color: Color.Orange } },
      ]}
      actions={
        <ActionPanel>
          <Action
            title="Play Playlist"
            icon={Icon.Play}
            onAction={() => {
              closeMainWindow();
              onAction();
              playPlaylist(playlist.ID);
            }}
          />
          <Action
            title="Shuffle Playlist"
            icon={Icon.Shuffle}
            shortcut={{ modifiers: ["cmd", "shift"], key: "return" }}
            onAction={() => {
              closeMainWindow();
              onAction();
              playPlaylist(playlist.ID, { shuffle: true });
            }}
          />
          <Action.CopyToClipboard
            title="Copy Playlist Name"
            content={playlist.Name}
            shortcut={{ modifiers: ["cmd"], key: "c" }}
          />
        </ActionPanel>
      }
    />
  );
}
