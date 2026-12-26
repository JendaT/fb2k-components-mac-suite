# SimPlaylist

A streamlined playlist view with album grouping and cover art display for foobar2000 macOS.

## Features

### Album Grouping with Cover Art

SimPlaylist automatically groups tracks by album and displays album artwork alongside your music. Click on album art to select all tracks in that album.

<!-- Screenshot: Overview showing album groups with artwork -->
![SimPlaylist Overview](images/simplaylist-overview.png)

### Display Styles

Three ways to show a playlist:

| Style | What it shows |
|-------|---------------|
| **List (Classic SimPlaylist)** | The default: your columns, with the album art and a group header in one of four header styles (below) |
| **Rows (Experimental)** | Taller rows with the album cover in each, title over artist and columns of your choice on the right, the duration unless you change them; with or without group headers |
| **Grid (Prototype)** | One tile per album, small, medium or large. A click opens the album's tracks under its row of tiles, a double-click plays it from its first track |

Choose a style from the **Display Style** submenu of the track menu or the column header menu. Rows and Grid have no column header, so there a right-click on empty space opens the same menu. Resting on an option previews it in the panel around the right-clicked track; leaving the menu puts the panel back. The **Display Style** card in Preferences holds the same choices, and the welcome sheet offers them on the first launch of 2.0.

The style applies to every panel except one whose layout line sets `jl_style` (see Layout Parameters); that panel's menu says **Set by the layout**.

In Grid, Left and Right move to the previous or next album, Up and Down a row of tiles up or down (through the open album's tracks one at a time), Cmd+Down opens the focused album and Cmd+Up or Escape closes it. Rows uses List's keys.

### Refined appearance and Glass

Refined is the standard appearance in List, Rows and Grid. Track titles stand out from artist credits and technical details. Adjacent selected tracks share one rounded outline. Album colors stay strongest near the artwork in List and Rows.

In **Preferences → Display → SimPlaylist → Display Style**, turn on **Glass background** for a translucent panel with a soft highlight across the selection and column header. Larger List covers and large Grid tiles also catch a little light in the upper corner. Rows thumbnails and smaller Grid tiles stay free of reflections. Glass and **Album colors** work independently.

JL Shell supplies its own backdrop. Glass adds the same highlights there without adding another blur. With **Reduce transparency** enabled in macOS, the panel becomes opaque and the highlights turn off. Your Glass preference is retained.

In narrow columns, built-in headings shorten to fit. Hover over a heading to see its full name. Built-in sample rates use kHz and preserve the original precision and bit depth. Missing numeric values and musical keys display a dash. Custom columns retain their own formatting.

### Welcome Sheet

The first time foobar2000 starts with SimPlaylist 2 and a SimPlaylist panel showing, a sheet over that window offers the look: **Style** (List, Rows or Grid) and **Row size** (Compact, Normal, Large), or **Tile size** with Grid. Your playlists show each choice as you pick it.

- **Done** (Return) keeps the choice; **Skip** (Escape) puts everything back as it was.
- The sheet never changes a playlist. A panel whose layout line sets `jl_style` keeps its own style.
- It shows once. If you quit while it is up, it shows again at the next launch.
- **Welcome Sheet…** in the Display Style card of Preferences shows it again.

### Header Display Styles (List)

In List, a group's header shows in one of four ways (**Header display** in the Display Style card):

| Style | Description |
|-------|-------------|
| **Above tracks** | Header row appears above track rows with separator line |
| **Album art aligned** | Header text starts at left edge, aligned with album art |
| **Inline** | The album title sits beside the top of the cover, in a single track-height row |
| **Under album art** | The caption wraps below the cover. Hover over the artwork for the full name and optional duration |

**Album spacing** applies to all four List headers. The default **Inset** adds 6 pt above and below each album. A fine line separates albums and the background colors meet at that line. **Close** removes the extra space. **One row** and **Two rows** leave an untinted gap below the tracks, cover and caption. SimPlaylist keeps your saved Inline spacing choice when you switch headers.

For **Above tracks** and **Album art aligned**, **Group header spacing** also adjusts the height of the title row independently.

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

### Columns

Right-click the column header to show or hide columns: built-in ones, ones other components provide, and your own from the **Custom Columns** page. **Stretch “Column” to Fill** in the same menu makes that column follow the panel's width, sharing the spare width with any other stretched column in proportion to their widths; the choice is saved with the columns. Stretch to Fill is untested in the app.

Rows has columns of its own, to the right of the title and artist. Choose them in **Preferences > Display > SimPlaylist > Columns**, which holds three cards:

- **Custom Columns** - Your own columns, for List and Rows alike
- **List Columns** - The same choice and order as the column header's menu
- **Rows Columns** - Which columns Rows shows, their order and their widths in points

Check a column to show it and drag a shown one to move it. List keeps at least one column; Rows can show none. Duration alone is as wide as its text; with any other choice each column keeps its width, so values line up from row to row. In a narrow panel Rows leaves out columns from the left, so the title keeps its room. The Columns page and Rows' columns have been tested only in a separate test copy of foobar2000.

### Edit Tags in the List

In List and Rows, click the text of a track that is already the only one selected. A moment later, once a second click can no longer make it a double-click, a field opens over that text with the tag as the file has it. A double-click still plays. Grid has no editing.

- **Return** saves, and so does leaving the field: a click elsewhere or another panel taking the focus. **Esc** closes it without saving.
- An unchanged text isn't written. **Return** on an emptied field removes the tag; leaving an emptied field keeps it. A tag with several values shows them with `; ` between them, and they are split there again. In Genre a `;` always separates two genres, so a second one is added by typing it after a `;`.
- A grey text in an empty field is what the list shows without a tag, such as the file's name for a missing title. It isn't saved.
- **Editable** - Artist, Album, Title, Date, Genre, Track number, BPM and Key, and custom columns that show one tag and nothing else, such as `%composer%`. In Rows also the title and the artist under it. A missing tag can be added where the cell shows `?` or `–`, in a custom column only for Genre, Comment, Composer, Publisher, Label, Remixer and Mood, as any other name could be a component's field; Rows leaves missing values blank, and a click in the column's empty place opens the field.
- **Key** - Shown and changed under the name the file has: `INITIAL KEY` (MP3, AIFF and WAV) or `INITIALKEY` (FLAC and M4A). A file with both shows `INITIAL KEY`.
- **Not editable** - Calculated and technical columns, columns other components provide, streams, files inside archives, cue sheets, files with several tracks inside, and files that can't be written.
- One track at a time. The track number's total has a tag of its own, so `4/12` is refused with a beep unless the tag already has that form.
- There is no undo for a saved tag: Cmd+Z in the field takes back typing only, and in the list it undoes changes of the playlist.
- If another program has changed the tag since the field opened, nothing is written, and a message shows the file's value and yours.
- Another playlist, a change that moves or removes the track, other columns, another style or row size, a hidden panel and quitting close the field without saving. Another app coming to the front leaves it open.

Where a text is a link (see "Go to an album, artist, year, genre or BPM" under Search), a click opens the link and **Option-click** edits the tag. **Click on a linked tag** under **Preferences > Display > SimPlaylist > Behavior** swaps the two; those texts are then no longer underlined under the mouse. Tag editing is untested in the app.

### Notes in a Playlist

In List and Rows you can put your own notes between the tracks, for example why two tracks follow each other. Right-click a track and choose **Add Note > Above This Track...**, **Over This Track...**, **Above This Album...** or **At End of Playlist...**. A note above an album's first track stands between the album's header and the track; one above the album stands above the header.

- **Styles** - Plain, Sticky Note, Heading, Highlight, Important and Quiet, chosen in the dialog or in the note's own menu.
- **Sticky notes** - Two lines high at first. Drag the folded corner to resize one, and click the minus to collapse it to one line; a click on a collapsed note opens it again. **Default Size** in its menu undoes the resizing.
- **Over a track** - A sticky note can lie over its track instead of between two, at the right of the list and over the rows below. Collapsed, it is a small tag in the track's row. **Over the Track** in its menu turns this on and off.
- **Change it** - Double-click a note to edit it. Right-click it for its style, Move Up, Move Down and Delete Note. Moving takes a note past one track, note or album header at a time. Deleting a note, or any other change of one, can't be undone with Cmd+Z.
- **One line** - A longer note is cut at the panel's edge, and a sticky note after its last line; the tooltip and the dialog show all of it. In the dialog, Return saves and Option+Return starts a new line. A note holds up to 2,000 characters, a playlist up to 500 notes.
- **A note stays above its track** - Sorting the playlist or moving the track takes the note along. Tracks dropped at a note go above it. A note at the end stays at the end. When its track is removed, it stays where it was.
- **A warning sign before the text** - The tracks next to the note are gone and others took their place, so its position is only its old number. Move or edit the note to clear the sign.
- Notes aren't tracks: they can't be selected, played, dragged or searched, and they aren't copied with tracks to another playlist. They are stored with the playlist in foobar2000, and nothing is written to your music files.
- Grid shows no notes but keeps them. The Browser and Now Playing take none.

Notes are untested in the app.

### Status Line

Components that report progress, such as Intake, show one line of status in a small pill at the bottom right of a playlist panel; a click on it lists their operations. With no such component installed, nothing changes.

### Virtual Scrolling

Efficiently handles playlists of any size with smooth scrolling performance.

### Keyboard Navigation

Keyboard support (hold Shift with the movement keys to extend the selection). The context and column menus need the mouse or Ctrl+click:
- **Arrow keys** - Move between tracks
- **Page Up/Down** - Move the focus by a page
- **Home/End** - Jump to the first/last track
- **Return/keypad Enter** - Play the focused track
- **Space** - Toggle play/pause
- **Delete/Backspace/Forward Delete** - Remove the selected tracks; in the Browser, with Browsing on, nothing is removed (see Search)
- **Q** - Add the selected tracks to the playback queue
- **Cmd+A** - Select all
- **Cmd+Z / Cmd+Shift+Z** - Undo / redo playlist changes
- **Cmd+F** - Find in the playlist: matches are highlighted with "n of m"; Return or Cmd+G goes to the next, Shift+Return or Cmd+Shift+G to the previous, Esc selects the current match. Nothing is hidden. foobar2000's search dialog stays in its menu
- **Cmd+Shift+F** - Go to the window's search field (`jl_search`), or JL Shell's Browser page; with neither, foobar2000's search
- **Ctrl+scroll** - Resize the album art column
- **Ctrl+click** - Same as a right-click: the context menu on a track, the column menu on the header

Grid has its own arrow keys; see Display Styles.

### Drag & Drop Reordering

Reorder tracks within the playlist using drag and drop.

### Context Menu

Right-click or Ctrl+click for the standard foobar2000 context menu with all playback and metadata options, plus Remove, Sort, Add Note, Reload Info and Focus Playing Now.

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

Access settings via **Preferences > Display > SimPlaylist**. The page is cards in two columns, or three or four in a wide window, scrolling vertically; the **(?)** buttons explain the pattern syntax (with a link to the Title Formatting Reference on the foobar2000 wiki), the group pattern, how to try a layout line and Try JL Shell. Opening the page changes nothing: a setting is saved only when you change it.

<!-- Screenshot: Settings panel -->
![SimPlaylist Settings](images/simplaylist-settings.png)

The picture shows an earlier version of the page, before the cards.

| Card | What it holds |
|------|---------------|
| **Grouping** | The preset, the group header pattern with a preview of the focused track, the group pattern (see Group Pattern above), the subgroup pattern, and the subgroup checkboxes |
| **Display Style** | List, Rows or Grid with Rows' and Grid's options; List's group headers (header display, spacing, album duration) and column header (size, accent); Glass background, Album colors (experimental), and **Welcome Sheet…** to show the welcome sheet again. Settings the chosen style doesn't use are dimmed |
| **Album Art** | The art size, and the size of the local cover cache with a Clear button |
| **Track Lines** | Row size, the now playing highlight, dimmed text in parentheses and brackets, and how the Queue # column shows a position |
| **Layout Lines** | Copies a layout line for a panel that always shows the playlist you choose (see Layout Parameters) |
| **Try JL Shell** | Experimental: see Try JL Shell below |

The **Behavior** page under it has two cards:

| Card | What it holds |
|------|---------------|
| **Behavior** | Playback (the double-click queue rule, Keep playback in its playlist), Library (Sort library selection by), Finder (open and drag behaviour) and a troubleshooting switch |
| **Browsing and Search** | The Browsing switch, the search engine and how results show, Split Local Results (Test), and the buttons that copy the Search, Browser, Now Playing and File Info panel lines |

Columns have their own pages beside it: **Columns**, for List's and Rows' columns and your custom ones, and **Custom Columns**, for the custom ones alone.

### Available Settings

| Setting | Description | Default |
|---------|-------------|---------|
| Display Style | List, Rows (with or without group headers) or Grid (small, medium or large tiles) | List; Rows with group headers; Grid medium tiles |
| Linked playlists, Search view, Radios | The display style of playlists linked to Traktor or TIDAL, of the Browser, and of a TIDAL track's radio there or saved | Rows; Same as Playlists; Rows |
| Row Size | Height of the track rows (Compact/Normal/Large) | Normal |
| Album Art Size | Size of album artwork in pixels, 40 to 300 | 64 |
| Header Display | Header style (Above/Aligned/Inline/Under art) | Above tracks |
| Album spacing | All List headers. Choose Close, One row, Two rows or Inset | Inset |
| Use different pattern for the group | A second pattern decides which tracks form a group | Off |
| Highlight now playing row | Show yellow highlight on playing track | On |
| Glass background | Add translucency and highlights to Refined across all three styles | Off |
| Album colors (experimental) | Tint each album group with a color from its cover (List and Rows: the group's rows, evenly, with the cover's own colors glowing around the cover; Grid: the open album's tracks, strongest at the top). Needs album art shown; turning it on reloads the covers once. Also in the Display Style menu | Off |
| Keep playback in its playlist | Prevent library browsing (ReFacets) from changing what plays next | On |
| Sort library selection by | Re-sort the ReFacets selection by a pattern each time it changes | On |
| Click on a linked tag | Opens it in the Browser, or edits the tag; Option-click does the other | Opens it in the Browser |
| Stretch “Column” to Fill | In the column header menu, per column: the column follows the panel's width | Per column |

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

### Layout Parameters

Words after `simplaylist` on a layout line change that one panel:

| Parameter | What it does |
|-----------|--------------|
| `jl_bind=guid:{…}` | The panel always shows that playlist, whichever is active, with a band above the header that names it ("Playlist not found" once it is removed). Selection, edits, drags and Cmd+Z act on that playlist. The **Layout Lines** card in Preferences copies the line for a playlist you choose, and its **(?)** explains how to try it |
| `jl_style=list`, `rows` or `grid` | Fixes the panel's display style, whatever the Display Style setting says |
| `jl_chrome=none` or `minimal` | `none` hides the column header; `minimal` keeps it without the accent tint |
| `jl_host=shell` | What JL Shell sets for the panels it hosts: the shell shows through unless Reduce transparency is enabled, and the columns fill the panel's width without changing their saved widths |

For example, a playlist in Grid beside a panel that follows the active playlist:
```
splitter horizontal
  simplaylist jl_bind=guid:{01234567-89AB-CDEF-0123-456789ABCDEF} jl_style=grid
  simplaylist
```

`jl_bind`, `jl_style` and `jl_chrome` are untested in the app.

### File Info Panel

A line `jl_fileinfo` adds a File Info panel: every tag of one track, its technical details (length, codec, bitrate, sample rate, channels, ReplayGain and the rest) and its location (path, folder, file name, size, modified). It shows the selected track, or the playing one when nothing is selected; with several selected, the focused one if it is among them, else the first, and the caption says which ("Selected: 2 of 12"). It shows what foobar2000 already knows about the track and never opens the file, so a track whose tags haven't been read yet shows only its location. It never changes the selection.

To add it, click **Copy File Info Panel Line** in the **Browsing and Search** card of **Preferences > Display > SimPlaylist > Behavior**, open **View → Layout → Edit Layout...**, paste the line where you want the panel, and click **Apply**. For example, beside the playlist:
```
splitter horizontal
  simplaylist
  jl_fileinfo
```

- **Copy**: Select text and press Cmd+C; a value too long to show whole is cut on screen and copied in full. The top row's buttons copy everything and show the file in Finder; right-click for Copy, Copy All, Copy Path and Show in Finder (files only).
- **Look**: Follows the Glass background and Row Size settings. `jl_chrome=none` hides the top row.

The File Info panel is untested in the app.

## Search

A line `jl_search` adds a Search panel: a search field, a line per source under it ("Local — 1,204 tracks, 12 albums, 7 artists"), and a Browser below them. Local searches your Media Library and every playlist. Typing only reads; nothing is written until you act on a result. To add it, click **Copy Search Panel Line** in the **Browsing and Search** card of **Preferences > Display > SimPlaylist > Behavior** and paste the line in **View → Layout → Edit Layout...**, as for the File Info panel.

**Results while you type.** The first matches show over the Browser in three sections, then a **Show all (N)** row:
- **Tracks**: up to 4.
- **Albums**: up to 3.
- **Artists**: up to 3, grouped by Artist, not Album Artist, so a compilation adds no "Various Artists" row.

Track counts and tracks come first; albums and artists follow a moment later. Grey bars hold the places until results arrive, and a row never moves once drawn. Rows from the previous text stay dimmed until the new ones replace them, and can't be used. Albums and artists are grouped from the first 2,000 matches, so past that their counts read "10+ albums". The results go away when Return's results land, when you leave the field and the results, or when the field is empty.

In the field:
- **Return** - Show every match in the Browser, from the source marked ↵
- **Down** - With several sources, mark the next one; on the last, or with one source, move into the results while they show, to the first row of the source you started from, otherwise go to the Browser. The source marked before the first Down is marked again, unless you landed on a result row, which marks its own source. Holding the key doesn't move on
- **Up** - Back to the source before
- **Tab** - Straight to the tracks of the source marked ↵
- **Esc** - Clear the text; when it is already empty, go to the Browser

In the results:
- **Up/Down** - Move between rows; Up on the first row goes back to the field
- **Esc** - Back to the field, text kept
- **Return or double-click** - On a track: play that section's tracks (up to 10) in Now Playing, starting with this one. On an album or artist: show all its tracks in the Browser
- **Shift+Return** - Same as Return; Play Next isn't offered here yet
- **Option+Return** - On a track: show the section's tracks in the Browser. On an album or artist: show it, as Return does
- **Q** - Add the track, or the album's or artist's tracks, to the playback queue
- **Cmd+F** - Back to the field, text selected
- On **Show all (N)**, Return or a double-click shows every match, as Return in the field does

In the Browser under the field, List and Rows, with Browsing on:
- **Up** - On the first track, back to the field

In the Browser, after a result was shown there:
- **Delete (Backspace)** - Back to the results, on the row you showed or in the field. An edit of the text since then brings up the results for the text as it is now. It works as long as the Browser holds the tracks shown: sorting or reordering them is fine, adding or removing some ends it
- **Forward Delete** - Nothing
- Showing the same result again only moves the focus to the Browser: it isn't rewritten, and Undo gets no extra step
- With Browsing on, no tracks leave the Browser by these keys, the track menu or a drag: a drag between the Browser and another playlist copies

**Back.** The arrow at the left end of the Browser's title bar brings back what the Browser showed before, up to 20 steps: the same tracks in the order you left them, with their title, and the track you were on selected. A list you had added tracks to or removed some from comes back that way, without its title. Nothing is searched again, and playback doesn't change. In short: Backspace goes to the search results, Back goes to the Browser's previous list.
- **Cmd+[** - The same, in any panel that shows the Browser. A panel that follows the active playlist has no title bar, so there it is the only way. On keyboards with no [ key, press Cmd and the key in its place, right of P
- While you fill the Browser as you type, only a list that stayed for 3 seconds, or that you changed, becomes a step
- Opening files from Finder into the Browser, while it is the active playlist, isn't a step
- The steps are forgotten when foobar2000 quits or Browsing is turned off

**Which source Return shows.** With more than one source, ↵ and stronger text mark it. Every new search starts at the first source; one you choose stays while you type on or delete from the end.
- **In the field** - Right, with the cursor at the end of the text, marks the next source; Left goes back. Down and Up do the same wherever the cursor is
- **In the results** - Right and Left jump to the next or previous source's first row; the mark follows the row you are on
- **In the Browser, List and Rows** - After Return showed a source's results, Right and Left show the other source's. In Grid the arrows move between tiles; use Backspace, then the field
- **Mouse** - Click a source's line: its results show if another source's were showing, otherwise it is marked and Return shows it

Hover a line to see what it searches. TIDAL and Cloud Streamer aren't searched yet. With Browsing off, Return or any row action first asks to turn Browsing on. In a layout with no visible Browser panel, results still go to the Browser playlist, and the panel offers **Copy Browser Panel Line**.

**Search by genre or BPM.** `genre:house` finds tracks whose genre contains the word, `bpm:128` those of that whole-number BPM and `bpm:125-130` a range; other words beside them narrow it further.

**Go to an album, artist, year, genre or BPM.** With Browsing on and a Search panel in the layout, the artist and album names, dates, genres and BPM in every SimPlaylist panel are links. Point at one and it is underlined; click it, and all its tracks from your library and playlists show in the Browser, with the track you clicked selected there.
- **List** - The Artist, Album, Date, Genre and BPM columns, and a custom column that shows only one of those tags, such as `%artist%` or `%genre%`
- **Rows** - The artist under the title, and the same columns if you show them
- **Date, Genre and BPM** - A date goes to its year, and a BPM to its whole number, so 127.98 goes with 128. With several genres in a tag each is a link of its own. Letter case and extra spaces in a genre make no difference
- **Headings** - In a panel that shows the Browser: the album, or the artist when the group holds several albums of one artist. In other playlists a click on a heading selects its group, as before. A group of more than 200 tracks has no link
- **Grid** - No links; use the track menu
- **Track menu** - **Go to Album** and **Go to Artist** come first, for the track you right-clicked, then **Go to** with its year, BPM and genres
- **TIDAL tracks** - The album and artist links go to TIDAL while you are signed in there, and to your library and playlists otherwise. The track menu keeps both: **Go to Album "X" on TIDAL** comes under **Go to Album "X"**. Dates, genres and BPM always go to your library and playlists

A click still selects the row. The Browser changes a moment later, once a second click can no longer make it a double-click; a double-click plays, as anywhere on the row. Another click, a key or scrolling in that moment cancels it, and a click with Cmd, Shift or Ctrl held doesn't open anything. Option-click edits the tag instead, when the track is the only one selected; a setting swaps the two (see Edit Tags in the List). A heading always opens, and not with Option. The Browser's Undo goes back one step, **Back** goes through the lists before it, and **Delete (Backspace)** there goes to the search field's results. From JL Shell's Playlist page the Browser page comes up. If no tracks are found, you hear a beep and nothing changes.

**Track radio.** Right-click a single TIDAL track and choose **TIDAL Track Radio** for similar tracks in the Browser, named "Radio:" and the track's title. The item is grey while TIDAL is signed out. If a track has no radio, the line under the search field says so and the Browser stays as it was. Radios show in Rows unless you choose another style with the icons by the search field, the Display Style menu or **Radios** in Preferences' Display Style card. **Save as Playlist** in the Browser's title bar keeps the radio as a playlist, in the same style. Sorting a radio in the Browser keeps it a radio until foobar2000 restarts; once you add or remove tracks, it counts as an ordinary search view again.

**Drag.** A track row drags into a playlist or to Finder like a one-track playlist drag, always as a copy. Album and artist rows don't drag. Dropping into Playlist Organizer is untested.

**Fill the Browser as you type.** Right-click anywhere on the lines under the search field, or use **Search results** in the **Browsing and Search** card of Preferences' Behavior page, to choose between two modes:
- **Preview while typing** - The default, as described above: nothing is written until you act on a result.
- **Fill the Browser as you type** - 0.3 seconds after the last key, from two characters on, every match goes to the Browser and the results sections stay away. The focus stays in the field; **Return** or **Down** goes to the Browser. Each fill is one step in the Browser's Undo, and it replaces what the Browser held, also in a panel you are reading.

Filling needs Browsing on, a visible Browser panel and a local source marked ↵. With more than 15,000 matches the results show as in Preview and the line ends in "↵ to show": Return shows them. Nothing is written while an input method is composing, and a click or a key in the Browser stops a fill that is under way.

**Split Local Results (Test).** Right-click the lines under the search field and choose **Split Local Results (Test)** to show Local as two sources: **Library**, the Media Library's tracks, and **Only in Playlists**, tracks your playlists hold that aren't in the library. Each has its own count, results and Return. It is off by default. A library file reached through another path, such as a link, a `/Volumes` path or another letter case, counts as Only in Playlists. A file name stored in two Unicode forms is still one track. The same switch is in the **Browsing and Search** card of Preferences' Behavior page.

Drags, filling as you type, the split, going back to the results and the album and artist links have been tested only in a separate test copy of foobar2000. The date, genre and BPM links and searches, track radio and the TIDAL album and artist links are untested in the app.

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

The card's (?), the Switch confirmation and the card itself while JL Shell is in use show these steps with your profile folder's paths.

## Going Back to 1.6.x

Installing SimPlaylist 1.6.x over 2.0 keeps your settings. 1.6.x ignores what 2.0 added, and an update to 2.0 again picks it up.

| What | In 1.6.x | Back on 2.0 |
|------|----------|-------------|
| Columns and group presets | The same columns and presets. A group pattern is ignored, so groups follow the header pattern, and editing the presets in 1.6.x drops every group pattern | The columns as they were, and the group patterns unless a 1.6.x edit dropped them |
| Display style, Album colors | Ignored: List, with no tint | The same style and tint |
| Layout parameters (`jl_bind`, `jl_style`, `jl_chrome`) | Ignored: each panel shows the active playlist as a plain panel | Applied again |
| Scroll positions | Each playlist's position as it was when you updated to 2.0 | 2.0's positions |
| Grouping of large playlists | Each playlist is grouped from scratch on its first open, as 2.0 removed 1.6.x's stored groups | 2.0 removes the groups 1.6.x stored again |
| `simplaylist_layout/` in the profile folder (layouts and the cover store, up to 1 GiB) | Ignored, and left at its size with no Clear button; delete the folder by hand if you stay on 1.6.x | Used again |
| Welcome sheet | Not shown | Already answered, so it doesn't show again |

If the window uses JL Shell, go **Back to My Layout…** before installing 1.6.x, which has no Try JL Shell card. If you didn't, follow "Going back by hand" above.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_simplaylist_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_simplaylist_mac/README.md)
