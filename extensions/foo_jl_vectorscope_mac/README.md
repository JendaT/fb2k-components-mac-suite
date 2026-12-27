# foo_jl_vectorscope

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/vectorscope.md)**

---

A stereo vectorscope (goniometer) UI element with a phase correlation meter for foobar2000 macOS. Reads raw stereo samples from the core `visualisation_manager` and renders an oscilloscope-style afterglow trace.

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
./Scripts/build.sh --install            # Run tests, build Release and install
./Scripts/build.sh --clean --install    # Clean rebuild and install
./Scripts/build.sh --regenerate --install  # After adding/removing source files

# Restart foobar2000, then add the UI element
```

### From Binary

1. Download `foo_jl_vectorscope.fb2k-component` from [Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=vectorscope)
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the file
3. Restart foobar2000 when it asks

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Run tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the Core unit tests standalone (`--coverage`) |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove build artifacts |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/` |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Usage

### Adding to Layout

Open **View → Layout → Edit Layout...**, add a line with `vectorscope` inside a splitter where you want the panel, and click **Apply**.

Layout names: `vectorscope` (also `Vectorscope`, `vector_scope`, `goniometer`, `foo_jl_vectorscope`, `jl_vectorscope`).

### Configuration

Access settings in **Preferences > Display > Vectorscope**, or right-click the element and choose **Preferences...**.

See [docs/vectorscope.md](../../docs/vectorscope.md) for the full settings reference.

## Project Structure

```
foo_jl_vectorscope_mac/
├── src/
│   ├── UI/
│   │   ├── VectorscopeView.h/mm        # Draws a ScopePicture; trace layer, mouse
│   │   ├── VectorscopeBarsView.h/mm    # The meter's moving part, redrawn each frame
│   │   ├── VectorscopeController.h/mm  # Holds a ScopePanel; 60 fps timer, glass background
│   │   └── VectorscopePreferences.h/mm # Preferences page: controls for the rows in core
│   ├── Integration/
│   │   ├── ComponentInfo.h            # Names for the About text, the layout and the info popover
│   │   └── Main.mm                    # UI element and component registration
│   ├── fb2k_sdk.h                     # SDK configuration
│   └── Prefix.pch                     # Precompiled header
├── Tests/
│   ├── ScopeReferenceTests.mm         # The whole panel against fixtures/, on a fake SDK
│   ├── PreferencesReferenceTests.mm   # The preferences page against fixtures/
│   ├── Reference.h                    # Recording and comparing, for both
│   ├── ScopeSignal.h                  # The audio behind fixtures/
│   ├── FakeSdk/                       # Settings store and stream for these tests
│   ├── fixtures/                      # Settings, themes, page, bar readings, trace pixels, pictures
│   └── TestHarness.h
├── Resources/
│   └── Info.plist
├── Scripts/
└── README.md

core/vectorscope/                      # From the repository's root
├── StereoAnalysis.h/cpp               # Goniometer mapping, correlation, band split, auto gain
├── PhosphorBuffer.h/cpp               # Afterglow intensity buffer and color table
├── ScopeLayout.h                      # Scope and correlation meter geometry
├── ScopeSettings.h/cpp                # Stored keys, ranges, defaults, and the settings the panel works with
├── ScopeThemes.h/cpp                  # Color theme presets
├── ScopeEngine.h/cpp                 # From sound to trace pixels, bar readings and layout
├── ScopePicture.h/cpp                # Grid, letters and correlation bars, drawn through a Canvas
├── FrameTiming.h                     # Time per frame, and how long the first live frame took
├── ScopePage.h/cpp                    # The preferences page's rows: labels, ranges, rules
├── StreamReady.h                      # How long a new stream took to have audio
├── fb2k/
│   ├── ScopePanel.h/cpp               # One panel without its window: engine, stream, settings, quitting
│   ├── ScopeSource.h/cpp              # Stereo sample pull from the visualisation stream
│   └── ScopeHost.h/cpp                # Settings store, change and quit notices, GUIDs
└── tests/
```

## Technical Details

- Samples come from `visualisation_stream_v2::get_chunk_absolute`; each frame reads the audio played since the previous frame.
- Everything in `core/vectorscope` outside `fb2k/` has no SDK or Cocoa dependency and is unit-tested standalone; the tests gate the build.
- The trace is a CPU intensity buffer (faded and added to each frame), color-mapped and shown as a layer image above the Core Graphics grid.
- A 60 fps `NSTimer` drives the view; it pauses when the view is hidden. The stream is kept while the view is in a window, because a new stream has no audio for the first seconds, and released when it leaves the window so the core can stop the visualisation backend.
- An `initquit` service releases all live streams before service teardown; holding a stream through shutdown aborts the app.
- Settings persist through `fb2k::configStore` under the `foo_jl_vectorscope.` prefix.

## License

MIT License - see LICENSE file
