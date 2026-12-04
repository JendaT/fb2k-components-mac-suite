# Bandcamp collection in foobar2000: design

## Intent
The user buys music on Bandcamp and wants that collection inside their foobar2000 setup, looking and
behaving like the existing Albums page, with songs that start right away. The existing third-party
component (`foo_navidrome`) connects to Bandcamp, but songs take 4-5 s to start, its browser is poor,
and it files albums under the wrong artist.

## Goals
- A **Bandcamp** row under **Albums** in the ShellVanced sidebar, showing every purchase in the same
  grid as Albums (user's decision).
- Bandcamp artists merged into the sidebar's artist list. An artist page shows each album once
  (user's decision).
- Play the local copy when there is one, stream otherwise (user's decision); decided per song.
- Songs of an opened album start in under 0.3 s once preloaded; any other song in about 2 s.

## Non-goals
- Wishlist, Bandcamp playlists and favourites, buying, downloading or saving files, scrobbling to Bandcamp.
- Better stream quality: Bandcamp sends MP3 at about 280 kbps and ignores quality parameters.

## Anti-goals
- An album disappearing because of a wrong match. When unsure, show both.
- Any change to the Albums page for people without the Bandcamp component.
- Credentials or signed links in logs, playlists, preferences files or the repo.

## Measured facts (2026-12-03, the user's account)
- Server `https://bandcamp.com/api/subsonic/rest/<call>.view`, Subsonic 1.16.1, `f=json`, token login
  (`u`, `t` = md5(password + salt), `s`). Wrong credentials give a bare HTTP 500. Calls Bandcamp lacks
  answer HTTP 200 with `{"error":true,"error_message":"bad version"}` and no `subsonic-response`.
- `getAlbumList2` (`type=alphabeticalByName`, `size=500`): 73 albums in 1.0 s. Fields: id, name, artist,
  coverArt, created, duration, genre, songCount, playCount. No artistId and no year.
- `getAlbum`: 0.2-0.3 s. Songs carry id (`t:<digits>`), title, artist, album, albumId, track, duration,
  year, genre, coverArt, size, bitRate, suffix.
- `getArtists` does not give the selling page (checked 2026-12-04), so it is **not used**. Artists come from the albums.
- The public album details (`/api/mobile/24/tralbum_details`, no login, album id only) name the selling page;
  used for compilations, which show it as their artist.
- `stream` answers with a redirect (0.2-0.3 s) to a signed `*.bcbits.com` link that supports ranges and
  expires after 4 hours (`ts` in the query). The first read of a song takes 1.1-1.9 s; later reads of the
  same link take about 0.05 s on an open connection, 0.2 s on a new one.
- `getCoverArt` answers with a redirect to the image.
- `download`, `startScan`, `getStarred2` are not supported.
- Files have no ID3 tag; title, artist and cover must come from the catalogue.
- foobar2000 makes 11 requests before playing a plain URL. Answered from memory, a song opens in
  under 0.1 s.

## Approaches
1. **Reuse the Albums grid with a second source (chosen).** A new component owns login, catalogue,
   matching and playback; AlbumViewVanced and ShellVanced read its albums through a small shared
   interface. Trade-off: touches three components.
2. A separate grid inside the Bandcamp component. Leaves Albums untouched but rebuilds over 1,000 lines
   of grid code, and the two pages drift apart.
3. Patch `foo_navidrome`. Would fix the delay only.

## Design

### New component `foo_jl_bandcamp_mac` (display name "Bandcamp"; name is my call)
- **Client**: HTTPS only, ephemeral `NSURLSession` (no cookies or disk cache). Redirects are followed by
  hand and only to `https://*.bcbits.com`. One catalogue request at a time.
- **Credentials**: Preferences > Tools > Bandcamp, username and password from Bandcamp's Fan Settings >
  Subsonic. Stored in the macOS Keychain (service `foo_jl_bandcamp`) and nowhere else. Buttons: Test and
  Save, Remove, Refresh Collection.
- **Catalogue**: albums and songs cached in
  `~/Library/Application Support/foo_jl_bandcamp/catalogue.json`. A refresh makes one list call plus one
  `getAlbum` per new or changed album. Runs at startup, when the Bandcamp page opens if older than
  10 minutes, and on demand. A failed refresh keeps the old catalogue.
- **Playback**: path `bandcamp://track/<digits>`. An input entry opens foobar2000's own MP3 decoder on a
  custom `file` object and overlays metadata from the catalogue (same approach as the Tidal component).
- **File object**: 256 KB blocks fetched by range request, with read-ahead of 4 blocks. Blocks are shared
  between opens of the same song and kept in memory (128 MB in total, least recently used dropped first).
  A song's first block and last 64 KB are kept longest. A link is renewed on 403/404/410 or within
  10 minutes of expiry. Aborts are honoured promptly and reported as aborts, never as a broken track.
- **Preload**: link, first block and last 64 KB of each song, 4 songs at a time, at most 30 per request.
  Triggered when an album is clicked, opened or played and, for the next song, when a song starts playing. Opening
  another album replaces the songs still waiting; the next song goes first and keeps the rest waiting.
- **Covers**: album art extractor for `bandcamp://` paths, cached on disk in
  `~/Library/Caches/foo_jl_bandcamp/covers/`. All existing cover code then works unchanged.

### Matching (inside the Bandcamp component, so there is one rule)
Pure, unit-tested header. Runs locally; nothing about the library is sent anywhere.
- **Fold**: `artistnames::artistKey` (case, accents, spaces and punctuation ignored), already used by the
  artist list, so "Jaguar Vizions" and "JaguarVizions" become one artist. If folding leaves nothing (a title made only of symbols), compare the trimmed original.
- **Album match**: folded titles equal (a trailing "EP" ignored on both sides) **and** either the folded
  artists are equal and at least one song matches, or at least half of the Bandcamp songs match. With
  several candidates the one with the most matching songs wins.
- **Song match** within a matched album: folded titles equal (after dropping a leading track number and
  "Artist - "), or same track number and lengths within 2 s. Each local song is used once.
- Re-run after a catalogue refresh and 2 s after library changes.

### Shared interface `shared/jl_remote_albums_api.h`
A service like `jl_decorator_api.h`, main thread only, absent when the component is not installed:
`albums()`, `status_text()`, `refresh_if_stale()`, `preload(paths)`. `albums()` returns an `NSArray` of
dictionaries: `id`, `title`, `artist`, `year`, `genre`, `matched` (a local album was found) and `tracks`
(`path`, `title`, `artist`, `duration`, `number`, `local`). `path` is already the one to play. The
notification `fb2k.remoteAlbumsDidChange` is posted on every change.

### AlbumViewVanced
- `setRemoteSource:(BOOL)` makes an instance show the remote albums instead of the library. Search filters
  title and artist. With no albums it shows the status text (for example "Add your Bandcamp login in
  Preferences > Tools > Bandcamp").
- With an artist filter, the library instance adds that artist's unmatched remote albums and adds missing
  streamed songs to the matching local album. Without a filter it stays local only.
- Albums with any streamed song show a small cloud on the card.

### ShellVanced
- `DestKind::Bandcamp` appended to the persisted enum (value 6). Sidebar row "Bandcamp" under Albums, shown
  only when the service exists. Hosts a second AlbumViewVanced instance. ⌘2 opens it unless already taken.
- The artist index includes unmatched remote songs, so Bandcamp-only artists appear and Play / Shuffle on
  an artist page include streamed songs.
- Opening an album calls `preload`. After a relaunch, an album page not found in the library is looked up
  in the remote albums before giving up.
- Only artist names go to the photo services, as today.

## Errors
- Not logged in, wrong login (HTTP 500) and offline each have their own status text. Cached albums stay visible.
- A song that cannot be fetched fails with a readable message in the console, without links or login details.

## Testing
- Unit tests gate the build: fold, album/song matching, link expiry, block planning, response parsing.
- By hand in foobar2000: login, page, search, play, seek, next song, artist page merge, relaunch, offline.

## Left to the builder
Exact cloud placement and size, preferences layout, and file split inside the component.
