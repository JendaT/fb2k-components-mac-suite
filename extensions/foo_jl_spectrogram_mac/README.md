# foo_jl_spectrogram

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/spectrogram.md)**

---

A scrolling spectrogram UI element for foobar2000 macOS. Reads raw PCM from the core `visualisation_manager`, runs reassigned or multi-resolution FFTs with Accelerate, and scrolls the result as Core Animation tile layers.

Contributed by [Scannou](https://github.com/Scannou).

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- Xcode 15+ with Command Line Tools (for building from source)
- Ruby (for project generation)

## Quick Start

### Build and Install

```bash
# From this directory
./Scripts/build.sh --install            # Build Release and install
./Scripts/build.sh --clean --install    # Clean rebuild and install
./Scripts/build.sh --regenerate --install  # After adding/removing source files

# Restart foobar2000, then add the UI element
```

### From Binary

1. Download `foo_jl_spectrogram.fb2k-component` from [Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=spectrogram)
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the file
3. Restart foobar2000 when it asks

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Run unit tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the Core unit tests standalone (`--coverage`) |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove build artifacts |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/` |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Usage

### Adding to Layout

Open **View → Layout → Edit Layout...**, add a line with `spectrogram` inside a splitter where you want the panel, and click **Apply**.

Layout names: `spectrogram` (also `Spectrogram`, `foo_jl_spectrogram`, `jl_spectrogram`).

### Configuration

Access settings in **Preferences > Display > Spectrogram**, or right-click the element and choose **Preferences...**.

See [docs/spectrogram.md](../../docs/spectrogram.md) for the full settings reference.

## Project Structure

```
foo_jl_spectrogram_mac/
├── src/
│   ├── Core/
│   │   └── SpectrogramVdsp.h/cpp       # Accelerate's level conversion for the engine
│   ├── UI/
│   │   ├── SpectrogramView.h/mm        # Tile layers, mouse events, drawing through MacCanvas
│   │   ├── SpectrogramController.h/mm  # View controller, display link, full screen
│   │   └── SpectrogramPreferences.h/mm # Preferences page, built from its rows in core
│   ├── Integration/
│   │   ├── SpectrogramServices.h/cpp   # The stored settings and who is told of a change
│   │   ├── ComponentInfo.h             # Component file, layout and preferences names
│   │   └── Main.mm                     # UI element and component registration
│   ├── fb2k_sdk.h                      # SDK configuration
│   └── Prefix.pch                      # Precompiled header
├── Tests/                              # Tests of the panel and the page, with a stub SDK
├── Resources/
│   └── Info.plist
├── Scripts/
└── README.md

core/spectrogram/                       # At the repository's root: plain C++
├── SpectrogramEngine.h/cpp             # PCM window -> one column of levels
├── SpectrogramColormaps.h              # Color ramps and lookup tables
├── SpectrogramClock.h                  # Columns due per frame from the stream time
├── WindowReader.h/cpp                  # Mono windows of the playing audio at any stream time
├── SpectrogramSession.h/cpp            # A playing panel: new columns per frame
├── SpectrogramPanel.h/cpp              # The panel without its window: colours, axis, dB scale, readout
├── SpectrogramLayout.h/cpp             # Places around the plot, which labels there are, their texts
├── ColumnStrip.h/cpp                   # The scrolling picture: tiles of pixels and where they go
├── SpectrogramSettings.h/cpp           # Keys, enums, defaults, and what is read from them
├── SpectrogramThemes.h/cpp             # Applies a colormap preset to the stored colors
├── SpectrogramSettingsPage.h/cpp       # The preferences page as data
├── PanelMenu.h                         # The context menu
├── SlotPresentation.h                  # The panel in JL Shell's slots
├── fb2k/                               # Visualisation stream, quit, preferences page (SDK)
└── tests/
```

## Technical Details

- Samples come from `visualisation_stream_v2::get_chunk_absolute`; each column reads a window centred on its own time, so column spacing does not depend on frame timing.
- The code in `core/spectrogram` outside `fb2k/` has no SDK or Cocoa dependency and is unit-tested standalone; the tests gate the build.
- The picture is a strip of 32-column tile layers; only the newest is re-uploaded each frame.
- A `CADisplayLink` (macOS 14+, else a 60 fps `NSTimer`) drives the view. It is not stopped while the window is fully covered; each tick then returns early. `viewDidDisappear` (a page or tab switch, a folded pane, the window ordered out) stops it and keeps the picture. The stream is kept while the view is in a window, because a new stream has no audio for the first seconds, and released when it leaves the window and at quit.
- An `initquit` service releases all live streams before service teardown; holding a stream through shutdown aborts the app.
- Settings persist through `fb2k::configStore` under the `foo_jl_spectrogram.` prefix.

## License

MIT License - see LICENSE file
