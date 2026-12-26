# foo_jl_biography

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)** | **[How it works](../../docs/foo_jl_biography_FOUNDATION.md)** | **[Sources, limits and credits](../../docs/artist-sources.md)**

---

A panel about the artist of the playing or the selected track: a text, pictures, tags and similar artists. Every text and picture names its source, with a link.

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- For building from source: Xcode with Command Line Tools, Ruby, and a `src/API/SecretConfig.h` with your own API keys, made from `SecretConfig.h.template`

## Install

1. Download `foo_jl_biography.fb2k-component` from [Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=biography)
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the file
3. Restart foobar2000 when it asks

## Usage

Open **View → Layout → Edit Layout...**, add a line with `biography` where you want the panel, and click **Apply**.

Layout names: `biography` (also `Biography`, `Artist Biography`, `artist_biography`, `foo_jl_biography`, `jl_biography`).

By default a panel follows whichever changed last, the playing track or the selection. One panel can differ from that:

```
biography follow=playing
```

`follow` is `last`, `playing` or `selection` (the selected track, else the playing one).

### In the panel

- **Pictures**: click one for the full screen, with arrow keys to go on and Escape to close. The mouse wheel scrolls the strip. With the keyboard on the strip, the arrow keys lead from picture to picture, and Space or Return opens one.
- **Right-click a picture** to make it the main one, hide it, copy it or open its page.
- **Right-click elsewhere** to refresh, stay on this artist, choose the artist, choose another text or open the artist's pages.
- **Choose...** appears under the name when several artists share it and nothing tells which one it is. The choice is remembered, for everything or for one album.
- **Similar artists** under the text are links. The row at the top leads back.
- **Little room**: in a low panel first the tags go, then the pictures. The source always stays.

### Preferences

**Preferences > Display > Biography**: what panels follow, sources and language of the text, its size, sources of pictures, how long texts are kept and how much space pictures may take.

### What is sent and stored

- Artist names, and album names where they help to tell artists apart, go to MusicBrainz. Artist names or IDs go to the services that are switched on.
- Texts are in `~/Library/Application Support/foobar2000-v2/biography_cache/biography.db`, pictures in `~/Library/Caches/foo_jl_biography`. The preferences page clears both.
- Nothing is written to your music files or folders.

## Build

```bash
./Scripts/build.sh --install                # Run the tests, build Release and install
./Scripts/build.sh --regenerate --install   # After adding or removing source files
./Scripts/run_tests.sh                      # Only the tests
```

Never call `xcodebuild` directly: `install.sh` copies what `build.sh` puts into the local `build/` folder.

## License

MIT License, see [LICENSE](../../LICENSE)
