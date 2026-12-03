# ShellVanced

A Spotify-style shell element: a sidebar with "Your Library" (playlists and artists), a main page that hosts AlbumViewVanced or shows the shell's own album and playlist pages, and back/forward navigation. Playback always goes through the single **Now Playing** up-next list (see `shared/UpNext.h`). PlayVanced's Up Next popover shows that list.

## Pages

| Page | Hosted element | Notes |
|------|----------------|-------|
| Albums | AlbumViewVanced | ⌘F / ⌘L focus its search field. Click a card opens the Album page (after the double-click interval); double-click plays; cards stay draggable |
| Album | Album page (tracks of one edition: artist + title + year) | Opened from a card; restores after relaunch by scanning the library. Rating column (stars, once a rating command exists; click to rate, click the current value to clear; hidden when narrow) refreshes on metadb changes |
| Playlist | Playlist page (one playlist, by name) | See below. Selecting a playlist still makes it foobar's active playlist |
| Artist | AlbumViewVanced with `setArtistFilter:` + artist header | Header: artist photo (Deezer, optionally Spotify; or round album-cover fallback), counts, Play / Shuffle |
| Bandcamp | A second AlbumViewVanced after `setRemoteSource:YES` (`shared/jl_remote_albums_api.h`) | Only when the Bandcamp component is installed (`DestKind::Bandcamp` = 6, persisted). Row "Bandcamp" (`cloud`) under Albums in the pinned table (which has two rows then; one row otherwise, unchanged), ⌘2, ⌘F / ⌘L focus its search. `refresh_if_stale` is called each time the page opens, never from `fb2k.remoteAlbumsDidChange` (every refresh posts one). Same open-album handler as Albums. Without a `setRemoteSource:` AlbumViewVanced it shows "Install AlbumViewVanced to use this section". Saved page falls back to Albums when the service is missing |
| Now Playing | Now Playing page (current track's cover) | Opened by PlayVanced's button (`fb2k.toggleNowPlayingView`); pressing it again, Back or Esc closes it. Posts `fb2k.nowPlayingViewDidChange` (`visible`) on every show/hide. Background tinted from the cover (saturation-weighted average, darkened to luminance ≤ 0.20). Keeps the last track after stop. Never restored at launch. Full screen is entered from PlayVanced's bar button (`fb2k.toggleNowPlayingFullScreen`, no userInfo; opens Now Playing if needed): focus mode is macOS full screen with the sidebar and top strip hidden (cover, tint and PlayVanced's bar only); its state is `fullScreen` in `fb2k.nowPlayingViewDidChange`. The button again, Esc, leaving the page, or leaving full screen by any route restores the sidebar and window as they were; the saved sidebar state is never touched by it |

Visualizer bar button: PlayVanced posts `fb2k.toggleVisualizerView` (same as ⌥⌘V) and `fb2k.visualizerViewQuery` at startup; ShellVanced posts `fb2k.visualizerViewDidChange` with `visible` (page showing) and `available` (MilkVanced element registered, checked once without creating the page) when the page opens/closes, on query and on load. No message received means the button stays hidden. Bar order: mute, volume, Up Next, Now Playing, Visualizer (`waveform`), Full Screen; narrow bars hide Full Screen, Visualizer, Now Playing, Up Next in that order.

| Visualizer | MilkVanced panel (`kSVGuidMilkVanced`) | ⌥⌘V opens it; pressing it again goes back (Albums when there is no history). Created on first visit and kept alive; MilkVanced pauses rendering itself while the page is hidden. Takes keyboard focus on open so its preset keys (→ ← R L) work. No artist header, no sidebar row. Never restored at launch. Placeholder "Install MilkVanced to use this section" without the component |

**`fb2k.navigateToTrack`** (posted by PlayVanced when its bar track info is clicked; `userInfo`: `path`, `target` = `album`|`artist`, `subsong`): ShellVanced resolves the handle and opens the album page (key built by `SVResolveAlbumForTrack` in `SVPlaylistPageMenu.mm`, the same grouping as AlbumViewVanced: `%album%||%date%`, `%album artist%`, "Various Artists" when several) or the artist page (`SVArtistTargetForTrack`: %album artist%, else first %artist%, when indexed); unresolved falls back to Albums. AlbumViewVanced still scrolls its grid to the track via `path`. PlayVanced activates the track's playlist just before posting, so `activePlaylistDidChange:` is ignored until the page is shown (then one main-queue turn, 3 s safety net); otherwise a playlist page would flash the track's playlist and Back would go there.

Missing components show a placeholder instead of the page.

**Bandcamp content in the shell** (all main thread, through `src/Integration/SVRemoteAlbums.*`; nothing changes without the component):
- **Album page**: a key the library cannot resolve is looked up in the remote albums by artist, title and year (`shellcore::remoteAlbumMatchesKey`; the year compares as the date's first four digits; keys saved before the year existed match any year). Streamed songs take title, artist and length from the service's dictionaries and keep the service's track order. When the page shows its tracks it calls `preload` with the `bandcamp://` paths.
- **Artist index**: the remote tracks with `local` = NO are taken on the main thread together with the library items (album artist, artist, album, year from the dictionaries) and appended after the library handles; a matched album folds into the library's by title, so album counts do not double. Rebuilt (debounced) on `fb2k.remoteAlbumsDidChange`. Streamed handles are left out of cover probes, tag-based photo evidence and the representative cover; only artist names reach the photo services, as before. Play / Shuffle on an artist page play library songs sorted by date and album, then the streamed ones in album order.
- **Playing song**: for a `bandcamp://` path `SVResolveAlbumForTrack` returns the remote album whose tracks contain it, and `SVArtistTargetForTrack` the album artist (else the track's first artist) when indexed. The playlist row menu does the same for Go to Album / Go to Artist.
- **Restore at launch**: remote albums arrive about 2 s after start, later than the artist index. A saved artist missing from the index, or a saved album the library cannot resolve, waits up to 10 s for them (only when the service exists, and not after the user navigated), showing Albums and keeping the saved destination meanwhile.
- **Show in Finder** is disabled when every picked song is streamed.

The **Albums** item is pinned above the scrolling library list. 🔍 in the "Your Library" header filters playlists and artists as you type (↓ moves into the results, Esc closes).

## Playlist page

- **Header**: 2×2 mosaic of the first four distinct album covers, name, song count and total length, Play, Shuffle (shuffled copy into Now Playing; foobar's playback order is untouched), ⋯ (Rename, Delete, Play Next, Add to Queue), 🔍 filter.
- **Rows**: number (▶ on hover, speaker on the playing track), cover thumbnail, title over artist, album (hidden when narrow), rating stars (only when a rating command exists in foobar's context menu; click a star to rate, click the current value to clear), length.
- **Play**: double-click, Return or the hover ▶ plays the playlist into Now Playing from that track; the queue is kept when SimPlaylist's "double-click preserves queue" setting is on (default).
- **Edit**: Delete removes; drag to reorder (⌥-drag copies); drop tracks or files to insert; ⌘Z / ⇧⌘Z undo and redo through foobar's playlist undo. Every edit checks the tracks are still where they were; if the playlist changed underneath, mismatched items are skipped. Locked playlists refuse edits.
- **Right-click**: Play, Play Next, Add to Queue, Remove, Add to Playlist ▸ (or New Playlist…), Go to Album, Go to Artist, More ▸ (foobar's full context menu).
- **Filter**: ⌘F or 🔍; matches title, artist and album, ignoring case and accents; ↓ moves into the results, Esc closes. While filtered, the header's Play, Shuffle, Play Next and Add to Queue use only the matching tracks (a row's double-click still plays the whole playlist from that track), and reordering is off.
- **Playing marker**: shown only when Now Playing was started from this playlist (source label equals the playlist name); a rename carries the label along.
- Sidebar playlist rows show the same mosaic (small) and the song count.

## Shortcuts

| Key | Action |
|-----|--------|
| ⌘F / ⌘L | Focus Albums (or Bandcamp) search; on a playlist page, open its filter |
| ⌘⇧F | Open "Search in Your Library" in the sidebar (shows the sidebar if hidden) |
| ⌘[ / ⌘] | Back / forward |
| ⌘1 | Albums |
| ⌘2 | Bandcamp page (only with the Bandcamp component; otherwise the key is left alone) |
| ⌘N | New playlist (inline rename) |
| ⌃⌘S | Toggle sidebar |
| ⌥⌘V | Visualizer page: open, or go back when it is open |
| ⇧⌥⌘V | MilkVanced standalone visualizer window: open or close (posts `fb2k.toggleVisualizerWindow`) |
| Esc | Now Playing: leave full screen focus mode first, then close the page |
| Space, ⌘←/→, ⌘↑/↓, ⌘S, ⌘R, ⌥⌘U | Playback shortcuts (PlayVanced) |

### Shortcut hints

Holding ⌘ alone for 0.5 s shows the shortcut at the right of the pinned sidebar rows (⌘1 on Albums, ⌘2 on Bandcamp, which exists only with the Bandcamp component), fading in over 0.12 s (instantly with Reduce Motion). A hint is left out when it would not fit beside the row's name. Any key, click, menu, or the window losing focus hides it until ⌘ is released. The watcher is `shared/ShortcutHints.h` (pure timing in `shared/ShortcutHintCore.h`, tested in PlayVanced's `Tests/ShortcutHintCoreTests.cpp`); the PlayVanced bar uses the same code. The "+" and search buttons of the Your Library header have no free space for a label and keep their tooltips.

## Recommended layout

Replace `~/Library/foobar2000-v2/UI-Layout.txt` with this (back up the old one first). Queue Manager, LibVanced and Playlist Organizer are no longer needed in the layout.

```
splitter horizontal style=thin
 splitter vertical style=thin
  ShellVanced
 splitter vertical style=thin
  playvanced
```

Turn off **Playback follows cursor**. With it on, foobar plays from the focused playlist instead of Now Playing.

## Artist photos

Sources, best first: **SoundCloud** (Followed or Confirmed profile), **Spotify** (Web API search when enabled, or the oEmbed thumbnail of the Spotify id in a confirmed SoundCloud bio), **Deezer**, **SoundCloud Probable**, a cover-like Deezer picture, then the newest album cover, then initials. The services are looked up independently: the best cached photo is shown at once and a better one is swapped in when it arrives. The numbering below is the order the rules are described in, not the priority. **The Spotify Web API search is off by default**: tick Preferences > Display > ShellVanced > "Also use Spotify search (rate-limited)" to enable it (it needs the credentials below).

### SoundCloud (first source)

Port of the validated prototype; the pure rules live in `src/Artists/SoundCloudMatchCore.h` (unit-tested), the client in `SVSoundCloudClient`, the decision run in `SVArtistPhotoResolver` (`-resolveSoundCloud:`).

- **API and client_id**: `https://api-v2.soundcloud.com` with the public web client_id, harvested like Soundklaut does: GET `https://soundcloud.com/`, collect the `a-v2.sndcdn.com/*.js` bundles, scan them last to first for `client_id|clientId : "<20-40 alphanumerics>"`, and keep the first one that passes `/search/users?q=test&limit=1`. Cached in `~/Library/Caches/foo_jl_shellvanced/soundcloud-client.json`. **Refresh rule**: on 401/403 the client_id is re-harvested once and the request retried once; a second failure is a plain failure (nothing recorded).
- **Pacing**: one serialized worker, at most 4 requests per second. On HTTP 429 all SoundCloud work stops and `soundcloud-block.json` (artist cache folder) stores `until` from Retry-After (default 1 h); affected artists are retried in a later session, not remembered as misses.
- **Decision** (statuses Followed / Confirmed / Probable / Ambiguous / Unconfirmed / None):
  1. Accounts you follow whose username/permalink matches the artist (alnum-folded equal, or the artist, 4+ chars, contained): one match, or several and one exact name, else the most followed, is **Followed** (no search).
  2. Else `/search/users?q=<artist>&limit=10`: the name-matching results (top 4, sorted by followers) are checked locally for evidence on their latest 50 tracks (top 3): your track/album titles equal after normalisation (or containing each other, both 6+ chars) and co-artists (4+ chars, whole words in remote titles and bio). Exactly one with evidence is **Confirmed**; several: the most title hits if strictly more, else **Ambiguous**. With no evidence the pool is the exact-name accounts when the biggest has at least 10% of the overall top's followers (so "Kiro Raza El Fuerte" cannot beat an exact "Razael"), else all; the top verified with every rival at most 10% of it is **Confirmed**, the top with 1000+ followers and rivals at most 10% is **Probable**, anything else **Unconfirmed**; no name match is **None**.
  3. Avatar: `-large` / `-tNNxNN` becomes `-t500x500`; `default_avatar` URLs are a miss (the profile is still reported).
- **Your profile** (optional): Preferences > Display > ShellVanced > "SoundCloud profile". Your followings are fetched once per 7 days into `soundcloud-follows.json` (id, permalink, username, followers, verified, avatar_url, plus the bio for Spotify ids); without a profile step 1 is skipped. A refresh re-opens artists whose miss is now a followed account (a local check, no request).
- **Files**: `<h>.sc.jpg` photo and `<h>.banner.jpg` banner (artist cache folder, Caches); Unconfirmed / None / Ambiguous / default-avatar misses go to `negative.json` under `sc:` keys for 30 days (Caches). Network failures record nothing.
- **Permanent id map**: `~/Library/Application Support/foo_jl_shellvanced/soundcloud-map.json` (not Caches, which macOS may purge; migrated once from the old cache location) holds `{key: {id, slug, status, followers, spotifyId, banner, checked}}`, written only when a photo was saved. No cache-clearing path (format wipe, credential or profile changes) touches it; entries only leave it when the id's account is deleted (404) or through a future explicit "wrong artist" action.
- **Id refresh**: a mapped artist is never searched again. When its `.sc.jpg` is missing or older than 30 days, or its entry has no `banner` key (entries from before banners), one `GET /users/{id}` re-downloads the avatar (same `-t500x500` / default_avatar rules) and the banner. Same pacing, 429 block and one-refresh client_id rule; refreshes of artists as they are requested run one at a time with a 1 s pause. A 404 removes the entry and records an `sc:` negative (normal resolution after 30 days); a network failure changes nothing. A photo missing only because the account has the default avatar is not retried within a day.
- **Banner**: Followed / Confirmed / Probable profiles carry `visuals.visuals[0].visual_url` (also in `/followings` items; the followings cache is format v2 and keeps it, an old cache is refetched once). It is downloaded (sndcdn.com only) to `<h>.banner.jpg`, long side <= 2000 px, JPEG 0.85, and stored in the map entry as `banner` (URL, "" when the profile has none). UI API: `-[SVArtistImageProvider cachedBannerForArtistName:]` (main thread, memory cached, nil when none); `SVArtistImagesDidChangeNotification` is posted when a banner lands.
- **Spotify id in the bio**: a Followed/Confirmed profile whose bio links `open.spotify.com/artist/<id>` gets that artist's photo from `https://open.spotify.com/oembed?url=...` (no auth, not counted in the Spotify budget, thumbnail saved as `<h>.sp.jpg`).
- **Privacy**: only artist names, your profile URL and numeric SoundCloud ids are sent; never track or album titles (compared locally). Probable stays below a real Deezer photo for now.


1. **Deezer** photo, when the match is unambiguous (single exact-name candidate, or the only candidate whose Deezer albums share at least two titles with your library, or one exact title of 6+ characters). A lone candidate with no title overlap is accepted only with at most 15 albums and an artist name of 5+ characters. Deezer's generic grey silhouette is detected and treated as "no photo". A picture that is really one of the artist's album covers (perceptual hash within 10 bits of any of up to 10 covers) is only a fallback.
2. **Spotify**, looked up for every artist that has no cached Spotify photo and no fresh Spotify miss (preferred over Deezer). Exact-name match plus mandatory title overlap (no small-discography shortcut): two distinct matching titles, or one exact title of 6+ characters that is one of your album titles matched to a Spotify album/single (a track title or an appears-on entry alone is not enough). Messy tags are cleaned on both sides first (leading `<artist> - `, number/BPM/key brackets, `Released on ..`/`Soon on ..`/`Master16`/`Original Mix` tails, `V/A` and `Compiled By ..`). Compilation evidence also confirms, for artists you only have on VA releases: when no title rule matches, an appears-on/compilation entry whose title pairs with one of your albums (word-subset match, so "VA - Atmik Ritual - III - The Healing" pairs with "VA Atmik Ritual The Healing"; at most 2 per candidate) has its track list read (`GET /albums/{id}/tracks`, only the album id is sent), and a track on it credited to that Spotify artist id with one of your titles confirms the candidate. Co-artist evidence also confirms: a shared co-artist (from your own artist/album-artist tags vs the credits on the candidate's Spotify albums) plus one exact title, or two distinct shared co-artists. Titles and co-artist names are compared locally. The fallback is shown immediately and replaced when Spotify returns a verified photo; the artist page's requests go first in the queue. Largest image up to 640 px.
3. A cover-like Deezer picture, if any.
4. The newest album's cover, cropped round, then initials.

Setup (optional, only used when "Also use Spotify search" is ticked): Preferences > Display > **ShellVanced**. Create an app at developer.spotify.com/dashboard and paste its Client ID and Secret, **Test**, then **Save** (**Remove** deletes them). Both values live in the macOS Keychain (service `foo_jl_shellvanced.spotify`) and nowhere else. Saving clears Spotify misses and re-looks up artists without a photo.

Privacy and limits:

- Only artist names and Deezer/Spotify ids are sent; never track or album titles.
- Deezer: at most 8 requests per second. Spotify: a single serialized queue with at least 2 seconds between requests. Spotify stops for the session after 5 consecutive failures or on 403. On HTTP 429 the Retry-After time is saved in `spotify-block.json` and Spotify is skipped until it passes (affected artists are retried in a later session, not remembered as misses).
- Spotify Development Mode (since February 2026): `GET /artists/{id}/albums` accepts `limit` up to 10 (larger values return 400, which counted toward the 5-failure stop and silently disabled Spotify), and `album_group` is gone from album objects. The client reads `include_groups=album,single` (up to 3 pages of 10) and `appears_on,compilation` (up to 2 pages) as separate requests to tell own releases from guest appearances. Search is also capped at `limit=10`.
- No-photo fallback probes up to 6 tracks (newest album first, one per album) for front cover art before showing initials.
- Cache: `~/Library/Caches/foo_jl_shellvanced/artists/`. `<h>.sp.jpg` = Spotify photo, `<h>.jpg` = Deezer photo, `<h>.cl` = cover-like Deezer picture kept as a weaker fallback (30 days); preference `.sp.jpg` > `.jpg` > `.cl`. Misses are remembered for 30 days in `negative.json` (versioned by matching rule; a rule change re-checks them once) (Spotify misses under `sp:` keys). The cache format is versioned (`format` file); a new version wipes photos once. Delete the folder to refetch.
- Decision log: `photo-log.txt` in the cache folder gets one header line per lookup (`<time> <artist> [soundcloud|spotify|spotify-oembed|deezer] -> <result>`; SoundCloud results carry status, slug, followers and evidence counts) followed by the indented trace (candidates, album counts, matched titles, rule verdicts, compilation pairings, placeholder/cover-like verdicts, 429 responses). Trimmed to the last ~512 KB above 1 MB. Never contains credentials.
- Spotify request budget: all API requests (token included, image downloads not) are counted in a rolling 24 h in `spotify-budget.json`: 120 per day, the last 30 reserved for the artist page header. An exhausted budget makes the lookup skip without a miss being recorded. Albums are read lazily (album/single page by page, then appears-on/compilation pages, then the compilation track check) and reading stops as soon as the candidate is confirmed.
- `library-evidence.json`: after each library rebuild the plug-in exports `{"version":1,"artists":[{name, albumTitles, userTitles, coArtistKeys, collabStrings}]}` to the cache folder.
- **photo-check** (`Tools/photo-check/`): command-line run of the same decision code (`SVArtistPhotoResolver`) against `library-evidence.json`. Build with `Tools/photo-check/build.sh`, run `Tools/photo-check/build/photo-check [--evidence PATH] [--out DIR] [--soundcloud-only|--spotify-only|--deezer-only] [--profile URL] [--max-requests N] NAME...` (or `--all`). SoundCloud is part of the default run; `--profile` defaults to the saved preference (mirrored to `soundcloud-profile.txt` in the cache folder). It prints the trace and `RESULT soundcloud=.. spotify=.. deezer=.. chosen=..` per artist, saves photos into `--out` (default `Tools/photo-check/build/out/`), prints the Spotify budget and any active block at start and end, and does not touch the plug-in's photo cache (SoundCloud followings are cached under `--out`; only the shared rate-limit/client_id files are common). Spotify credentials come from the Keychain.

## Implementation notes

- Hosting another component's element: [hosting-ui-elements.md](hosting-ui-elements.md).
- Playlists are tracked by name. Duplicate names resolve to the first match, and the sidebar refuses renames that would create one.
- Pure logic (`src/Core/ShellCore.h`, `src/Artists/*Core.h`) is unit-tested by `Scripts/run_tests.sh`, which gates every build.
- Playlist page: its own playlist callback runs synchronously, while the shell's `SVPlaylistRenamedNotification` arrives a runloop turn later, so both migrate the "playing from" source label on a rename (idempotent). Row thumbnails are cached per album (`album artist|album`) and load newest request first, at most 3 at a time; requests for rows scrolled away are dropped before they load.
