# foo_jl_playback_controls

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

Compact playback control panel for foobar2000 macOS with transport buttons, volume slider, and customizable track information display.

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

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

### From Binary

No release has been published yet; build from source as above.

## Usage

### Layout Editor Names

Open **View → Layout → Edit Layout...**, add a line with one of these names inside a splitter where you want the panel, and click **Apply**:

| Recommended | Also Accepted |
|-------------|---------------|
| `playback_controls` | `Playback Controls`, `PlaybackControls`, `transport`, `transport_controls` |

`playback-controls` (with a hyphen) is foobar2000's built-in element, not this one.

### Options

There is no preferences page. Right-click the panel for **Edit Layout** (drag the buttons to reorder them; a long press also starts it) and **Display Mode** (Full or Compact).

### In JL Shell

In JL Shell's player bar (and the band across the top) the panel uses a stacked layout: the track name (the top row format) on a row of its own across the full width, and below it Previous, Stop, Play/Pause, Next, the time (the bottom row format) and the volume. It draws no background, so the shell's bar shows through. Hover over the track name for the whole text; click it to jump to the playing track. Edit Layout, Display Mode and the button order belong to the classic layout and don't apply there, and the panel has no context menu of its own. Anywhere else in the shell, and in other layouts, the panel looks as before.

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove build artifacts |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/` |
| `run_tests.sh` | SDK-free unit tests in `Tests/`; `build.sh` runs them first |

## License

MIT License - see LICENSE file
