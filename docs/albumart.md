# Album Art (Extended)

Extended album artwork display with multiple artwork types for foobar2000 macOS.

## Features

### Hero View (default)

The cover fitted to the panel, never stretched or cropped, with rounded
corners and a soft shadow, on a background made from the cover: a dark or
light base in the cover's colour with the blurred cover glowing from behind
it. The track's title, artist and album sit under the cover, or at its left
when the panel is wide, in colours checked for contrast against that
background. The layout adapts from a sidebar panel to a full page.

- **Images**: arrows on the cover (on hover), dots under it, the left and right
  arrow keys (once Tab has given the panel keyboard focus), a two-finger swipe
  or the right-click menu switch between the track's front, back, disc, icon
  and artist images. Nothing is saved. A click on the panel never takes
  keyboard focus from the playlist.
- **Slideshow**: on by default, steps through the images every 10 seconds (5,
  10, 20 or 30 in the right-click menu). It pauses while you hover the cover,
  a menu or the lightbox is open, a search is shown, or the panel is hidden.
- **Text**: follows tag edits and radio stream titles.
- **Classic View** is one right-click away. All layout panels share one view
  choice; `view=hero` or `view=classic` fixes it for one panel. Panels without
  parameters get Hero; a panel with `type=` keeps Classic unless `view=hero`
  is given.
- In JL Shell's Now Playing page and columns it lays out by the slot's size and
  draws no background of its own when a track has no art. In JL Shell's Now
  Playing page it follows the playing track.

### Multiple Artwork Types

Support for all 5 artwork types embedded in your music files:

| Type | Description |
|------|-------------|
| **Front** | Front cover (default) |
| **Back** | Back cover |
| **Disc** | CD/disc artwork |
| **Icon** | Small icon/thumbnail |
| **Artist** | Artist photo |

<!-- Screenshot: Different artwork types -->

### Selection-Based Display

Intelligently chooses which artwork to display:
1. **Selected track** - Shows artwork for the currently selected track
2. **Now playing** - Falls back to now playing if nothing selected

This allows you to browse your library and see artwork for selected tracks while music plays. The Hero view in JL Shell's Now Playing page is the exception: it follows the playing track, and the selection when stopped.

### Interactive Navigation (Classic)

Hover over the artwork to reveal navigation arrows:
- **Left arrow** - Previous artwork type
- **Right arrow** - Next artwork type

Cycles through all available artwork types for the current track.

<!-- Screenshot: Navigation arrows on hover -->

### Context Menu

Right-click for quick access to:
- Hero View or Classic View
- Switch to specific artwork type (in Hero: show that image)
- Slideshow and its interval (Hero)
- **Find Cover...**: look for artwork online, also for an album that has a cover
- **Undo Saved Cover**, when a picture was saved to this album's folder
- **Automatic Covers...**: opens the preferences
- A grey line when there is something to say about the album, such as "Cover
  saved from TIDAL, 1400 x 1400" or "Several albums in this folder"

<!-- Screenshot: Context menu -->

### Preferences

*New in 1.3.0.*

**Preferences > Display > Album Art** has the automatic covers, the online
sources that are asked, the file name and place for covers you save, the view
for panels in layouts, the slideshow, and the list of saved covers.

### Automatic Covers

*New in 1.3.0. Off until you switch it on.*

In **Preferences > Display > Album Art** set **Playing album has no cover** to
**Save one to the album folder**, or to **Show one without saving it**. Ten seconds after a track starts, the
component looks for a cover if its album has none. No panel has to be open.

- It saves only a cover that is proved: the online album has the same track list,
  or your tags name it by its MusicBrainz id. Singles need that id.
- It never replaces a file and never changes your music files. A folder that
  holds several albums, or any `cover`, `front` or `folder` picture, is left as
  it is.
- Folders under **Never save in** are left alone with all that is in them, and so
  are folders that Intake works on.
- An album without a certain match is tried again after 30 days, or when you
  switch on another source.

With **Show one without saving it** nothing goes to the album folder: the cover is
kept in a cache of up to 500 MB, and foobar2000 gets it from there for its own
panels and for other components too. A cover that can't be saved, on a read-only drive
for example, is shown this way as well. The panel's right-click menu then says "Cover
from TIDAL, 1400 x 1400, not saved". A cover of the album's own always comes first.
**Clear** in the preferences removes all covers that are only shown, and with
**Do nothing** none of them is shown.

### Find Covers for Selected Albums

*New in 1.3.0.*

Select albums in any list and choose **Find Covers for Selected Albums** in the
right-click menu. They are done one after another by the same strict rules as
**Automatic Covers**, which can stay off. Up to 200 albums at a time.

- It asks before it starts, and saves only where there is no cover yet.
- The panel's right-click menu and the preferences show how far it is, such as
  "12 of 34, 7 saved", and have a button or an item to stop it.
- At the end it says what was saved and why the others got nothing. Albums without
  a certain match can be opened in a playlist, so you can try **Find Cover...**
  on each.
- If you quit foobar2000 meanwhile, it ends and doesn't go on later.

### Undo

*New in 1.3.0.*

Pictures saved to an album folder, by you or automatically, are listed under
**Saved covers** in the preferences (the last 200). **Undo** there, or **Undo
Saved Cover** in the panel's menu, moves the picture to the Trash and gives a
replaced one its place back. On a drive without a Trash it asks before it
deletes. If the picture has changed since, or the old one is gone, nothing is
touched. An album whose cover you undo gets no automatic one again.

Pictures embedded in the music files can't be undone here.

### Find Cover

Right-click the panel and choose **Find Cover...** (**Fetch Missing...** before
1.3.0) to look for pictures of
the current track's album online. What is found appears as a row of small
pictures under the cover:

- Scroll the row sideways if it is wider than the panel. Point at a picture to
  see its source and size.
- Click a picture to open the viewer. There you can look through all of them,
  show one type only, and tick what you want, one of each type.
- **Save Selected** saves to the album folder, into the file's tags, or both. A
  picture that is already there is replaced only after you agree.
- **Cancel** stops the search. The **x** button closes the row, and so does
  Escape while the panel has keyboard focus.

From 1.3.0, pictures that look like another album are hidden behind **Show other
albums** in the viewer.

Sources: Cover Art Archive (via MusicBrainz), iTunes, Deezer - no setup
required. From 1.3.0, TIDAL is asked too if the Tidal component is installed and
signed in; without that component it needs free developer credentials (see the
component README for setup).

### Per-Panel Artwork Type

In the Classic view each Album Art panel shows its own artwork type, so several panels can show different artwork at once. A type picked from the context menu lasts until foobar2000 restarts or the layout is reloaded; set a lasting one with the `type=` layout parameter. A panel with `type=` keeps the Classic view unless `view=hero` is given; in Hero, `type=` is only the image a track starts on and the Slideshow steps on from it.

### Layout Parameters

Set the default artwork type directly in your layout configuration:

```
albumart_ext                    # Front cover (default)
albumart_ext type=front         # Explicit front cover
albumart_ext type=back          # Back cover
albumart_ext type=disc          # Disc art
albumart_ext type=icon          # Icon
albumart_ext type=artist        # Artist photo
albumart_ext view=classic       # Classic view for this panel
albumart_ext type=back view=hero  # Hero, starting on the back cover
```

### Dual Panel Setup

Display multiple artwork types side by side (`splitter vertical` places its children side by side, `splitter horizontal` stacks them). A panel with `type=` keeps the Classic view, so each one stays on its type:

```
splitter vertical
  albumart_ext type=front
  albumart_ext type=back
```

<!-- Screenshot: Dual panel showing front and back -->

### Native Rendering

- Proper aspect ratio preservation
- High-quality scaling for any panel size
- Retina display support
- Dark mode compatible

## Layout Editor

Open **View → Layout → Edit Layout...**, add a line with one of these names where you want the panel, and click **Apply**:
- `albumart_ext` (recommended)
- `foo_jl_album_art`
- `jl_album_art`

### Layout Examples

**Basic usage:**
```
albumart_ext
```

**With playlist:**
```
splitter horizontal
  albumart_ext
  simplaylist
```

**Front and back covers side by side:**
```
splitter vertical style=thin
  albumart_ext type=front
  albumart_ext type=back
```

**Complete layout with all components:**
```
splitter horizontal
  waveform-seekbar
  splitter vertical
    splitter horizontal style=thin
      albumart_ext type=front
      albumart_ext type=back
    simplaylist
```

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later

## Notes

- Artwork is read from embedded metadata (ID3, Vorbis comments, etc.)
- External artwork files (folder.jpg, cover.png) support depends on foobar2000 configuration
- Classic: if a requested artwork type is not available, the panel shows the type's name (e.g. "Back Cover") as a placeholder; Hero starts on the track's front cover instead, and a track with no art shows a music note

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_album_art_mac/CHANGELOG.md)
- [Build Instructions](../extensions/foo_jl_album_art_mac/README.md)
