# SimPlaylist

A streamlined playlist view with album grouping and cover art display for foobar2000 macOS.

## Features

### Album Grouping with Cover Art

SimPlaylist automatically groups tracks by album and displays album artwork alongside your music. Click on album art to select all tracks in that album.

<!-- Screenshot: Overview showing album groups with artwork -->
![SimPlaylist Overview](images/simplaylist-overview.png)

### Header Display Styles

Four configurable header display modes to match your preference:

| Style | Description |
|-------|-------------|
| **Above tracks** | Header row appears above track rows with separator line |
| **Album art aligned** | Header text starts at left edge, aligned with album art |
| **Inline** | Header is the album's first row, beside the top of the album art, no separator line |
| **Under album art** | Header text is drawn in the art column, below the album art |

With **Inline**, **Album Spacing** (Close / One row / Two rows) replaces Group Header Spacing. The spacing follows whichever ends lower, the tracks or the album art, so every album is separated by the same gap. The art is sized to whole rows for this, within half a row of the Album Art Size setting.

<!-- Screenshot: Comparison of header styles -->

### Now Playing Highlight

Yellow shading highlights the currently playing track, making it easy to spot in large playlists. On by default; turn it off with **Highlight now playing row** under **Track Lines** in Preferences.

<!-- Screenshot: Now playing highlight example -->

### Subgroup Support

Display disc numbers as subgroups within album groups - perfect for multi-disc albums.

<!-- Screenshot: Multi-disc album with subgroups -->

### Group Pattern

A new group starts wherever the group header pattern gives a different text from the track before. A compilation whose tracks carry different Album Artist tags therefore splits into several groups under the default preset's header, `[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]`.

The right fix is correct tags: give every track of the release the same Album Artist (for example "Various Artists") and it shows as one album here, in the library and in other components. When you can't change the tags, tick **Use different pattern for the group** under **Grouping** in Preferences. The header pattern then only names the group, from its first track, and the group pattern decides which tracks form a group: neighbouring tracks that give the same text there stay together. Ticking it with an empty field fills in `['['%date%']' ][%album%]`.

- Off by default. Clearing the field turns it off; unticking keeps the text for next time.
- Only neighbouring tracks can form a group, so the playlist's order still matters.
- A group pattern without the artist also joins neighbouring albums that share a title and year.
- It works the same in List, Rows and Grid: Grid shows one tile per group.

The idea and the default pattern come from PR #26 by Scannou.

### Sort by Clicking a Column Header

Click a column header to sort the whole playlist by that column; click it again to reverse the order. A small chevron in the header shows the column and the direction. **Cmd+Z** undoes the sort. The header's right-click menu offers the same as **Sort Ascending by “Column”** and **Sort Descending by “Column”**, and **Undo Sort** after a sort that changed the order, until tracks are added, removed or moved in that playlist or the panel shows another one; a tag edit leaves it.

- Tracks with equal values keep their order, in both directions. Duration sorts by length in seconds, so an hour-long track comes after a ten-minute one.
- The Playing, Queue # and Item index columns, and custom columns whose pattern uses `%list_index%` or `%list_total%`, can't sort: a click there beeps and changes nothing. So does a click on a playlist locked against reordering.
- The sort reads the tags in the background, so a long playlist doesn't stall the window. If the playlist changes before the sort is ready, the sort is dropped and the console says so.
- Sorting a grouped playlist by a track field such as Title splits the albums: most groups then hold one track, as in foobar2000's own grouped views. Cmd+Z brings the albums back.
- A panel bound to a playlist (a `jl_bind` layout line) sorts its own playlist.
- Rows and Grid have no column header, so they have no click sort; the track menu's **Sort** submenu still works there.
- The hidden **Library Viewer Selection** playlist keeps a header sort only until the next library click refills it.

### Virtual Scrolling

Efficiently handles playlists of any size with smooth scrolling performance.

### Keyboard Navigation

Keyboard support (hold Shift with the movement keys to extend the selection). The context and column menus need the mouse or Ctrl+click:
- **Arrow keys** - Move between tracks
- **Page Up/Down** - Move the focus by a page
- **Home/End** - Jump to the first/last track
- **Return/keypad Enter** - Play the focused track
- **Space** - Toggle play/pause
- **Delete/Backspace/Forward Delete** - Remove the selected tracks
- **Q** - Add the selected tracks to the playback queue
- **Cmd+A** - Select all
- **Cmd+Z / Cmd+Shift+Z** - Undo / redo playlist changes
- **Cmd+F** - foobar2000's search
- **Ctrl+scroll** - Resize the album art column
- **Ctrl+click** - Same as a right-click: the context menu on a track, the column menu on the header

### Drag & Drop Reordering

Reorder tracks within the playlist using drag and drop.

### Context Menu

Right-click or Ctrl+click for the standard foobar2000 context menu with all playback and metadata options, plus Remove, Sort, Reload Info and Focus Playing Now.

### Keep Playback in Its Playlist

Stops library browsing from changing what plays next. Enabled by default; toggle under **Preferences > Display > SimPlaylist > Behavior**.

**The problem it solves:** foobar2000 tracks two playlists independently — the *active* playlist (the one displayed) and the *playing* playlist (the one playback continues in when the current track ends). On the Mac, browsing the media library with ReFacets silently redirects the playing playlist to a hidden playlist that mirrors your library selection. The track you're listening to keeps playing, but the moment it ends, playback jumps to the first browsed track and abandons your playlist. No native foobar2000 setting prevents this.

**What SimPlaylist does:** there is no notification when the redirect happens, but it is detectable — foobar2000 still knows which playlist the current track is actually playing from. SimPlaylist watches for the mismatch and immediately points playback continuation back at that playlist. You can browse ReFacets freely while listening; what plays next never changes.

Notes:
- Deliberately starting playback from ReFacets (double-click) works as before — that is a real playback start, not a redirect, so the guard stays out of the way.
- The playback queue is unaffected either way; queued tracks always play first.
- Every restore is logged to the foobar2000 console (`View > Console`), so you can verify the guard is working.

### Sort Library Selection

Keeps the albums you browse in your own order, for example by release date. On by default; toggle **Sort library selection by** under **Preferences > Display > SimPlaylist > Behavior**.

Clicking an artist (or anything else) in ReFacets refills the hidden **Library Viewer Selection** playlist in ReFacets' own order, albums A–Z by title, and ReFacets has no setting to change that. A sort from the right-click Sort menu lasts only until the next click. With this option on, SimPlaylist re-sorts that playlist by your pattern every time its contents change. The default pattern, `%album artist% - %date% - %album% - %discnumber% - %tracknumber%`, lists each artist's albums oldest first. Other playlists are never touched.

To see the selection in SimPlaylist on a single click, turn on **Enabled** and **Activate** under **Preferences > Advanced > Library Selection Playlist** (thanks @Scannou, #53).

## Configuration

Access settings via **Preferences > Display > SimPlaylist**. The page is two columns of cards, scrolling vertically; the **(?)** buttons explain the pattern syntax (with a link to the Title Formatting Reference on the foobar2000 wiki), the group pattern, Keep playback in its playlist, how to try a layout line and Try JL Shell. Opening the page changes nothing: a setting is saved only when you change it.

<!-- Screenshot: Settings panel -->
![SimPlaylist Settings](images/simplaylist-settings.png)

| Card | What it holds |
|------|---------------|
| **Grouping** | The preset, the group header pattern with a preview of the focused track, the group pattern (see Group Pattern above), the subgroup pattern, and the subgroup checkboxes |
| **Headers and Groups** | How List shows a group header and the spacing around it, the album duration in the header, and the column header's size and accent |
| **Album Art** | The art size, and the size of the local cover cache with a Clear button |
| **Display Style** | List, Rows or Grid with their options, Glass background, Album colors (experimental), and **Welcome Sheet…** to show the welcome sheet again |
| **Track Lines** | Row size, the now playing highlight, dimmed text in parentheses and brackets, and how the Queue # column shows a position |
| **Behavior** | Playback (the double-click queue rule, Keep playback in its playlist), Library (Sort library selection by), Finder (open and drag behaviour) and a troubleshooting switch |
| **Layout Lines** | Copies a layout line for a panel that always shows the playlist you choose |
| **Try JL Shell** | Experimental: see Try JL Shell below |

Custom columns have their own page, **Custom Columns**, beside it.

### Available Settings

| Setting | Description | Default |
|---------|-------------|---------|
| Album Art Size | Size of album artwork in pixels, 40 to 300 | 64 |
| Header Display | Header style (Above/Aligned/Inline/Under art) | Above tracks |
| Album Spacing | Inline only: empty rows between albums (Close/One row/Two rows) | One row |
| Use different pattern for the group | A second pattern decides which tracks form a group | Off |
| Highlight now playing row | Show yellow highlight on playing track | On |
| Album colors (experimental) | Tint each album group with a color from its cover (List and Rows: the group's rows, evenly, with the cover's own colors glowing around the cover; Grid: the open album's tracks, strongest at the top). Needs album art shown; turning it on reloads the covers once. Also in the Display Style menu | Off |
| Keep playback in its playlist | Prevent library browsing (ReFacets) from changing what plays next | On |
| Sort library selection by | Re-sort the ReFacets selection by a pattern each time it changes | On |

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the playlist, and click **Apply**:
- `simplaylist` (recommended)
- `SimPlaylist`
- `foo_jl_simplaylist`

Example layout:
```
splitter horizontal
  simplaylist
  albumart_ext
```

## Try JL Shell (Experimental)

JL Shell is a full-window layout from this suite with SimPlaylist at its centre: a sidebar, pages, an inspector and a transport bar. It is an early test version and may change or break. The **Try JL Shell** card at the bottom of SimPlaylist's Preferences page installs it and switches the window to it and back. A small drawing on the card shows JL Shell's default layout; click it for a larger version with the panels named, where panels whose components aren't installed are dashed, as the shell leaves them out.

- **Install** downloads the latest releases of JL Shell and of the two suite components its default layout uses, Album Art and Playback Controls, from the suite's GitHub releases. One confirmation lists them in a small table with their versions and sizes (hover a row for its release); any already installed and new enough is skipped, and an older one is updated. Each is checked against its checksum and signature and installed in turn, then foobar2000 asks once to restart. That question can also switch the window to JL Shell with the same restart (**Switch and Restart**, or **Restart Only** to just load the components), saving your layout first as Switch does; afterwards the card says what was installed, or which component foobar2000 did not load. Nothing is downloaded until you click, and only GitHub is contacted. If it fails, download the `.fb2k-component` files from the releases page and add them in **Preferences > Components**.
- **Switch to JL Shell…** saves your layout file, `UI-Layout.txt`, byte for byte as `simplaylist_shell/UI-Layout.saved.txt` in the foobar2000 profile folder, replaces it with a one-line layout that holds JL Shell alone, and restarts foobar2000. Playback stops. JL Shell's own page, **Preferences > Display > JL Shell**, sets its layout and panels.
- **Back to My Layout…** puts the saved file back exactly as it was (or removes `UI-Layout.txt` if there was none before the switch) and restarts. If the JL Shell layout was edited since the switch, that version is kept as `simplaylist_shell/UI-Layout.shell-edited.txt` first.
- If you changed your own layout after an earlier trial, the card says so and offers **Back to My Layout…**, and **Switch to JL Shell…** while JL Shell is loaded (the install's restart question offers the switch there too); neither overwrites a layout without keeping it (a Switch keeps the older saved copy as `UI-Layout.saved.previous.txt`, a Back keeps your current layout as `UI-Layout.shell-edited.txt`).
- If the saved copy doesn't match its checksum, the card restores nothing and shows the file in Finder instead.

foobar2000 has no command to change the layout of a running window, so every switch is the layout file plus a restart.

**Going back by hand.** If foobar2000 doesn't start with JL Shell, or the card isn't reachable:
1. Quit foobar2000.
2. In the profile folder, copy `simplaylist_shell/UI-Layout.saved.txt` over `UI-Layout.txt`. If there was no `UI-Layout.txt` before the switch, delete `UI-Layout.txt` instead; the card's text says which.
3. Delete `simplaylist_shell/state.txt`, the trial's record, so the card knows the trial is over.

The card's (?), the Switch confirmation and the card itself while JL Shell is in use show these steps with your profile folder's paths. Until a JL Shell release exists, the download is untested in the app.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_simplaylist_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_simplaylist_mac/README.md)
