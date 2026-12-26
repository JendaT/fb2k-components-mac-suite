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
- Fetch missing artwork from online sources

<!-- Screenshot: Context menu -->

### Preferences

*New in 1.3.0.*

**Preferences > Display > Album Art** has the online sources that are asked,
the file name and place for covers you save, the view for panels in layouts,
and the slideshow.

### Fetch Missing Artwork

Right-click the panel and choose **Fetch Missing...** to look for pictures of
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
