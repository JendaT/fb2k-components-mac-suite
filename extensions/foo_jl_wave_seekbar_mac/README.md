# foo_jl_wave_seekbar

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/waveform.md)** | **[Changelog](CHANGELOG.md)**

---

An interactive waveform display and seekbar for foobar2000 macOS.

## Screenshots

![Waveform Seekbar in the Layered style with Split channels, the hover readout and the loudness summary](../../docs/images/waveform-layered-split.png)

![Waveform Seekbar in the Two-tone style (P31 green) with Split channels](../../docs/images/waveform-twotone-split.png)

![Waveform Seekbar in the Glow style with Split channels](../../docs/images/waveform-glow-split.png)

![Waveform Seekbar in the Heat style with Split channels](../../docs/images/waveform-heat-split.png)

![Waveform Seekbar in the Classic Solid style](../../docs/images/waveform-classic-solid.png)

GPU designs, 7 of 24 ([all of them](../../docs/waveform.md#gpu-designs)):

Canyon Sun (Light)

![Canyon Sun](../../docs/images/waveform-designs/canyon-sun.webp)

Towfish (Signal)

![Towfish](../../docs/images/waveform-designs/towfish.webp)

Hysteresis (Matter)

![Hysteresis](../../docs/images/waveform-designs/hysteresis.webp)

Light Cone (Structure)

![Light Cone](../../docs/images/waveform-designs/light-cone.webp)

One Wind (Arcade)

![One Wind](../../docs/images/waveform-designs/one-wind.webp)

Raked Ink (Craft)

![Raked Ink](../../docs/images/waveform-designs/raked-ink.webp)

Daybreak (Cosmos)

![Daybreak](../../docs/images/waveform-designs/daybreak.webp)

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

1. Download `foo_jl_wave_seekbar.fb2k-component` from [Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=waveform)
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the file
3. Restart foobar2000 when it asks

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Run tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the Core unit tests standalone |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove the build directory and the generated Xcode project |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/` |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Usage

### Adding to Layout

Open **View → Layout → Edit Layout...**, add a line with `waveform-seekbar` inside a splitter where you want the panel, and click **Apply**.

Layout names: `waveform-seekbar` (also `Waveform Seekbar`, `waveform_seekbar`, `foo_jl_wave_seekbar`, `jl_wave_seekbar`).

### In JL Shell

JL Shell places the seekbar itself and tells it where (`jl_host=shell`, `jl_slot=...`). In any shell slot the seekbar draws no background, blur or rounded corners of its own, follows the window's light or dark appearance (your "Use" choice still applies in classic layouts), ignores Lock Width and Lock Height and leaves them out of its menu.

- **Player bar** (`jl_slot=bar`): a compact waveform that fills the bar's height, with no time ruler, level scale or margins; the scroll wheel doesn't zoom.
- **Top band** (`jl_slot=top`): a large waveform with the time ruler on, whatever the Time ruler setting says; level scale and zoom follow your settings.
- **Other shell slots**: everything follows your settings.

### Seeking

- **Click** anywhere on the waveform to seek to that position
- **Drag** to scrub; playback follows the mouse
- The level scale beside the waveform does not seek

### Configuration

Access settings in **Preferences > Display > Waveform Seekbar**

Settings sit on four cards, plus the cache. Keys and values carried over from before the redesign keep their meaning (`waveform_style` 0-2, `display_mode`, `shade_played`, `played_dimming`, `cursor_effect`, `bpm_sync`, `gradient_bands`, colours, cache, lock size):

| Card | Setting | Description | Default |
|------|---------|-------------|---------|
| Appearance | Category | Classic (the styles below) or Light, Signal, Matter, Structure, Arcade, Craft: 20 animated designs drawn by the GPU, each with its own sliders. They show the whole track; zoom, glass, the level scale and the played part settings are Classic's (`docs/GPU-RENDERERS.md`) | Classic |
| Appearance | Design | The design within the category; remembered per category | First of the category |
| Appearance | Style | Layered (peak envelope around a momentary loudness body tinted by the spectral balance, on a dBFS axis, L and R in their own lanes); Simple: Two-tone, Glow, Heat (split L/R lanes, linear); Classic: Solid, Heat map, Rainbow (the original styles) | Simple — Two-tone |
| Appearance | Body tint | Layered: the body darker where bass dominates, lighter where highs do: Off, Subtle, Strong | Off |
| Appearance | Gradient bands | Classic Solid: steps from the centre out (0 = flat, up to 32) | 8 |
| Appearance | Channels | Stereo (L / R apart), Mono (mixed into one) or Split (L up, R down around one centre line) | Stereo |
| Appearance | Colours | Theme preset (the Spectrum Analyzer themes) and its light / dark waveform and background colours; editing a colour switches to Custom | P4 white |
| Appearance | Use | Which colour pair is drawn: System (follows foobar2000's appearance), Light mode or Dark mode | System |
| Appearance | Glass background | Translucent blur instead of the background colour | Off |
| Scales | Time ruler below the waveform | Ticks and m:ss labels; off gives the waveform full height | Off |
| Scales | Level scale on the right | dB labels in a gutter; off gives the waveform full width | On |
| Overlays | Text size | Readout, summary, cursor time and scale labels: 10, 12, 14 or 16 pt | 14 pt |
| Overlays | Readout on hover | Time, LUFS-S, peak, crest, correlation and Lo/Mid/Hi split under the mouse; click seeks. Follows the mouse, or sits top right, or bottom right above the summary | On, follows the mouse |
| Overlays | Elapsed time on the cursor | m:ss chip beside the playback cursor | Off |
| Overlays | Loudness summary | Integrated, LRA, true peak, PLR, clip count: Off, On hover, Always | On hover |
| Overlays | Clip markers | Red ticks on the top edge where the audio hits full scale (0 dBFS) for 3+ samples in a row; Brightness 20-100 % | On, 67 % |
| Played part | Shade played portion | Dim the part already played with the background colour | On |
| Played part | Dimming | How strongly it is dimmed (0-100 %) | 25 % |
| Played part | Cursor effect | None, Gradient, Glow, Scanline, Pulse, Trail, Shimmer at the cursor | None |
| Played part | Sync animations to track BPM | Animated effects follow the BPM tag | Off |
| Cache | Max size / Keep for | Disk space and days to keep unused analysis | 2048 MB, 180 days |

## Project Structure

```
foo_jl_wave_seekbar_mac/
├── src/
│   ├── Core/                        # Core's names for the Mac code
│   │   ├── WaveformConfig.h         # The settings in core under the Mac code's names
│   │   ├── TrackFeature*.h/cpp      # What the GPU designs need to know about a track, and its blob
│   │   ├── cfg_var_legacy_stubs.cpp # SDK compatibility
│   │   └── pfc_debug.cpp            # Debug build support
│   ├── UI/                          # Cocoa views
│   │   ├── WaveformSeekbarView.h/mm # The NSView around core's SeekbarScene
│   │   ├── SeekbarPainter.h/mm      # Its drawing in Core Graphics
│   │   ├── WaveformSeekbarController.h/mm # The panel: size, timer, glass, menu
│   │   ├── GpuEngine, GpuWaveView   # The GPU designs in Metal
│   │   ├── DesignList.h/mm          # The designs, as core's stored choice knows them
│   │   ├── DesignPanelMac.h/mm      # The design's view, live data and checks for core's SeekbarSession
│   │   └── WaveformPreferences.h/mm # Core's settings page as controls
│   ├── Integration/                 # SDK registration
│   │   ├── FeatureAnalysisMac.cpp   # The feature analysis, for core's scanner and cache
│   │   ├── GpuLive*.h/mm            # Live spectrum and levels for the designs
│   │   └── Main.mm                  # Component registration
│   ├── fb2k_sdk.h                   # SDK configuration
│   └── Prefix.pch                   # Precompiled header
├── Resources/
│   └── Info.plist                   # Bundle metadata
├── Tests/                           # Unit tests, and the view and cache against recorded references
├── Scripts/
│   ├── generate_xcode_project.rb    # Project generator
│   ├── build.sh                     # Build script (runs the unit tests first)
│   ├── run_tests.sh                 # Unit tests
│   ├── install.sh                   # Install script
│   ├── clean.sh                     # Clean script
│   └── test_install.sh              # Build + install for testing
├── docs/
│   └── ARCHITECTURE.md              # Technical documentation
└── README.md
```

The settings, themes, analysis, its cache (`WaveformDatabase`), geometry,
colours, effects, what a frame shows and what the mouse does (`SeekbarScene`),
the track, position checks and locked size (`SeekbarSession`), the preferences as data (`SeekbarSettingsPage`),
what is stored of the GPU designs (`DesignChoice`),
the mixer (`MixerController`) and the loop engine are in `core/wave_seekbar/` at
the repository's root, with their tests. Its `fb2k/` folder is the code on the foobar2000 SDK: the scanner,
the service, the cache's place in the profile, the "Beat loop" DSP, the playback events
and `SeekbarHost`, which joins a session to them.

## Technical Details

### Analysis

One decode pass per track (`TrackAnalyzer`, in parallel segments for long tracks), cached:
- Fine blocks of ~900-1000 frames (fewer, larger blocks past ~5.5 min): sample min/max and RMS per channel
- 100 ms hops: K-weighted (BS.1770) power, plain power and L*R per channel, Lo/Mid/Hi band power (250 Hz / 2 kHz Linkwitz-Riley, as the Vectorscope)
- Clip runs: 3+ consecutive samples at |x| >= 0.9999
- Summary: integrated loudness (BS.1770-4 gating), LRA (EBU Tech 3342), true peak (4x oversampled), PLR, clip count
- Loudness, true peak and clips take every channel (surround weighted 1.41, LFE left out); the first two are drawn
- Per-column values are aggregated from the blocks at draw time, so a resize never re-decodes
- Stored zlib-compressed with levels in 0.01 dB steps and samples in 16 bits up to +6 dBFS (~100-300 KB per track)

### Scanning Performance

- Local tracks longer than about a minute are analysed in up to 64 segments in parallel on the foobar2000 CPU thread pool, one decoder per worker; each segment starts 1 s early so the filters settle, and segments join into exactly one sequential pass (unit-tested)
- Remote, non-seekable and slow-seeking inputs, and any segment failure, use one sequential pass (about 0.9 s of analysis per 10 minutes of stereo on top of decoding)
- Background scanning with GCD
- Cancellation support for track changes

### Cache

- Location: `~/Library/foobar2000-v2/waveform_cache/waveforms.db`
- SQLite with WAL mode for concurrent access
- SHA-256 hash keys for file identification
- Default max size: 2048 MB
- Automatic LRU eviction when limit reached
- Clear Missing Files removes the entries of local files that no longer exist; streams and files on a volume that is not mounted are kept

### Rendering

- The waveform's layers are cached as greyscale masks per track, pixel size and style family, then coloured into one composite per theme and style; a theme change recolours without re-analysis
- Frames draw the composite, dim the played part with an overlay of the background shaped by the cursor effect, then the cursor and overlays
- One column per screen pixel (merged blocks on narrow views, interpolated on wide ones)
- While a window is being resized the composite is drawn stretched; the masks are rebuilt once when the resize ends
- Deep / hot / guide colours derive from the theme accent in OKLCH
- Unit tests (`Scripts/run_tests.sh`, run by `build.sh`) cover the analysis, column aggregation, shapes, colour tokens and overlay formatting

## Troubleshooting

### Component doesn't load

1. Check Preferences > Components for error messages
2. Verify the component is in `~/Library/foobar2000-v2/user-components/foo_jl_wave_seekbar/foo_jl_wave_seekbar.component`
3. Try rebuilding with `./Scripts/build.sh --regenerate --install`

### Waveform not displaying

1. Wait for the scan to complete (check console for progress)
2. Verify the track format is supported
3. Check cache directory permissions

### Build errors

1. Ensure the SDK is built (see [Building from Source](../../README.md#building-from-source) in the main README)
2. Regenerate the project: `./Scripts/clean.sh && ./Scripts/build.sh --install`

## Credits

- Based on [foo_wave_seekbar](https://github.com/zao/foo_wave_seekbar) for Windows by zao
- Uses algorithms and data structures from the original implementation

## License

MIT License - see LICENSE file

## Changelog

See [CHANGELOG.md](CHANGELOG.md).
