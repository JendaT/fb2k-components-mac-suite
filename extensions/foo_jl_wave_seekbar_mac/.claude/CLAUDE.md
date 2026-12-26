# foo_wave_seekbar_mac - Claude Code Context

## Project Overview
foobar2000 macOS component displaying audio waveform as interactive seekbar.
**Status:** Feature-complete, code review cleanup done, ready for GitHub.

## Key Files

| Area | File | Purpose |
|------|------|---------|
| Registration | `src/Integration/Main.mm` | Component version, ui_element_mac factory |
| Playback | `core/wave_seekbar/fb2k/PlaybackEvents.cpp` | play_callback_static, waveform_init |
| Seekbar | `core/wave_seekbar/SeekbarScene.cpp` | One frame, and what the mouse, the wheel and the menus do |
| Waveform picture | `core/wave_seekbar/RenderPlan.cpp` | Styles as masks and their colours, and when they are made again |
| Overlays | `core/wave_seekbar/OverlayModel.cpp` | Scales, markers, loop, badges, readout, bar, menu items |
| Cursor effects | `core/wave_seekbar/CursorEffectModel.cpp` | What each effect draws; its numbers are in `CursorFx.h` |
| Layout, zoom | `core/wave_seekbar/SeekbarLayout.cpp`, `ViewFollow.cpp` | Where the parts go; zoom, pan and following the cursor |
| View | `src/UI/WaveformSeekbarView.mm`, `SeekbarPainter.mm` | Events to the scene; its drawing in Core Graphics |
| Mixer | `core/wave_seekbar/MixerController.cpp` | Loops, jumps, Snap clicks, and their way to the "Beat loop" DSP |
| Session | `core/wave_seekbar/SeekbarSession.cpp` | Track, waveform, grid, position checks, watchdog, locks, context menu |
| Host | `core/wave_seekbar/fb2k/SeekbarHost.cpp` | The session's player, waveform service and beat grids |
| Controller | `src/UI/WaveformSeekbarController.mm` | NSViewController: the session's panel, 60fps timer |
| Preferences | `core/wave_seekbar/SeekbarSettingsPage.cpp` | Rows with labels, ranges, rules, hints; the cache's texts |
| Preferences page | `src/UI/WaveformPreferences.mm` | Builds the controls from the rows |
| Config | `core/wave_seekbar/SeekbarSettings.h` | Keys, defaults, how stored values are read |
| Service | `core/wave_seekbar/fb2k/WaveformService.cpp` | Coordination, listener pattern |
| Cache | `core/wave_seekbar/WaveformDatabase.cpp`, `fb2k/WaveformCache.cpp` | SQLite WAL, SHA-256 keys; the tracks and the profile folder |
| Scanner | `core/wave_seekbar/fb2k/WaveformScanner.cpp` | input_helper on a worker thread |

## Build Commands
```bash
./Scripts/test_install.sh              # Build + install + test
./Scripts/build.sh --clean --install   # Clean build + install
ruby Scripts/generate_xcode_project.rb # Regenerate Xcode project
open foo_wave_seekbar.xcodeproj        # Open in Xcode
```

## Critical Patterns

**Config persistence:** Use `settingsStore()` (fb2k::configStore behind it) with the keys of SeekbarSettings.h, NOT cfg_var (doesn't persist on macOS v2).

**Settings updates:** `jl::wave_seekbar::settingsChanged().notify({})` (SeekbarServices.h); the view reloads, then its session.

**Memory safety:** `SeekbarSession` owns WaveformData via `std::unique_ptr<WaveformData>` - prevents use-after-free from async callbacks.

**Preferences layout:** Use `FlippedView` subclass with `isFlipped = YES` (macOS coords origin is bottom-left).

**Stereo rendering:** L channel at 75% height, R channel at 25% height, each symmetric from center.

## Features
- 2048 fixed buckets per track (min/max/rms per channel)
- Waveform styles: Solid (gradient bands 0-32), HeatMap, Rainbow
- Cursor effects: None, Gradient, Glow, Scanline, Pulse, Trail, Shimmer
- BPM sync from ID3 tags (BPM/bpm/TBPM/TEMPO fallbacks)
- Click-to-seek, stereo/mono display modes
- SQLite cache with zlib compression

## Install Path
```
~/Library/foobar2000-v2/user-components/foo_jl_wave_seekbar/foo_jl_wave_seekbar.component
```

## Related Resources
- Architecture: `docs/ARCHITECTURE.md`
- Knowledge base: `/Users/jendalen/Projects/Foobar2000/knowledge_base/`
- Plan file: `~/.claude/plans/humming-baking-sutton.md`

## Debug
```bash
pkill -x foobar2000; /Applications/foobar2000.app/Contents/MacOS/foobar2000
```
Shows console::info/error messages in terminal.
