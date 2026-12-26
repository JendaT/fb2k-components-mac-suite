# Changelog

All notable changes to SimPlaylist will be documented in this file.

## [Unreleased]

### Added
- **Search element (`jl_search`)**: A search field over an embedded Browser; typing shows match counts per source, Return shows the results in the Browser.
- **Browsing and Search card**: Preferences > Behavior turns Browsing on or off, picks the search engine (SimPlaylist's own faster index by default, or foobar2000's) and copies the Search, Browser and Now Playing panel lines.
- **Turn On prompt**: Return in the search field with Browsing off explains what Browsing adds and offers to turn it on.
- **Cmd+F**: Finds in the panel's playlist: matches are highlighted with "n of m", Return or Cmd+G goes to the next, Esc selects the current one. Replaces foobar2000's search dialog, which stays in its menu.
- **Cmd+Shift+F**: Goes to the window's search field, asking JL Shell for its Browser page if needed; otherwise runs foobar2000's search.
- **Search view style**: The Browser in the search view can have its own display style, set by List/Rows/Grid icons in the search strip, the Display Style menu or Preferences; it follows Playlists' style until changed.
- **Linked playlist style**: Playlists that Playlist Organizer links to Traktor or TIDAL get their own display style (Rows by default), set from the Display Style menu or Preferences; takes effect once Playlist Organizer marks linked playlists.
- **File Info panel (`jl_fileinfo`)**: Every tag, the technical details and the location of the selected track, or the playing one when nothing is selected; copy any value, Show in Finder. Add it to any layout with Preferences' **Copy File Info Panel Line**.
- **Album and artist links**: With Browsing on and a Search panel in the layout, a click on an Artist or Album text shows that artist or album in the Browser; a double-click still plays.
- **Go to Album, Go to Artist**: First in the track menu, in Grid too, for the track you clicked.
- **Rows columns**: Rows shows columns of your choice right of the title and artist; Duration alone until you change them.
- **Columns page**: Preferences has List's columns, Rows' columns and your custom columns on one page; check, drag to reorder, set Rows' widths.
- **Edit tags in the list**: Click the text of the only selected track in List or Rows to change its tag; Return or a click elsewhere saves, Esc cancels.
- **Link clicks**: Preferences > Behavior chooses whether a click on a linked tag opens it or edits the tag; Option-click does the other.
- **Date, genre and BPM links**: A click shows that year, genre or whole-number BPM in the Browser; also in the track menu under Go to.
- **Genre column**: In List's and Rows' columns, off by default.
- **Search by genre and BPM**: Type genre:house, bpm:128 or bpm:125-130 in the search field.
- **Track radio**: Right-click a track of a source that has radio (TIDAL) for "TIDAL Track Radio": similar tracks in the Browser.
- **Radio style**: Radios get their own display style (Rows by default), set from the search strip's icons, the Display Style menu or Preferences; one saved with **Save as Playlist** keeps it.
- **Album and artist links of TIDAL tracks**: Go to TIDAL while signed in, and to your library otherwise; the track menu has both.
- **Source list by keyboard**: Down and Up in the search field go through the sources and on to the tracks, Tab goes straight to them, and Up on the Browser's first track returns to the field.
- **Switch sources by keyboard**: With several sources, Right and Left at the end of the search text choose the one Return shows, in the results jump between them, and in the Browser (List and Rows) show the other one's results.
- **SimPlaylist Preferences in the search view**: Right-click the search field's bar, the source lines or the Browser's title bar.
- **Back in the Browser**: A button in its title bar, or Cmd+[, brings back what the Browser showed before, up to 20 steps.
- **Note rows**: Your own notes between the tracks in List and Rows, in six styles; a sticky note can be resized, collapsed and laid over a track; right-click a track, then Add Note.
- **Suite popover**: The download button beside "?" installs or updates the suite's other components.

### Changed
- **Search source**: A new search starts at the first source again; the chosen source is drawn stronger, and a click on its line shows its results.
- **Save as Playlist**: The Browser's and Now Playing's Save button says what it does.
- **Browsing**: Can be turned on again; role panels offer Turn On, which opens Preferences.
- **Show in Browser**: Offered, and Option+Return shows, only while a Browser panel is visible; otherwise Option+Return beeps.
- **Panel lines**: A (?) explains the Search, Browser, Now Playing and File Info panels and how to add one.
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
- **Search settings**: The search mode and Split Local Results (Test) are also in Preferences, and the strip's menu opens anywhere on the strip.
- **Behavior page**: Playback, library, Finder and search settings moved from SimPlaylist's page to their own page.
- **Custom Columns**: A name or pattern is saved when you leave its field, not only on Return.

### Fixed
- **Key column**: Shows the key of MP3 and AIFF files too, which was missing; saved Key columns are updated.
- **Search duplicates**: A track whose path reaches the library and a playlist in two Unicode forms (as SMB shares list accented names) shows once.
- **Signing in while searching**: When a search finds its source signed out, signing in runs it again without typing.
- **Sign In and Set Up buttons**: Not shown for a search source that has no settings to open.
- **Column resizing**: In JL Shell, the divider right of the column that fills the width (usually Title) can be dragged; it resizes the next column.
- **Drag and drop**: Dropping tracks where they already are no longer adds an undo step or clears redo.
- **Delete held down**: Tracks just moved up by a removal are no longer at risk of being removed with it.
- **Cover files**: Something other than a regular file named like a cover is skipped.
- **Find in Rows**: The current match's outline stays whole when a cover loads.
- **Emptied tag field**: Leaving it keeps the tag; only Return removes it.
- **Shift-click after an edit**: Starts at the focused track when removing, sorting or moving tracks put another one where you last clicked.
- **Layout Lines**: The playlist menu is read again each time it opens.
- **Huge covers**: An image over 100 megapixels is skipped, with a line in the console.
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

## [2.0.1] - 2026-12-16

A refined look for List, Rows and Grid, and Glass background adds soft highlights. The new look applies to every panel, with no switch back to 2.0.0's.

### Changed
- **Refined look**: Track titles stand out; artist, album and numbers are dimmer and numbers line up; album colors are softer; covers have rounded corners and a border; album headings use a new font.
- **Selections**: Rounded, adjacent ones join, and grey while the window is in the background.
- **List and Rows**: List headings follow their columns; Rows draws a rule between albums even with headers hidden.
- **Album spacing**: All four List header styles share it and default to Inset, 6 pt above and below each album with a fine divider between continuous album colors; a saved Inline spacing now applies to every header style.
- **Grid**: A pointer under the tile marks the expanded album.
- **Glass background**: Adds a soft sheen to the column header, selections and larger covers; off by default; Reduce transparency in macOS turns off blur and highlights, also while the panel is open.
- **JL Shell hosting**: The shell's backdrop still shows through; with Reduce transparency on, the panel draws its own solid background.
- **Built-in columns**: Shorter headings with the full name on hover, sample rates in kHz (44.1 kHz) and a dash for missing numbers and musical keys; custom columns and sort values are unchanged.
- **Album art aligned headers**: Hovering a cover shows its album's full heading.
- **Cover placeholders**: New colors matching the refined look.

## [2.0.0] - 2026-12-08

Long playlists now open at once at their place, and SimPlaylist gains three display styles, a redesigned Preferences page, header-click sorting, a group pattern and an experimental Try JL Shell card. An updated install looks and plays as before until you choose otherwise in the welcome sheet or Preferences.

### Added
- **Display styles**: List (Classic SimPlaylist, the default), Rows (Experimental: the cover in every row, title over artist) and Grid (Prototype: album tiles that open in place), from a Display Style submenu in the track and column header menus, on empty space in Rows and Grid, or in Preferences; resting on an option previews it in the panel.
- **Welcome sheet**: The first 2.0 launch with a panel showing offers the display style and row size, previewed live; Skip puts them back, it never changes a playlist, and Preferences can show it again.
- **Group pattern**: An optional second pattern decides which tracks form a group while the header pattern still names it, for releases whose tracks carry different album artists; off by default (after PR #26 by Scannou).
- **Column header sort**: Clicking a header sorts the whole playlist by that column, clicking again reverses; ⌘Z undoes it; also in the header's right-click menu.
- **Preset "Album artist - album / cover"**: Shows the album artist, or the track's artist without one, and groups by album and album artist tag, or by album and folder without the tag, so an album crediting different artists stays one group; added once to existing preset lists.
- **Album colors (experimental)**: Optional tint per album group, taken from its cover, even across the album with the cover's own colours glowing around it in List and Rows; in Preferences and the Display Style menu; off by default.
- **Album art store**: Covers seen before come from `simplaylist_layout/art`, up to 1 GiB, so a slow or absent volume doesn't hold them up; Preferences shows its size, with a Clear button.
- **Try JL Shell (experimental)**: Preferences installs JL Shell with Album Art and Playback Controls (one confirmation listing their versions and sizes, one restart that can also switch, untested in the app), switches the window to it and back, and restores your layout file exactly; a drawing shows JL Shell's default layout.
- **JL Shell hosting**: Hosted by JL Shell, or with `jl_host=shell` on its layout line, the list draws no background of its own and Glass background adds no blur, so the shell shows through, and the columns fill the panel's width without changing saved widths.
- **Bound panels**: `jl_bind=guid:{…}` on a layout line shows that playlist whichever is active, with a band naming it; selection, edits, drags and ⌘Z act on it; Preferences' Layout Lines card copies the line; untested in the app.
- **Layout parameters `jl_style` and `jl_chrome`**: `jl_style` (list, rows or grid) fixes one panel's display style; `jl_chrome=none` hides the column header, `minimal` keeps it without the accent tint; untested in the app.
- **Stretch to Fill**: Right-click a column header and choose Stretch “<column>” to Fill to have that column follow the panel's width, sharing the spare width with other stretch columns in proportion; saved with the layout; untested in the app.
- **Status line**: Components that report progress (Intake) show it in a small pill at a playlist's bottom right; a click lists their operations.

### Changed
- **Preferences**: Redesigned as cards in two columns, three or four in a wide window; the Display Style card also holds List's group and column header settings and dims what the chosen style doesn't use; (?) buttons explain patterns, with a link to the Title Formatting Reference, the group pattern and layout lines; the title sits as on foobar2000's own pages.
- **Pattern notes**: The pattern preview always shows; %albumartist%, %albumartists% and %year% get a note on which tag each reads instead of an "Unknown field" warning; a typo warning offers Replace with the right field; untested in the app.
- **Album art memory and loading**: Covers are held at the size they're drawn, about 16x less memory at the default size, under a 128 MB cap instead of 256 MB; up to 8 load at once instead of 4, so a cold scroll in a 10k playlist fills in about a third sooner.
- **Layout cache in files**: Playlists over 500 groups now use the layout cache too, kept as one file per playlist in `simplaylist_layout/` and read only when opening a playlist; 1.6.x's group cache rows are removed from the config database.
- **Drags to other JL components**: Keep their order and exact subsongs; TIDAL drags work as before; untested in the app.
- **Panel resize after a column drag**: A resize that leaves the list's visible width as it was no longer refits the stretch columns; they refit on the next change of that width; untested in the app.
- **Going back to 1.6.x**: 1.6.x shows the same columns and presets and ignores 2.0's styles, group pattern and layout parameters; it groups each playlist again on first open and leaves `simplaylist_layout/` at its size with no Clear button, so delete that folder by hand.
- **TIDAL browser drops**: Tracks keep the order they were dragged in (albums in browser order, a TIDAL playlist in playlist order) instead of being re-sorted by album artist and album; Finder drops sort as before.*

### Fixed

**Opening and scrolling**
- **First open of a long playlist**: Opens at once at its saved position, or on the focused track if it has none, with its albums in place around you, where it used to stall for seconds, start flat or draw at the old playlist's offset; until the rest is read, albums further away have blank headers and the scrollbar is an estimate.
- **Playlists not opened yet**: After launch, each playlist with no saved layout gets one in the background, one at a time, pausing while you open, scroll or start playback, so its first open shows every album at once; untested in the app by hand.
- **Switching back to a playlist**: One unchanged since it was last shown opens without reading its tracks again, and one changed while another was briefly active is read again when it's back; untested in the app by hand.
- **Scroll positions**: Kept per playlist by identity, so a rename keeps it and a new playlist with an old name doesn't inherit one; removing, creating or moving tabs no longer loses or swaps positions, and an ungrouped playlist filled while open keeps its position (untested in the app).
- **Focus Playing Now**: Centers the playing track in a large or not yet opened playlist instead of jumping back or drifting once albums load; scrolling during a first load keeps your place.
- **Hide subgroups if only one in album**: Albums keep their disc headers once a large playlist finishes loading, and switching to a playlist no longer redoes its layout every time.
- **While a long list finishes opening**: A click, double-click or drop acts on the track under the mouse, a press no longer starts a drag as rows move, and a scrollbar drag no longer jumps under the mouse; untested in the app by hand.

**Album art**
- **Album art loading**: Covers in view load first, ones scrolled past don't start and the next screen loads ahead; covers show during a knob drag and in every panel, decode to the exact pixels they're drawn at, and one that lands redraws only the art column, or shows when a hidden panel comes back.
- **Album art on a volume that isn't ready**: A failed cover tries again after a minute, and a volume mounting retries every missing one, instead of staying blank until a restart.
- **Album art after a tag edit**: A changed cover updates in the session, a volume mounting included, and one taken out of the tags stays until the second launch after.
- **Album art files**: A cover file cut short, unreadable or over 128 MiB gives way to the next name and then the embedded cover instead of marking the track as having no art; covers named after a tag with dots (`...And Justice for All`) or in a folder with `%` in its name are found.

**Columns and settings**
- **Custom columns**: A column named "Track no" survives a restart; visible columns follow rename, pattern and alignment edits at once and after a restart; two columns with the same name toggle separately.
- **Stored columns and presets**: A column from a disabled component returns at its old position and width; fields from a newer version survive a save; a column or preset list that can't be read is copied aside (`.corrupt`) and can't overwrite the saved layout or swap in the defaults.
- **Column fit and horizontal scrollbar**: Adding, removing or reordering a column, or changing the group column width, fits stretch columns at once; stretch columns no longer leave a permanent horizontal scrollbar, and a list shorter than the panel takes back the room a hiding scrollbar leaves (untested in the app).
- **Column header**: The last column a panel shows can't be removed; scrolled sideways, headers stay labelled and clickable to the panel's edge, the group column's divider moves with the content, and the resize cursor shows only on dividers.
- **Multiple panels**: Column edits and group column width changes, by header drag or Ctrl+scroll, reach the other panels when the gesture ends instead of being overwritten by their next save.
- **Layout settings**: Album Art Size previews live during a drag; it, Display Size, Header Style, spacing and Hide subgroups if only one in album apply without detecting groups again, the first four keeping the first visible track in place.
- **Queue column**: Switching playlists no longer shows the previous playlist's queue positions on the new one.

**Editing, keys and drag and drop**
- **Edits and tag updates**: Edits that arrive together, a track replaced in place and a tag edit each refresh the list once; on a long playlist only the albums around a change are read again and the track at the top stays put; one track added or retagged at 50,000 tracks costs about 2-4 ms on the main thread instead of 8.5-15 ms; untested in the app by hand.
- **Mouse and keys**: Ctrl+click opens the context menu on tracks and the column menu on the header; forward delete and keypad Enter work; holding Return, Space or Q fires once; Cmd+Z, Cmd+Shift+Z and Cmd+F act on the list only while it has focus; clicks and arrow keys set foobar2000's focused track, so Enter plays the track you clicked.
- **Ctrl+scroll partway through a trackpad scroll**: No longer turns the rest of it, momentum included, into a group column resize; untested in the app.
- **Moving tracks by drag**: Tracks go into the destination before leaving the source, so a failed import can no longer lose them; exact tracks and order are kept, and if the source changed during the drag they are copied, not moved.
- **Drops**: Several dropped folders stay together, in name order, each sorted on its own; files land in the playlist they were dropped on even if tabs move, and nothing goes in if it was removed or locked meanwhile; they go where the list is when the import finishes, with focus on the first added track (untested in the app).
- **Dragging to Finder**: Starting a drag no longer checks each file over the network, so a share that isn't answering can't stall it; a gone or unreadable track stays in the drag for Finder to report; one on a volume that moved goes by its old path only if the file there has its size and date; untested in Finder.
- **Finder-open override**: Runs at most once per replacement whatever the number of panels, does nothing if the playlist changed since, leaves a locked playlist's replacement alone instead of adding the tracks twice, and isn't set off by undo or redo; untested with a real Finder open.

**Quit and stability**
- **Quit**: Album art, group detection and row decoration stop at quit, with a wait of up to 1 s that ends once they have, instead of calling into foobar2000 while it shuts down, which could crash it; group detection also stops when a panel closes.

\* Prepared as 1.6.2, which was never published.

## [1.6.2] - prepared 2026-11-05, never published (ships in 2.0.0)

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
