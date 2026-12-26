# foo_jl_levelmeter

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/levelmeter.md)**

---

A peak, RMS and loudness meter UI element for foobar2000 macOS, with an optional analog VU look. Reads raw samples from the core `visualisation_manager` and draws digital bars with loudness and stereo figures, or backlit needle faces.

Contributed by [Scannou](https://github.com/Scannou).

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- Xcode 12+ with Command Line Tools (for building from source)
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

1. Download `foo_jl_levelmeter.fb2k-component` from Releases
2. Create folder: `~/Library/foobar2000-v2/user-components/foo_jl_levelmeter/`
3. Copy `foo_jl_levelmeter.component` into that folder
4. Restart foobar2000

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Run tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the unit tests of `core/levelmeter` and `Tests/` standalone (`--coverage`) |
| `preview.sh` | Render sample meter panels to PNG without foobar2000 (default output `build/preview/`); `--check` compares them with the references in `Tests/fixtures/preview` |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove build artifacts |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/` |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Usage

### Adding to Layout

1. **View → Layout → Enable Layout Editing Mode**
2. Right-click and choose **Add UI Element**
3. Select **Level Meter**

Layout file names: `level_meter` (also `Level Meter`, `levelmeter`, `vu_meter`, `VU Meter`, `vumeter`, `peak_meter`, `loudness_meter`, `foo_jl_levelmeter`, `jl_levelmeter`).

### Configuration

Access settings in **Preferences > Display > Level Meter**, or right-click the element and choose **Preferences...**.

See [docs/levelmeter.md](../../docs/levelmeter.md) for the full settings reference.

## Project Structure

```
foo_jl_levelmeter_mac/
├── src/
│   ├── UI/
│   │   ├── LevelMeterView.h/mm        # Flipped view with three layers, clicks
│   │   ├── LevelMeterController.h/mm  # View controller, 60 fps timer, glass, appearance
│   │   └── LevelMeterPreferences.h/mm # Preferences page, drawn from the rows in core
│   ├── Integration/
│   │   ├── ComponentInfo.h            # Component, layout and preferences names
│   │   └── Main.mm                    # Registration of the component, UI element and preferences page
│   ├── fb2k_sdk.h                     # SDK configuration
│   └── Prefix.pch                     # Precompiled header
├── Tests/
│   ├── LevelMeterPreferencesTests.mm  # The preferences page against the recorded table
│   ├── fixtures/                      # Reference pictures
│   └── stubs/                         # The SDK names that the page's test needs
├── Tools/
│   └── MeterPreview.mm                # PNG renderer behind Scripts/preview.sh
├── Resources/
│   └── Info.plist
├── Scripts/
└── README.md
```

Signal code, settings and logic lie in `core/levelmeter/` at the root of the repository, with its tests in `tests/`:

| File | Contents |
|------|----------|
| `Detectors.h/cpp` | RMS window, VU needle, PPM rectifiers |
| `TruePeak.h/cpp` | 4x polyphase true peak detector |
| `Loudness.h/cpp` | BS.1770 / R128 loudness, gating, loudness range |
| `StereoStats.h` | Correlation and balance |
| `MeterEngine.h/cpp` | Runs the detectors, display ballistics, one snapshot per frame |
| `MeterScale.h/cpp` | dB-to-position mapping, tick labels, VU face geometry |
| `MeterLayout.h/cpp` | Placement of bars, readouts, figures |
| `DisplaySettings.h` | Renderer settings and palette |
| `LevelMeterConfig.h` | Setting keys, defaults, limits, loaders |
| `LevelMeterThemes.h` | Colour theme presets |
| `MeterSession.h/cpp` | One panel from tick to tick: falling, rest, new track, resets |
| `MeterDisplay.h/cpp` | What the panel's layers show, context menu |
| `MeterPicture.h/cpp` | Draws a panel on a canvas; what a click hits |
| `BarPicture.h/cpp` | The digital meter's bars, scales and figures |
| `FacePicture.h/cpp` | The analog faces |
| `Pen.h/cpp` | Palette colours and text fitted to its box |
| `MeterPreferences.h/cpp` | Rows, texts and rules of the preferences page |
| `fb2k/` | SDK layer: sample source, panel, quit and track services, ids |

## Technical Details

- Samples come from the visualisation stream through `core/fb2k` (`VisStreamPull`); each frame reads the audio played since the previous frame, with a 1 s backlog so loudness misses no audio after a late frame.
- `core/levelmeter` is plain C++ without SDK (but for `fb2k/`) or Cocoa and is unit-tested standalone; the tests gate the build.
- `MeterPicture` draws through `MacCanvas` in `shared/mac` and needs no SDK, so `Scripts/preview.sh` can draw real meter panels (fed by the real engine) to PNG for design checks.
- A 60 fps `NSTimer` drives the view; the meter keeps measuring while its window is covered and stops measuring and redrawing once every reading has fallen to rest.
- An `initquit` service releases all live streams before service teardown; holding a stream through shutdown aborts the app.
- Theme colours are drawn in Display P3.
- Settings persist through `fb2k::configStore` under the `foo_jl_levelmeter.` prefix.

## License

MIT License - see LICENSE file
