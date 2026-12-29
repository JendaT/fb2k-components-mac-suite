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
- **Suite popover**: The download button beside "?" on every component's preferences page lists the suite's released components, installs or updates the ticked ones from GitHub and restarts foobar2000.
- **Suite popover, component pages**: A click on a component opens its guide with pictures and what is new since the installed version, before installing or updating it. "Open Guide" under "?" goes to the component's own page.
- **Preferences pages**: Biography, BPM Analyzer, Effects DSP and Playback Controls have one, saying where their settings are.

### Changed
- **SDK**: Built against foobar2000 SDK 2026-10-01; components now compile as C++20 and link the renamed `libpfc.a`.
- **Requires macOS 12**: All components now target macOS 12, as Xcode 27 cannot build for macOS 11.
- Preferences page titles now match foobar2000's built-in style (non-bold)
- Unified copyright notices across all extensions

---

## SimPlaylist

### [Unreleased]

Unified search, first cut; untested in the app.

#### Added
- **Search element (`jl_search`)**: A search field over an embedded Browser; Return shows the results there.
- **Browsing and Search card**: On the Behavior page of Preferences; turns Browsing on or off, picks the search engine (SimPlaylist's own by default), copies the panel lines.
- **Cmd+F**: Finds in the panel's playlist and jumps between matches; foobar2000's search dialog stays in its menu.
- **Cmd+Shift+F**: Goes to the window's search field, or JL Shell's Browser page.
- **Search view style**: Its own display style, from the search strip's List/Rows/Grid icons, the Display Style menu or Preferences.
- **Linked playlist style**: Playlists linked to Traktor or TIDAL get their own display style (Rows by default); takes effect once Playlist Organizer marks them.
- **File Info panel (`jl_fileinfo`)**: All tags, technical details and location of the selected or playing track, in any layout.
- **Album and artist links**: With Browsing on and a Search panel in the layout, a click on an Artist or Album text shows that artist or album in the Browser; a double-click still plays.
- **Go to Album, Go to Artist**: First in the track menu, in Grid too, for the track you clicked.
- **Rows columns**: Rows shows columns of your choice right of the title and artist; Duration alone until you change them.
- **Columns page**: List's columns, Rows' columns and your custom columns on one page of Preferences.
- **Edit tags in the list**: Click the text of the only selected track in List or Rows to change its tag; Return or a click elsewhere saves, Esc cancels.
- **Link clicks**: Preferences > Behavior chooses whether a click on a linked tag opens it or edits the tag; Option-click does the other.
- **Date, genre and BPM links**: A click shows that year, genre or whole-number BPM in the Browser; also in the track menu under Go to.
- **Genre column**: In List's and Rows' columns, off by default.
- **Search by genre and BPM**: Type genre:house, bpm:128 or bpm:125-130 in the search field.
- **Track radio**: "TIDAL Track Radio" in a TIDAL track's menu shows similar tracks in the Browser.
- **Radio style**: Radios get their own display style, Rows by default, also once saved as a playlist.
- **Album and artist links of TIDAL tracks**: Go to TIDAL while signed in; the track menu has the library's too.
- **Back in the Browser**: A button in its title bar, or Cmd+[, brings back what the Browser showed before, up to 20 steps.
- **Note rows**: Your own notes between the tracks in List and Rows, in six styles; a sticky note can be resized, collapsed and laid over a track; right-click a track, then Add Note.
- **Suite popover**: The download button beside "?" installs or updates the suite's other components.

#### Changed
- **Browsing**: Can be turned on again, from Preferences, a role panel or the search field's prompt.
- **Show in Browser**: Only while a Browser panel is visible.
- **Panel lines**: A (?) explains the four panels and how to add one.
- **Browser**: Large Shows spend less time on the main thread updating the Browser panel.
- **Large searches**: Return shows every match in the Browser; the 50,000-track cap is gone.
- **Query syntax**: With SimPlaylist's engine, a query in foobar2000's syntax searches 150 ms after the last key instead of at every key.
- **Search counts**: Typing also counts Local's albums and artists ("12 albums, 7+ artists"), grouped from the first 2,000 matches; "+" means there may be more.
- **Search results**: While you type, the first tracks, albums and artists show over the Browser with a Show all row; Down moves into them.
- **Result rows**: Return plays a track's section from it, or shows an album or artist in the Browser; Option+Return shows, Q queues.
- **Result drags**: A track row drags into playlists or Finder as a copy (Playlist Organizer untested).
- **Search source order**: Local first, then TIDAL, Mixcloud and SoundCloud, then any others by name.
- **Mixes in search results**: A source with mixes and no tracks gets a Show all row, and a mix that plays as a track can be dragged.
- **Split Local results (test)**: The search strip's right-click menu can split Local into Library and Only in Playlists (tracks your playlists hold that aren't in the library), each with its own count and Return; off by default.
- **Browser keeps its tracks**: With Browsing on, Delete, Remove and drags take no track out of the Browser; a drag between it and a playlist copies.
- **Back to the results**: Backspace in the Browser brings the search results back, with the focus on the row or field the Show came from.
- **Return again**: Showing a search result the Browser already holds only moves focus there; the Browser isn't rewritten and no undo step is added.
- **Fill the Browser as you type**: Optional search mode, from the search strip's right-click menu or Preferences; matches go to the Browser 0.3 s after the last key, up to 15,000 tracks. Preview while typing stays the default.
- **Source list by keyboard**: Down and Up in the search field go through the sources and on to the tracks, Tab goes straight to them, and Up on the Browser's first track returns to the field.
- **Switch sources by keyboard**: Right and Left at the end of the search text, in the results and in the Browser go between the search's sources.
- **SimPlaylist Preferences in the search view**: Right-click the search field's bar, the source lines or the Browser's title bar.
- **Search source**: A new search starts at the first source again; the chosen source is drawn stronger, and a click on its line shows its results.
- **Save as Playlist**: The Browser's and Now Playing's Save button says what it does.
- **Search settings**: The search mode and Split Local Results (Test) are also in Preferences, and the strip's menu opens anywhere on the strip.
- **Behavior page**: Playback, library, Finder and search settings moved from SimPlaylist's page to their own page.
- **Custom Columns**: A name or pattern is saved when you leave its field, not only on Return.

#### Fixed
- **Key column**: Shows the key of MP3 and AIFF files too; saved Key columns are updated.
- **Search duplicates**: Accented paths in two Unicode forms show once.
- **Signing in while searching**: When a search finds its source signed out, signing in runs it again without typing.
- **Sign In and Set Up buttons**: Not shown for a search source that has no settings to open.
- **Column resizing**: In JL Shell, the divider right of the width-filling column (usually Title) can be dragged.
- **Drag and drop**: Dropping tracks where they already are no longer adds an undo step or clears redo.
- **Delete held down**: Tracks just moved up by a removal are no longer at risk of being removed with it.
- **Cover files**: Something other than a regular file named like a cover is skipped.
- **Find in Rows**: The current match's outline stays whole when a cover loads.
- **Emptied tag field**: Leaving it keeps the tag; only Return removes it.
- **Shift-click after an edit**: Starts at the focused track when removing, sorting or moving tracks put another one where you last clicked.
- **Layout Lines**: The playlist menu is read again each time it opens.
- **Huge covers**: An image over 100 megapixels is skipped, with a line in the console.
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

### [2.0.1] - 2026-12-16

Refined look for List, Rows and Grid; Glass background adds soft highlights.

#### Changed
- **Refined look**: Clearer track titles, dimmer details, softer album colors, rounded covers and selections; applies to every panel.
- **Glass background**: Soft highlights on the column header, selections and covers; off by default; respects Reduce transparency.
- **Album spacing**: All List header styles default to Inset, 6 pt around each album; a saved Inline spacing applies to every header style.
- **Built-in columns**: Shorter headings, sample rates in kHz, a dash for missing numbers and keys.

### [2.0.0] - 2026-12-08

Long playlists open at once at their place; three display styles, a redesigned Preferences page, header-click sorting, a group pattern and an experimental Try JL Shell card. An updated install looks and plays as before until you choose otherwise in the welcome sheet or Preferences.

#### Added
- **Display styles**: List (Classic SimPlaylist, the default), Rows (Experimental) and Grid (Prototype), from the right-click menus or Preferences, with a live preview in the panel.
- **Welcome sheet**: The first 2.0 launch offers the display style and row size, previewed live; Skip puts them back; Preferences can show it again.
- **Group pattern**: An optional second pattern decides which tracks form a group while the header pattern names it; off by default (after PR #26 by Scannou).
- **Column header sort**: Click a header to sort the playlist by that column, again to reverse; ⌘Z undoes it.
- **Preset "Album artist - album / cover"**: Keeps an album whose tracks credit different artists as one group; added once to existing preset lists.
- **Album colors (experimental)**: Optional tint per album group from its cover; off by default.
- **Album art store**: Covers seen before come from a local store (up to 1 GiB), so a slow or absent volume doesn't hold them up; Clear button in Preferences.
- **Try JL Shell (experimental)**: Preferences installs JL Shell with Album Art and Playback Controls in one confirmation and one restart, switches to it and back, and restores your layout exactly.
- **JL Shell hosting**: Inside JL Shell the list lets the shell show through and the columns fill the panel's width.
- **Bound panels**: `jl_bind=guid:{…}` shows one playlist whichever is active; Preferences copies the layout line; untested in the app.
- **Layout parameters `jl_style` and `jl_chrome`**: Fix one panel's display style, hide the column header or its tint; untested in the app.
- **Stretch to Fill**: A column header menu item makes a column follow the panel's width; untested in the app.
- **Status line**: Components that report progress (Intake) show it in a small pill; a click lists their operations.

#### Changed
- **Preferences**: Redesigned as cards in two to four columns, with (?) help for patterns, the group pattern and layout lines.
- **Pattern notes**: %albumartist%, %albumartists% and %year% get a note instead of an "Unknown field" warning; typo warnings offer Replace; untested in the app.
- **Album art memory and loading**: About 16x less memory at the default size, capped at 128 MB instead of 256 MB; up to 8 covers load at once.
- **Layout cache in files**: Large playlists keep their layout in one file each; 1.6.x's group cache rows are removed from the config database.
- **Drags to other JL components**: Keep their order and exact subsongs; untested in the app.
- **Panel resize after a column drag**: No longer refits stretch columns when the visible width is unchanged; untested in the app.
- **Going back to 1.6.x**: Columns and presets carry over, 2.0's additions are ignored; delete `simplaylist_layout/` by hand.
- **TIDAL browser drops**: Keep the dragged order instead of being re-sorted by album artist and album.*

#### Fixed
- **Opening and scrolling**: Long playlists open at once at their saved position with albums in place; unopened playlists get their layout in the background; switching back skips needless rereads; scroll positions kept per playlist by identity through renames and tab moves; Focus Playing Now centers in large playlists; clicks and drops while a long list finishes opening hit the right track (parts untested in the app by hand).
- **Album art**: Loading order and sharpness, retries on a volume that isn't ready, covers after a tag edit, and damaged, huge or oddly named cover files.
- **Columns and settings**: Custom column edits and a "Track no" column survive restarts; stored columns and presets survive a newer version and a failed read; stretch columns fit at once without a stray horizontal scrollbar; header fixes when scrolled sideways; multiple panels stay in sync; settings apply without regrouping and keep the top track in place; queue positions no longer carry over between playlists.
- **Editing**: Batched edits and tag updates refresh the list once and read only the albums around a change (untested in the app by hand).
- **Keys and mouse**: Ctrl+click menus, forward delete, keypad Enter, no key repeat on Return/Space/Q, list shortcuts only while the list has focus, clicks set foobar2000's focused track; Ctrl partway through a trackpad scroll no longer resizes the group column.
- **Drag and drop**: Moves can't lose tracks on a failed import; dropped folders stay together; drops land in the right playlist while tabs move; drags to Finder no longer stall on a share and keep missing tracks for Finder to report (untested in Finder).
- **Finder-open override**: Runs once per replacement, respects locks and isn't set off by undo or redo; untested with a real Finder open.
- **Quit**: Background work stops at quit instead of calling into foobar2000 while it shuts down, which could crash it.

\* Prepared as 1.6.2, which was never published.

### [1.6.2] - prepared 2026-11-05, never published (ships in 2.0.0)

#### Changed
- **TIDAL browser drops**: Keep the dragged order instead of being re-sorted by album artist and album.

### [1.6.1] - 2026-11-04

Albums stay in date order while browsing ReFacets; Inline header spacing fixed.

#### Added
- **Sort library selection**: The ReFacets selection stays sorted by a pattern (default: albums by date) when switching artists; on by default.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

#### Changed
- **About**: New feature list; shows the layout element name (`simplaylist`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.

#### Fixed
- **Inline header**: Title sits right above its tracks; same gap after every album; new Album Spacing setting (Close / One row / Two rows).

### [1.6.0] - 2026-10-12

Sort and Remove in the right-click menu, album list drops, and a large bug-fix pass. Requires macOS 12.

#### Added
- **Sort submenu**: Right-click Sort by disc and track number, Sort by..., Randomize, Reverse, or by album/artist/path/title/track number; selection-only when 2+ tracks are selected (#20)
- **Remove**: Right-click Remove deletes the selected tracks (thanks @Scannou, #34)
- **Drops from the album list**: Inserted in album list order with exact subsongs (thanks @alies-dev, #38)

#### Fixed
- **Settings loss**: Custom column renames, columns at startup, extra subgroups, preset edits, and positions saved under the wrong playlist after deleting or reordering playlists
- **Hangs and memory**: Delete with nothing selected, oversized cover art re-decoding on every redraw, album art cache reaching ~1 GB
- **Preferences**: Preset switching, preset and display size at launch, glass toggle blanking the panel, custom columns needing a restart, subgroup toggles, sluggish pattern editing
- **Dragging**: Drop indicator 150 px too low, drop scroll jump, file drops with spaces in the path (thanks @alies-dev, #38), compilation and Tidal multi-disc running order
- **Keys and selection**: Home/End in grouped playlists, shift-click after switching playlists, two panels cancelling each other's grouping, hidden column headers staying interactive
- **Crash guards**: Several paths where a foobar2000 error closed the app now skip a frame instead

#### Changed
- **macOS 12 required**; built against foobar2000 SDK 2026-10-01
- **Faster hit-testing** in large grouped playlists (10,338 lookups to none on 20,000 groups)
- **Internal cleanup**: ~1,100 lines of unused rendering code removed; single column-layout writer; ordered settings propagation; tests grew to ~112,000 checks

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

### [Unreleased]

#### Added
- **Active playlist**: the tree selects and reveals the active playlist whenever it changes (for example from Playback Controls' title click), like foobar2000's own playlist list
- **Shadow link migration tool**: moves a profile from volume-ID paths to a fixed link path, with backup and rollback
- **Mirror status field**: `%plorg_mirror_status%` shows whether a track is on a mirror SSD; off until turned on in the preferences
- **Store share tracks through the link**: new option (off by default); plorg's drops and imports store share files through the link folder instead of under a volume ID
- **Linked playlists in SimPlaylist**: plorg marks its Traktor-linked playlists in the shared `jl.playlist.kinds` key, so SimPlaylist can show them in its Linked style
- **Browser and Now Playing badges**: while SimPlaylist's Browsing is on, its two playlists get a badge in the tree
- **Browser and Now Playing at the top**: SimPlaylist's two playlists go to the top of the tree the first time plorg sees them, then stay where you move them
- **Track lists from JL components**: tracks dragged from SimPlaylist's search results append to a playlist, read by location and subsong instead of the file URL

#### Changed
- **Preferences page**: cards like Waveform Seekbar; Mirror SSD hidden behind a checkbox; Choose... for the SSD folder; scrolls when taller than the window
- **Script backups**: the shadow link, metadb cleanup and registry prune scripts need `--backup-dir` and keep one backup outside the profile, replaced each run

#### Fixed
- **New playlist / folder name**: the new item opens with its name selected for typing
- **First drag from SimPlaylist**: the first track drag onto a playlist after launch no longer fails
- **Metadb repair**: only one quit-time repair runs at a time, so two foobar2000 instances quitting close together can no longer swap in a half-written copy.

### [1.5.2] - 2026-11-15

#### Fixed
- **Outside renames**: playlists renamed elsewhere move into the right folder instead of leaving a dead entry

### [1.5.1] - 2026-11-09

#### Changed
- **Requires macOS 12**: built with Xcode 27, which cannot target macOS 11
- **About**: shows the layout element name and the preferences path; MIT license line instead of the copyright notice
- **Preferences title**: same size as foobar2000's own page titles
- **foobar2000 SDK 2026-10-01**: built against the current SDK

#### Fixed
- **Playing playlist marker**: the play icon and bold name stay on the playing playlist instead of the selected one (thanks @Scannou, #54)
- **Crash on restart after a repair**: the migration now runs on a staged copy and is swapped in by rename, so reopening foobar2000 while it works cannot disturb the live database
- **Database growth**: rows are renamed in place instead of copied and deleted, so the file no longer doubles during a migration and needs no VACUUM
- **Migration speed**: 29.1s down to 4.6s on a 2.35 GB database, byte-identical result
- **Faster restart after a repair**: instant APFS clone for the working copy; relaunch no longer waits on cleanup
- **Reclaiming old bloat**: the staged copy is compacted when mostly free pages, recovering space lost to earlier versions

#### Added
- **`Scripts/volume_registry_prune.sh`**: removes unused volume bookmarks for the music share; dry run by default, refuses to write while foobar2000 runs
- **Component details**: a "?" button next to the preferences title shows the component file, version and layout element names

### [1.5.0] - 2026-08-26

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

### [Unreleased]

#### Fixed
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

### [2.3.0] - 2026-12-25

#### Added
- **Cosmos**: A seventh category with four designs built from 3D fractals: Basilica, Hollow Moon, Shipyard and Daybreak.

### [2.2.0] - 2026-12-25

#### Added
- **Render categories**: Classic (the default) or Light, Signal, Matter, Structure, Arcade and Craft, with 20 animated GPU designs that draw waveform and cursor as one.
- **Design settings**: Own sliders per design; overlays and seeking work on all, zoom, glass and the level scale only in Classic.
- **Quality**: High (the default) or Normal, which draws half the frames at a slightly lower resolution to save energy.
- **Suite popover**: A button beside "?" in the settings lists the suite's other components and installs or updates them.

#### Fixed
- **Full cache**: Making room in a cache at its size limit no longer freezes the window.
- **Quitting**: Analysis still running at quit can no longer crash foobar2000.

### [2.1.1] - 2026-12-04

#### Added
- **Light or dark colours**: "Use" under Colours keeps the light or the dark colours, or follows foobar2000 (System).
- **JL Shell**: Compact waveform filling the shell's player bar, large one with the time ruler in its top band; transparent in every shell slot.

#### Changed
- **Simple styles in light mode**: Two-tone, Glow and Heat use the light mode colours and the theme's background instead of black.

#### Fixed
- **Window resize**: Drawn stretched while the window is resized, rebuilt once at the end.
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.

### [2.1.0] - 2026-11-10

Phrase markers and the mixer need BPM Analyzer 0.1.0 or later.

#### Added
- **Zoom**: Pinch, mouse wheel or vertical trackpad scroll zooms about the pointer; horizontal scroll pans; Reset zoom button while zoomed.
- **Zoom settings**: Zoom can be switched off; optional fine detail keeps 7-8x finer detail per track for deeper zoom.
- **Following the cursor**: Zoomed in, the view follows the cursor at a set spot or keeps it centred.
- **Phrase markers**: With BPM Analyzer, a line every 16 or 32 beats coloured by how well the music stays on the beat grid.
- **Follow tempo changes**: Phrase markers and beat-synced effects move to a new grid where the tempo changes or the track is edited.
- **Install BPM Analyzer**: The phrase marker settings download, verify and install BPM Analyzer when it is missing or too old.
- **Bottom bar controls**: A cog on hover picks no controls, the mixer, or analytics (readout and loudness summary).
- **Beat jumps and loops**: The mixer jumps 1-32 beats and loops 1-32 beats on the beat grid, keeping the place in the beat.
- **Snap**: Mixer toggle (on by default): clicks go to the nearest beat, keeping the place in the beat; off, clicks go exactly where clicked.
- **Gapless loops and jumps**: A "Beat loop" DSP plays loops, loop changes and jumps as splices, without a gap or a click.
- **Decode-ahead**: With a beat grid the mixer keeps 32 beats decoded ahead, so jumps forward and back mostly need no seek.
- **Loop moves and sizes**: Option-drag or Option-jump moves the loop by whole beats; the loop stays set until switched off.
- **Phrase-aware loops**: Loops started near a 16-beat phrase start begin on it.
- **Mixer output buffer**: foobar2000's output buffer is short while the mixer is on, so changes are heard at once.
- **Trusted grid sections**: Grid sections that don't fit their own bars give way to the main grid for beats, jumps and loops.
- **Locked size follows the screen**: Locked width and height keep their share of the screen across displays.
- **Experimental cursor effects**: Particles, Firewall and Earthcrusher.
- **Clear Missing Files**: A Cache button removes only cached tracks whose files were deleted or moved.

#### Changed
- **Glow cursor effect**: A bloom centred on the cursor line.
- **Trail cursor effect**: Removed; shows as Gradient.
- **Redraw speed**: Zooming, resizing and track changes redraw the waveform 3-10x faster.
- **BPM sync**: With a beat grid from BPM Analyzer, animated cursor effects peak on every beat.
- **Preferences**: Three columns of settings in a wide preferences window.

#### Fixed
- **Long streams**: SoundCloud mixes and other long remote tracks no longer end as "No waveform" after 60 s.
- **Pixel alignment**: The drawing view sits on whole device pixels, so a panel placed between pixels by a splitter is no longer resampled every frame (thanks @Scannou, #59).
- **Clear Cache**: The cache file now shrinks on disk.

### [2.0.0] - 2026-10-30

Redesign and Display P3 colours contributed by @Scannou (#49, #55).

#### Added
- **Layered style**: Each channel's peak envelope around its momentary loudness body on a dBFS axis, tinted by spectral balance.
- **Simple styles**: Two-tone, Glow and Heat: L and R lanes on black, linear, with an RMS core.
- **Split channels**: L above and R below one centre line, for every style.
- **Loudness analysis**: Integrated loudness, LRA, true peak, PLR, clip runs, correlation and Lo/Mid/Hi energy per track.
- **Hover readout, loudness summary and clip markers**: Optional overlays with the analysis.
- **Scales**: Optional time ruler and dB level scale.
- **Elapsed time**: Optional m:ss chip beside the cursor.
- **Colour themes**: Presets shared with Spectrum Analyzer, phosphors first.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names.*

#### Changed
- **Defaults**: Two-tone in P4 white with the level scale, readout and clip markers; settings that were never changed take them too.
- **Display P3 colours**: Full saturation on wide-gamut screens; stored colours look more saturated than before.
- **Drawing**: Smooth per-pixel-column waveform; 8 pt margin top and bottom.
- **Playback cursor**: Theme-coloured, within the waveform area.
- **Cache**: Entries 10-20x larger; every track is analysed again once.
- **Preferences**: Cards with a hint under each control.
- **Parallel analysis**: Long local tracks are analysed in parallel segments (thanks @alies-dev, #40).*
- **macOS 12, About, preferences title**: See 1.2.1.*

#### Fixed
- **Played-part dimming**: Matches the background colour exactly.
- **Analyzing state, scan cancellation, colour drift**: See 1.2.1.*

\* Developed as 1.2.1, which was never published.

### [1.2.1] - developed 2026-10-19, never published (ships in 2.0.0)

#### Added
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

#### Changed
- **Minimum macOS**: Raised to 12.0 (Monterey).
- **Waveform analysis**: Long tracks decode in parallel segments; a 2 hour MP3 mix is analyzed in ~0.4s instead of ~4s (thanks @alies-dev, #40).
- **About**: Shows the layout element name (`waveform-seekbar`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.

#### Fixed
- **Analyzing state**: No longer stuck on "Analyzing..." after a layout change.
- **Scan cancellation**: Skipping tracks stops the previous track's analysis instead of leaving it running.
- Colors drifted one step darker on each preferences save/reload cycle (ARGB truncation)
- Undefined behaviour in `WaveformData` position accessors for negative/NaN positions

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

### [1.5.0] - 2026-12-25

#### Added
- **More services**: Scrobbles to Libre.fm, ListenBrainz, Rocksky, teal.fm, Maloja, Koito, Pleroma and compatible servers (Libre.fm, ListenBrainz, Rocksky and Pleroma not yet tested with a real account), any number at once, each with its own queue.
- **Slideshow**: Header button cycles through Recent Tracks and the top charts; right-click sets interval and screens.
- **Suite popover**: The download button beside "?" installs or updates the suite's other components.
- **Chart Type**: New submenu in the widget's context menu.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names.

#### Changed
- **Preferences**: A services list with status replaces the Last.fm account section; the queue table shows the service.
- **Preferences scroll**: The page scrolls when the window is too short for it.
- **Reload icon**: Now the standard macOS refresh symbol.
- **Chart arrows**: Soft radial shade around each chevron instead of full-height bands.
- **Empty and error screens**: Header row stays visible above the message.
- **Narrow widgets**: Header pills no longer cover the profile image.
- **Show Stats in Tracks view**: Turning it off no longer empties the recent tracks.
- **About**: Shows the layout element name and preferences path; MIT license line replaces the copyright notice.
- **Preferences title**: Same size as foobar2000's own page titles.

#### Fixed
- **Lost scrobbles**: Scrobbles made while offline, or being sent when foobar2000 quits or crashes, are kept and sent later instead of discarded.
- **Rejected batch**: One scrobble that Last.fm rejects no longer takes the rest of its batch with it.
- **Queue selection**: Stays on the selected scrobbles when the queue changes.
- **Failed chart refresh**: No longer shows the previous chart under the new title.
- **Glass background**: The widget no longer goes blank once the style-switch animation ends.
- **Fast switching**: A late reply no longer overwrites the screen now shown.
- **Refresh in Tracks view**: Refresh Now and Chart Period no longer load charts.
- **Reload hover**: No longer stays highlighted after the pointer leaves the widget.

### [1.4.1] - 2026-10-12

#### Changed
- **Scrobble timing**: Submitted at the next track change, pause, stop or quit instead of mid-play — by [@Scannou](https://github.com/Scannou)
- **Widget layout**: Computed in one geometry pass shared by drawing and click handling.
- **Testable core**: Core logic moved into pure modules; unit tests gate every build.
- **Requirements**: macOS 12 or later (was 11).

#### Fixed
- **Quit mid-track**: The last scrobble is saved at shutdown and submitted on next launch.
- **Listening streak**: No longer one day too high when nothing has been scrobbled today.
- **Stop after scrobble**: A track already scrobbled is no longer queued a second time on stop.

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

### [Unreleased]

#### Added
- **Automatic covers**: off by default; when the album that plays has no cover, one proved by the track list or a MusicBrainz id is saved to its folder, never over a file.
- **Find Covers for Selected Albums**: in the right-click menu of tracks in any list; up to 200 albums one after another by the rules of automatic covers, also while those are off, with progress, Stop and a result.
- **Covers without saving**: automatic covers can also only be shown, from a cache with a Clear button, in every panel that asks foobar2000 for the cover; one that can't be saved, as on a read-only drive, is shown too.
- **Never save in**: folders that automatic covers leave alone; folders Intake works on are left alone too.
- **Undo**: takes back any picture saved to an album folder and restores the one it replaced, from the panel's menu or the new "Saved covers" list in the preferences. Restoring a replaced picture is untested in the app.
- **Find Cover...**: the new name of "Fetch Missing...", as it also works for albums that have a cover.
- **TIDAL**: Find covers through the Tidal component when it is installed and signed in, up to the original size; no developer account needed. Untested in the app.
- **Preferences page**: Display > Album Art now has switches for the four sources, the file name for front covers, where a saved cover goes, the view and the slideshow.
- **Keyboard and VoiceOver**: Tab, the arrow keys, Return and Escape work in the search results; VoiceOver finds the picture, the arrows and each result with its source and size. Untested in the app.

#### Fixed
- **Search results**: the row scrolls instead of being cut off, long messages wrap, and a close button or Escape closes it; nothing brings it back after that.
- **Classic view menu**: also opens with Control-click.
- **Classic view in JL Shell**: draws no background of its own.
- **Viewer window**: can be resized from 480 x 420, marks the chosen filter, has one for icons, and follows a change between light and dark.
- **Save, right album**: covers go to the album that was searched for, also when the track changes while the viewer is open.
- **Save, right picture**: "Save Selected" saves the picture on screen or ticked by hand, never the one shown before it.
- **Network and external drives**: covers are saved to the album folder and embedded there too.
- **Tracks without a folder**: the question says so and offers Save As.
- **Replacing pictures**: always asks, also with "Remember my choice", and names every cover, front and folder picture that goes, whatever its kind.
- **Old picture**: goes to the Trash; on a drive without one it stays as `old-cover.jpg`, and the question says so.
- **Interrupted saves**: a full disk or a lost share no longer leaves a broken cover or takes the old one; untested in the app.
- **Saving and embedding**: no longer block the window, wait for foobar2000 to release the file, and what has begun is finished before it quits.
- **Booklet and other pictures**: no longer embedded, as they went over the front cover.
- **Remember my choice**: with nothing ticked, nothing is remembered.
- **Viewer**: closing it by its window button ends it like Cancel, and ends its download.
- **Search**: a save ends it; results already shown stay while it goes on. The footer doesn't reopen after several pictures are saved.
- **Cover Art Archive**: pictures with `http://` links load; up to three matching releases are asked, then their release group; pictures of an unknown kind are no longer called front covers.
- **Several panels**: cancelling a search in one no longer stops the search in another.
- **Busy and slow sources**: asked again for up to 35 seconds; what the others found stays, and the message says which source is missing or that you're offline.
- **Deezer**: finds many albums that it missed, such as those by Björk, U2 and Czech artists.
- **Same album first**: results are compared with the folder's artist, title and tracks; other albums are behind "Show other albums".
- **Names with `+`**: found at iTunes, Deezer and MusicBrainz.
- **Tracks with only an album artist**: can be searched for.
- **Original pictures**: saved and embedded as the service sent them, no longer recompressed; a PNG is saved as `.png`.
- **Error pages and broken downloads**: no longer taken for a picture; the next smaller size is tried.
- **Ticked picture**: stays the full-size one when you come back to it, also if only the thumbnail loads by then.
- **Refresh after a save**: every panel showing the album, and other components such as SimPlaylist, show the new cover at once; untested in the app.
- **Another picture wins**: if foobar2000 goes on showing the picture in the file's tags or another file, the panel says so after the save; untested in the app.
- **Slow drives**: after a second without an answer the previous album's cover goes away.
- **Drive not available**: said in place of the picture when the track's drive is gone; the cover comes back with the drive; untested in the app.
- **Classic view**: decodes pictures in the background, and loads nothing while hidden.
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

#### Changed
- **Right-click menu**: "Album Art Preferences..." replaces "Reset Artwork Save Options"; choose "Ask every time" there.
- **Cover name**: a new front cover is saved as `cover.jpg` instead of `front.jpg`.
- **Embedding**: offered for every format that foobar2000 can write pictures to, WAV included.
- **After saving**: folder and tags are reported separately, with the reason for what failed; one picture saved as asked says nothing.
- **Larger covers**: up to 3000 px from iTunes and 1400 px from Deezer, where they have them.
- **Viewer**: shows the picture's true size, and says so when only a small preview could be loaded.

### [1.2.0] - 2026-12-05

Also contains 1.1.0 and 1.0.2, which were not released on their own.

#### Added
- **Hero view**: the cover fitted on a background made from it, with title, artist and album; switch images with arrows, dots, a swipe or the arrow keys (Tab to the panel, which then shows a focus ring around the cover; a click leaves keyboard focus in the playlist); Slideshow on by default.
- **Text**: title, artist and album update on tag edits and radio stream titles.
- **Now Playing**: in JL Shell's Now Playing page the Hero view follows the playing track.

#### Changed
- **Requires macOS 12**: 1.0.1 ran on macOS 11.
- **Default view**: Hero for every panel without parameters that hasn't chosen one; a panel with `type=` keeps Classic unless `view=hero` is given; Classic View is in the right-click menu.

#### Fixed
- **Quit**: no crash when foobar2000 quits right after a track change.
- **Stop**: after playback stops with nothing selected, Refresh no longer brings back the stopped track's art.
- **Settings**: picking an artwork type in Classic no longer leaves a configuration entry behind that was never read back.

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

#### Fixed
- **Drag from the Browser**: Tracks dragged from SimPlaylist's Browser results go into the queue where you drop them.
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

### [1.2.1] - 2026-11-07

#### Added
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

#### Fixed
- **Double-click and Enter**: Play the item and keep the rest of the queue instead of clearing it (thanks @Scannou, #57).
- **Tracks not in a playlist**: Double-click plays the clicked track instead of the first queued one (thanks @Scannou, #57).
- **Stop After Queue**: Double-clicking the last queued item now stops playback after it (thanks @Scannou, #57).
- **SimPlaylist drop position**: Tracks dragged from SimPlaylist go in at the drop point instead of at the end of the queue.

#### Changed
- **About**: New feature list; shows the layout element name (`queue_manager`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.
- **foobar2000 SDK 2026-10-01**: Built against the current SDK.

### [1.2.0] - 2026-10-02

#### Added
- **Stop After Queue**: Stops playback when the last queued track finishes; Playback menu, context menu or preferences (off by default).
- **Stop only once**: Optional mode that turns Stop After Queue off after it stops playback.
- **Queue restore**: Queue is saved on quit and re-added on launch (on by default).
- **Context menu**: Right-click in Queue Manager for the Stop After Queue toggles.
- **Multi-row drag reorder**: Selected rows move together; previously only the first row moved.

#### Fixed
- **Reorder flicker**: Each reorder no longer rebuilds the view and resets the selection twice.
- **Frozen view**: View no longer stops updating after a failed reorder.
- **Reorder after playlist edits**: Tracks whose source playlist changed are kept instead of lost.
- **Malformed drops**: Drops referencing a nonexistent playlist are rejected.
- **Duration display**: Malformed track lengths show `--:--` instead of garbage.

#### Changed
- **Requires macOS 12**: Built with Xcode 27, which cannot target macOS 11.
- **Column metadata**: Consolidated into a single source of truth; unused `QueueHeaderView` removed.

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

### [Unreleased]

#### Fixed
- **Phaser**: No longer breaks into noise and silence almost at once at the default settings.
- **Pitch, Tempo and Rate Shift**: No loud noise any more when a track with more channels follows.

### [1.0.0] - 2026-02-14

#### Added
- Initial release (macOS port of foo_dsp_effect by mudlord)
- 11 audio effects: Echo, Tremolo, IIR Filter, Reverb, Phaser, WahWah, Chorus, Vibrato, Pitch Shift, Tempo Shift, Rate Shift
- Native macOS configuration UIs (programmatic, no XIB)
- Real-time safe audio processing
- Universal binary (arm64 + x86_64)

---

## Biography

### [Unreleased]

#### Fixed
- **No biography**: An artist with no biography on Last.fm or Wikipedia now shows "No biography found for <artist>" instead of "No track playing".
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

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

### [Unreleased]

#### Added
- **Search sources**: SimPlaylist's search can search Mixcloud while you type and SoundCloud on Return; Return shows up to 50 results in the Browser.
- **YouTube**: Plays video, YouTube Music, Shorts and youtu.be links as audio (Opus, about 130 kbps) with title, artist, cover and chapters.
- **YouTube search**: Third service in the Cloud Browser panel.

#### Fixed
- **Search**: A new search stops the SoundCloud search still running instead of waiting for it.
- **Several Cloud Browser panels**: Two Cloud Browser panels no longer cancel each other's search.
- **Mixcloud search text**: Searches with a space, "&" or a quote now find what was typed.
- **yt-dlp**: Safe when a search, playback and the preferences page use it at once; a running yt-dlp stops when foobar2000 quits.
- **yt-dlp and Homebrew**: yt-dlp finds deno and other Homebrew tools when foobar2000 is opened from Finder.
- **Missing metadata**: A field yt-dlp leaves empty (null) no longer crashes the component.
- **Chapters**: Mixcloud tracklists and YouTube chapters stay when a track is played again from the cache.
- **Stop while loading**: Stop or Next during a lookup is answered at once.
- **Stream addresses**: Error messages and the console no longer show the private part of a stream's address.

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

#### Added
- **Customize Controls**: add, remove, move, group and size the controls in up to three rows, by dragging, by keyboard or with VoiceOver, with undo; in the panel's menu, or hold the mouse on an empty spot.
- **New controls**: playback order, random track, stop after current, jump back and forward, mute, seek slider, elapsed, remaining or total time, your own text, cover.
- **Lists**: output device, ReplayGain, DSP preset, playlist and stream as controls.
- **Menu commands**: any main menu or context menu command as a button, with a symbol you choose.
- **Arrangements**: saved under names and chosen per panel, six built in; `instance_id=` in the layout line gives a panel its own.
- **Preferences page**: arrangements with a live preview, which panel uses which, volume scrolling and holding to customize on or off.
- **Slider color**: the system's accent, grey or your own, for the volume and seek sliders. Idea by Scannou (#67).
- **Volume by scrolling**: the wheel or two fingers over the volume control, in foobar2000's own step.
- **JL Shell**: the player bar can be customized too, from JL Shell's menu (needs a JL Shell newer than 0.2.2).

#### Changed
- **Your button order**: taken over from 0.2.0 as "My Controls"; the old settings stay.
- **Edit Layout and Display Mode**: replaced by Customize Controls and the arrangements Classic and Compact.
- **Little room**: controls that don't fit move into a "..." menu instead of being cut off.
- **Volume slider**: follows how loud things sound (the middle is -18 dB, a quarter -36 dB), with silence at the left end; Option slows it down. The curve is by Scannou (#67).
- **Slow tracks**: show "Opening..." until they play.

#### Fixed
- **Unmuting**: returns to the last volume you could hear, never to full volume by surprise.
- **Several panels**: all of them follow the player, not only the last one shown.
- **Changes**: show at once, without a restart.
- **Compact**: moving a button there no longer loses Stop and the track's text.
- **Element id**: no longer the same as Playlist Organizer's, which could make JL Shell leave one of the two out.

### [0.2.0] - 2026-12-05

The first published release; also contains 0.1.0, which was not released on its own.

#### Added
- **JL Shell**: stacked layout in the shell's player bar, track name above the controls

#### Changed
- **Title click**: makes the playing playlist active before showing the playing track
- **Requires macOS 12**: built with Xcode 27, which cannot target macOS 11, against foobar2000 SDK 2026-10-01

#### Fixed
- **Device volume**: "-", value and "+" in place of the slider for UPnP and other outputs with their own volume steps (untested in the app)

### [0.1.0] - 2025-12-30

#### Added
- Initial release
- Transport buttons: Play/Pause (state-aware), Stop, Previous, Next
- Volume slider with dB display
- Customizable track info rows using titleformat expressions
- Drag-to-reorder buttons in editing mode
- Compact and normal display modes

## Spectrum Analyzer

### [1.2.0] - Unreleased

#### Added
- **Filter bank**: Analysis setting that measures with one band-pass filter per band, as hardware real-time analyzers do; FFT stays the default.
- **Bands**: 1 octave (10 bands), 1/3 (31), 1/6 (60) or 1/12 octave (120) over 20 Hz-20 kHz.
- **Filter-bank bars and curve**: One labelled bar per band, or a smooth curve through the band levels.
- **Preset "Filter bank, 1/3 octave"**: One bar per 1/3-octave band, 250 ms RMS averaging, no slope.

### [1.1.2] - 2026-12-04

#### Added
- **Light or dark colours**: "Use" under Appearance keeps the light or the dark colours, or follows foobar2000 (System).

#### Fixed
- **Start delay**: Moves at once when shown again (tab switch, restored window) instead of after about 3 s.
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.

### [1.1.1] - 2026-11-09

#### Fixed
- **Pixel alignment**: The drawing view sits on whole device pixels (thanks @Scannou, #59).

### [1.1.0] - 2026-10-30

Display P3 colors contributed by @Scannou (#55).

#### Changed
- **Display P3 colors**: Full saturation on wide-gamut screens; stored colors look more saturated than before.
- **Color mixing**: Shadow, peak caps, gradient bars and color bars keep the saturation.
- **Color wells**: Read and write P3.

### [1.0.0] - 2026-10-20

#### Added
- **Own FFT**: Analyses PCM from the visualisation stream with its own vDSP FFT (Blackman-Harris or Hann window, 1024-32768); steep roll-offs such as a CD master's cut-off show as a cliff instead of a leakage floor.
- **Mid + side**: Stereo setting that adds the side channel as a second line in the complementary hue.
- **Curve detail**: Full detail or 1/24 to 1/3 octave smoothing; Curve mode draws one point per point of panel width.
- **Top and Range**: Fixed dB window; Top 0 to -60 dB, Range 60, 80, 90 or 120 dB.
- **Hover readout**: Crosshair with frequency, nearest note with cents, and level; replaces click and hold.
- **Presets**: Default, Classic bars, RTA 1/3 octave, Fine detail and Mid + side.
- **Phosphor themes**: P31 green, P3 amber, P4 white and P7 blue, listed first.
- **Legend**: Optional Live / Peak hold key in Curve mode.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

#### Changed
- **Defaults**: Curve with line and color bars, P3 amber, 90 dB range, FFT 2048, compact-bass log scale, RMS averaging at 255 ms, 1.0 dB/oct slope; settings that were never changed take them too.
- **Peak line**: Holds 920 ms, then falls at a steady 12 dB/s (setting now in dB/s); 0.3.0 values convert.
- **RMS averaging**: Own Averaging time setting (0-500 ms); 0.3.0 values carry over.
- **Frequency labels**: More labels (2x and 5x, then 3x, 4x, 6x and 8x) where they fit; decades bolder.
- **Preferences**: Display, Analysis, Motion and Appearance sections; rows that do not apply are hidden or say why they are disabled; the page scrolls.
- **About**: Shows the layout element name (`spectrum`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.

#### Fixed
- **Drawing exceptions**: A nil font or color can no longer throw inside drawing and crash foobar2000 later.
- **Low sample rates**: Grid, labels and readout stop at half the sample rate, like the spectrum.
- **Bar edges**: Wide bars read the FFT bins whose centre lies inside them, not the bin below.

### [0.3.0] - 2026-10-12

#### Added
- **Full-screen view**: Double-click or context menu opens a native full-screen spectrum; Esc or double-click leaves it.
- **Logarithmic (compact bass) scale**: Bottom octaves take far less width than on a pure log axis.
- **RMS averaging**: Averages power per bin over 0-200 ms for even, analyzer-style motion.
- **Spectral slope**: 0-6 dB/octave tilt around 1 kHz.
- **Curve styles**: Filled, Line, Color bars, Line + color bars.

#### Changed
- **Display-synced redraw**: macOS 14+ redraws in step with the screen refresh; motion is frame-rate independent.

### [0.2.0] - 2026-10-09

#### Added
- **Auto bar count**: Fits the panel width (one bar per 2 points), up to 2048 bars; new 384/512 presets.
- **Per-bar frequency labels**: Each bar labelled with its centre frequency in Bars mode.
- **Frequency readout**: Click and hold for the exact frequency under the cursor.
- **Denser frequency axis**: Extra ticks in the 10-20 kHz range; round steps on the linear scale.

#### Changed
- **Settings changes and resizes**: Bars keep their levels instead of blanking.
- **Drawing**: Batched bar paths, one gradient per frame, pixel-snapped bar edges.

#### Fixed
- **Small FFT sizes**: Lowest bands no longer read the DC bin.

### [0.1.0] - 2026-10-03

#### Added
- Initial release, contributed by @Scannou
- **Analyzer core**: Real-time FFT bars from the core visualisation stream; log/linear band mapping; sub-bin low-end bands interpolated; 0..-80 dB display window shared by bars and grid.
- **Dynamics**: Attack/decay smoothing plus three fall timescales (bar, shadow envelope, peak line with hold).
- **Rendering**: Solid / gradient / spectrum bar styles; bars or smooth full-width curve; horizontal or vertical orientation; dB scale and frequency axis; glass background.
- **Preferences**: Bar count up to 256, FFT size, frequency scale/range, smoothing, fall rates, peak hold, grid color/opacity, light/dark colors, 10 color theme presets.
- **Lifecycle**: Streams released via `initquit` before service teardown (fixes abort on quit).

## Vectorscope

### [1.1.2] - 2026-12-04

#### Added
- **Light or dark colours**: "Use" keeps the light or the dark colours, or follows foobar2000 (System).

#### Fixed
- **Correlation meter**: The horizontal meter is centred on the scope, so its zero lines up with the scope's axis (@Scannou, #61).
- **Start delay**: Moves at once when shown again (tab switch, restored window) instead of after about 3 s.
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.

### [1.1.1] - 2026-11-09

Contributed by @Scannou (#58, #59).

#### Changed
- **P3 amber**: Dark mid and high bands are now olive and cyan; pick the theme again to get them.

#### Fixed
- **Main-thread color conversion**: The trace image is built in the window's color space instead of being converted every frame.
- **Pixel alignment**: The drawing view sits on whole device pixels.

### [1.1.0] - 2026-10-30

Display P3 colors contributed by @Scannou (#55).

#### Changed
- **Display P3 colors**: Full saturation on wide-gamut screens; stored colors look more saturated than before.
- **Afterglow trace**: Keeps the theme's saturation, as do the grid and correlation bars.
- **Color wells**: Read and write P3.

### [1.0.0] - 2026-10-20

#### Added
- **Phosphor themes**: P31 green, P3 amber, P4 white and P7 blue, listed first; theme names and colors match the Spectrum Analyzer.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

#### Changed
- **Themes**: "Default (Phosphor Green)" is now "Classic (Green)", "Blue" is "Default (Blue)", and Amber gives way to P3 amber; the selector shows the preset matching the current colors, so edited colors read as Custom.
- **Defaults**: P4 white with a band-colored trace and a band correlation meter on the right; afterglow 101 ms, brightness 74%, bar thickness 12 pt, response time 284 ms, low crossover 160 Hz, grid opacity 32%; settings that were never changed take them too.
- **About**: Shows the layout element name (`vectorscope`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.

### [0.1.0] - 2026-10-12

#### Added
- Initial release, contributed by @Scannou
- **Scope**: Goniometer or Lissajous style with afterglow trace (lines or dots), -6/-12 dB guides and L/R/M/S axes.
- **Band colors**: Optional low/mid/high colored trace.
- **Gain**: Auto gain that keeps the trace inside the scope, or fixed 0 to +36 dB.
- **Correlation meter**: Broadband or low/mid/high bars, configurable position, thickness and recent-range hold.
- **Appearance**: 11 color presets with light/dark colors, glass background.

## BPM Analyzer

### [Unreleased]

#### Changed
- **Phrase rule**: Beat This! phrases are judged by the beats heard; sparse build-ups no longer read as drifting.

### [0.1.0] - 2026-11-03

#### Added
- Initial release
- **Analyze BPM...**: Tempo of the selected tracks with a review window before any tag is written.
- **Sources**: TIDAL for exact ISRC matches when the Tidal component is installed; local analysis (the Beat This! beat grid's tempo) for the rest.
- **Double BPM / Halve BPM**: Scale existing BPM tags.
- **Beat grids**: A master beat grid per track with bar and phrase starts for Waveform Seekbar's phrase markers.
- **Beat This!**: Beat grids from the Beat This! network on Core ML (bundled), the classic tracker as fallback.
- **Sections**: Where the tempo changes or the track is edited, the grid is cut into sections with their own tempo and phrases.

## Tidal Integration

### [Unreleased]

#### Added
- **Library > TIDAL menu**: Pull and Push without the browser panel, assignable to keyboard shortcuts.
- **Browser sign-in**: Sign in with the browser for FLAC and hi-res; the device-code sign-in gets AAC 320 at most.
- **Paste a link**: Pasting a TIDAL track or album link into the browser search opens the album with that track selected.
- **Share links**: "Copy Share Link" in the browser's track menu and "Copy TIDAL share link" in the playlist context menu copy https://tidal.com links.
- **SimPlaylist search**: TIDAL is a source in SimPlaylist's search: counts, tracks, albums and artists as you type; Return shows up to 300 tracks. Needs SimPlaylist 2.1.
- **Track radio**: Up to 100 tracks like a TIDAL track, for SimPlaylist 2.1.
- **Artist and album of a track**: SimPlaylist 2.1 can open a TIDAL track's artist or album on TIDAL.
- **Album artist**: ALBUM ARTIST on tracks of TIDAL albums you open or find; tracks already seen need Reload Info.

#### Changed
- **Device-code sign-in**: Labelled AAC only; an existing session keeps working until you switch.

#### Fixed
- **Search field**: Clicking, double-clicking or dragging a result right after a search works the first time and keeps loaded pages; leaving the field no longer repeats the search.
- **Browser context menu**: Commands act on the right-clicked row when it is outside the selection, no longer on the selected ones.
- **Many requests at once**: Pull, Push and adding many favorites no longer risk blocking every TIDAL request until a restart.
- **Quitting**: A TIDAL request started while foobar2000 quits no longer risks a crash.
- **Missing titles**: Tracks from searches and lists no longer miss their titles when the track cache is full.
- **Renamed playlists**: Pull and Push find a synced playlist after you rename it, and Pull never renames it back or removes it.
- **Playlist sync safety**: Pull no longer empties a playlist after an incomplete answer, unclear names are skipped, and another TIDAL account is refused.

### [0.4.1] - 2026-11-15

#### Added
- **Playlist folders**: Pull mirrors TIDAL playlist folders and renames already-pulled playlists in place instead of recreating them.

#### Fixed
- **Pull from TIDAL**: Works again; in 0.4.0 it stopped with an error on every run.

### [0.4.0] - 2026-11-06

#### Added
- **Lossless by default**: LOSSLESS FLAC via DASH for LOSSLESS subscribers.*
- **Progressive hi-res playback**: FLAC DASH tracks start on the first segment instead of after the whole download.
- **Next-track prefetch**: The next track is assembled while the current one plays, so it opens without a stall.
- **Back keeps your place**: Browser levels come back with their rows, scroll position and selection, without refetching.
- **Go to Album**: Track context menu opens the track's album.
- **Drag albums**: Album rows drag as all their tracks, in the listed order.
- **Clickable trail**: The artist in "Artist › Album" jumps back to that artist's albums.
- **Play playlists**: Playlist rows offer Play, Add to Playlist and Queue.
- **Add to Playlist with Quality**: Pins a quality tier on added entries.
- **BPM tag**: From the TIDAL catalogue, on playlist entries and saved files.
- **Lookup service**: `jl_tidal_lookup` gives other components BPM, key and track ID from TIDAL, for local files and tidal:// entries.
- **ReplayGain preference**: "Use TIDAL ReplayGain", for libraries without ReplayGain tags.
- **Status line preference**: The browser shows nothing, the email or the username.
- **Save to library / Save to folder...**: Hidden by default (`tidal.TI_download_on`); saves tagged FLAC with cover art.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names.

#### Changed
- **Requires macOS 12**: Built with Xcode 27, which cannot target macOS 11.
- **About**: Shows the layout element name (`tidal-browser`) and the preferences path; the MIT license line replaces the copyright notice.
- **Preferences title**: Same size as foobar2000's own page titles.
- **MQA retired**: Removed from the quality preference, pin menu and cascade; a stored MQA preference maps to Lossless.
- **Track tags**: All credited artists, the version in the title, the explicit flag and ReplayGain.
- **Artist discography**: Includes EPs, singles and compilations.

#### Fixed
- **"Unsupported file format"**: Intermittent playback failure across restarts.
- **Transient failures**: Network errors, 429 and 5xx are retried instead of skipping the track.
- **Pinned quality**: No longer ignored after the first track.
- **Quality badge**: Shows the formats TIDAL actually holds.
- **Sign-in**: A 401 forces a real refresh; a transient refresh failure keeps the session; a failed startup refresh no longer needs a restart.
- **Preview clips and unavailable tracks**: Rejected at once; a 403 reports its real reason.
- **Playback**: Atmos editions no longer replace the stereo master; short tracks play; a mid-track re-resolve resumes in place; faster track changes.
- **Remix and version names**: Shown in the browser and in saved files.
- **Browser**: Back steps one level and stays visible; "Loading more..." no longer sticks; errors no longer read as empty results; playlists and albums load past 100 tracks.
- **Metadata**: A failed fetch keeps existing tags; release dates are shown in UTC.
- **Sync**: No truncation at 200 tracks; a failed fetch can no longer wipe or delete a playlist; imports reach the right playlist; pull and push report their real outcome.
- **Crashes**: Two crash fixes, plus 58 code review fixes.
- **DASH segments**: Correct segment count and init segment; FLAC goes to the FLAC decoder.*

#### Security
- **Hardening**: tidal:// IDs validated before use in API paths; query values strictly encoded; library export paths sanitized; logs redacted to host and path; DASH size limits.

\* Developed as 0.3.1, which was never published.

### [0.3.1] - developed 2026-06-17, never published (ships in 0.4.0)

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

## Spectrogram

### [0.1.1] - 2026-12-04

#### Added
- **Light or dark colours**: "Use" under Panel keeps the light or the dark colours, or follows foobar2000 (System).

#### Fixed
- **Start delay**: Moves at once when shown again (tab switch, restored window) instead of after about 3 s.
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.

### [0.1.0] - 2026-11-09

First release, contributed by @Scannou (#45).

#### Added
- **Scrolling spectrogram**: Frequency over time, level as colour; holds on pause and stop.
- **Analysis**: Reassigned (default), Multi-resolution or Standard mode; levels in dBFS; FFT 1024 to 16384.
- **Orientation**: Vertical or horizontal, reversible scroll direction, matching the Spectrum Analyzer's setting.
- **Full screen**: Double-click, with its own orientation setting.
- **Colours**: Nine colormaps, one ramp per Spectrum Analyzer theme, custom ramp.
- **Readout**: Click and hold for frequency and nearest note.

## Level Meter

### [0.1.1] - 2026-12-04

#### Added
- **Light or dark colours**: "Use" under the colours keeps the light or the dark colours, or follows foobar2000 (System).

#### Changed
- **Analog faces**: Drawn once; each frame redraws only the needles and the peak LED (@Scannou, #66).

#### Fixed
- **Non-finite samples**: A NaN or infinite sample is read as silence instead of freezing the readouts until restart (@Scannou, #63).
- **Clip light at full scale**: Samples at exactly 0 dBFS light the clip light (@Scannou, #63).
- **CPU after stop**: The meter stops measuring and redrawing once every reading has fallen back (@Scannou, #65).
- **Bars after stop**: Bars and hold markers fall all the way before redrawing stops (@Scannou, #65).
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.

### [0.1.0] - 2026-11-17

First release, contributed by @Scannou (#56).

#### Added
- **Level meter**: Peak, RMS, loudness and VU in one panel; layout element `level_meter`.
- **Digital bars**: RMS with peak above it, peak hold, clip lights; true or sample peak; dBFS or K-system scales.
- **Loudness**: BS.1770 / EBU R128 momentary, short-term, integrated and loudness range, with a target marker.
- **Stereo**: Phase correlation and balance bars.
- **Analog VU**: Needle faces with VU or PPM ballistics and a peak LED.
- **Colours and layout**: Shared visualiser themes in Display P3, glass background, vertical/horizontal/automatic layout, text size.

## Intake

### [Unreleased]

#### Added
- **Row tints**: SimPlaylist rows of intake releases get a tint and icon by status: new, resolved, proposed, approved, placing, placed, rejected.
- **Review marker**: Resolved and proposed releases that need review show amber with a "needs review" tooltip (warning icon on resolved); new ones get the tooltip only.
- **Row tooltip**: Hovering an intake row shows its status, the target folder from the tier on, who assigned it with the confidence, or what is still missing.
- **Cannot be placed**: A release whose target can never be built (for example graded tier reject) now says "cannot be placed" in its tooltip and group badge; "slot pending" is kept for singles.
- **Group badge**: A group of one proposed or approved release shows the target collection and confidence; amber when it needs review or is below 0.6.
- **Title-formatting fields**: `%intake_status%`, `%intake_target%` and `%intake_collection%` for columns and group patterns; playlist rows update at most once per second.
- **Context actions**: Propose, Assign (to a candidate or any collection), Approve, Reject, Execute placement, Resume placement, Swap to library paths, Delete local copy, Refresh.
- **Assign then propose**: Assigning a resolved release to a collection also proposes it, so it is ready to approve.
- **Assign picker**: "Assign to other collection…" shows the list at once (Suggested, Recent, All collections) and filters it as you type, by any part of the name, ignoring case, accents and brackets.
- **Reject reasons**: The Reject sheet offers preset reasons (Already in library, Lower quality than library copy, Not wanted) or Other… for your own text; it starts on Already in library, then keeps the last choice until quit.
- **Background execute**: Execute and Resume keep running when foobar2000 quits and are picked up at the next start.
- **Execute follow-ups**: The Execute sheet offers to swap playlist rows to the library copies when the placement ends, then delete the local copies; swap is remembered, delete starts unticked each time; the choice also applies after a restart.
- **Quit before follow-ups**: Quitting foobar2000 after a placement ended but before its swap or delete ran logs one console line per run, so they can be done by hand.
- **Status bar**: SimPlaylist shows the running command with its progress at the bottom right, and its result for 10 seconds; a click lists them.
- **Live updates**: Income folders are watched with FSEvents; a sidecar change or a finished command reloads the status.
- **Automatic scan**: New files in an income folder are scanned 60 s after they stop arriving, and local income folders once at startup.
- **Propose after scan**: Releases an automatic scan writes as resolved are proposed in the same run, also those that need review.
- **Propose in chunks**: A propose of more than 4 releases (menu, after Assign, after a scan) runs 4 at a time, so a batch killed at the 15-minute cap loses only those 4; the status bar counts n/m.
- **Timeout tooltips**: Refresh clears tooltips left by a timeout or the 15-minute cap; real per-root errors stay until the status changes.
- **Short cap reason**: The status bar reads "Assign failed: hit the 15-min limit" (any action), "Propose failed: chunk 3 hit the 15-min limit" or "Scan failed: hit the 15-min limit" when the 15-minute cap stops a call, a propose in chunks or a scan; tooltips and the console keep the full reason.
- **Album busy**: A release another intake process is working on (`E_LOCKED`) shows "Album busy" in its tooltip and the console; the other releases of the command are not affected.
- **Income folder guard**: A release root that is an income folder itself (loose files at its top level) is ignored, so stray rows under the folder are not tinted or acted on.
- **Network shares**: `mac-volume://` rows match, also when a share is mounted twice; a stalled volume is skipped instead of blocking; accented names away from every release cost no Unicode normalisation.
- **Share links**: Rows kept under a local symlink to the music share (`file://<link>/...`, the plorg shadow link) match the share's releases; the link is read without touching the share.
- **Swap with share links**: A playlist that uses a share link gets library rows in the link form; a row whose link does not lead to the library copy is skipped.
- **Delete with share links**: Rows under a link that does not point at the mounted share count as unchecked, so "Swap, then delete" deletes nothing.
- **Bundled CLI**: Intake ships its command-line tool; no checkout or bun needed.
- **Preferences**: Tools > Intake sets the CLI, bun, rules folder, watched folders, share links, row colours, confirmations, automatic scan and log level, with a Status card, Test CLI and Reload now.
- **Preferences in cards**: Tools > Intake groups its settings in cards, in one to three columns as the window's width allows, each setting's name above its field.
- **Preferences hints**: Wrapping hints show every line; the bun hint keeps each path on one line.
- **Preferences Tab order**: Tab and Shift-Tab follow the cards in order, each field before its Browse…, instead of the Preferences window's on-screen order, also when the page is shown again after being hidden; other preferences pages keep their own Tab order.
- **Status card**: No empty space under Test CLI and Reload now until one of them reports.
- **Tag review**: "Review tags…" compares a release's tags with MusicBrainz, Discogs and the spelling list, and lets you pick or type values; Execute writes the picks into the library copies.
- **Edit library tags**: The same window for a placed album writes the picks into the library files at once; Undo… takes a write back.
- **Pick all better and Preview**: Pick all better fills the rows not picked yet; Preview… lists what would change.
- **Find intake record**: "Find intake record for this folder…" opens the tag window for an album moved after placing.
- **Interrupted tag write**: A tag write is never cut off, is picked up at the next start, and can be finished from the window.
- **Tags re-read**: The files a tag write changed are read again, so playlists show the new tags.
- **Tag writes in the status bar**: "Writing tags of Artist – Album…" and its result.
- **Gentler stops**: A command that is stopped gets 10 seconds to finish its helpers (was 2).
- **Rules file unusable**: A broken rules file (`E_BAD_RULES`) reads "Rules file unusable", and at startup makes intake inactive with the reason in the tooltip.
- **Delete local copy**: The sheet lists the files intake would delete (CLI 0.5.0).
- **Tooltip reasons**: Why a release needs review or can't be placed (CLI 0.5.0).
- **Too low quality**: Such releases are not proposed or assigned (CLI 0.5.0).
- **Archives left**: A scan that leaves archives is followed by another (CLI 0.5.0).
- **Updated releases**: A scan counts them apart from new ones (CLI 0.5.0).
- **Scans that wait**: An automatic scan waits for a propose in chunks and for an open confirmation (CLI 0.5.0).
- **Library mapping**: Removed; the CLI reports Mac paths, so the prefix pair never applied.
- **Set Up Intake**: Preferences › Tools › Intake › Set Up… writes new rules (income folders, library, journal) with the CLI's `init`, points Intake at them and turns on the bundled CLI.
- **Collection maps**: The setup sheet or Build Maps… on the Rules card builds the genre and label maps from the library (`bootstrap`) until the first assignment or placement; other commands wait until it ends.
- **Requirements**: The Command-line tool card and the setup sheet list missing programs (beets, flac, 7-Zip, unar) and the Discogs token, from `intake doctor`.
- **No rules yet**: The Rules card says why Intake is inactive (no rules, folder not found, empty, no income folders) and offers Set Up… or Show in Finder.

#### Notes
- **Changes only through the CLI**: Reads sidecars and CLI output; music files and sidecars change only through the intake command-line tool.
- **Requirements**: macOS 13 and a SimPlaylist build with the row decorator API; the bundled CLI needs Apple silicon. Your own CLI must report schema 1; tag review needs CLI 0.4.0.
- **Bundled CLI**: Off until you turn it on in the preferences; not yet checked in the app.
- **Tag review, CLI 0.5.0 items**: Not yet checked in the app.
- **Changes made on the NAS**: Need Refresh; FSEvents sees only changes made through this Mac.
- **Fields outside playlists**: Library viewers do not update when a field value changes.
- **Automatic scan limits**: Files written on the NAS by another machine start no scan; tracks arriving after a folder's scan are not added (CLI 0.5.0: except to a release still new).

#### Fixed
- **Delete local copy**: Covers, booklets and other extra files stay in the income folder unless the library holds an identical copy.
- **Copy check**: Placing, resuming, deleting and library tag writes refuse a FLAC copy that was cut short.
- **Nested albums**: An album no longer takes the covers and cues of another album inside its folder.
- **Crash safety**: Sidecars and the genre map are replaced atomically, parallel runs keep each other's changes, and a resume never links to an older album's record.
- **Batches**: A file error on one album no longer stops the run or hides the albums already done.
- **Command line**: A mistyped, misplaced or incomplete option is refused before anything runs; `--help` and `--version` work; people get one line per album instead of raw JSON.
- **Settings files**: Wrong values in `structure.yaml`, `income.yaml` and `config.toml` are reported instead of silently dropped.
- **Lookups**: MusicBrainz retries take seconds instead of up to a minute, and an outage (beets older than 2.4) is no longer reported as "album not found".
- **Names and years**: A date tag of 0 is no longer the album's year; catalogue numbers, years and format blocks in folder names no longer end up in the artist, album or label.
- **Archives**: A corrupt or password-protected archive is unpacked once, not on every scan; two scans no longer unpack the same one.
- **Slow share**: The first load, a chunked propose, and the swap or delete after a placement are tried again when the status call times out.
- **Preferences**: Income folders show Found or Missing correctly after a mount, and an older command-line tool at your path is pointed out.

## JL Shell

### [Unreleased]

#### Added
- **SimPlaylist with Browser**: a third Playlist page choice adds a Browser page (SimPlaylist's search and Browser) after the Playlist page (needs SimPlaylist 2.1).
- **Cmd+Shift+F**: SimPlaylist's shortcut shows the Browser page in that window.
- **Choosing a playlist**: while Browsing is on, the Browser playlist shows the Browser page and another one, from the Browser page, the Playlist page; nothing moves while a mouse button is down.
- **Visualisation pane per page**: with a Browser page, each page keeps its own open or folded state; the Browser page starts folded.
- **Inspector pages**: Biography and File Info share the inspector, switched at its top (File Info needs SimPlaylist 2.1; without it the inspector stays Biography alone); `inspector=` takes a comma list.
- **Customize Playback Controls**: in the shell's right-click menu (needs Playback Controls 0.3.0).
- **Controls width**: room for the playback controls beside the waveform, 320 to 640 pt, in Preferences.

### [0.2.2] - 2026-12-17

#### Changed
- **Default style**: Refined replaces Glass for anyone who never picked a Style; a chosen Glass stays Glass and a chosen Solid shows as Refined.
- **Side headers**: name the panel below them.
- **Page switcher**: the Playlist and Now Playing tabs add icons when space allows.
- **Drawer buttons**: show what they open and highlight while open.
- **Output button**: Compact adds a disclosure arrow; the button highlights while its menu is open.
- **Glass**: a subtle tint over the window blur and a brighter header highlight.
- **Waveform on top**: shrinks to a slim strip when playback stops; pausing keeps the full waveform and time ruler.

### [0.2.1] - 2026-12-08

#### Changed
- **Compact titlebar**: The top panel curves around the window buttons and the shell's corner button, which sit on the window background instead of on its corners; on Liquid Glass its inner corners are as round as the Corners setting.

### [0.2.0] - 2026-12-05

#### Added
- **Preview release** (experimental): one window hosting JL components in a sidebar, pages, an inspector, a player bar and a fold-open visualisation pane; try it from SimPlaylist's Preferences › Try JL Shell.
- **Preferences** (Display › JL Shell): layout preset, sidebar and inspector, drawer tabs, visualisation pane, Glass or Solid, the titlebar; applied live to open shells.
- **Layout presets**: "Player bar at the bottom" (taller bar, track name above the controls) or "Waveform on top" (full-width waveform with its ruler), switched live; sidebar and inspector widths are remembered.
- **Look**: Glass (default) or Solid, switched live; rounded panels, Liquid Glass on the player bar (macOS 26 and later).
- **Visualisation pane**: a button above the playlist folds Spectrum and Vectorscope open below it; resizable, remembered, never changes the window's size when it opens, chosen in Preferences.
- **Drawers**: A button at the top right of the sidebar and inspector opens a bottom drawer with tabs (Queue and Library on the left, Last.fm, Tidal and Cloud on the right); tabs chosen and ordered in Preferences; remembered, never changes the window's size when it opens or its side comes back; a tab never resizes the drawer or its side.
- **Visualisation modes**: Spectrum and Vectorscope, Spectrogram in the pane, or Spectrogram over the playlist with Spectrum and Vectorscope below; right-click the pane button or a gap between the panels to switch.
- **Look variants**: Large corners and Clear glass in Preferences, switched live.
- **Playlist choices**: Preferences can put foobar2000's own playlist in the Playlist page and its playlist list in the sidebar.
- **Playback controls placement**: in Waveform on top, the controls can sit at the bottom of the sidebar, middle column or inspector instead of the full-width bar, and stay there when Preferences changes the sidebar's element.
- **Compact titlebar**: new Titlebar choice; the panels reach the window top, the window buttons sit over the top-left corner, and Output device and DSP preset move to a button at the top right; foobar2000's toolbar shown from its View menu turns it into Full-bleed until Compact is chosen again; kept when the main window is closed and reopened.

#### Changed
- **Layout line**: Region keys count only under "From the layout line"; `chrome=` is ignored; tabs mode reads the line as before.
- **Default pages**: Playlist and Now Playing; Spectrum moved into the visualisation pane.
- **Missing components**: A default component that isn't installed is left out instead of showing a placeholder.
- **Slot names**: `jl_slot` is `bar`, `top`, `pane`, `page`, `sidebar`, `inspector` or `drawer`; `transport` is gone.
- **Diagnostics**: Only with `meter=1`, now off by default.

#### Removed
- **Playlist identity probe** (0.1.3's census check).

#### Notes
- **Hosted components**: The full preview needs Playback Controls 0.2.0, Album Art 1.2.0, Waveform Seekbar 2.1.1, Spectrum 1.1.2, Vectorscope 1.1.2, Spectrogram 0.1.1 and the SimPlaylist release after 1.6.1.

## LAN Remote

### [0.1.0] - 2026-12-25

First release, contributed by @Scannou (#50).

#### Added
- **Web remote**: Control foobar2000 from a phone's browser on the local network; scan the QR code in Preferences > Tools > LAN Remote.
- **Pairing**: Off until enabled; phones pair with a code in the QR link.
- **Playback and volume**: Now playing with tap-to-seek, transport buttons, fine dB volume with a ceiling, mute.
- **Current List**: The whole playing playlist, opened at the playing track, with a drag handle for long lists.
- **Playlists**: Playlist browser with Playlist Organizer folders and the playing playlist; a tap plays only the track the phone showed.
- **Themes**: System, Dark, Light, High contrast, Dim and Red.
- **Suite popover**: The download button beside "?" installs or updates the suite's other components.
