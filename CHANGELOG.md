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
- **SDK**: Built against foobar2000 SDK 2026-10-01; components now compile as C++20 and link the renamed `libpfc.a`.
- **Requires macOS 12**: All components now target macOS 12, as Xcode 27 cannot build for macOS 11.
- Preferences page titles now match foobar2000's built-in style (non-bold)
- Unified copyright notices across all extensions

---

## SimPlaylist

### [Unreleased]

#### Added
- **JL Shell**: Hosted by JL Shell, or with `jl_host=shell` on its layout line, the list draws no background of its own, nor does the column header unless Header Accent is Tinted or the system's Reduce transparency is on (then it keeps a translucent fill), and Glass background adds no blur, so the shell shows through; untested in the shell.
- **JL Shell**: Hosted by JL Shell, or with `jl_host=shell`, the columns fill the panel's width; the widest left-aligned column takes the spare room for display only, so saved widths stay as they are; untested in the shell.
- **Layout parameter `jl_chrome`**: `none` hides the column header; `minimal` keeps it without the accent tint; untested in the app.
- **Layout parameter `jl_bind=guid:{…}`**: a panel shows that playlist whichever is active; selection, edits, drags and ⌘Z act on it; untested in the app.
- **Bound panels**: a band names the playlist; Preferences copies a playlist's layout line; untested in the app.
- **Layout parameter `jl_style`**: list, rows or grid fixes one panel's display style; its menu is untested in the app.
- **Drag and drop**: drags between JL components keep their order and exact subsongs; TIDAL drags work as before; untested in the app.
- **Column menu**: Right-click a column header and choose Stretch “<column>” to Fill to have that column follow the panel's width, sharing the spare width with any other stretch columns in proportion to their widths, saved with the layout; untested in the app.
- **Display Style**: New Display Style submenu in the track and column header menus: List (Classic SimPlaylist, the default), Rows (Experimental) and Grid (Prototype); untested in the app.
- **Rows (Experimental)**: Tall rows with the album cover in each, title over artist and the duration on the right; light or no group headers.
- **Grid (Prototype)**: Album tiles; a click opens the album's tracks under its row of tiles, a double-click plays it from its first track; untested in the app.
- **Style preview**: Resting on a Display Style option shows it in the panel around the right-clicked track; leaving the menu puts the panel back; untested in the app.
- **Preferences**: A Display Style box with the style and the Rows and Grid options; the empty-space menu in Rows and Grid offers the same; untested in the app.
- **Welcome sheet**: The first 2.0 launch with a panel showing offers the display style and row size, and the playlists preview each choice live as it is picked; Skip puts them back, and it never changes a playlist; Preferences can show it again; untested in the app.
- **Group pattern**: An optional second pattern decides which tracks form a group while the header pattern still names it, for releases whose tracks carry different album artists; off by default (after PR #26 by Scannou).
- **Column headers**: Clicking a header sorts the whole playlist by that column, clicking again reverses; ⌘Z undoes it; also in the header's right-click menu.
- **Try JL Shell (experimental)**: Preferences can install JL Shell with Album Art and Playback Controls in one go (one confirmation, one restart; ones already new enough are skipped), switch the window to it and back; your layout file is saved first and restored exactly; a drawing of JL Shell's default layout, larger on click, dashes panels not installed; untested in the app (the download needs their releases).
- **Status line**: Components that report progress (Intake) show it in a small pill at a playlist's bottom right; a click lists their operations; untested in the app.
- **Preset "Album artist - album / cover"**: Shows the album artist, or the track's artist without one, and groups by album and album artist tag, or by album and folder without the tag, so an album whose tracks credit different artists stays one group; added once to existing preset lists; untested in the app.
- **Album colors (experimental)**: optional tint per album group, taken from its cover, stronger and even across the album, with the cover's own colours glowing around it in List and Rows; in Preferences and the Display Style menu; off by default; untested in the app.

#### Changed
- **Panel resize after a column drag**: A resize that leaves the list's visible width as it was no longer refits the stretch columns; they refit on the next change of that width; untested in the app.
- **Preferences**: Redesigned as two columns of cards; display settings grouped into Display Style, Track Lines and Album Art; help buttons explain patterns, the group pattern and layout lines.
- **Layout Lines**: The note now says the panel always shows the chosen playlist; a help button explains how to try a line.
- **Group pattern help**: The advice to fix the tags instead opens with a warning sign.
- **Preferences, Display Style**: Also holds List's group header and column header settings; settings the chosen style doesn't use are dimmed; untested in the app.
- **Preferences, wide window**: The cards spread into three or four columns when the window is wide enough, and back to two when it narrows; untested in the app.
- **Pattern fields**: %albumartist%, %albumartists% and %year% get a note saying which tag each reads and what %album artist% or %date% does, instead of an "Unknown field" warning; untested in the app.
- **Preferences help**: The (?) popovers show headings, fields and examples as code, and indented steps; Pattern syntax ends with a link to the Title Formatting Reference on the foobar2000 wiki; untested in the app.
- **Pattern notes**: The preview always shows; a note on %albumartist%, %albumartists% or %year% sits under it after an info symbol and states the trade-off rather than advising; a typo warning offers Replace with the right field; untested in the app.
- **Album art, cold covers**: Up to 8 covers load at once instead of 4, with loads ahead of the view still held to 4; measured in the sandbox, a cold scroll in a 10k playlist fills in about a third sooner and a cold style switch about 10% sooner.
- **Try JL Shell**: The switch writes a layout of JL Shell alone, whose own Preferences page (Display › JL Shell) sets its layout and panels; untested in the app.
- **Try JL Shell install**: The confirmation lists the components in a table with versions and sizes; the restart after the install can also switch to JL Shell, so one restart does both; untested in the app.

#### Fixed
- **Preferences**: The page title sits as far from the top as on foobar2000's own pages.
- **Dropped folders**: Dropping several folders no longer mixes their tracks: each folder stays together, folders in name order, and only a folder's own tracks are sorted (album artist, album, disc, track).
- **Custom column named "Track no"**: Survives a restart instead of being dropped on load.
- **Custom columns**: Visible columns follow rename, pattern and alignment edits at once and after a restart; two columns with the same name toggle separately in the column menu.
- **Stored columns**: A column from a disabled component returns at its old position and width; a corrupt column list is copied aside (`columns.corrupt`, `custom_columns.corrupt`) before anything replaces it, and a failed read can't overwrite the saved layout or the custom column list, or swap a panel's columns for the defaults.
- **Column menu**: The last column a panel shows can't be removed: its item is disabled, so the panel can't go blank.
- **Group detection**: Stops when a panel closes or the app quits instead of running on in the background.
- **Replaced tracks**: The list refreshes when a playlist item is replaced in place.
- **Layout settings**: Album Art Size previews live during a drag; it, Display Size, Header Style, spacing and Hide subgroups if only one in album apply without detecting groups again, and a settings change no longer undoes a group column resize in progress.
- **Multiple panels**: Column edits and group column width changes, by header drag or Ctrl+scroll, reach the other panels when the gesture ends, instead of being overwritten by their next save; header and rows move together.
- **Column fit**: Adding, removing or reordering a column and changing the group column width fit stretch columns at once instead of at the next panel resize.
- **Horizontal scrollbar**: Stretch columns leave room for a decorator gutter and a visible scroller, and follow small panel resizes, so none of these leaves a permanent horizontal scrollbar.
- **Mouse and keys**: Ctrl+click opens the context menu on tracks and the column menu on the header; forward delete and keypad Enter work; holding Return, Space or Q fires once.
- **List shortcuts**: Cmd+Z, Cmd+Shift+Z and Cmd+F act on the list only while it has focus, so undo in another panel's text field no longer changes the playlist.
- **Focused track**: Clicks and arrow keys in the list now set foobar2000's focused track, so the focus ring no longer jumps back on a tag update and Enter plays the track you clicked.
- **Hide subgroups if only one in album**: Albums keep their disc headers once a large playlist finishes loading; switching to a playlist no longer redoes its layout every time.
- **Focus Playing Now**: Centers the playing track when switching to a large or not yet opened playlist, instead of jumping back to the old position or drifting once albums load; scrolling during a first load keeps your place.
- **Finder-open override**: Runs at most once per replacement however many panels exist, including none, and does nothing if the playlist has changed since; untested with a real Finder open.
- **Finder-open override on a locked playlist**: A failed undo or a clear the lock would refuse leaves the replacement as it is instead of adding the tracks a second time.
- **Finder-open override on undo and redo**: Undo and redo no longer set off the append and send-to-playlist modes, checked with direct undo and redo calls; a real Finder open is untested, and one right after an undo may stay a plain replacement.
- **Dragging tracks on a share or external disk**: Starting a drag no longer checks each file over the network, including one reached through a symlink, so a share that isn't answering can't stall it; a gone track on either, reached by the host's volume path, stays in the drag for Finder to report as missing, where it used to be left out; untested in Finder.
- **Moving tracks by drag**: Tracks go into the destination before leaving the source, so a failed import can no longer lose them; exact tracks and order are kept, and if the source changed during the drag they are copied, not moved.
- **Quit**: Album art, group detection and row decoration work now stop at quit, with a wait of up to 1 s that ends once they have, instead of calling into foobar2000 while it shuts down, which could crash it.
- **Queue column**: Switching playlists no longer shows the previous playlist's queue positions on the new one.
- **Header scrolled sideways**: Column headers stay labelled and clickable up to the panel's edge, the group column's divider and handle move with the content, and the resize cursor shows only on dividers.
- **Settings changes**: The first visible track stays in place when Display Size, Header Style, spacing or Album Art Size change, instead of the list moving to whatever now sits at the old pixel offset.
- **Removing or creating a playlist**: The list opens the newly active playlist at its own position instead of keeping the old one's, and the old position and groups can't be saved under another playlist.
- **Moving tabs**: Rearranging tabs no longer forgets where other playlists were, or drops a Focus Playing Now on its way or the start of a shift-click selection.
- **Drops while tabs change**: Imported files land in the playlist they were dropped on even if tabs move meanwhile; if it's removed before the import ends, nothing is added and the console says so.
- **Scroll positions**: Each playlist keeps its position by identity instead of by name, so a rename keeps it, a new playlist with an old name no longer inherits one, and two names that differ only in accents no longer share one.
- **Large playlists**: Playlists over 500 groups now use the layout cache, which moves from the config database to one file per playlist in the profile (`simplaylist_layout/`) and is read only when opening a playlist; album durations come from it too.
- **Saved group presets**: Fields from a newer version survive a save, and a preset list that can't be read in full is copied to `group_presets.corrupt` before anything replaces it.
- **Album art on a volume that isn't ready**: A failed cover tries again after a minute, and a volume mounting retries every missing one, instead of staying blank until a restart.
- **Album art loading**: Covers in view load first, ones scrolled past don't start, the next screen loads ahead, and covers show during a knob drag and in every panel.
- **Album art memory**: Covers are held at the size they're drawn, about 16x less at the default size, with the limit down from 256 MB to 128 MB.
- **Album art after a tag edit**: A changed cover updates in the session, a volume mounting included, and one taken out of the tags stays until the second launch after.
- **Album art from a local store**: Covers seen before come from `simplaylist_layout/art`, up to 1 GiB, so a slow or absent volume doesn't hold them up; Preferences shows the size, with a Clear button.
- **Going back to 1.6.x**: `simplaylist_layout/art` stays at its size, outside backups and with no Clear button; delete that folder by hand.
- **Album art sharpness**: Covers decode to the exact pixels they're drawn at, so they're sharper at small sizes and about the same at larger ones.
- **Opening a playlist**: A list with a saved layout, and an ungrouped one, draw their first frame at the saved position, instead of at the top of the list or at the old playlist's offset for a frame.
- **Album art arriving**: A cover that lands redraws only the art column, and one that lands on a hidden panel shows when it comes back.
- **Album art from a damaged cover file**: A cover file cut short or unreadable gives way to the next name and then the embedded cover, and no longer records the track as having no art.
- **Album art named after an album with dots**: A cover file named after a tag such as `...And Justice for All` is found.
- **Album art with `%` in a folder's name**: A folder with a literal `%`, or really named with `%20`, uses its own cover file.
- **Dragging a track from a folder that can't be read**: It stays in the drag for Finder to report, instead of dropping out with no word; untested in Finder.
- **First open of a long playlist**: Opens at once at its saved position, or on the focused track if it has none, with its albums in place around you and nothing to wait for, where it used to stall for seconds, start flat or draw at the old playlist's offset; until the rest of the list is read, albums further away have blank headers and the scrollbar is an estimate.
- **Album art from a very large cover file**: A cover file over 128 MiB isn't read, and the console says so once; the next name or the embedded cover shows instead.
- **Clicking or dropping while a long list finishes opening**: A click on a track in a multi-selection acts on the track that was under the mouse, or does nothing if another track has taken its place; a double-click plays the track pressed; a drop goes where the mouse is; a press no longer starts a drag when the rows move under it. Untested in the app by hand.
- **Many edits at once**: Adds, removals, moves and replaced tracks that arrive together, such as a playlist's contents being replaced, refresh the list once instead of once per edit.
- **Tag edits**: A tag edit refreshes the list once instead of twice, and tag updates that arrive together refresh it once in all; untested with a real tag edit.
- **Editing a long playlist**: Adding, removing, moving or replacing tracks updates only the albums around the change instead of reading the whole list again, and the track at the top of the view stays put when tracks come or go above it, or gives way to the next one when it's removed; untested in the app by hand.
- **Tag updates on a long playlist**: A tag edit or a first read of a track's tags reads only the albums around the changed tracks, and finding which tracks in the list changed no longer scans the whole list on the main thread, so updates to tracks the list hasn't got cost it nothing; untested with a real tag edit.
- **Switching back to a playlist**: One nothing has changed since it was last shown opens without reading its tracks again in the background; after a tag change anywhere in the library the next switch back reads them once; untested in the app by hand.
- **Playlists not opened yet**: After launch, each playlist with no saved layout gets one in the background, one at a time, pausing while you open, scroll or start playback, so its first open shows every album in place at once; lists of 512 tracks or fewer or over 100,000 wait for their first open as before; untested in the app by hand.
- **Playlist filled while open**: An ungrouped playlist that was empty when you switched to it keeps its scroll position when you leave it, instead of forgetting it; untested in the app.
- **Dragging the scrollbar while a long list finishes opening**: The list no longer jumps under the mouse when the rest of its albums come in during the drag; they land when you let go, with the track at the top staying put; untested with a real drag.
- **One track added, removed or retagged in a long playlist**: Less work on the main thread: the track list and albums are updated where the edit is instead of copied or rebuilt whole, and the rows, still rebuilt whole, take less to rebuild: about 2-4 ms on the main thread at 50,000 tracks, from 8.5-15 ms (measured in a sandbox copy of the profile).
- **Ctrl+scroll partway through a trackpad scroll**: Pressing Ctrl during a trackpad scroll that began without it no longer turns the rest of it, momentum included, into a group column resize; one begun with Ctrl resizes as before; untested in the app.
- **Dragging to Finder from a volume that has moved**: A track foobar2000 can't locate goes by its old path only if the file there has the track's size and date, so another disk mounted under the old name can't have its file copied or moved; otherwise that track is left out of the drop; untested in Finder.
- **Edits during a quick switch away and back**: A playlist changed while another was briefly active is read again when it's back on screen, instead of showing it as it was before the change; untested in the app.
- **Dropped files and URLs**: They go in where the list is when the import finishes, at the end if the drop place is past it by then, and the first added track gets focus, also when appended, instead of focus being cleared; if the playlist is locked against adding by then, nothing goes in and the console says so; untested in the app.
- **Horizontal scrollbar going away**: With scroll bars always shown, a list shorter than the panel now grows into the room the horizontal scrollbar leaves when it hides, instead of keeping a strip at the bottom that took no clicks or drops until the next edit or panel resize; untested in the app.
- **Saved columns**: Fields from a newer version survive a save, as presets already do.
- **Config database**: 1.6.x's group cache rows, unused since layouts moved to files, are removed; a reinstalled 1.6.x groups each playlist again on first open.

### [1.6.2] - 2026-11-05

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
- **Shadow link migration tool**: moves a profile from volume-ID paths to a fixed link path, with backup and rollback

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

## Tidal Integration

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
- **Preferences**: Tools > Intake sets the CLI, bun, rules folder, watched folders, share links, library mapping, row colours, confirmations, automatic scan and log level, with a Status card, Test CLI and Reload now.
- **Preferences in cards**: Tools > Intake groups its settings in cards, in one to three columns as the window's width allows, each setting's name above its field.
- **Preferences hints**: Wrapping hints show every line; the Library mapping hint no longer stops after "…the target paths the"; the bun hint keeps each path on one line.
- **Preferences Tab order**: Tab and Shift-Tab follow the cards in order, each field before its Browse…, instead of the Preferences window's on-screen order, also when the page is shown again after being hidden; other preferences pages keep their own Tab order.
- **Status card**: No empty space under Test CLI and Reload now until one of them reports.

#### Notes
- **Changes only through the CLI**: Reads sidecars and CLI output; music files and sidecars change only through the intake command-line tool.
- **Requirements**: A SimPlaylist build with the row decorator API, and an intake CLI that reports schema 1.
- **Changes made on the NAS**: Need Refresh; FSEvents sees only changes made through this Mac.
- **Fields outside playlists**: Library viewers do not update when a field value changes.
- **Automatic scan limits**: Files written on the NAS by another machine start no scan; tracks arriving after a folder's scan are not added.
## JL Shell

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
