# Changelog

All notable changes to SimPlaylist will be documented in this file.

## [Unreleased]

### Added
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

### Changed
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

### Fixed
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

### Technical
- **Browsing**: Router, role playlists, bands, echo and Show stay built and probe-tested but switched off; the switch, now `jl.browsing.enabled`, counts only when a probe sets it.
- **Grouping**: Group boundaries compare a group key; the layout cache key includes the group pattern only while it is on.

## [1.6.2] - 2026-11-05

### Changed
- **TIDAL browser drops**: Tracks keep the order they were dragged in (albums in browser order, a TIDAL playlist in playlist order) instead of being re-sorted by album artist and album; Finder drops sort as before.

## [1.6.1] - 2026-11-04

Keeps each artist's albums in date order while browsing ReFacets and fixes the Inline header spacing.

### Added
- **Sort library selection**: New Behavior option, on by default, re-sorts the ReFacets selection by a pattern each time it changes, so each artist's albums stay oldest first when switching artists; the pattern is editable.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

### Changed
- **About**: New feature list; shows the layout element name (`simplaylist`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.

### Fixed
- **Inline header**: The album title sits right above its tracks instead of leaving the extra header space under it.
- **Inline album spacing**: Every album is followed by the same gap, whether the tracks or the album art end lower; new **Album Spacing** setting (Close / One row / Two rows) replaces Group Header Spacing for Inline.

## [1.6.0] - 2026-10-12

Adds Sort and Remove to the right-click menu and accepts drops from the album
list; fixes five ways of silently losing settings, two hangs and the misplaced
drop indicator. Requires macOS 12.

### Added
- **Sort submenu**: Right-click Sort by disc and track number, Sort by..., Randomize, Reverse, or by album, artist, file path, title or track number; sorts only the selection when 2+ tracks are selected (#20).
- **Remove**: Right-click Remove deletes the selected tracks (thanks @Scannou, #34).
- **Drops from the album list**: Tracks dragged from the album list are inserted in album list order with their exact subsongs (thanks @alies-dev, #38).

### Fixed

**Settings no longer lost**
- **Custom column rename**: No longer undone by the next column resize and the column deleted on the following launch.
- **Columns at startup**: A hiccup while another component registers its columns no longer wipes columns from the layout.
- **Subgroups**: Clearing the subgroup pattern no longer discards the other subgroups a preset defines.
- **Preset edits**: No longer silently discarded when the stored preset index is out of range.
- **Deleting or reordering playlists**: No longer saves scroll positions and group data under another playlist's name, or applies a drag reorder to the wrong playlist.

**Hangs and memory**
- **Delete with nothing selected**: No longer hangs foobar2000.
- **Oversized cover art**: No longer re-decoded on every redraw across four threads.
- **Album art memory**: Capped at 256 MB as well as by image count; could previously reach about 1 GB.

**Grouping and preferences**
- **Preset switching**: Choosing a grouping preset takes effect immediately.
- **Preset and display size at launch**: Applied on startup instead of the first preset and 22 pt rows.
- **Glass background toggle**: No longer blanks the panel until restart.
- **Custom columns**: Adding, removing or renaming one shows up without a restart.
- **Subgroup options**: Toggling either redraws with the new setting.
- **Pattern editing**: Typing a grouping pattern is responsive, and leaving the field rebuilds the playlist once.

**Dragging, keys and selection**
- **Drop indicator**: Follows the cursor; in grouped playlists it sat up to 150 px too low.
- **Drop scroll jump**: Dropping after scrolling far no longer jumps the view back to an earlier position.
- **File drops with spaces in the path**: No longer fail with "Access denied" (thanks @alies-dev, #38).
- **Compilations**: Dropped Various Artists albums keep their running order instead of scattering by performer.
- **Tidal multi-disc albums**: Dropped discs no longer interleave.
- **Home and End**: Jump to the first and last track in grouped playlists.
- **Shift-click after switching playlists**: No longer extends from the previous playlist's anchor.
- **Two panels**: One rebuilding no longer cancels the other's grouping.
- **Hidden column headers**: Headers behind the album-art strip are no longer interactive.
- **Crash guards**: Several paths where a foobar2000 error closed the app now skip a frame instead.

### Changed
- **macOS 12 required**: Current Xcode no longer builds for macOS 11.
- **Faster hit-testing**: Finding the row under the pointer in large grouped playlists no longer runs four nested searches (10,338 lookups to none on 20,000 groups).
- **foobar2000 SDK 2026-10-01**: Built against the current SDK.
- **Internal cleanup**: About 1,100 lines of unused rendering code removed; the column layout has a single writer; settings changes apply in a defined order.
- **Tests**: Grew from about 104,000 to 112,000 checks.

## [1.5.1] - 2026-07-07

### Added
- **Keep playback in its playlist**: New behavior option (default on) that stops library browsing from changing what plays next. foobar2000 for Mac redirects playback continuation to the browsed ReFacets selection, so finishing a track while browsing jumped playback to the first visible library track and abandoned your playlist. SimPlaylist now detects the redirect and points continuation back at the playlist the current track is playing from. Starting playback from ReFacets deliberately (double-click) still works as before.

## [1.5.0] - 2026-07-02

### Added
- **Focus Playing Now**: New context menu item (at the bottom) that selects the currently playing track and scrolls it to the center of the view, switching to its playlist first when needed. Disabled while nothing is playing.
- **Cover art from external volumes**: Album art now loads for tracks on external volumes, with smarter companion-file matching (by album/artist tags before conventional filenames). (thanks @Scannou, #27)

### Fixed
- **Per-playlist scroll position — full overhaul**: Every playlist now returns to exactly where you left it, pixel-for-pixel, when switching between playlists and across restarts. Previously the restore used minimal scrolling (the remembered track could land at the bottom edge, drifting the view by up to a full screen per switch), ungrouped playlists never saved their position at all, large playlists (over the group-cache limit) could be restored against a stale cached layout that walked the position down the playlist on every switch, and the final scroll before quitting was lost. Positions are now stored as (track, pixel offset) anchors per playlist, persisted independently of the group cache.
- **Stable selections**: Selection changes from foobar2000 (including Focus Playing Now and other components) could be silently ignored after clicking an already-selected track, leaving stale highlights in the view. Selection callbacks now always sync from foobar2000.
- **Playing column symbol**: Cached ">" indicator is cleared when a new track starts, so it no longer lingers on the previous track. (thanks @Scannou, #28)
- **Metadata broadcast after playlist refresh/switch**: Tag updates arriving right after a refresh or switch are reflected correctly. (thanks @Scannou, #25)
- **Cover art bleed-through**: A file-specific extractor prevents one album's embedded art from appearing on a neighboring group. (thanks @Scannou, #23)

### Changed
- **Codebase optimization and testability**: The core playlist logic (row geometry, selection math, drag-reorder planning, group detection) was extracted into pure, host-independent modules covered by a unit-test suite (~108k checks) that now gates every build. No functional change intended; verified by equivalence testing against the previous implementation.

Thanks to @Scannou for the pull requests and the field reports that drove the scroll-position debugging in this release.

## [1.4.6] - 2026-05-17

### Added
- **Cmd+Z / Cmd+Shift+Z**: Undo / redo the last playlist modification on the active playlist (useful for recovering after a Finder open replaces your playlist).
- **Finder open override**: New preference to control what happens when files are opened from Finder. Options: replace active playlist (default), append to active playlist, or send to a named playlist (defaults to "Inbox").
- **Pattern Help side panel**: Live preview and typo warnings for the Header / Subgroup title-format patterns. Preview resolves against the currently focused track in the active playlist. Catches common typos like `%albumartist%` (no space) → suggests `%album artist%`, `%year%` → `%date%`, etc.
- **Default preset fallback**: `Artist - album / cover` preset now uses `$if2(%album artist%,%artist%)` so it works for tracks that only have an artist tag, not album artist.
- **Scrollable preferences**: SimPlaylist preferences page now scrolls properly when the host window is shorter than the content.

### Fixed
- **Background metadata refresh**: When foobar2000 reads tags in the background (e.g., on first playback of a previously unanalyzed file), unresolved `?` rows now refresh immediately instead of requiring a playlist switch.
- **Title-format help text**: Updated to include `%album artist%` (with space), `%discnumber%`, conditional `[...]` brackets, and `$if2()` fallback with worked examples.

### Known issues
- The "Send to named playlist" Finder-open mode is functional but the target playlist picker UI is currently disabled (the popup is unresponsive in the preferences). The default target name "Inbox" is used; advanced users can change it via `kFinderOpenTargetPlaylist` in the config. Re-enable tracked in BACKLOG.md.

## [1.4.5] - 2026-04-29

### Added
- **Album duration in group header**: Optional checkbox in Display Settings appends total album duration to each group header (e.g. "Album Name  •  45:23").

### Fixed
- **Group refresh on track discovery**: Groups now rebuild as track metadata is resolved during import (e.g. tracks going from `?` to real album/artist values).
- **Column widths reset on layout resize**: Manually resized columns are no longer overwritten when adjacent UI panels (e.g. album art) are resized. Auto-resize now distributes remaining space proportionally instead of equally. (thanks @Scannou, #19)

## [1.4.4] - 2026-04-06

### Added
- **Queue # column**: Built-in column showing queue position for each track. Two display styles configurable in preferences: brackets `[1]` or system accent color.
- **Double-click preserves queue**: Playing a track via double-click no longer flushes the playback queue. Enabled by default; toggle in new Behavior preferences section.
- **Behavior preferences section**: New section with queue preservation toggle and queue display style popup.

### Fixed
- **Q key queues all selected tracks**: Previously only queued the focused track; now queues the entire selection.

## [1.4.3] - 2026-03-24

### Fixed
- **Space key**: Now toggles play/pause instead of track selection; starts playback when stopped. (thanks @sircoderin, #12)
- **Scroll rendering**: Tracks no longer appear blank when scrolling to albums outside the initial viewport. (thanks @sircoderin, #10)
- **Import sort order**: Tracks sorted by metadata (album artist, album, track number) instead of filename. (thanks @sircoderin, #8)

## [1.4.2] - 2026-03-08

### Added
- **Cmd+F opens playlist search**: Press Cmd+F while the playlist is focused to invoke foobar2000's search dialog.
- **Q key queues hovered track**: Press Q while hovering over a track to add it to the playback queue.

### Fixed
- **Unrendered strips at top/bottom when scrolling**: The last album group could appear partially blank when scrolled to the edge of the playlist. Clicking into the area would fix it. Caused by sub-pixel rounding in dirty rect calculations during scroll.
- **Album art and group headers leaking between playlists**: Switching from a playlist with album art to one without could show stale album art and phantom group headers from the previous playlist.
- **Search results not scrolling into view**: Finding a track via playlist search now scrolls to and focuses the result.
- **Playing wrong track from search**: Double-clicking a search result could play a track from the wrong playlist.

## [1.4.0] - 2026-02-10

### Added
- **Drag to Finder**: Drag tracks from SimPlaylist to Finder to copy files out. Default behavior is copy; a preference toggle enables move-by-default (hold OPT to copy).
- **Debug rendering diagnostics**: Optional overlay showing diagnostic info on blank/unmapped rows (red) or nil column values (orange). Enable in Display Settings preferences.

### Fixed
- **Album art cache eviction**: Replaced `NSCache` (which silently evicts under memory pressure) with a manual LRU dictionary. Album art no longer blinks or disappears during fast scrolling.
- **Stale subgroup caches on empty playlists**: Subgroup/padding caches are now cleared in all early-return paths of `rebuildFromPlaylist`, preventing stale data from a previous playlist.

## [1.3.4] - 2026-02-08

### Fixed
- **Blank rows appearing during scroll**: Rows could appear blank when scrolling into areas where group data had recently changed (e.g. after async group detection). Caused by NSScrollView's copy-on-scroll preserving stale pixels. Fixed by forcing a full visible-rect redraw after group data updates.

## [1.3.3] - 2026-02-07

### Fixed
- **Album art and group column misaligned with Group Header Spacing**: Group height calculation used track row height for all rows instead of accounting for taller header rows. Album art and group column backgrounds now use correct pixel height via `pixelHeightForGroup:` helper. Also fixed album art vertical offset to use header height for styles 0/1.
- **View jumps on auto-advance**: Scrolling no longer jumps dozens/hundreds of tracks back when a new track plays automatically in a long playlist. Metadata updates during playback no longer trigger a full rebuild. Also added scroll preservation in sync detection background continuation.
- **Enter key plays focused track**: Pressing Enter now correctly starts playback of the keyboard-focused track. Previously broken due to passing a playlist index where a row index was expected, and was restricted to flat mode only.

## [1.3.2] - 2026-02-03

### Added
- **Group Header Spacing setting**: Adjustable vertical spacing for group header rows
  - Compact: Same height as track rows, text centered
  - Normal: Slightly taller (+6px) for breathing room
  - Larger: Generous spacing (+12px) for visual separation

### Fixed
- **Glass background toggle**: No longer requires restart to take effect
- **Subgroup headers in style 3**: Now display before their tracks (was appearing after)
- **Memory safety**: Replaced unsafe `__weak` pointers in C++ containers with `NSHashTable`
- **Cache memory pressure**: Formatted values cache now has bounded size with proper eviction
- **Path traversal**: Playlist name sanitization prevents directory escape

### Performance
- **Album art cache**: Batch LRU eviction reduces lock contention during rapid scrolling
- **Subgroup iteration**: O(log n) binary search replaces O(n) linear scan

## [1.3.1] - 2026-01-26

### Fixed
- **Orphaned custom columns**: Renaming a custom column no longer causes it to become unmanageable
- Custom column renames now sync to visible columns list
- Orphaned columns (visible but without definition) are automatically cleaned up on startup

## [1.3.0] - 2026-01-13

### Added
- **Glass background option**: Transparent background using NSVisualEffectView (requires restart)
- **Custom Columns**: New preferences page (Display > SimPlaylist > Custom Columns) for user-defined columns with name, alignment, and title formatting pattern
- **Column menu overhaul**: Flat list of built-in columns, SDK columns from components, and custom columns sections
- **Shared UIStyles component**: Centralized styling for consistent look across components

### Changed
- Refactored to use shared UIStyles.h for colors and fonts
- Glass mode respects macOS accessibility setting (reduce transparency)
- "Edit Custom Columns..." menu item opens dedicated preferences page
- Playback statistics (Play Count, First/Last Played, etc.) now sourced from SDK only

### Fixed
- Album art blinking during fast scrolling (increased cache limits, always show placeholder while loading)

## [1.2.1] - 2026-01-11

### Changed
- Removed "Solid" option from Header Accent (too similar to selection color)

## [1.2.0] - 2026-01-11

### Added
- **Header Size setting**: Compact (22px) / Normal (28px) / Large (34px)
- **Header Accent setting**: None / Tinted - use system accent color for column header
- **URL drop support**: Accept URL drops from external sources (e.g., Cloud Browser)

### Changed
- Column header styling matches default foobar2000 playlist
- Focus ring uses system accent color (matches selection)

## [1.1.7] - 2026-01-06

### Fixed
- **Threading crash**: Selection sync now dispatches SDK calls on main queue (was causing autolayout crashes when default playlist view was also active)
- **Vertical text centering**: Track text now properly centered within row height

### Added
- **Row Size setting**: New preference to adjust row height and font size
  - Compact: 12pt font, 19px row
  - Normal: 13pt font, 22px row (default)
  - Large: 14pt font, 26px row
- **'#' column in column menu**: Track number column can now be toggled on/off via right-click header menu

### Changed
- Removed duplicate "Track no" column (use "#" instead)
- Existing "Track no" columns automatically filtered out on load

## [1.1.6] - 2026-01-03

### Fixed
- **Context menu crash on foobar2000 2.26+**: Removed dead code that incorrectly bridged C++ pointer as ObjC object, causing crash when Cocoa called retain on it

### Technical
- Bug only affected fb2k 2.26+ users (contextmenu_manager_v2 API)
- See docs/DEBUG_REPORT_2026-01-03_context_menu_crash.md for full analysis

## [1.1.5] - 2026-01-03

### Added
- **Option-key modifier for drag operations**: Hold Option to copy instead of move
  - Same playlist: Option+drag duplicates items
  - Cross playlist: Option+drag copies items (leaves source unchanged)
  - Default behavior (no modifier) moves items

## [1.1.4] - 2026-01-02

### Fixed
- **Cross-playlist drag support**: Drag data now captures file paths at drag start - if active playlist changes mid-drag (e.g., spring-loaded folder preview), items are correctly moved to the new playlist (inserted and removed from source)
- **Cross-playlist drag with cloud files**: Now correctly handles non-local paths (mac-volume://, mixcloud://, etc.) by passing foobar2000 native paths directly
- **Multi-item drag not working**: Clicking on an already-selected item in a multi-selection no longer reduces selection to single item - all selected items are now dragged together
- **Folder drop file ordering**: Files from dropped folders are now sorted by path before inserting, ensuring correct track order
- **Focus not set on dropped items**: Focus ring now moves to first inserted item after external file drop
- **Delete focus behavior**: Cursor now moves to next item after delete (or previous if at end)
- **Focus ring appearing during drag**: No longer shows focus outline on random items while dragging
- **Focus ring appearing after drag**: Suppressed for 100ms after drag operation ends
- **Drop indicator jumping erratically**: Uses pure distance-based positioning at album boundaries
- **Items misplaced after drag to padding area**: Dragging to end-of-album padding now correctly places items at end instead of beginning
- **UI blink when deleting items**: Disabled Core Animation during playlist rebuild

### Technical
- Drag pasteboard now includes dictionary with sourcePlaylist, indices, and paths (Plorg updated for compatibility)

## [1.1.3] - 2025-12-30

### Fixed
- **Delete tracks not working**: Delete key now correctly removes selected tracks
- **Drag and drop reordering not working**: Internal track reordering now works properly
- **External file drop not working**: Dropping files from Finder now inserts at correct position

### Technical
- Sparse model stores playlist indices directly in selection, not row indices
- Removed dead node-based code paths that were silently failing

## [1.1.2] - 2025-12-29

### Fixed
- **Excessive spacing in style 4 (header under album art)**: Reduced gap between album groups by half

## [1.1.1] - 2025-12-29

### Fixed
- **Album art blinking during rapid scrolling**: Cache eviction no longer causes placeholder flicker

### Changed
- Increased album art cache from 200 to 500 images
- Batch image load completions with 50ms delay for smoother redraw

## [1.1.0] - 2025-12-28

### Added
- **Header Display Styles**: Four configurable header display modes
  - "Above tracks" (default) - Header row appears above track rows
  - "Album art aligned" - Header text aligned with album art left edge
  - "Inline" - Header row with album art starting at same Y position
  - "Under album art" - No header row, text drawn below album art
- **Subgroup Support**: Display disc numbers (Disc 1, Disc 2, etc.) within album groups
  - Configurable subgroup pattern (e.g., `[Disc %discnumber%]`)
  - "Show First Subgroup Header" option
  - "Hide subgroups if only one in album" option
- **Now Playing Highlight**: Optional yellow shading for currently playing track
- **Dim Parentheses Text**: Option to render text in `()` and `[]` with dimmed color
- **Preferences UI**: Reorganized into two sections
  - Grouping Settings (Preset, Header Pattern, Subgroup Pattern, Show First Subgroup, Hide Single Subgroup)
  - Display Settings (Header Display, Album Art Size, Now Playing Shading, Dim Parentheses)

### Fixed
- **Hidden tracks at end of multi-disc albums**: Tracks at the end of albums with disc subgroups were incorrectly classified as padding rows and not rendered
- **Subgroup detection showing disc headers mid-album**: Albums with inconsistent discnumber metadata no longer show spurious headers
- **Settings change losing scroll position**: Uses synchronous detection when scroll position exists
- **Extra padding for multi-subgroup albums**: Padding formula now subtracts subgroup count
- Header text now vertically centered in header rows (was bottom-aligned)
- Album art column no longer clips header text

### Changed
- **Performance**: O(1) caching for subgroup row lookups (was O(S) per lookup)
- **Performance**: Debounced text field changes (0.5s delay) to avoid rebuild on every keystroke
- **Performance**: Lightweight redraw for visual-only settings (Dim Parentheses, Now Playing Shading)
- Refactored subgroup detection into unified SubgroupDetector helper struct
- Install script clears macOS extended attributes to help invalidate dyld cache

## [1.0.0] - 2025-12-22

### Initial Release
- Album grouping with cover art display
- Virtual scrolling for large playlists
- Keyboard navigation (arrows, page up/down, home/end)
- Selection sync with foobar2000 playlist manager
- Drag & drop track reordering
- Configurable album art size
- Click on album art to select all tracks in group
- Right-click context menu support
