# Changelog

All notable changes to foobar2000 macOS Components will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Added
- Unified monorepo structure for all extensions
- Shared branding and about page utilities
- Shared preferences UI utilities for consistent styling
- Distribution packaging scripts

### Changed
- **Deployment target**: All components now require macOS 12 Monterey (Xcode 27.2 dropped 11.0)
- Preferences page titles now match foobar2000's built-in style (non-bold)
- Unified copyright notices across all extensions

---

## SimPlaylist

### [Unreleased]

#### Added
- **Shell mode**: Opt-in `vanced=1` parameter — play playlist into Now Playing, Play / Play Next / Add to Queue, Q adds to queue
- **Shell mode Play keeps the queue**: Honours preserve-queue; a queued track never plays twice

#### Fixed
- **Playing an album continued from another playlist**: The playing-playlist guard no longer reverts "Now Playing", so a played album / Up Next list keeps going after its first track
- Home key jumped to an arbitrary point mid-list instead of the first track in grouped playlists (End was wrong the same way but masked by clamping)
- An album cover too large to cache was re-decoded on every redraw, on up to four threads, for as long as it was on screen
- Invalid grouping patterns previewed as the track's filename instead of reporting themselves as invalid
- An out-of-range stored preset index left the preferences page showing blank pattern fields and silently discarding every edit
- Typing a grouping pattern compiled and ran it on the main thread on every keystroke; leaving the field rebuilt the playlist twice
- Column headers scrolled behind the album-art strip remained clickable, draggable and resizable
- Custom column edits could be reverted by a stale copy held by the preferences page
- Shift-click after a playlist switch extended the selection from the previous playlist's anchor
- Drop indicator appeared up to ~150 px below the cursor when dragging into grouped playlists, and the drop landed at the indicator — drop positions were scored against uniform row heights that ignored taller group headers
- Delete/Backspace with an empty selection hung the app
- With multiple SimPlaylist panels open, one panel's rebuild cancelled another's in-progress group detection
- Album art cache is now bounded by decoded size (256 MB) as well as image count, which previously allowed ~1 GB resident
- Assorted crash guards and correctness fixes from a multi-pass code review

#### Changed
- Removed ~1,100 lines of unreferenced legacy rendering code (node/boundary drawing, disabled flat mode, `GroupNode`/`GroupBoundary`)
- Unified the group-data application sequence that was duplicated across five call sites and had drifted between copies

### [1.5.1] - 2026-07-07

#### Added
- "Keep playback in its playlist" behavior option (default on) — prevents ReFacets library browsing from redirecting playback continuation; finishing a track no longer jumps playback to the browsed selection

### [1.5.0] - 2026-07-02

#### Added
- "Focus Playing Now" context menu item — selects the playing track and scrolls it to the center of the view, switching playlists when needed
- Cover art for tracks on external volumes with smarter companion-file matching (thanks @Scannou, #27)

#### Fixed
- Per-playlist scroll positions restore pixel-exactly across playlist switches and restarts (previously drifted by up to a full screen per round trip; ungrouped and very large playlists never saved their position at all)
- Stale selections: external selection changes are no longer silently ignored after clicking an already-selected track
- Playing column ">" no longer lingers on the previous track (thanks @Scannou, #28)
- Metadata broadcast after playlist refresh/switch (thanks @Scannou, #25)
- Cover art bleed-through between neighboring albums (thanks @Scannou, #23)

#### Changed
- Core playlist logic extracted into pure, unit-tested modules (~108k checks gating every build); codebase optimization and testability, no functional change intended

### [1.4.6] - 2026-05-17

#### Added
- Cmd+Z / Cmd+Shift+Z undo/redo for playlist modifications
- Finder open override (replace / append / send to named playlist)
- Pattern Help side panel with live preview and typo warnings
- Scrollable preferences page

#### Fixed
- Background metadata refresh: `?` rows now resolve immediately after foobar2000 reads tags
- Default preset uses `$if2(%album artist%,%artist%)` fallback
- Improved title-format help text with worked examples

### [1.4.5] - 2026-04-29

#### Added
- Optional album duration appended to group headers (toggle in Display Settings)

#### Fixed
- Groups now refresh as track metadata is resolved during import
- Column widths no longer reset when adjacent UI panels are resized; auto-resize distributes space proportionally (thanks @Scannou, #19)

### [1.4.4] - 2026-04-06

#### Added
- Queue # column showing queue position per track (brackets or accent color style)
- Double-click preserves playback queue (enabled by default)
- Behavior preferences section

#### Fixed
- Q key now queues all selected tracks, not just the focused one

### [1.4.3] - 2026-03-24

#### Fixed
- **Space key**: Now toggles play/pause instead of track selection; starts playback when stopped.
- **Scroll rendering**: Tracks no longer appear blank when scrolling to albums outside the initial viewport.
- **Import sort order**: Tracks sorted by metadata (album artist, album, track number) instead of filename.

### [1.4.0] - 2026-02-10

#### Added
- Drag tracks from SimPlaylist to Finder to copy files out (preference toggle for move-by-default)
- Debug rendering diagnostics overlay for blank/unmapped rows

#### Fixed
- Album art cache eviction: replaced NSCache with manual LRU dictionary to prevent blink/disappear during fast scrolling
- Stale subgroup caches on empty playlists

### [1.3.4] - 2026-02-08

#### Fixed
- Blank rows appearing during scroll due to NSScrollView copy-on-scroll preserving stale pixels after group data changes

### [1.3.3] - 2026-02-07

#### Fixed
- Album art and group column misaligned with Group Header Spacing (incorrect height calculation for header rows)
- View jumps on auto-advance in long playlists (metadata updates no longer trigger full rebuild)
- Enter key now correctly plays focused track

### [1.3.2] - 2026-02-03

#### Added
- Group Header Spacing setting: Compact / Normal (+6px) / Larger (+12px)

#### Fixed
- Glass background toggle no longer requires restart
- Subgroup headers in style 3 now display before their tracks
- Memory safety: replaced unsafe `__weak` pointers in C++ containers with NSHashTable
- Cache memory pressure: bounded formatted values cache with proper eviction
- Path traversal: playlist name sanitization prevents directory escape

### [1.3.1] - 2026-01-26

#### Fixed
- Orphaned custom columns: renaming a custom column no longer causes it to become unmanageable
- Orphaned columns automatically cleaned up on startup

### [1.3.0] - 2026-01-13

#### Added
- Glass background option (transparent background using NSVisualEffectView)
- Custom Columns preferences page with user-defined columns
- Column menu overhaul: built-in, SDK, and custom column sections
- Shared UIStyles component for centralized styling

#### Changed
- Refactored to use shared UIStyles.h for colors and fonts
- Playback statistics now sourced from SDK only

#### Fixed
- Album art blinking during fast scrolling

### [1.2.1] - 2026-01-11

#### Changed
- Removed "Solid" option from Header Accent (too similar to selection color)

### [1.2.0] - 2026-01-11

#### Added
- Header Size setting: Compact (22px) / Normal (28px) / Large (34px)
- Header Accent setting: None / Tinted
- URL drop support from external sources

#### Changed
- Column header styling matches default foobar2000 playlist
- Focus ring uses system accent color

### [1.1.7] - 2026-01-06

#### Fixed
- Threading crash: selection sync now dispatches SDK calls on main queue
- Vertical text centering within row height

#### Added
- Row Size setting: Compact / Normal / Large
- '#' column toggle in column menu

### [1.1.6] - 2026-01-03

#### Fixed
- Context menu crash on foobar2000 2.26+ (incorrect C++ to ObjC pointer bridge)

### [1.1.5] - 2026-01-03

#### Added
- Option-key modifier for drag operations: hold Option to copy instead of move

### [1.1.4] - 2026-01-02

#### Fixed
- Cross-playlist drag support with true move behavior
- Cloud file paths (mac-volume://, mixcloud://, etc.)
- Multi-item drag, folder drop ordering, focus after drop/delete
- Drop indicator jumping, items misplaced in padding area
- UI blink when deleting items

### [1.1.3] - 2025-12-30

#### Fixed
- Delete tracks, drag and drop reordering, and external file drop now work correctly

### [1.1.2] - 2025-12-29

#### Fixed
- Excessive spacing in style 4 (header under album art)

### [1.1.1] - 2025-12-29

#### Fixed
- Album art blinking during rapid scrolling (cache eviction)

#### Changed
- Increased album art cache from 200 to 500 images

### [1.1.0] - 2025-12-28

#### Added
- Header Display Styles: four configurable modes (above tracks, art-aligned, inline, under art)
- Subgroup Support: disc numbers within album groups
- Now Playing Highlight (yellow shading)
- Dim Parentheses Text option
- Reorganized Preferences UI

#### Fixed
- Hidden tracks at end of multi-disc albums
- Subgroup detection showing disc headers mid-album
- Settings change losing scroll position

### [1.0.0] - 2025-12-22

#### Added
- Initial release
- Album grouping with cover art display
- Virtual scrolling for large playlists
- Keyboard navigation, selection sync, drag & drop
- Configurable album art size and context menu support

---

## Playlist Organizer

### [1.5.0] - Unreleased

#### Added
- **Automatic Volume UUID Sync**: Repairs stale `mac-volume://` UUIDs in playlists after SMB/Tailscale remounts. Off by default
- **Volume self-heal**: Registers a mounted volume foobar2000 has no working bookmark for, then remaps the stale playlists. Off by default
- **Metadb cache migration**: Moves cached metadata to the live UUID after foobar2000 quits; backed up, transactional, verified and compacted
- **Finder file drop**: Drop files or folders onto a playlist node to append them (thanks @Scannou, #36)
- **FTH Theme Import**: Imports tree and tracks from old Windows foo_plorg themes (developed as 1.4.0)
- **Corrupted Playlist Detection**: Finds and safely removes playlists foobar2000 cannot load (developed as 1.4.0)
- **`Scripts/metadb_cleanup.sh`**: Offline tool that reclaims metadb space from dead-UUID copies

#### Changed
- **Testable core**: Pure logic extracted into Foundation-only modules; 270 unit checks gate every build
- **Network Volumes off by default**: Power-user feature; opt in from Preferences

#### Fixed
- **Restart after repair**: No longer reopens foobar2000 while the database is being written ("database is locked", "metadb is corrupted")
- **Concurrent migrations**: Only one migration runs per session; two were observed running at once
- **Database growth**: Migrations now compact the file, which previously kept its largest-ever size permanently
- **Lower-case UUIDs**: Cached metadata could be deleted instead of migrated when a UUID was stored in lower case
- **Config load failure**: No longer mistaken for an empty configuration, which could replace the saved folder tree
- **Malformed input crashes**: FTH, DeaDBeeF, YAML, Vox and drag-payload parsers hardened
- **Path traversal**: Crafted playlist paths can no longer escape their drive
- **Import databases**: Vox and Strawberry libraries opened read-only
- **Repair Volume UUIDs window**: Close cancels cleanly; backup failure re-enables it; reopening reuses the window
- **Build tooling**: Failed project regeneration aborts the build; compiler warnings no longer filtered out

### [1.4.0] - developed 2026-02-14, never published (ships in 1.5.0)

#### Added
- FTH Theme Import: import playlist tree structure and tracks from old Windows foo_plorg theme files, with Windows-to-macOS path mapping
- Corrupted Playlist Detection: file-based corruption checks plus crash-marker system for SDK-level crashers; safe filesystem-based removal; preference and "Check Now" button

#### Fixed
- Nil safety in path encoding prevents crash on nil tree node names
- Import exception handling resets view state on failure
- Playlist item count access skipped for known-bad playlists to prevent startup crashes

### [1.3.2] - 2026-01-15

#### Added
- Network Volume UUID Remapping tool: manual repair window for orphaned playlist entries; scans for `mac-volume://` references, detects current UUID for mounted volumes, backs up before applying

### [1.3.0] - 2026-01-03

#### Added
- Drag-hover-expand: hover over folders to auto-expand, hover over playlists to activate them
- Accept track drops from SimPlaylist onto playlists (appends to end)
- Playlist item count updates immediately after drop
- Option key modifier: hold Option during drag for Copy operation (default is Move)

### [1.2.0] - 2025-12-30

#### Added
- Transparent background option (glass effect, requires restart)

### [1.1.0] - 2025-12-28

#### Added
- Tree Lines Display: optional Windows Explorer-style tree connection lines

### [1.0.0] - 2025-12-22

#### Added
- Initial release
- Hierarchical playlist organization with folders
- Drag & drop reordering
- Customizable node display formatting with title formatting syntax
- Auto-sync with foobar2000 playlist changes
- YAML configuration storage with import/export

---

## Waveform Seekbar

### [1.2.0] - 2026-07-02

#### Added
- Glass background option: translucent blur background, same effect as SimPlaylist; toggles live without restart
- Background color wells support transparency; translucent background tints the glass blur
- "Preferences..." context menu item opens the seekbar preferences page directly

#### Fixed
- Choppy playback cursor movement (redraw threshold now pixel-based, animated cursor effects redraw continuously)
- Played-portion shading no longer paints the opaque background color over the glass blur
- Stale waveform scans no longer overwrite the current track on rapid track changes
- Cache store/lookup race and listener deadlock fixes

### [1.1.0] - 2025-12-29

#### Added
- Context menu with right-click on waveform seekbar
- Lock Width / Lock Height options to prevent resizing
- Lock settings persist across restarts

### [1.0.0] - 2025-12-28

#### Added
- Initial release
- Complete waveform display with click-to-seek
- Stereo and mono display modes
- Waveform styles: Solid, HeatMap, Rainbow
- Cursor effects: Gradient, Glow, Scanline, Pulse, Trail, Shimmer
- BPM sync from ID3 tags
- SQLite waveform caching with zlib compression

---

## Last.fm Scrobbler

### [Unreleased]

#### Changed
- Core logic extracted into pure, unit-tested modules gating every build (playback state machine, Last.fm signing/parsing, error policy, queue/dedup, streak validity, streak discovery walk, widget layout math). No functional change intended.
- Widget layout computed in a geometry pass shared by drawing and hit-testing (was a side effect of drawing)

#### Fixed
- Latent double-queue of an already-scrobbled track on playback stop
- Streak inflated by one day when the user had not scrobbled today

### [1.4.0] - 2026-05-17

#### Added
- Scrobble Queue table in preferences with multi-select delete

#### Fixed
- Scrobbles lost for artists with `&`, `=`, `+`, `#` in name — by [@Scannou](https://github.com/Scannou)
- Album art not appearing until view switch
- UI freeze during cache save
- Nil pointer crashes in image loading
- Double-scrobble on rapid track changes

#### Changed
- Async album art downloads with NSCache
- Hardened auth flow, keychain storage, and notification observers

### [1.3.0] - 2026-02-13

#### Added
- Recent Tracks view mode with album art and relative timestamps
- View mode switcher pill (Charts / Tracks)
- Track count selector (10 / 30 / 50)
- Left/right arrow navigation between view modes
- Scrollable content area for tracks list and album grid
- Live Now Playing indicator (zero API calls)
- Auto-refresh on scrobble (15s debounced)

### [1.2.0] - 2026-02-01

#### Added
- Artist image scraping from Last.fm website
- Track images via album artwork lookup
- Widget background customization (color picker and glass effect)
- Reload button and rank display in tooltip

#### Changed
- Sticky footer, centered bubble view, removed rank badges
- Error handling: partial failures shown in footer

#### Fixed
- Animation duplicate issue during layout transitions

### [1.1.0] - 2025-12-30

#### Added
- Stats widget for foobar2000 layout system
- Top albums grid display (weekly/monthly/all time)
- Profile image, username, scrobbled today counter
- Album artwork loading with caching
- Click albums/profile to open on Last.fm

### [1.0.0] - 2025-12-26

#### Added
- Initial release
- Last.fm authentication via web browser
- Automatic scrobbling after 50% or 4 minutes played
- Now Playing notifications
- Offline queue with automatic retry

---

## Album Art

### [1.1.0] - 2026-07-09

#### Added
- Fetch Missing Artwork: search Cover Art Archive, iTunes, Deezer, and TIDAL (optional) for album art via right-click
- Lightbox preview with type filters and multi-type selection; save to album folder and/or embed into file tags
- Unit test suite gating every build

#### Fixed
- Save-to-folder failed for track paths containing spaces
- Restarted searches could complete with stale or missing results
- Thumbnails could attach to the wrong results; footer clicks could open the wrong image
- First search after startup could falsely report offline; offline state now actually disables the menu item
- Track changes now cancel in-flight searches and clear stale results
- "Save Selected" could silently save fewer images than claimed; lightbox window leaked on every presentation
- Remembered "embed" preference was ignored for multi-image saves; remembered choices can now be reset from the context menu

### [1.0.2] - 2025-12-30

#### Fixed
- Layout compression when no album art is available

### [1.0.1] - 2025-12-29

#### Fixed
- Album art images affecting parent container width, causing column resizing between tracks

### [1.0.0] - 2025-12-28

#### Added
- Initial release
- Multiple artwork types: front cover, back cover, disc art, icon, artist photo
- Selection-based display with now playing fallback
- Interactive navigation arrows on hover
- Context menu for type switching
- Per-instance configuration and layout parameters

---

## Queue Manager

### [Unreleased]

#### Added
- Multi-row drag reorder (previously only the first selected row moved)

#### Changed
- Pure logic extracted into SDK-free Core units (QueueReorderPlanner, QueueFormatting, QueueDropParser) with unit tests gating every build
- Column metadata consolidated into a single source of truth; dead QueueHeaderView removed; real component GUIDs and corrected metadata

#### Fixed
- **Resume position for streamed songs**: A Bandcamp/wishlist song resumes where it was after a restart instead of from 0:00; the seek waits for the song to open.
- **Resume after restart jumped playlists**: The resumed track restarts at its playlist position, so playback continues with the next track there (e.g. the rest of the album) instead of an unrelated playlist or the album's first track
- **Resume keeps Up Next**: After Play Next / Add to Queue mid-track, a resumed session continues where Up Next was going instead of the track's playlist
- Build failure after shared UIStyles.h dropped `selectedBackgroundColorForGlass()`; selection now uses `selectedBackgroundColor()` like SimPlaylist
- Code review cleanups: duration formatting UB on malformed track lengths, duplicated title-format error handling, orphan sentinel consistency, selection recolor efficiency
- Reorder debounce flag never suppressed callbacks (redundant double reload per reorder); reorder now exception-safe with stale items re-added as orphans; SimPlaylist drops validate the source playlist index

### [1.1.2] - 2026-02-09

#### Changed
- Switched from custom QueueHeaderView to native NSTableHeaderView for proper resize support

#### Fixed
- Column resize via header divider dragging
- SimPlaylist drag/drop NSDictionary format handling

### [1.1.0] - 2026-01-22

#### Changed
- Custom header bar matching SimPlaylist architecture
- Glass/vibrancy refactor using shared UIStyles.h helpers

#### Fixed
- Drag & drop from SimPlaylist (new NSDictionary pasteboard format)
- Header appearance matching SimPlaylist dark mode

### [1.0.0] - 2025-12-29

#### Added
- Initial release
- Queue display with position, artist/title, and duration columns
- Double-click to play, delete to remove, multi-selection
- Internal drag reordering and SimPlaylist drop support
- Glass/vibrancy background option
- Status bar showing item count

---

## Effects DSP

### [1.0.0] - 2026-02-14

#### Added
- Initial release (macOS port of foo_dsp_effect by mudlord)
- 11 audio effects: Echo, Tremolo, IIR Filter, Reverb, Phaser, WahWah, Chorus, Vibrato, Pitch Shift, Tempo Shift, Rate Shift
- Native macOS configuration UIs (programmatic, no XIB)
- Real-time safe audio processing
- Universal binary (arm64 + x86_64)

---

## Biography

### [1.1.0] - 2026-07-17

#### Added
- Artist image gallery (Fanart.tv, TheAudioDB, Deezer) with full-screen lightbox viewer
- MusicBrainz MBID lookup when Last.fm returns none (unlocks Fanart.tv coverage)
- Wikipedia biography fallback resolved via MusicBrainz -> Wikidata -> Wikipedia
- Dual-layer artist image cache with request coalescing

#### Changed
- Testable-core refactor (SimPlaylist pattern): SDK-free Core logic with 9 unit test suites gating the build

#### Fixed
- Data race in the gallery coordinator's multi-source completion tracking
- Fanart.tv client crash on malformed MusicBrainz IDs

### [1.0.0] - 2025-12-30

#### Added
- Initial release
- Artist biography display from Last.fm API
- Automatic updates on track/artist change with debounce
- SQLite caching with staleness detection
- Offline fallback, loading spinner, error state with retry

---

## Cloud Streamer

### [0.1.0] - 2025-12-30

#### Added
- Initial experimental release
- Stream Mixcloud and SoundCloud content directly in foobar2000
- Internal URL schemes (mixcloud://, soundcloud://) and web URL support
- Automatic metadata extraction (title, artist, duration, thumbnail)
- Chapter/tracklist support for DJ sets (embedded CUE sheet)
- Stream URL caching with automatic expiry refresh
- Requires yt-dlp

---

## Playback Controls

### [Unreleased]

#### Fixed
- **Component GUID**: No longer collides with another component's GUID; re-add the element to existing layouts

### [0.1.0] - 2025-12-30

#### Added
- Initial release
- Transport buttons: Play/Pause (state-aware), Stop, Previous, Next
- Volume slider with dB display
- Customizable track info rows using titleformat expressions
- Drag-to-reorder buttons in editing mode
- Compact and normal display modes

## Tidal Integration

### [Unreleased]

#### Added
- Save to library (music.hq): personal playlist context-menu export of selected tidal:// tracks into a configured library root using the music.hq layout (genre collection / artist / `Artist [YYYY] Title`, with `[Releases]` and `[Compilations]` slots). Genre resolution: existing artist folder on disk > remembered choice > one-time picker. DASH FLAC remuxed losslessly to tagged `.flac` via ffmpeg; `cover.jpg` fetched per album; existing files skipped. Gated by the Preferences > Library folder setting (unset hides the feature)
- DASH prefetch: the next track in the active playlist is resolved and its segments pre-assembled into an in-memory blob cache while the current track plays, so lossless/hi-res tracks open instantly instead of stalling ~3-4s on the segment download. Byte-capped (~320 MB), cleared on quit
- Pure Core modules extracted from SDK/network code (testability refactor, no functional change): `ManifestParser`, `StreamResolutionPolicy`, `HTTPResponsePolicy`, `ResponseParser` (replacing 11 inline API-parsing loops), `SyncPlanner`, `BrowserLogic`, `DashCachePolicy`, `TidalLog`
- Standalone unit-test suite (425 checks, 11 binaries, ASan+UBSan) gating every build via `Scripts/run_tests.sh`

#### Fixed
- **Preferences GUID**: No longer collides with another component's
- Decoder open failures now log the chosen decoder and the exception instead of silently skipping the track
- Debug-logging preference honored after restart (cache was only synced on toggle)
- Static-destructor logging can no longer touch torn-down fb2k services
- Pull sync no longer truncates playlists at 200 tracks (all sync fetches paginate to completeness); a failed remote fetch can no longer wipe a local playlist (excluded from the plan instead of diffing as empty)
- fb2k playlist state read only on the main thread in sync previews; sync shared state serialized; request bursts bounded to 4 concurrent
- Token refresh is single-flight (concurrent callers get the real result instead of a 1s sleep guess); sign-out during refresh can no longer resurrect a session
- Two crash fixes (nil dictionary key in push-sync apply, std::string(NULL) in DASH 403 re-open) plus 58 review fixes: JSON type guards, album-art data cache, stale-response guards, leak fix, dedupe

#### Security
- tidal:// content IDs validated before use in authenticated API paths (blocks request forgery via crafted playlists); search/ISRC query values strictly encoded; path traversal guards on library export paths; request logs redacted to host+path; DASH manifest bomb hardening

### [0.3.1] - 2026-06-17

LOSSLESS FLAC playback now works for LOSSLESS subscribers by default. DASH segment parser rewritten against `python-tidal` semantics.

#### Added
- LOSSLESS FLAC by default for LOSSLESS subscribers (preference checkbox ticked by default; untick to fall back to 320kbps HIGH)
- Raw MPD manifest XML logged when DASH is enabled, for easier diagnosis

#### Fixed
- Segment count derived from `<SegmentTimeline><S r="N"/>` elements (was: `mediaPresentationDuration / segmentDuration`, undercounted)
- `media[$Number$=0]` treated as the init segment, no separate init download (was: separate init + media[1..N], producing malformed fMP4)
- FLAC content type routed via `audio/x-flac` so fb2k picks the FLAC decoder (was: always `audio/mp4`)
- DASH codec normalisation for `flac`, `mp4a.*`, `ec-3`, `ac-4`

### [0.3.0] - 2026-05-17

Fixes the long-standing "playback stops until restart" cascade and restores drag-drop to SimPlaylist + free column resizing. Adds token-state visibility, Year/Tracks columns in the album browser, and an experimental DASH toggle for true LOSSLESS.

#### Added
- Album browser: Year and Tracks columns
- Preferences: token status line with expiry countdown and last-refresh outcome
- Preferences: experimental DASH toggle for true LOSSLESS (off by default, untested)
- Stream-open diagnostics and premature-EOF detection always logged

#### Fixed
- Playback cascade through the playlist on aborted preloads (decoder treated cancellations as track failures)
- Tidal browser column can be resized freely in fb2k layouts
- Drag-drop to SimPlaylist (URL emitted as NSPasteboardTypeURL)
- Reconnect button no longer hangs on success path
- Refresh-token rotation honoured; 401 auto-retry transparent

#### Changed
- Quality-fallback log is unambiguous about silent API downgrades
- Refresh/token logs always visible regardless of debug-logging setting

### [0.2.0] - 2026-02-13

#### Added
- Initial public release: browser, search, library, playlists, sync, ISRC matching, album art

## AlbumViewVanced

### [Unreleased]

#### Added
- **Play / Play Next / Add to Queue**: Unified actions; playback goes through the single "Now Playing" up-next list
- **Artist filter**: Artist's albums plus an "Appears on" section (for ShellVanced)
- **Search shortcuts**: ⌘F / ⌘L focus search
- **Open-album handler**: Click opens an album page in ShellVanced; double-click plays
- **Bandcamp albums**: `setRemoteSource:` shows the Bandcamp component's purchases as their own page (search by title and artist, status text when empty, refreshed when shown).
- **Artist pages**: With the Bandcamp component, unmatched purchases are added and missing streamed songs appear in the local album.
- **Faster opening**: In ShellVanced a clicked album opens after 0.25 s instead of the full double-click time.
- **Preload**: Clicking or playing an album preloads its streamed songs.
- **Download icon**: The Bandcamp page marks albums that are on your Mac in green; elsewhere a cloud marks albums with streamed songs.
- **Label pages**: `setArtistFilter:albumPaths:` also lists the albums a label released by other artists.
- **Refresh button**: The Bandcamp and Wishlist pages have a ↻ button that reloads at once, with a spinner while loading.
- **Wishlist sorting**: A menu next to the search field sorts the wishlist by artist or by date added (newest first).
- **Wishlist**: `setWishlistSource:` shows the Bandcamp wishlist (search by title, artist and seller); artist pages get a "Wishlist" section after "Appears on".

#### Changed
- **Album stars**: Display-only average of rated tracks; rate tracks individually
- **Context menu**: Unified actions replace "Add to Now Playing" / "Add to Playback Queue"; duplicate foobar entries hidden

#### Fixed
- **Stale rebuilds**: Older search results no longer overwrite newer ones
- **Arrow keys**: Select the first album when nothing is selected
- **Selection on rebuild**: Play-count/rating updates keep the selected album
- **Missing year**: Albums without a date tag show no year instead of "?".
- **Streamed covers**: A failed `bandcamp://` cover is retried after 60 s; grids that share a cover load all redraw when it arrives.
- **Drag**: Streamed songs no longer write bogus file URLs to the pasteboard.

## PlayVanced

### [Unreleased]

#### Added
- **Background spectrum**: Winamp-style 75-band analyser behind the bar while playing, in colours from the album art; off by default, enable and set its opacity in Preferences > Display > PlayVanced (or right-click empty bar space).
- **Visualizer button**: Waveform button between Now Playing and Full Screen opens the Visualizer page; lit while shown; hidden without ShellVanced or MilkVanced.
- **Full screen button**: Last button at the right end toggles Now Playing full screen; lit while active; hidden without ShellVanced
- **Now Playing view button**: Button at the right end of the bar toggles the Now Playing view; lit while shown; hidden when ShellVanced isn't in the layout
- **Up Next popover**: Now playing, Queued and "Next from" sections; reorder, remove, clear
- **Keyboard shortcuts**: Space, ⌘←/→, ⌘↑/↓, ⌘S shuffle, ⌘R repeat, ⌥⌘U Up Next
- **Shortcut hints**: Holding ⌘ shows each bar button's shortcut under it, only when it would work
- **Loading state**: While a streamed song opens, the bar shows its cover with a spinner, title and artist instead of "Nothing queued".
- **Queue feedback**: Up Next pulses and shows "Added N tracks to queue"

#### Changed
- **Transport spacing**: More room between the play controls and the progress bar.
- **Track info click**: Title opens the album page and artist the artist page in ShellVanced; hover accents only the line under the pointer
- **Spotify-style bar**: Centred transport with round Play and progress bar underneath; rating under the artist; right icons centred
- **Drop on bar**: Adds to the up-next queue instead of the active playlist
- **Stopped bar**: All controls stay visible when stopped; Play/Space starts what you queued
- **Stop button**: Removed from the bar (Pause covers it; Stop stays in the Playback menu)
- **Play keeps the queue**: Playing a track from Up Next no longer flushes queued items

#### Fixed
- **Rating click**: Clicking or hovering the 5th star now gives 5 stars instead of 4; the hit area matches the drawn stars.
- **Rating stars after a light/dark switch**: Empty stars no longer keep the old mode's colour
- **Track info release**: Pressing the title and releasing on the artist (or the reverse) no longer opens a page

## ShellVanced

### [0.1.0] - Unreleased

#### Added
- **Wishlist**: A "Wishlist" item under Bandcamp (⌘3) opens your Bandcamp wishlist; its albums open, play and restore like purchases (never in artist Play / Shuffle), album pages name the label as a link, and artist and label pages open for names only your wishlist has.
- **Labels filter**: A "Labels" button next to Playlists and Artists lists the record labels of your Bandcamp purchases and wishlist.
- **Label pages**: A label lists every album you have from it, bought or downloaded, followed by its albums in your wishlist.
- **Wishlist artists**: Artists and labels only your Bandcamp wishlist has are in the sidebar list too, marked with a small heart.
- **Link icons**: SoundCloud and Bandcamp icons next to the name open the artist, label or album page
- **Shortcut hints**: Holding ⌘ shows a dim ⌘1 / ⌘2 beside the Albums and Bandcamp rows (left out when too narrow)
- **Bandcamp page**: With the Bandcamp component, a "Bandcamp" item under Albums (⌘2) opens your purchases; ⌘F searches; restored at launch
- **Bandcamp artists**: Streamed-only songs join the artist list; artist pages, Play / Shuffle and album pages include them, and the playing streamed song opens its album and artist
- **Bandcamp restore**: A saved Bandcamp-only album page waits for the albums at launch instead of falling back to Albums.
- **Album pages**: Always show the whole album (local plus missing streamed songs), however opened.
- **Artist Play**: Library and streamed songs sort together; Bandcamp-only artists get a cover fallback.
- **Show in Finder**: In the right-click menu of tracks on album and playlist pages.
- **More menu**: No longer repeats Play, Add to Playback Queue and Open Containing Folder.
- **Rating hover**: Track-row stars (album and playlist pages) fill up to the star under the pointer, like the bar; clicking a star now saves the rating (row selection no longer swallows the click) and shows it at once.
- **Visualizer button support**: Notifications `fb2k.toggleVisualizerView`, `fb2k.visualizerViewQuery`, `fb2k.visualizerViewDidChange` for PlayVanced's bar button.
- **Shell element**: Spotify-style sidebar ("Your Library": playlists, artists) hosting AlbumViewVanced pages and its own album and playlist pages
- **Playlists**: Open, play into Now Playing, create (⌘N), rename, delete, drop to append
- **Artists**: Artist page with Deezer photo header, Play / Shuffle, albums plus "Appears on"
- **Navigation**: Back/forward history, collapsible sidebar, last page restored
- **Shortcuts**: ⌘F/⌘L search, ⌘[ / ⌘] back/forward, ⌘1 Albums, ⌘N new playlist, ⌃⌘S sidebar
- **Album page**: Clicking an album opens a Spotify-style page with its tracks; double-click a card to play
- **Library search**: 🔍 in "Your Library" filters playlists and artists as you type
- **Pinned Albums**: The Albums item stays above the scrolling library list
- **Spotify photos**: Optional fallback for artists without a real Deezer photo; Client ID/Secret in Preferences → Display → ShellVanced (Keychain), paced and rate-limit aware
- **Playlist page**: Spotify-style page replaces SimPlaylist: cover mosaic header, Play / Shuffle, two-line rows with thumbnails, album and rating columns; ⌘F filter; Delete, drag to reorder, drop to add, ⌘Z undo; right-click Play Next, Add to Queue, Add to Playlist, Go to Album/Artist and foobar's full menu
- **Sidebar playlists**: Cover mosaic thumbnail and song count
- **SoundCloud photos**: SoundCloud-first artist photos (followed accounts, then name search confirmed locally by your track titles); optional profile URL in Preferences; Spotify search is now opt-in
- **Followed accounts**: A label or artist you follow on SoundCloud keeps its SoundCloud photo even if it was looked up before your follow list loaded.
- **SoundCloud id map and banners**: Artist id map moved to Application Support (survives cache purges); stored ids refresh photos via /users/{id}; profile banners downloaded for followed/confirmed/probable artists.
- **Artist header**: Shows the artist's SoundCloud banner behind the photo with a readability scrim and a fade into the glass; cross-fades in when it arrives.
- **Now Playing view**: Big rounded cover on a background tinted from the art, album name top left; follows playback with a cross-fade; opened from PlayVanced, closed by the button again, Back or Esc.
- **Library search shortcut**: ⌘⇧F opens and focuses "Search in Your Library" from any page (shows the sidebar if hidden); ⌘F stays page search.
- **Now Playing full screen**: Toggled from the full screen button at the end of the PlayVanced bar (opens Now Playing if needed); hides the sidebar and enters full screen; button again, Esc or leaving the page restores it.
- **Album page ratings**: Rating column with clickable stars (click the current rating to clear); updates when a rating changes elsewhere.
- **Visualizer page**: ⌥⌘V opens the MilkVanced visualizer page (placeholder without MilkVanced); again goes back; never restored at launch.
- **Visualizer window shortcut**: ⇧⌥⌘V opens or closes the MilkVanced standalone visualizer window.

#### Fixed
- **Bar title click**: The album page now selects and scrolls to the playing track instead of the first or previously selected one.
- **Sidebar width**: The width you set is kept; it no longer jumps to the maximum after a restart.
- **Album page ratings**: Rating column re-reads when the page shows, the window refocuses and after rating, so it matches the bar.
- **PlayVanced bar click**: Title opens the playing track's album page, artist its artist page; unresolved falls back to Albums
- **Bar click from a playlist page**: The playing track's playlist no longer flashes before the album/artist page; Back returns to the page you were on
- **Quit crash**: ⌘Q no longer crashes (playlist callback unregistered while foobar is still up)
- **Album editions**: Same-titled releases from different years no longer mix tracks; multi-disc albums play in disc order
- **Artist names**: Case/accent variants merge (KiLLΔTK, Greek, Cyrillic); "ft"/"feat" and [ ] groups split correctly; names no longer truncate
- **Artist photos**: Deezer placeholders and album covers posing as photos are rejected; same-name strangers need title or collaborator evidence; cover fallback tries several albums
- **Search focus**: The library search field keeps focus while typing
- **Inactive window**: Sidebar, toolbar and pages keep their translucent glass when the window loses focus instead of turning gray
- **Artist header**: Uses the same glass background as the albums below instead of a lighter band
- **Spotify photos**: Artist photos from Spotify load again; album lookups follow Spotify's February 2026 limit of 10 per request
- **Compilation artists**: Artists you only have on a VA compilation get their Spotify photo when that compilation lists their track
- **Artist photos**: Spotify is now the preferred source, with a decision log (photo-log.txt), a 120/day Spotify request budget, lazy album reads and a photo-check command-line tool

## MilkVanced

### [0.1.0] - Unreleased

#### Added
- **MilkVanced**: New component; bundles projectM 4.1.8.
- **Panel element**: "MilkVanced" layout element; only the most recently shown panel renders, others offer "Show Here".
- **Preferences**: "MilkVanced" page with preset folder, auto-advance (5-300 s) and shuffle.
- **Visualizer window**: View → "Visualizer Window" or ShellVanced ⇧⌥⌘V opens a standalone, full-screen capable window (Esc leaves full screen, ⌘W closes); panels show "Open in Window" on hover and "Bring Back" while it is open.
- **Beat changes**: Once the auto-advance interval is up, the next strong beat starts the (always blended) change; 5 s later it changes anyway. Toggle in Preferences.
- **Blend length**: Preset blends last 5 s by default, adjustable 1-10 s in Preferences.
- **Similar presets**: Changes stay within the current style folder until all of it has been shown, then a sibling style, then another category; toggle "Keep to similar presets" in Preferences (on by default).
- **Similar by settings (experimental)**: "Similar by: Preset settings" in Preferences picks the next preset among the 5 whose base settings (motion, echo, colour, waves, shapes, shaders) are closest to the current one.
- **Shown presets remembered**: Similar and shuffle changes skip presets already shown in earlier sessions until the whole pack has been seen (kept in milkvanced-shown.bin; starts fresh when the preset folder changes).
- **Missing textures**: Presets whose shaders use image textures that aren't installed are skipped; the console reports how many, and adding the textures brings them back after a restart.
- **MilkDrop timing**: Auto-advance defaults to 16 s plus a random 0-10 s per preset ("Random extra" in Preferences, 0-30 s); → ← R changes blend over 1.7 s.

#### Changed
- **Transitions**: Only soft blend, warp and zoom-blur transitions; the circle, plasma and sweep wipes are gone.

#### Fixed
- **Preset loading crash**: No crash when presets finish loading after start or after a preset-folder change.
- **Display changes**: Moving the visualizer between Retina and non-Retina displays resizes the visuals.
- **ProMotion**: Rendering is capped at 60 frames per second on 120 Hz displays.
- **Hidden views**: Views that are not rendering show black instead of leftover frames when resized.
- **Preset keys**: Arrow/R/L keys only act on the visualizer that is rendering; activating a panel no longer steals keyboard focus, opening the window focuses it.
- **Preset folder**: The folder is no longer re-checked on every preset switch; only the default folder is created automatically.
- **Preset handover**: The page or panel taking over from the window (or another view) continues from the preset that was showing, with the same lock state.

## Bandcamp

### [0.1.0] - Unreleased

#### Added
- **Login**: Preferences > Tools > Bandcamp; stored only in the macOS Keychain.
- **Collection**: Your purchases, cached on disk and refreshed in the background.
- **Refresh on demand**: Purchases and wishlist can be reloaded at once from the Bandcamp and Wishlist pages (↻ button).
- **Wishlist**: Your public Bandcamp wishlist (profile set in Preferences > Tools > Bandcamp, no login needed), cached, matched with your library and streamable; albums you bought are left out.
- **Labels**: Looks up once whether a selling page is a label on Bandcamp (used by the sidebar's Labels filter).
- **Rate limit**: When Bandcamp answers "too many requests", wishlist loading and previews pause and resume; a song that cannot open says so.
- **Page links**: Each album knows its Bandcamp page and seller, so ShellVanced can open them.
- **Compilations**: Shown under the label that sells them instead of "V.A".
- **Streaming**: Songs of a clicked album and the next song are preloaded, so they start without the usual wait.
- **Local files first**: A purchased song plays from your library when you have it, else it streams.
- **Covers**: Album art for streamed songs.
- **Names**: Track numbers, "Artist - Title" credits, "V.A" and double purchases of one release are cleaned up; the raw names stay saved.
