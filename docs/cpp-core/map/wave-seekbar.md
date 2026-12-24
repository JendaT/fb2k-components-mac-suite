# Extraction map: Waveform Seekbar

Slice: `extensions/foo_jl_wave_seekbar_mac` (component 2.1.1). Read at branch `dev/cpp-core`; nothing was built or run for this map.

**Result.** 56 source files, 14,630 lines. By estimate about 9,410 lines can be core, 1,890 the SDK layer and 3,330 stay Mac code (or are dropped on Windows). Half of the core is plain C++ already. The rest sits mostly in one file, `WaveformSeekbarView.mm` (3,744 lines), which holds the mixer state machine, the view-follow logic, hit testing, layout and the text of every overlay. None of that has tests.

There is almost no Foundation in this component: no class M files exist. The blockers are CoreGraphics types, GCD blocks, the SDK in `Core/`, SQLite, zlib and CommonCrypto. The view also reads and stores settings, looks up the beat grid service and writes to the console itself.

Target paths are a proposal and follow the layout in the Vectorscope Windows design:

- `shared/wave_seekbar/core/` (written `core/` below)
- `shared/wave_seekbar/fb2k/` (written `fb2k/`)
- `extensions/foo_jl_wave_seekbar_mac/src/` (written `mac/`)

Classes: P = already plain C++; M = mechanical conversion; S = split needed; F = SDK layer for both platforms; N = native only. "C/F/N" is the estimated split of the file's lines into core / SDK layer / native. Line numbers are of the current files.

## Files

### Root

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `src/Prefix.pch` | 33 | N | stays | 0/0/33 | Mac precompiled header. Shared files must include what they use, not lean on it. | none |
| `src/fb2k_sdk.h` | 20 | F | `fb2k/fb2k_sdk.h` | 0/20/0 | Relative SDK include. | none |

### Core

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `BeatJump.h` | 228 | P | `core/` | 228/0/0 | Nothing. Uses `shared/jl_beatgrid_types.h` through PhraseMarkers.h. | BeatJumpTests.cpp |
| `CachePolicy.h` | 140 | P | `core/` | 140/0/0 | Compiles, but the rules are macOS rules: `volumeRootOf` knows only `/Volumes/`, `MissingFileCheck` wants paths starting with `/`, `errorMeansMissing` takes POSIX errno. Windows needs a drive and UNC rule. On Windows as written nothing would ever count as missing. Uses `std::move` without `<utility>`. | CachePolicyTests.cpp |
| `ColumnAggregator.cpp` | 236 | P | `core/` | 236/0/0 | Nothing. | through TrackAnalyzer, LayeredShape and SimpleShape tests |
| `ColumnAggregator.h` | 57 | P | `core/` | 57/0/0 | Nothing. | as above |
| `ConfigHelper.h` | 102 | S | keys to `core/SeekbarSettings.h`, access to `fb2k/SettingsStore.h` | 55/47/0 | `getConfigInt/Bool`, `setConfigInt/Bool` call `fb2k::configStore`. The key names are plain. | none |
| `CursorFx.h` | 783 | P | `core/` | 783/0/0 | Line 559 names a variable `near`, which `<windows.h>` defines as an empty macro: rename it. | CursorFxTests.cpp |
| `GradientBandTable.h` | 49 | P | `core/` | 49/0/0 | Nothing. | GradientBandTableTests.cpp |
| `LayeredShape.h` | 83 | P | `core/` | 83/0/0 | Nothing. | LayeredShapeTests.cpp |
| `LoopEngine.h` | 790 | P | `core/` | 790/0/0 | Nothing. Template over the sample type, single-threaded. | LoopEngineTests.cpp (1,444 lines) |
| `MaskPaths.h` | 73 | S | `core/MaskPaths.h` + a small sink in `mac/` | 73/0/0 | `CGContextRef` and `CGFloat` only. `fillInRuns`, `heightAt`, `addBand`, `addHalfShape` become templates over a path sink (moveTo, lineTo, close, fill). | MaskPathsTests.cpp (links CoreGraphics) |
| `OverlayText.h` | 100 | P | `core/` | 100/0/0 | UTF-8 literals (U+2212, infinity sign, em dash) need `/utf-8`. `std::atof` without `<cstdlib>`. `snprintf` follows the C locale. | OverlayTextTests.cpp |
| `PhraseMarkers.h` | 431 | P | `core/` | 431/0/0 | Nothing. | PhraseMarkersTests.cpp |
| `ShellHostParams.h` | 149 | S | `core/ShellHostParams.h`, `mac/ShellHostParamsMac.h` | 130/0/19 | `fromParameters(id)` (132-147) under `__OBJC__`. It is a reader of NSDictionary into the string map the core already takes. | ShellHostParamsTests.mm |
| `SimpleShape.h` | 84 | P | `core/` | 84/0/0 | Nothing. | SimpleShapeTests.cpp |
| `ThemeTokens.cpp` | 139 | P | `core/` | 139/0/0 | Nothing. | ThemeTokensTests.cpp |
| `ThemeTokens.h` | 61 | P | `core/` | 61/0/0 | Type is called `RGB`, also a function-like macro in `<windows.h>`: `RGB{...}` is safe, `RGB(...)` is not. No use of the second form today. | ThemeTokensTests.cpp |
| `TrackAnalyzer.cpp` | 568 | P | `core/` | 568/0/0 | `#pragma mark` warns on MSVC. | TrackAnalyzerTests.cpp |
| `TrackAnalyzer.h` | 210 | P | `core/` | 210/0/0 | Nothing. | TrackAnalyzerTests.cpp |
| `WaveformCache.cpp` | 639 | S | `core/WaveformStore.cpp`, `fb2k/WaveformCache.cpp` | 500/139/0 | `metadb_handle_ptr`, console, profile path, CommonCrypto SHA-256, `mkdir`/`stat` (UTF-8 paths need the wide calls on Windows, and `st_dev` has no direct counterpart), `TMPDIR`; SQLite is not the standard library. See "Splits". | only the policy: CachePolicyTests |
| `WaveformCache.h` | 117 | S | as above | 100/17/0 | As above. | none |
| `WaveformColorMap.h` | 126 | P | `core/` | 126/0/0 | `M_PI` (line 116): use `std::numbers::pi`. | WaveformColorMapTests.cpp |
| `WaveformConfig.cpp` | 13 | F | delete | 0/13/0 | Has no code. | none |
| `WaveformConfig.h` | 238 | S | `core/SeekbarSettings.h`, `fb2k/SeekbarIds.h` | 165/73/0 | SDK included for 11 legacy cfg GUIDs and `guid_preferences_page`. The enums, defaults, ranges, `cursorEffectFromStored`, `cursorEffectAnimates`, `cursorEffectSyncsToBeat` are plain. | none |
| `WaveformData.cpp` | 352 | P | `core/` | 352/0/0 | zlib (`compress2`, `uncompress`) is not the standard library: vendor it or inject a codec. Fields are copied in host byte order (little-endian on both). | through TrackAnalyzerTests |
| `WaveformData.h` | 95 | P | `core/` | 95/0/0 | Nothing. | as above |
| `WaveformGeometry.h` | 192 | P | `core/` | 192/0/0 | Nothing. Origin is bottom left. | WaveformGeometryTests.cpp |
| `WaveformScanner.cpp` | 329 | S | `fb2k/WaveformScanner.cpp` | 30/299/0 | GCD with block syntax at 51, 75, 127. Everything else is SDK both platforms have (`input_helper`, `cpuThreadPool::runMultiHelper`, `filesystem::g_is_remote_or_unrecognized`, `pfc::getOptimalWorkerThreadCount`). To core: `declaredFrames` (143-149) and the channel weights (155-166), taking plain numbers; the weights read `audio_chunk` channel flags, so the SDK layer must translate those. | none |
| `WaveformScanner.h` | 65 | F | `fb2k/` | 0/65/0 | Nothing. The `WaveformScanOperation` forward declaration is dead. | none |
| `WaveformService.cpp` | 327 | S | `core/RequestTable.h`, `fb2k/WaveformService.cpp` | 150/177/0 | GCD blocks at 155, 159, 197. The request, pending and listener rules can be a template over the track key. | none |
| `WaveformService.h` | 124 | S | as above | 50/74/0 | As above. | none |
| `WaveformThemes.h` | 78 | S | `core/WaveformThemes.h`, `fb2k/SettingsStore` | 60/18/0 | `applyThemeToConfig` and `themeMatchingConfig` read and write configStore. Make them work on four colours. | none |
| `ZoomRange.h` | 100 | P | `core/` | 100/0/0 | Nothing. | ZoomRangeTests.cpp |
| `cfg_var_legacy_stubs.cpp` | 73 | N | stays | 0/0/73 | Supplies symbols missing from the Mac SDK library. Not wanted on Windows. | none |
| `pfc_debug.cpp` | 37 | N | stays | 0/0/37 | Same, with `__builtin_debugtrap`. | none |

### Integration

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `BeatLoop.h` | 119 | S | `core/DeckStatus.h`, `fb2k/BeatLoop.h` | 40/79/0 | Nothing. `Status` and the two timing constants belong in core, the mixer needs them. | none |
| `BeatLoop.mm` | 454 | S | `core/DeckBridge.h`, `fb2k/BeatLoop.cpp` | 50/404/0 | An unused Foundation import, `dispatch_after` in the live-edit watch (263-267), ConfigHelper. SDK services: `dsp_config_manager_v3::acquire_live_edit_scope`, `output_manager_v2`, `visualisation_manager`. To core: `Bridge` (36-72) and the save/restore decision of `applyMixerBuffer`. | LoopEngineTests cover the engine, not the bridge |
| `BpmDependency.h` | 15 | N | stays | 0/0/15 | Returns `JLDependencyManager`. | none |
| `BpmDependency.mm` | 38 | N | stays | 0/0/38 | Objective-C installer of a Mac bundle. Not only an installer: after an install it switches phrase markers on and posts the settings change (32-35), and it checks availability through `jl_beatgrid`. That rule is portable. The descriptor (component `foo_jl_bpm`, minimum 0.1.0, tag prefix `bpm-v`, asset `foo_jl_bpm.fb2k-component`) is data for a Windows installer, if one is made. | DependencyCoreTests, DependencyReleaseTests test the shared part |
| `ComponentInfo.h` | 20 | F | `fb2k/ComponentInfo.h` | 0/20/0 | Nothing. Names and layout aliases. | none |
| `DebugFakeBeatgrid.mm` | 32 | F | `fb2k/DebugFakeBeatgrid.cpp` | 0/32/0 | Rename, and the guard: `#if DEBUG` is a Mac build setting, MSVC defines `_DEBUG`. Registers only with `WAVESEEK_BEATGRID_FAKE=1`. | none |
| `JLComponentInstallerUnit.mm` | 10 | N | stays | 0/0/10 | Compiles the shared Objective-C installer into this bundle. | none |
| `JLDependencyGateUnit.mm` | 11 | N | stays | 0/0/11 | Same, for the gate view. | none |
| `JLDependencyPrefix.h` | 12 | N | stays | 0/0/12 | Objective-C class renames per component. | none |
| `Main.mm` | 80 | S | `fb2k/ComponentVersion.cpp`, `mac/Main.mm` | 0/20/60 | `ui_element_mac` and NSDictionary parameters. About text and version declaration can be shared, but the text says macOS and `VALIDATE_COMPONENT_FILENAME("foo_jl_wave_seekbar.component")` names a Mac bundle; both need a value per platform. | none |
| `PlaybackCallback.h` | 51 | S | `fb2k/PlaybackEvents.h`, `mac/` adapter | 0/40/11 | Stores the Objective-C controllers. Replace by a C++ listener interface. | none |
| `PlaybackCallback.mm` | 180 | S | `fb2k/PlaybackEvents.cpp`, `mac/` adapter | 0/150/30 | `__weak` controller list and `dispatch_async` to the main queue (64, 80, 93, 112). `extractBpmFromInfo`, `on_init` also calls the Objective-C `[waveseekBpmDependency() resumeAfterLaunch]` (170), which must move to the adapter. `extractBpmFromInfo`, `play_callback_static` and `initquit` are SDK code. | none |

### UI

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `CursorEffectPainter.h` | 124 | S | `core/CursorEffectModel.h`, `mac/` | 60/0/64 | CoreGraphics types. `Colour`, `EarthColours`, `SparkGeometry` are plain once CGFloat is `double`. | none |
| `CursorEffectPainter.mm` | 500 | S | `core/CursorEffectModel.cpp`, `mac/CursorEffectPainter.mm` | 220/0/280 | CoreGraphics; Accelerate (`vImageScale_Planar8`, 291-296). See "Splits". | the maths: CursorFxTests |
| `WaveformPreferences.h` | 20 | N | stays | 0/0/20 | View controller declaration. | none |
| `WaveformPreferences.mm` | 1039 | S | `core/SettingsSchema.h`, `fb2k/`, `mac/` | 300/10/729 | AppKit controls. See "Splits". | none |
| `WaveformSeekbarController.h` | 40 | N | stays | 0/0/40 | View controller declaration. | none |
| `WaveformSeekbarController.mm` | 787 | S | `core/SeekbarSession`, `fb2k/SeekbarHost.cpp`, `mac/` | 160/140/487 | Objective-C owner of SDK handles, NSTimer. See "Splits". | none |
| `WaveformSeekbarView.h` | 113 | N | stays | 0/0/113 | NSView. Its `WaveformCursorEffect` enum repeats `waveform_config::CursorEffect` and can go. | none |
| `WaveformSeekbarView.mm` | 3744 | S | `core/` (six modules below), `mac/` | 2440/50/1254 | NSView, NSEvent, CoreGraphics, NSAttributedString, NSFont metrics, NSNotification, `backingAlignedRect`, `dispatch_after` (3422), `CFAbsoluteTimeGetCurrent`. SDK: configStore reads and writes (597-666, 731-740, 2748, 2753, 3346, 3373, 3527), `jl_beatgrid` lookup (560-561), `beatloop::` calls, console formatters. See "Splits". | none |

## Splits

### `WaveformSeekbarView.mm`

Six core modules, about 2,440 lines without the SDK calls inside them (settings store, deck, console), which go behind interfaces. Each takes plain numbers and returns plain values; the clock is a parameter.

| Core module | Current code (lines) | About | What stays native |
|---|---|---:|---|
| `SeekbarSettings` | `reloadSettings` (597-666): clamps, fallbacks for unknown values, 16 or 32 beats, allowed text sizes and beat sizes. `familyOf`, `usesLanes` (89-101) | 85 | Fonts, view invalidation |
| `MixerController` | `settledPosition`, `currentSeconds`, `seekTo:showing:`, `setLoop`, `endLoop` (2777-2833); the whole DSP section (2835-3226): arm and pre-roll, request with fallback seek, `deckSeekTo:by:onBeat:`, `seekLandingFor`, `pollDeck`, `measureTrackTime`, `measureClock`, `measureSeekGapAt`, `displayedTimeFor`, `updateReserveAt`; the actions (3250-3342, 3371-3395): move, jump, toggle, resize; `followLoopAt` (3400-3440); console lines (3015, 3156, 3446) | 610 | Main-queue timer for the scheduled loop end; owner identity (a pointer) |
| `ViewFollow` | Mask coverage test and range to build (1317-1345), the stretch decision (1357-1374), `following`, `followCursor`, `holdSpot`, `takeJumpSpot`, `takeFollowSpot` (1389-1461); zoom and pan maths (3638-3698) | 165 | Images, reading wheel and pinch events |
| `SeekbarLayout` | Constants (59-278), `lanesFor` (136-148), `rulerHeight`, `waveformRect`, `cursorRectFor`, `laneCount` (1218-1259), guide lines (1263-1309), cursor and chip place (1937-1990), badge row, zoom button, summary box (2195-2215, 2294-2300), readout box and rows (2306-2435), ruler ticks and labels (2448-2489), level scale marks with overlap rule (2494-2560), bar segments with their three stages (2622-2667), loop rectangle (2758-2775); hit testing in mouseDown order (3496-3539), `secondsAtX` (3573-3577), click and drag to a time with Snap (3586-3614) | 830 | Text width and height (injected), pixel alignment to the window, drawing |
| `OverlayModel` | Text runs with colour roles: `phraseLineNear` (2095-2124), summary line (2266-2292), readout rows, phrase marker list with state, thinning and one-per-pixel rule (2002-2092), clip markers (2129-2150), menu entries (2710-2755, 3350-3360), accessibility value and 5 s step (3715-3742) | 330 | Attributed strings, NSMenu, SF Symbol |
| `RenderPlan` | Outline runs `strokeEdge` (304-325), mask geometry for the three families (854-982), `paints` (985-1020), column colour strips and Solid's gradient stops (1065-1154), the six simple cursor effects (1567-1713), `gridAtPlayback`, `animationFrequency`, `animationTime` (1538-1563), `fxLevels`, `edgesAtX`, spark and level functions (1728-1850), effect parameters (1857-1926) | 470 | Bitmaps, clipping to masks, gradients, blend modes |

`barSegmentsFor:box:` is the model for the rest: drawing and hit testing already use the same rectangles. Four spots compute state inside drawing and must be turned round first:

- the readout (2306-2435);
- the phrase marker hits (`_phraseHits`, filled while drawing at 2052, read by the readout);
- `_maskPlacement`, set while the masks are drawn and read by the readout and the effects;
- the `beats` getter (2567-2577), which rebuilds the list on demand, also from drawing, and then calls `endLoop`. Make the rebuild an explicit event when grid, follow setting or duration changes.

Drawing the phrase markers also writes console lines (`_phraseNoneLogged`).

### `WaveformSeekbarController.mm`

- **Core, `SeekbarSession`, about 160 lines:** `wantsBeatGrid` (165-173); the watchdog decision (500-543: 30 s, one retry, wait while a scan runs); the redraw decision (591-611); locked length from points or screen share (719-734, 746-760); colour mode with the host's pin (110-119); the retry when the view appears without a waveform (340-345).
- **SDK layer, `SeekbarHost`, about 140 lines:** `fetchPhraseGrid` (178-213), `SeekbarGridNotify` (27-31, 784-787), `syncWithCurrentPlayback` (366-397), the two service listeners with the location comparison (282-314), seek and position reads (621-643), `applyMixerAudio` (708-713).
- **Native:** constraints, blur view, appearance, timers, context menu, preferences window.

### `WaveformPreferences.mm`

- **Core, `SettingsSchema`, about 300 lines:** one table of settings with key, default, range, choices (label and stored value), hint text and card (labels now in 280-639); load validation (654-725); enable rules `updateStyleHint`, `updatePlayedControls`, `updatePhraseControls` (769-784, 936-953) and those inline in `checkboxChanged`; cache size and status text (115-120, 751-760, 1002-1005). Both preference pages can be built from it.
- **SDK layer:** page name, GUID and parent (1017-1039), except `instantiate`.
- Ranges that exist only in the number formatters: cache size 1-10,000 MB, retention 1-3,650 days. They belong in the schema.
- **Native:** all controls, column layout, colour wells, alerts, and the background run of Clear Missing Files (988-994), whose result goes to the page open at that time.

### `CursorEffectPainter.mm`

- **Core, about 280 lines with the header:** mirrored glow stops (107-137), spark and ember placement with colour and alpha batches (156-180, 336-347), `stepFire` (204-238), the heat grid of the fire row up to the softened rows (240-282), pixel size and palette (287-305), crack tile pixels (379-399), scorch zone and wash stops (415-445). `stepFire` keeps its own clock state: 120 steps a second, at most 6 a frame, one step after a gap over 0.5 s. The palette is copied in host byte order.
- **Native:** image creation, clip to mask, tiling, screen blend. The Mac keeps vImage for scaling; a portable scaler would change pixels.

### `WaveformCache.cpp`

- **Core, `WaveformStore`:** schema, statements, get, store, touch, prune, `enforceSizeLimit` (fine detail goes first), `removeMissingFiles`, stats. Its key is a struct of path, subsong, size and timestamp. Clock, hash, log and file probe are injected.
- **SDK layer:** key facts from `metadb_handle_ptr`, database path from the profile, `extract_native_path`.

## Behaviour that must not change

**Strings**
- No code here indexes strings by UTF-16 unit, normalizes, or collates. All strings are UTF-8 or literals. Paths go into the cache key byte for byte as foobar2000 gives them: do not normalize or change case.
- Overlay text uses U+2212 for minus, the infinity sign and an em dash for unknown values. Numbers show a decimal point; today that relies on the process keeping the C locale for `snprintf`.
- BPM is read from the tags `BPM`, `bpm`, `TBPM`, `TEMPO` in that order, with `atof` semantics.

**Stored settings**
- All live in configStore under `foo_wave_seekbar.` as integers, booleans as 0 or 1: `waveform_style`, `gradient_bands`, `body_tint`, `display_mode`, `hover_readout`, `readout_position`, `loudness_summary`, `clip_markers`, `clip_marker_opacity`, `overlay_text_size`, `time_ruler`, `level_scale`, `shade_played`, `played_dimming`, `cursor_effect`, `bpm_sync`, `cursor_time`, `glass_background`, `color_mode`, `zoom_enabled`, `zoom_detail`, `phrase_markers`, `phrase_length`, `phrase_break_colours`, `phrase_follow_grid`, `controls_mode`, `zoom_follow`, `mixer_output_buffer_ms`, `mixer_saved_output_buffer_ms`, `beat_size`, `snap_to_beat`, `grid_mode`, `cache_size_mb`, `cache_retention_days`, `wave_color_light`, `bg_color_light`, `wave_color_dark`, `bg_color_dark`, `lock_width`, `locked_width`, `lock_height`, `locked_height`, `lock_relative`, `locked_width_share`, `locked_height_share`.
- Enum numbers are fixed. Styles are 0-6. Cursor effects are 0-9; a stored 5 (Trail, retired) loads as Gradient and an unknown value as None. The shares are millionths of the screen.
- Fallbacks differ and must stay as they are: some settings clamp to the nearest value, others (style, gradient bands, text size, beat size) go back to the default. The menus store the position for colour mode, body tint, channels, readout position and summary, and tags for style, bands, text size, controls, mixer buffer, follow, phrase length and cursor effect.
- Reading a locked size can write: a missing share is worked out from the points and stored (controller 719-734). A lock counts only from 100 points width or 40 points height.
- The bar and menus of one panel store shared settings and tell all panels (controls, Snap, follow). Reset zoom also stores `zoom_follow` = None. `beat_size` is stored without telling the others (3371-3373), and so are the cache size and retention.
- The JL Shell slot overrides settings when drawing (ruler, level scale, margins, wheel, colour pin, locks); the stored values stay.
- The chosen theme is not stored; it is found by comparing the four colours. Colours are 0xAARRGGBB, read as Display P3 on the Mac. Three colour spaces meet: theme colours are P3, wave and background are converted to device RGB for the effects' dimming (1475, 1629, 1695), and the fire is sRGB.
- `mixer_saved_output_buffer_ms` holds the user's own output buffer while the mixer is on, and is restored after a crash or quit. Losing it leaves the user's playback setting changed.

**Cache**
- `<profile>/waveform_cache/waveforms.db`, WAL, tables `waveforms` and `waveform_detail`. The key is the SHA-256 of `path|subsong|size|timestamp`.
- Blobs: 4-byte raw size, then a zlib stream; serialization version 3, detail version 1, 64 MiB limit on the raw size. Any other version, or a size that does not fit the header, counts as not cached. An existing Mac cache must open and hit after the split, or every track is analysed again.
- Get and has leave their statement on a row, so all statements are reset before `VACUUM` in Clear Cache. Clear Missing Files deletes in one `BEGIN IMMEDIATE` transaction, checks files without the lock and leaves `VACUUM` out on purpose. The size limit is applied only at startup and after fine detail is stored.
- Clear Missing Files removes only on proof: a local `file://` path, ENOENT or ENOTDIR, and the volume mounted.
- Results must stay equal whether a track is analysed in one pass or in segments.

**Identity**
- Layout element GUID `7A3F8B12-4C5D-6E7F-8A9B-0C1D2E3F4A5B`, preferences page `ABCD1234-5678-9ABC-DEF0-123456789ABC`, loop DSP `795D5E97-EF6B-4587-A637-FC2D2D985942`, and all layout aliases. The DSP GUID is stored in the user's DSP chain.

**Order and timing**
- The view holds raw pointers to the waveform, the fine detail and the beat grid. The new one is set before the old one is released, and cleared before a release.
- A cached waveform is delivered inside the request call. The fine detail is announced before the waveform. Listeners are called outside the listener lock only. When the second cache check hits (`WaveformService.cpp` 72-81), callback and listeners run with `m_pendingMutex` held, so a listener that asks `isScanning` or cancels there would lock up. `PlaybackCallback` likewise holds `g_controllersMutex` while it runs every panel's handler.
- A new scan always cancels the running one. A cancelled scan is recognised on the worker, not again on the main queue, so a late result can still arrive; listeners compare the track.
- Playback events reach the panels one main-queue turn after foobar2000 sends them; Stop cancels the scan at once and tells the panels afterwards. The view expects this order (`ownSeekPendingFor` handles the seek note that comes after its own seek).
- Mixer requests: an armed seek older than 2 s is dropped, and a flush clears the queued actions. A change of the mixer's output buffer restarts playback once.
- At quit the loop DSP lets go of its services before the waveform service shuts down.
- Position checks run at 60 Hz also while a parent view is hidden or the view has no window, because a loop goes on (controller 575-590). They stop in `viewWillDisappear` (348-351). Low latency and reserve lapse after 1 s without a check.
- The view times pending seeks, armed seeks and effects with wall-clock time (`CFAbsoluteTimeGetCurrent`), BeatLoop uses `steady_clock`. A change to one monotonic clock shifts the phase of effects that run without beat sync, and Earthcrusher's flicker.
- A click tests in this order: bar segment, rest of the bar, Option-drag of the loop, zoom button, seek. A click on the level scale does nothing.
- Drawing constants tied to CoreGraphics speed (`kFillChunk` 32, `kEdgeChunk` 16, `kClassicStrokeRun` 256) also decide single pixels where runs meet. Keep them on the Mac.

**Numbers**
- Clang on arm64 may fuse multiply and add; MSVC may not. Do not expect bit-equal analysis on both platforms. Caches are per machine, so it does no harm; tests need tolerances.
- `long` is 32 bits on Windows. The current uses (beats, bars, pixels) fit; frame counts already use 64-bit types.

## Dependencies on other components

- **BPM Analyzer** supplies beat grids through `shared/jl_beatgrid_api.h` (SDK service) and `shared/jl_beatgrid_types.h` (plain, frozen layouts). Phrase markers, the mixer and beat-synced effects need it. Without it those parts are off and the rest works, so Windows can ship first without it.
- **JL Shell** passes slot parameters (`ShellHostParams.h`). A Windows version without it uses the Classic presentation.
- **Vectorscope:** the 250 Hz and 2,000 Hz crossovers are copied constants, no shared code.
- **Shared Mac headers:** `ThemeColor.h`, `PixelSnap.h`, `PreferencesCommon.h`, `jl_dependency/`. `component_info.h` and `common_about.h` are usable on both; the first has an Objective-C part under `__OBJC__`. `version.h` holds the version.

## Facilities needed

| Facility | For |
|---|---|
| Settings store interface with a configStore version and a test version | settings, themes, preferences, mixer buffer |
| Beat grid interface | view and session, so core never includes `jl_beatgrid_api.h` |
| Player interface: position, length, seek, playing or paused | MixerController, SeekbarSession |
| Deck interface: status, arm, request, reserve | MixerController against BeatLoop, or LoopEngine in tests |
| Settings-changed signal in C++ | replaces the notification `WaveformSeekbarSettingsChanged`, which all panels and the page use |
| Main thread, worker and delayed calls | scanner, service, loop end. The SDK has `fb2k::inMainThread`, `fb2k::inCpuWorkerThread`, `fb2k::splitTask` and `callLater` (`timer.h`); order and priority against GCD need checking. Includes a main-thread check and a repeating timer |
| Cancellation token with a generation, over `abort_callback` | scanner, service |
| Thread-safe list of weak listeners | panels in PlaybackCallback (`__weak` today), service listeners |
| Monotonic clock as a parameter | mixer, follow, effects |
| Log sink | console lines now written from the view, cache and settings helpers |
| zlib and SQLite on Windows | blobs and cache. Neither is standard library: decide whether core may use vendored C libraries |
| SHA-256 | cache key |
| File probe: missing or not, volume identity, with a rule per platform | Clear Missing Files |
| Profile folder, folder creation and UTF-8 to wide paths | cache database |
| Channel layout from SDK flags to plain weights | loudness of surround tracks |
| Point, rectangle and colour types, path sink | layout and masks |
| Display scale, pixel snapping and screen size | layout, masks, locked sizes |
| Input events in plain form (position, modifiers, wheel, pinch) | mouse order, zoom and pan |
| 8-bit image scaler, native or portable | fire row; vImage on the Mac |
| Text measuring interface | bar, chip, readout, summary, scales |
| Number formatting and parsing that ignore the locale | overlays, BPM tag |
| Build rules: `/utf-8`, `NOMINMAX`, one debug switch for both compilers | all shared files; `DEBUG` against `_DEBUG` |

Not needed: JSON, HTTP, Unicode normalization, locale compare.

## What the Windows version must supply natively

- A Default UI element with its window, a 60 Hz timer that goes on while hidden if a loop is to follow, DPI changes, visibility.
- Direct2D: grey masks used as opacity masks, the coloured composite, gradients, tiled images. The screen blend needs a Direct2D effect or drawing in software. Edges will not match CoreGraphics pixel for pixel.
- DirectWrite text in a fixed-width font in regular, semibold and bold; an icon for the cog (SF Symbols do not exist).
- Flip from the core's bottom-left origin to top-left, in one place.
- Colours from Display P3 to the screen, as decided for the Vectorscope.
- Input: wheel (a notch is 120 units and counts as one line), horizontal wheel, Shift with the wheel (AppKit turns that into horizontal scroll by itself), pinch, Alt in place of Option, mouse capture for drags, mouse leave.
- Popup menus, a WTL preferences page with colour pickers, dark mode, UI Automation in place of the slider accessibility role.
- No counterpart planned: glass background, JL Shell slot, the BPM Analyzer installer. Lock Width and Lock Height need a decision; Default UI sizes its panels differently.

## Suggested order of extraction

Each step leaves the Mac component building through `Scripts/build.sh` with all tests passing.

1. **References first.** Add tests for what has none: opening an existing cache file, stored setting values, and reference images of every style, channel mode and cursor effect at fixed size, time and settings. Later steps compare against these.
2. **Move the plain files** with their tests to `shared/wave_seekbar/core/`. Teach `generate_xcode_project.rb` and `run_tests.sh` the new folder; tests compile as C++17 today and the product as gnu++20, so move them to C++20. Fix `near`, `M_PI` and missing includes. Compile the tests with MSVC.
3. **Settings.** Split WaveformConfig, ConfigHelper and WaveformThemes into a settings struct, schema and store. The view and the preferences read the struct.
4. **SDK layer without blocks.** Replace GCD in the scanner, service and BeatLoop, rename `BeatLoop.mm` to `.cpp`, split PlaybackCallback behind a listener interface. Check threads and quit order.
5. **Cache store.** Split WaveformCache with injected clock, hash and file probe; test eviction, pruning and missing files on a temporary database. Fix the deadlock below as its own commit.
6. **MixerController.** The largest gain in tests. Move the state out of the view behind a deck interface, a player interface and a clock, then test it against the real LoopEngine.
7. **ViewFollow and SeekbarLayout.** One layout pass produces all rectangles; drawing and hit testing read it. Text measuring is injected.
8. **OverlayModel and RenderPlan.** Text runs, markers, mask geometry through the path sink, effect parameters. Compare with the reference images.
9. **SeekbarSession and SeekbarHost.** Leaves the Mac controller with views, timers and menus.
10. **Preferences from the schema.** Last on the Mac, because the page works and changes most visibly.

The Windows component can start after step 5 with a plain waveform, cursor and click to seek, and take the later modules as they land.

## Existing defects seen while reading

Not changed. Each needs its own fix, separate from the moves.

- `WaveformCache::initialize` holds `m_mutex` and calls `close()`, which locks the same non-recursive mutex (lines 55, 80, 85, 181). If creating the tables or statements fails, it locks up instead of running without a cache.
- `getDatabasePath` removes `file://` by cutting seven characters and does not decode percent escapes. Whether foobar2000 ever returns such a path was not checked.
- `WaveformConfig.h` keeps 11 GUIDs of old cfg variables. Nothing else in this component refers to them.
- `viewWillDisappear` stops the position timer, and `viewDidAppear` (320-346) starts it again only when the controller has neither a waveform nor a track (through `syncWithCurrentPlayback`). `on_playback_time` is not registered, so nothing else moves the cursor. From the code, a view that disappears and comes back during playback keeps a cursor that moves only on a seek, until resume after a pause or a new track. A running loop loses its position checks too. Not tried in the app.
- `WaveformService::requestWaveform` calls listeners under `m_pendingMutex` in the second cache check (see "Order and timing"). No listener takes that lock today.
- If `sqlite3_open_v2` fails, `m_db` is set to null without `sqlite3_close`: a small leak.
