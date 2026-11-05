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

Optional yellow shading highlights the currently playing track, making it easy to spot in large playlists.

<!-- Screenshot: Now playing highlight example -->

### Subgroup Support

Display disc numbers as subgroups within album groups - perfect for multi-disc albums.

<!-- Screenshot: Multi-disc album with subgroups -->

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

Access settings via **Preferences > Display > SimPlaylist**

<!-- Screenshot: Settings panel -->
![SimPlaylist Settings](images/simplaylist-settings.png)

### Available Settings

| Setting | Description | Default |
|---------|-------------|---------|
| Album Art Size | Size of album artwork in pixels | 80 |
| Header Display | Header style (Above/Aligned/Inline/Under art) | Above tracks |
| Album Spacing | Inline only: empty rows between albums (Close/One row/Two rows) | One row |
| Highlight Now Playing | Show yellow highlight on playing track | Off |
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

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_simplaylist_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_simplaylist_mac/README.md)
