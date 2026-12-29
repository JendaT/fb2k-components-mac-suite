# foo_jl_playlist_tabs

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

A row of tabs, one per playlist, like the playlist tabs of foobar2000 for Windows. The tabs only choose the active playlist: the playlist view under them shows it.

Contributed by [meegle84](https://github.com/meegle84).

![Playlist Tabs in light and dark mode: one tab per playlist, the active one highlighted and the playing one marked](../../docs/images/playlisttabs-overview.png)

- Click a tab to switch to its playlist, double-click it to rename it, middle-click it to delete it
- Drag a tab to move its playlist
- Drop tracks from SimPlaylist, Album List or ReFacets, or files from Finder, on a tab to add them to its playlist
- "▶" marks the playlist that plays, also when another one is active
- Right-click for New Playlist, Rename, Duplicate, Delete and Restore Playlist, which brings back a deleted one
- New Autoplaylist, Autoplaylist Properties, Load Playlist and Save Playlist are in the same menu
- "+" makes a playlist; the row scrolls sideways when the tabs don't fit

## Layout

`playlist-tabs`, without parameters, above any view that follows the active playlist:

```
splitter horizontal style=thin
 playlist-tabs
 simplaylist
```

It holds no panels. For tabs that switch between panels, use foobar2000's own `tabs` element.

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)

## Quick Start

```bash
# From this directory
./Scripts/build.sh --install               # Run tests, build Release and install
./Scripts/build.sh --clean --install       # Clean rebuild and install
./Scripts/build.sh --regenerate --install  # After adding/removing source files
```

## Project Structure

```
core/playlist_tabs/        # From the repository's root
├── TabsModel.h/cpp        # What clicks, the menu and playlist changes do
├── TabsLayout.h/cpp       # Tab, scroll and button positions
└── fb2k/SdkPlaylists      # foobar2000's playlists and their callback
extensions/foo_jl_playlist_tabs_mac/
├── src/UI/                # The view and its controller
└── src/Integration/       # Registration
```
