# foo_jl_album_art

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/albumart.md)** | **[Changelog](CHANGELOG.md)**

---

Extended album artwork display with multiple artwork types for foobar2000 macOS.

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- Xcode 15+ with Command Line Tools (for building from source)
- Ruby (for project generation)

## Quick Start

### Build and Install

```bash
# From this directory
./Scripts/build.sh --install            # Run tests, build Release and install
./Scripts/build.sh --clean --install    # Clean rebuild and install
./Scripts/build.sh --regenerate --install  # After adding/removing source files

# Restart foobar2000, then add the UI element
```

### From Binary

1. Download `foo_jl_album_art.fb2k-component` from [Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases)
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the file
3. Restart foobar2000 when it asks

## Usage

### Views

- **Hero** (the default): the cover fitted to the panel with rounded corners
  and a soft shadow, on a background made from the cover itself (a dark or
  light base in the cover's colour, with the blurred cover glowing from behind
  it), and the track's title, artist and album under it, or beside it when the
  panel is wide. It adapts from a sidebar panel to a full page: a short, wide
  panel shows a row, a very small one the cover alone.
- **Classic**: the panel as it was before: the image fitted to the whole panel,
  nothing else.

Right-click the panel and choose **Hero View** or **Classic View**. Every panel
without layout parameters that never chose a view shows Hero, existing ones
included; a panel with `type=` keeps Classic unless `view=hero` is given. The
choice is shared: all layout panels use one, and inside JL Shell each kind of
slot (the Now Playing page, the sidebar, the inspector, a drawer...) has its
own. A `view=` layout parameter (below) fixes one panel's view instead.

### Layout Editor Names

Open **View → Layout → Edit Layout...**, add a line with one of these names inside a splitter where you want the panel, and click **Apply**:

| Recommended | Also Accepted |
|-------------|---------------|
| `albumart_ext` | `foo_jl_album_art`, `jl_album_art`, `jl_albumart`, `jl_albumart_ext` |

### Layout Parameters

```
albumart_ext                    # Front cover (default)
albumart_ext type=front         # Front cover
albumart_ext type=back          # Back cover
albumart_ext type=disc          # Disc/CD art
albumart_ext type=icon          # Album icon
albumart_ext type=artist        # Artist picture
albumart_ext type=front square  # Square aspect ratio (Classic only)
albumart_ext view=hero          # Always the Hero view
albumart_ext view=classic       # Always the Classic view
albumart_ext type=back view=hero  # Hero, starting on the back cover
```

A panel with `type=` keeps the Classic view unless `view=hero` is given too;
in Hero, `type=` is the image a track starts on (Front when the track lacks
it). With `type=` or `view=` set, a view picked from the right-click menu lasts
only until the panel is created again (a restart or a layout reload).

### Dual Panel Layout (Front + Back Cover)

A common use case is displaying front and back cover side by side (`splitter vertical` places its children side by side, `splitter horizontal` stacks them). A panel with `type=` keeps the Classic view, so each panel stays on its type:

```
splitter vertical
  albumart_ext type=front
  albumart_ext type=back
```

### Interaction

Hero:
- **Images** - Hover the cover for arrows, or click a dot under it, to switch
  between the track's images (front, back, disc, icon, artist); the left and
  right arrow keys (once Tab has moved keyboard focus to the panel), a
  two-finger swipe and the right-click menu's type items do the same. A click
  on the panel never takes keyboard focus, so the playlist's keys (Space, the
  arrow keys, Return) keep working. Switching only changes what is shown;
  nothing is saved.
- **Slideshow** - On by default: steps through the track's images by itself,
  every 10 seconds (right-click > **Slideshow Interval**: 5, 10, 20 or 30
  seconds). It pauses while the pointer is over the cover, a menu or the
  lightbox is open, a search is in the footer, or the panel is hidden or its
  window covered, and starts again from the first image on a new track.
  Right-click > **Slideshow** turns it off for every panel.
- **Text** - Title, artist and album follow tag edits and radio stream titles.

Classic:
- **Right-click** - Opens context menu to change artwork type
- **Hover** - Reveals navigation arrows on left/right edges
- **Click arrows** - Cycle through available artwork types for the current track
- In JL Shell it draws no background of its own

Both: **Find Cover...**, **Automatic Covers...**, **Refresh** and **Album Art
Preferences...** are in the right-click menu, **Undo Saved Cover** if a picture
was saved to this album's folder, and a grey line if there is something to say
about the album. VoiceOver finds the picture, by the name of its type, and the
arrows.

### Preferences

**Preferences > Display > Album Art**:
- **Automatic covers** - Off, show one without saving it, or save one to the album folder; the smallest size;
  the folders where none is ever saved; what was saved last, or why it rests;
  how far the selected albums are, with **Stop**.
- **Sources** - A switch for each: Cover Art Archive, TIDAL, iTunes, Deezer.
  Beside TIDAL it says whether it can be asked.
- **Saving** - The file name for front covers (`cover`, `front` or `folder`),
  and where a cover goes that you save: ask every time, album folder, audio
  file tags, or both. "Remember my choice" in the save dialog sets the same.
- **View** - Hero or Classic for the panels in layouts, and the slideshow. The
  right-click menu changes the same settings.
- **Saved covers** - The last 200 pictures saved to album folders, with **Show in
  Finder** and **Undo**. Below, how much the covers take up that are only shown,
  with **Clear**.

### In JL Shell

JL Shell hosts the panel on its Now Playing page and in its columns. The Hero
view lays itself out by the slot's size, starts below the page's header, and
draws nothing of its own when a track has no art, so the shell's panel shows
through; with art, its background is the cover's colours. In JL Shell's Now
Playing page it follows the playing track.

### Automatic Covers

Off until it is switched on. Ten seconds after a track started, if its album has
no cover, the sources are asked one after the other, for one album at a time. A
cover is saved only if:
- the folder holds one album (the tags of its tracks say so) and no `cover`,
  `front` or `folder` picture, not even an empty one;
- foobar2000 shows no cover for the track, asked twice, and the drive answers;
- the online album has the same track list, or the tags name it by a MusicBrainz
  id;
- the picture is whole and not smaller than chosen;
- the folder isn't in **Never save in**, and neither it nor the folder around it
  has an `.intake*.json` file.

All of this is looked at again right before the save. Nothing is ever replaced.

With **Show one without saving it** a cover is looked for by the same rules, but
only shown, and the folder needn't be writable. The picture goes to
`~/Library/Caches/foo_jl_album_art/covers` (at most 500 MB, then the oldest go), and
foobar2000 gets it from there when it finds no cover itself, so every component that
asks foobar2000 can show it. With saving switched on, a cover is shown like this if
the drive is read-only or the save fails; covers for selected albums aren't. It is
no longer shown once the album has a cover of its own, after an Undo of a cover of
the album, after **Clear**, and with **Do nothing**. Folders in **Never save in**
get none either.

It rests until foobar2000 starts again if foobar2000 doesn't show a cover it has
just saved. On a drive where three saves in a row failed nothing more is saved until
then. It also rests while
the list of saved covers can't be read or written, as nothing could be undone
then. An album without a certain match is asked for again after 30 days, or if
another source is on or a smaller size is chosen; if a source didn't answer,
after half an hour.

### Find Covers for Selected Albums

In the right-click menu of tracks in any list. It looks at each folder of the
selected tracks once, one after another, by the same rules, skips and list as the
automatic covers, but also while those are off, without the ten seconds, and for
albums that were tried before. At most 200 folders at a time; tracks that are in
no folder (streams, archives) are left out.

It asks before it starts. While it runs, the panel's right-click menu and the
preferences say how far it is (`12 of 34, 7 saved`) and can stop it. An album that
starts to play goes before the next one, if automatic covers are on. At the end it
says how many covers were saved, how many albums had one, and why the others got
none; those without a certain match can be opened in a playlist, one track of
each, for **Find Cover...**. It ends early without a network, without a source to
ask, and where automatic covers rest. After a quit it doesn't go on.

### Undo

A picture that was saved to an album folder can be taken back, from the panel's
menu or in the preferences: it goes to the Trash, and the pictures it replaced
get their names back. A drive without a Trash asks before it deletes. If the file
isn't the one that was saved, or an old picture is no longer there, nothing
changes. After an Undo of a front cover the album is left alone by the automatic
covers. Not listed: embedded pictures, and those saved to another folder than the
album's.

### Find Cover

Right-click the panel and choose **Find Cover...** to search online sources
for artwork matching the current track (artist or album artist + album, or
MusicBrainz IDs when tagged). Results appear as thumbnails in a bar below the
artwork; point at one for its source and size. The row scrolls when it is wider
than the panel. Click a thumbnail to open the viewer, filter by artwork type,
select the images you want, and save them. The viewer can be resized.

**Cancel** ends a search and the x button closes what it found. With keyboard
focus in the panel Escape does the same; Tab reaches the thumbnails, the left and
right arrow keys go along them, and Return or Space opens one.

Sources (no configuration needed): **Cover Art Archive** (all artwork types,
via MusicBrainz lookup), **iTunes**, and **Deezer** (front covers). A source that
is busy is asked again for up to 35 seconds. If one doesn't answer, the bar
names it and shows what the others found.

Save options:
- **Save to album folder** - writes `cover.jpg`, `back.jpg`, `disc.jpg`, ...
  next to the audio files (a save panel opens if the folder can't be written)
- **Embed in audio file** - writes the image into the file's tags, for every
  format that foobar2000 can write pictures to; not for booklets and other
  pictures, which have no place there
- **Remember my choice** - doesn't ask again, except before a picture is replaced

Pictures are saved as the service sent them, without recompression; a PNG is
saved as `cover.png`. Other formats are converted to JPEG.

If the folder already has a picture of that type, the question names it. For a
front cover that is any `cover`, `front` or `folder` picture (jpg, jpeg, png,
webp, gif, bmp, tif). With **Replace** the new one is written completely first;
then the old ones go to the Trash. A drive without a Trash, such as most network
shares, keeps them in the folder as `old-cover.jpg`, `old-cover-2.jpg`, ...

After a save every panel that shows the album reads its pictures again, and
other components are told to do so. foobar2000 decides which picture it shows,
and one in the file's tags may win over the saved file; the panel then says so.

While a track's drive isn't available the panel says "Drive not available". It
looks again when a drive is mounted or the Mac wakes up.

#### TIDAL (optional)

With the suite's Tidal component installed and signed in, its covers are part of
every search; there is nothing to set up. While it is signed out, TIDAL is
skipped. The track lists that are compared go through that component, so
foobar2000's database remembers these TIDAL tracks.

Without the Tidal component, TIDAL needs free developer credentials from
[developer.tidal.com](https://developer.tidal.com/dashboard) (create an app to
get a Client ID and Client Secret). Configure them once from Terminal:

```bash
defaults write com.foobar2000.mac JLAlbumArtTidalClientID "your-client-id"
defaults write com.foobar2000.mac JLAlbumArtTidalClientSecret "your-client-secret"
```

Restart foobar2000; TIDAL is then included in searches automatically. Without
credentials the source is simply skipped.

### Display Priority

1. **Selected track** in the active playlist (first selected item)
2. **Now playing** track (fallback when nothing is selected)

This means clicking a track in the playlist immediately updates the album art display.
Both views follow this rule, except the Hero view in JL Shell's Now Playing
page, which follows the playing track (the selection when stopped). A panel
that is hidden (another JL Shell page is shown, for instance) catches up when
it is shown again.

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Run tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the Core unit tests standalone (`--renders`: only the Hero view's offscreen review renders, in `build/tests/renders`) |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove the build directory and the generated Xcode project |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Project Structure

```
foo_jl_album_art_mac/
├── src/
│   ├── Core/
│   │   ├── HeroBackdropImage.h     # Hero backdrop as a CGImage
│   │   └── HeroImage.h             # Hero decode (size cap, EXIF orientation)
│   ├── UI/
│   │   ├── AlbumArtView.h/mm       # The root view: Classic's picture and arrows
│   │   ├── AlbumArtResultsBar.h/mm # The bar under the picture: a search and what it found
│   │   ├── AlbumArtRowView.h/mm    # A row that scrolls sideways
│   │   ├── ArtworkLightboxController.h/mm # The viewer
│   │   ├── AlbumArtPreferences.h/mm # The preferences page
│   │   ├── KeyboardFocus.h         # Focus from the keyboard, not from clicks
│   │   ├── AlbumArtHeroView.h/mm   # The Hero view
│   │   ├── AlbumArtController.h/mm # View controller, search, lightbox
│   │   └── SaveDialogs.h/mm        # The questions of a save, and what it needs of the Mac
│   ├── Integration/
│   │   ├── FileTrash.h/mm          # Moving a file to the Trash
│   │   ├── HostExecutor.mm         # Main thread and workers for core/album_art/fb2k
│   │   ├── OnlineSearch.h/mm       # Network, credentials and region for the online sources; the Mac's part of the automatic covers
│   │   └── Main.mm                 # About text, layout element
│   ├── fb2k_sdk.h                  # SDK configuration
│   └── Prefix.pch                  # Precompiled header
├── Resources/
│   └── Info.plist                  # Bundle metadata
├── Scripts/
│   ├── generate_xcode_project.rb   # Project generator
│   ├── install.sh                  # Install script
│   ├── clean.sh                    # Clean script
│   └── test_install.sh             # Build + install for testing
└── README.md
```

The artwork types, track info, embed rules and settings, the online sources and the search over them, a panel's views, fetches, steps, menu and thumbnails (`PanelModel`), saving (`PanelSave`, `CoverWriter`, `WriteGate`), the automatic covers and those for selected albums (`AutoCovers`, `SelectedCovers`), the list of saved ones and its Undo (`CoverLog`, `CoverUndo`), the covers that are only shown (`CoverCache`), and the Hero's layout, image set, slideshow gate and backdrop are plain C++ in `core/album_art`, with their tests. The part that uses the SDK (fetching, callbacks, text, tags, embedding, `HostCovers`, `CoversMenu`, `CoverFallback`) is in `core/album_art/fb2k`; the palette and the shutdown gate are in `core/common`.

## Technical Details

### Artwork Types

| Type | SDK GUID | Description |
|------|----------|-------------|
| Front | `album_art_ids::cover_front` | Album front cover |
| Back | `album_art_ids::cover_back` | Album back cover |
| Disc | `album_art_ids::disc` | CD/disc artwork |
| Icon | `album_art_ids::icon` | Album icon |
| Artist | `album_art_ids::artist` | Artist picture |

### Callbacks

The component uses three callback systems:
- `play_callback_static` - For playback events (track change, stop; in Hero also stream titles and edits of the playing track)
- `playlist_callback_static` - For selection changes in the playlist
- `metadb_io_callback` - Tag edits, so the Hero's text follows them (never a refetch)

### Settings Storage

Everything is in `fb2k::configStore` under the prefix `foo_jl_album_art.`:

| Key | Values | Meaning |
|-----|--------|---------|
| `view.layout` | `hero`, `classic` | The view of layout panels without `view=` |
| `view.shell.<slot>` | `hero`, `classic` | The same per JL Shell slot kind (`page`, `sidebar`, `inspector`, `drawer`, ...) |
| `hero.slideshow` | 0 off, otherwise on | Slideshow; absent is on |
| `hero.slideshow_seconds` | 5, 10, 20, 30 | Slideshow interval; absent is 10 |
| `save.manual` | 0 to 3 | Save without asking: 0 asks, 1 folder, 2 tags, 3 both. Versions up to 1.2 kept it in the Mac's defaults; it is taken over once |
| `source.caa`, `source.tidal`, `source.itunes`, `source.deezer` | 0 off, otherwise on | Whether the source is asked |
| `save.name` | 0, 1, 2 | Name of a saved front cover: `cover` (also if absent), `front`, `folder` |

| `auto.mode` | 0 off, 2 save | Automatic covers; anything else is off |
| `auto.min_pixels` | 300, 500, 1000, 1400 | Smallest size of a cover that is saved automatically or for selected albums, shorter side; absent is 500 |
| `auto.skip_folders` | JSON list of folders | Where no automatic cover is saved, as foobar2000 names the folders. If it can't be read, automatic covers rest |

The saved covers, the albums tried without a result and those left alone after an Undo are in `foo_jl_album_art/covers.json` in the
foobar2000 profile. A damaged file is renamed to `covers-damaged.json` and a new one begun.

Going back to version 1.2: it uses the save choice it had before the update, and it doesn't see a `cover.jpg` or `cover.png` that
1.3 saved, so it writes `front.jpg` beside it and doesn't ask about replacing.

Classic's artwork type picked from the menu lasts for the panel's session and is not stored: after a restart or layout reload the panel starts from its `type=` parameter again. Earlier builds wrote an `instance.<GUID>.type` entry for each pick, under an id made fresh for every panel, and never read it back; those entries are harmless and can be left.

### Quit

Art fetches run on a background queue. Each one holds a place in a shutdown
gate, so none reaches foobar2000 once it starts quitting: fetches still out are
aborted, and the quit waits up to a second for them. This fixes a crash when
foobar2000 quit right after a track change.

Saving and embedding have a queue and a gate of their own (`WriteGate`). What
has begun to write is finished before foobar2000 quits, however long it takes;
what hasn't is dropped.

## Troubleshooting

### Component doesn't load

1. Check Preferences > Components for error messages
2. Verify the component is in `~/Library/foobar2000-v2/user-components/foo_jl_album_art/foo_jl_album_art.component`
3. Try rebuilding with `./Scripts/build.sh --regenerate --install`

### Artwork not displaying

1. Ensure the track has embedded artwork or artwork files in the folder
2. Check foobar2000's album art preferences for fallback settings
3. Right-click and try a different artwork type

### Build errors

1. Ensure the SDK is built (see [Building from Source](../../README.md#building-from-source) in the main README)
2. Regenerate the project: `./Scripts/clean.sh && ./Scripts/build.sh --install`

## License

MIT License - see LICENSE file

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
