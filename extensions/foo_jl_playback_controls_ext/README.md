# foo_jl_playback_controls

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)** | **[Guide](../../docs/playback_controls.md)** | **[How it works](docs/FOUNDATION.md)**

---

A panel with playback controls that you arrange yourself: buttons, volume, seek slider, times, the track's text and cover, foobar2000's lists and any menu command, in up to three rows.

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- For building from source: Xcode with Command Line Tools, and Ruby

## Install

1. Download `foo_jl_playback_controls.fb2k-component` from [Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=playback)
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the file
3. Restart foobar2000 when it asks

## Usage

Open **View → Layout → Edit Layout...**, add a line with `playback_controls` where you want the panel, and click **Apply**.

Layout names: `playback_controls` (also `Playback Controls`, `PlaybackControls`, `transport`, `transport_controls`). `playback-controls` with a hyphen is foobar2000's built-in element, not this one.

- **Arrange the controls**: right-click the panel and choose **Customize Controls...**.
- **Choose an arrangement**: the same menu, or **Preferences > Display > Playback Controls**.
- **A panel with its own arrangement**: give it an id in its layout line, `playback_controls instance_id=controls-2`. The panel's menu prepares that line.
- **In JL Shell**: the player bar has no menu of the panel's own; JL Shell's right-click menu has **Customize Playback Controls…** (JL Shell newer than 0.2.2).

The [guide](../../docs/playback_controls.md) explains the rest.

Nothing is written to your music files or folders. A menu command that you add as a button does what it does in the menu.

## Build

```bash
./Scripts/build.sh --install                # Run the tests, build Release and install
./Scripts/build.sh --regenerate --install   # After adding or removing source files
./Scripts/run_tests.sh                      # Only the tests
```

Never call `xcodebuild` directly: `install.sh` copies what `build.sh` puts into the local `build/` folder.

## License

MIT License, see [LICENSE](../../LICENSE)
