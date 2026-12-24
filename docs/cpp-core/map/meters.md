# Extraction map: Level Meter and Vectorscope

Slice: `extensions/foo_jl_levelmeter_mac` (0.1.1) and `extensions/foo_jl_vectorscope_mac` (1.1.2). Read at branch `dev/cpp-core`. Nothing was built or run for this map.

**Result.** 50 source files, 8,429 lines (Level Meter 4,927 with its preview tool, Vectorscope 3,502). By estimate 5,385 lines can be core, 541 the SDK layer and 2,503 stay Mac code. 2,889 of the core lines are plain C++ today.

- The signal maths, both panel layouts and the afterglow buffer are already plain C++ with tests. They move as they are.
- What is left sits in five places: the settings headers (SDK calls mixed with the schema), `VectorscopeView.mm` (trace lifetime, bar easing, grid and bar geometry), `MeterRenderer.mm` (all geometry, zone colours, tick placement, both analog and digital pictures), the two preferences pages (rows, choices, visibility, formatting) and the two `tick` methods. None of these has unit tests. The Level Meter renderer has a preview tool that writes PNGs and checks its layers.
- There is no class M file: Foundation appears only as strings on their way to drawing or controls.
- The biggest design choice is how drawing is shared. This map assumes a small `Canvas` interface in the core (see "Shared drawing"). Without it, a few hundred lines fewer become core (not counted) and the Windows side writes that drawing again.

Target paths follow the Vectorscope Windows design and are a proposal:

- `shared/levelmeter/core/`, `shared/vectorscope/core/` (written `core/`)
- `shared/levelmeter/fb2k/`, `shared/vectorscope/fb2k/` (written `fb2k/`)
- `shared/visuals/` for what several visualisers use
- `mac/` is the component's own `src/`

Classes: P = already plain C++; M = mechanical conversion; S = split needed; F = SDK layer for both platforms; N = native only. "C/F/N" is the estimated split of a file's current lines into core / SDK layer / native. Totals are counted, splits are estimates. Line numbers are of the current files.

## Files: Level Meter

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `src/Core/Detectors.cpp` | 62 | P | `core/` | 62/0/0 | Nothing. | DetectorsTests |
| `src/Core/Detectors.h` | 151 | P | `core/` | 151/0/0 | Nothing. | DetectorsTests |
| `src/Core/DisplaySettings.h` | 121 | P | `core/` | 121/0/0 | Nothing. | `restDb` in MeterEngineTests |
| `src/Core/LevelMeterConfig.h` | 257 | S | `core/MeterSettings.h`, `fb2k/MeterSettingsStore.h` | 210/44/3 | Includes the SDK for the page GUID and `configStore`. To core: enums, defaults, ranges, choices and keys (28-120), `getTextSize`, `getColorMode`, the legacy `show_stereo` fallback, `defaultColor`, `applyThemeToConfig`, `loadEngineSettings`, `loadDisplaySettings`, all over an injected "read int by key" function. To fb2k: `getConfigInt`, `setConfigInt`, the GUID. Native: the notification name. | none |
| `src/Core/LevelMeterThemes.h` | 98 | P | `core/` | 98/0/0 | Nothing. | none (used by the preview tool) |
| `src/Core/Loudness.cpp` | 254 | P | `core/` | 254/0/0 | `#pragma mark` warns on MSVC. | LoudnessTests |
| `src/Core/Loudness.h` | 137 | P | `core/` | 137/0/0 | Nothing. | LoudnessTests |
| `src/Core/MeterEngine.cpp` | 242 | P | `core/` | 242/0/0 | Nothing. | MeterEngineTests |
| `src/Core/MeterEngine.h` | 132 | P | `core/` | 132/0/0 | Nothing. | MeterEngineTests |
| `src/Core/MeterLayout.cpp` | 200 | P | `core/` | 200/0/0 | Nothing. | MeterLayoutTests |
| `src/Core/MeterLayout.h` | 83 | P | `core/` | 83/0/0 | Nothing. | MeterLayoutTests |
| `src/Core/MeterScale.cpp` | 122 | P | `core/` | 122/0/0 | Nothing. | MeterScaleTests |
| `src/Core/MeterScale.h` | 67 | P | `core/` | 67/0/0 | Nothing. | MeterScaleTests |
| `src/Core/StereoStats.h` | 58 | P | `core/` | 58/0/0 | Nothing. | through MeterEngineTests |
| `src/Core/TruePeak.cpp` | 96 | P | `core/` | 96/0/0 | Nothing. | TruePeakTests |
| `src/Core/TruePeak.h` | 40 | P | `core/` | 40/0/0 | Nothing. | TruePeakTests |
| `src/Integration/ComponentInfo.h` | 19 | F | `fb2k/MeterIds.h` | 0/19/0 | Macros only. `match_name` aliases have no use in Default UI, which finds elements by GUID. | none |
| `src/Integration/Main.mm` | 66 | S | `fb2k/MeterIds.h`, `mac/Main.mm`, Windows `Main.cpp` | 0/30/36 | `ui_element_mac` and `wrapNSObject`. Shared: element GUID, name, and most of the feature list (the text says "macOS", "glass background" and names the Mac layout element, which Windows does not have). The file name check needs `.dll` on Windows; the SDK macro is empty on Mac. | none |
| `src/Integration/MeterSource.cpp` | 91 | F | `fb2k/`, or `shared/visuals/fb2k/VisPull.cpp` | 30/61/0 | Only the relative SDK include. Optional core part: the pull window (43-49) and the reduction to stereo (65-76). | none |
| `src/Integration/MeterSource.h` | 30 | F | as above | 0/30/0 | Nothing. | none |
| `src/Prefix.pch` | 30 | N | stays | 0/0/30 | Mac precompiled header. Shared files must include what they use. | none |
| `src/fb2k_sdk.h` | 17 | F | `shared/fb2k_sdk.h` | 0/17/0 | Same text in Vectorscope and Spectrum. | none |
| `src/UI/LevelMeterController.h` | 22 | N | stays | 0/0/22 | NSViewController interface. | none |
| `src/UI/LevelMeterController.mm` | 339 | S | `core/MeterSession.h`, `fb2k/MeterHost.cpp`, `mac/` | 70/40/229 | See "Splits". | none |
| `src/UI/LevelMeterPreferences.h` | 18 | N | stays | 0/0/18 | NSViewController interface. | none |
| `src/UI/LevelMeterPreferences.mm` | 765 | S | `core/MeterPrefsModel.cpp`, `mac/` | 310/0/455 | AppKit controls; rows hold NSString and views beside their rules. See "Splits". | none |
| `src/UI/LevelMeterView.h` | 38 | N | stays | 0/0/38 | NSView interface. | none |
| `src/UI/LevelMeterView.mm` | 157 | S | `core/MeterSession.h`, `mac/` | 15/0/142 | To core: light/dark choice (28-35), which passes a mono/stereo change invalidates (90-101), click area to action (135-141). The three stacked layers stay native. | none |
| `src/UI/MeterRenderer.h` | 56 | S | `core/MeterPicture.h` | 46/0/10 | `CGContextRef`, `CGRect`, `CGPoint` in the interface only. `HitArea` and `Pass` are plain. | none |
| `src/UI/MeterRenderer.mm` | 823 | S | `core/MeterPicture.cpp`, `mac/` canvas | 680/0/143 | NSColor, NSFont, NSString, CoreGraphics. See "Splits". | none; `Tools/MeterPreview.mm --stack` |
| `Tools/MeterPreview.mm` | 336 | S | `core` test fixtures, `mac/` tool | 150/0/186 | Bitmap contexts and PNG writing. Portable: the synthetic music (`feedMusic`, 32-53), the case list and `movingSnapshot`. A Direct2D version would give Windows the same pictures. | is itself a check |

## Files: Vectorscope

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `src/Core/PhosphorBuffer.cpp` | 260 | P | `core/` | 260/0/0 | Nothing. | PhosphorBufferTests |
| `src/Core/PhosphorBuffer.h` | 77 | P | `core/` | 77/0/0 | Nothing. Output is RGBA in memory order; Direct2D wants BGRA. | PhosphorBufferTests |
| `src/Core/ScopeLayout.h` | 202 | P | `core/` | 202/0/0 | Nothing. Origin bottom left. | ScopeLayoutTests |
| `src/Core/StereoAnalysis.cpp` | 308 | P | `core/` | 308/0/0 | `#pragma mark` warns on MSVC. | StereoAnalysisTests |
| `src/Core/StereoAnalysis.h` | 179 | P | `core/` | 179/0/0 | Nothing. | StereoAnalysisTests |
| `src/Core/VectorscopeConfig.h` | 178 | S | `core/ScopeSettings.h`, `fb2k/ScopeSettingsStore.h` | 131/44/3 | Includes the SDK. To core: enums, defaults, ranges, keys (21-126), clamping. To fb2k: `getConfigInt`, `setConfigInt`, the GUID. | none |
| `src/Core/VectorscopeThemes.h` | 144 | S | `core/ScopeThemes.h` | 144/0/0 | Only `applyThemeToConfig` (107-120) and `themeMatchingConfig` (123-142) touch the store. Make them work on the twelve colours of the settings struct. | none |
| `src/Integration/ComponentInfo.h` | 19 | F | `fb2k/ScopeIds.h` | 0/19/0 | As for Level Meter. | none |
| `src/Integration/Main.mm` | 66 | S | `fb2k/ScopeIds.h`, `mac/Main.mm`, Windows `Main.cpp` | 0/30/36 | As for Level Meter. | none |
| `src/Integration/ScopeSource.cpp` | 131 | F | `fb2k/`, or `shared/visuals/fb2k/VisPull.cpp` | 30/101/0 | Only the relative SDK include. Optional core part: pull window (42-48), reduction to stereo (64-74), the "stream ready" timing (102-117). | none |
| `src/Integration/ScopeSource.h` | 54 | F | as above | 0/54/0 | Nothing. | none |
| `src/Prefix.pch` | 30 | N | stays | 0/0/30 | Mac precompiled header. | none |
| `src/fb2k_sdk.h` | 17 | F | `shared/fb2k_sdk.h` | 0/17/0 | Nothing. | none |
| `src/UI/VectorscopeController.h` | 21 | N | stays | 0/0/21 | NSViewController interface. | none |
| `src/UI/VectorscopeController.mm` | 367 | S | `core/ScopeEngine.cpp`, `fb2k/ScopeHost.cpp`, `mac/` | 95/35/237 | See "Splits". | none |
| `src/UI/VectorscopePreferences.h` | 18 | N | stays | 0/0/18 | NSViewController interface. | none |
| `src/UI/VectorscopePreferences.mm` | 670 | S | `core/ScopePrefsModel.cpp`, `mac/` | 210/0/460 | AppKit controls. See "Splits". | none |
| `src/UI/VectorscopeView.h` | 57 | N | stays | 0/0/57 | NSView interface. `advanceTrace` and `setCorrelation` become calls on the engine. | none |
| `src/UI/VectorscopeView.mm` | 704 | S | `core/ScopeEngine.cpp`, `core/ScopePicture.cpp`, `mac/` | 375/0/329 | NSColor, NSString, CoreGraphics, CALayer. See "Splits". | none; the maths below it is tested |

## Shared drawing

`MeterRenderer.mm` and the grid and bar code of `VectorscopeView.mm` are almost entirely arithmetic followed by one of a dozen CoreGraphics calls. Two ways to share them:

1. **Canvas interface (assumed here).** An abstract class in `shared/visuals/`, taking plain numbers: fill rectangle, fill rounded rectangle, fill ellipse, stroke one path made of several open or closed sub-paths (width, cap, dash), stroke rounded rectangle, clip to rounded rectangle, save and restore, translate, linear and radial gradient (the radial one continues its last colour past the end radius), shadow, and text (measure and draw with size, weight, fixed-width digits, colour). The Mac implementation makes the same CoreGraphics call the code makes today, in the same order, so the Mac picture should stay byte-identical, which is testable with the preview tool.
2. **Lists of rectangles and labels.** Simpler types, but the drawing order, clipping and shadows of the analog face would be written twice.

Notes for the interface:

- Arcs are already built from sampled points (`strokeArc`), so no arc call is needed.
- The Vectorscope grid strokes the outline and all four axes as **one** path in a translucent colour (506-519), and the dashed guides as another. One stroke call per line would blend twice where lines cross and show brighter crossings. The canvas must take the whole path at once.
- Text position: `drawAtPoint:` puts the text box's top left corner at the point in the flipped Level Meter, and its bottom left corner in the unflipped Vectorscope. Define the canvas call by the text box and its measured size, not by a baseline or corner.
- The shared-face caption (661-670) is one line in two colours: draw it as two measured runs, or give the canvas coloured runs.
- Colours stay `0xAARRGGBB` plus an alpha factor. The factor multiplies the unrounded alpha today; keep it a separate `double` and do not pack the product back to 8 bits. Vectorscope instead *replaces* the alpha (`colorWithAlphaComponent`), so the interface needs both, or the caller computes the final alpha.
- The Vectorscope view is not flipped, Level Meter is. Keep each as it is and flip in one place per platform.
- The interface must state whether shadow offset and blur are in points. `CGContextSetShadow` works in device space and ignores the current transform, so today's shadows depend on the bitmap scale, and the flip does not turn the sign of the vertical offset. Record this in reference images before wrapping it.

## Splits

### `MeterRenderer.mm` (823 lines)

| To core | Lines |
|---|---|
| Text fitting rule: shrink to the box width, not below 6 pt; centre vertically (needs text measuring) | 36-53 |
| `formatDb`, tick, percent, reference and stats texts | 55-59, 200, 374, 418-440, 612, 648, 675 |
| Bar slices, zones, markers, LED gaps, the fill / column / hold rules of a bar | 73-180 |
| Scale ticks and the rule that skips an overlapping end label | 182-226 |
| Correlation and balance strip, with its colour thresholds | 229-261 |
| Stats cell | 263-276 |
| `draw`: which pass paints the background, no overlay for the bars | 282-293 |
| `hitTest` | 295-303 |
| `drawDigital`: layout input, bar modes, loudness zones, readouts, PLR, the true peak warning above -1 | 307-452 |
| Face palettes, colour mixing, polar maths, `faceGeometry` | 458-551 |
| Static, live and overlay parts of a face | 563-781 |
| One face or two, side by side or stacked | 785-821 |

Stays native: the canvas (colour, font, gradient, shadow, rounded path), about 143 lines counting the bodies that disappear into it.

`hitTest` uses the layout of the last draw. In the core, compute the layout on size or settings change and let both drawing and hit testing read it. The result is the same once the panel has drawn.

### `VectorscopeView.mm` (704 lines)

| To core | Lines | Where |
|---|---|---|
| Settings to view units: exponential brightness, dot size in tenths, clamping | 118-157 | ScopeSettings |
| A change between one and three layers drops all buffers | 122-129 | ScopeEngine |
| Layout input, trace side in steps of 16 within 32-1024, dot size in buffer pixels | 169-205 | ScopeEngine |
| Light/dark choice, label alpha boost | 297-333 | ScopeSettings, ScopePicture |
| Band colours to and from pixels around the colour match | 272-285 | ScopeEngine |
| `advanceTrace`: fade, energy per sample, broken line on empty input, empty state | 344-377 | ScopeEngine |
| Building the image pixels | 384-400 | ScopeEngine |
| `clearTrace`, `setCorrelation`, `easeBars` | 412-457 | ScopeEngine |
| Which parts are drawn (glass, grid, labels, meter) | 461-477 | ScopePicture |
| Grid, axis labels | 483-558 | ScopePicture |
| Correlation bars, held range, cursor, legend, scale | 560-670 | ScopePicture |

Stays native: the layer and its image, colour space handling (`matchPixels`, `updateImageColorSpace`), window and appearance callbacks, mouse.

`presentTrace` converts the 256-entry table and the three band colours with the native `matchPixels` in the middle of otherwise portable code. `ScopeEngine` therefore needs the already matched palette passed in (as `MatchedPalette` in the Windows design) or a colour-match callback, plus an "invalidate palette" call for a changed theme, appearance or screen.

### The controllers

| Logic | Level Meter | Vectorscope |
|---|---|---|
| Elapsed time clamp, process or idle, advance | `tick` 253-275, clamp 0.25 s | `tick` 266-316, clamp 0.1 s |
| When to stop redrawing | `_restShown` with `settled(restDb)` | `advanceTrace` returns NO |
| Settings to engine | `applySettings` 170-177 | `applySettings` 167-187, including "band meters only run while shown" |
| New track rules | `handleNewTrack` 183-189 | none |
| "first live frame" line | none | 270-289 |
| Context menu contents | 291-326 | 346-354 |

`MeterSession` and `ScopeEngine` take a block of samples, elapsed seconds and settings, and never read a clock or the store. To the SDK layer: the `initquit` handler, the registry of live panels, the shutdown flag, `play_callback_static`, `isPlaybackRunning` and opening the preferences page (`ui_control::show_preferences`, 328-337 and 356-365). The registry holds `__weak` controllers today; as plain C++ it holds pointers to a small `PanelClient` interface with explicit removal, on both platforms.

Stays native: timer, window and hide callbacks, glass, pinned appearance, pixel snapping, menu display.

### The preferences pages

`LevelMeterPreferences.mm` is already a table: each `Row` has get, set, format, visible, enabled and note. `buildRows` (293-560) becomes a plain description (kind, key, default, range, step, choices, texts, rule for visible and enabled). Also portable: value to control and back (568-587, 697-730), a colour edit setting the theme to Custom, and which cards remain when their rows hide (661-676). The page geometry (591-693) depends on measured hint heights and is the Seekbar's look; leave it on the Mac.

`VectorscopePreferences.mm` is written out control by control. To core: the control table with labels, ranges and tooltips, value texts, slider conversions (dot size in steps of 5 tenths, range hold cut to 100 ms), `updateEnabledStates` (458-481) and theme matching after a colour edit. Both pages can then use one descriptor type, if it keeps these differences:

- Level Meter rounds a slider with `lround(value / step) * step`. Vectorscope reads `NSSlider.integerValue` and then uses integer division for the range hold. Check how `integerValue` treats fractions before sharing one conversion.
- Level Meter popups store the item's tag (the value); Vectorscope popups store the item index, except Theme.
- The crossover fields use an `NSNumberFormatter` that refuses non-integers and values outside the range, and either field's action writes both keys. The Windows edit fields need the same check.
- Level Meter's slider texts show the stored value unclamped (`configInt`), while the meter clamps it. Vectorscope's page clamps first.

Both files also register the page (753-765 and 658-670). GUID, name and parent are shared; `instantiate` differs by platform.

## Behaviour that must not change

### Stored settings

- Prefixes `foo_jl_levelmeter.` and `foo_jl_vectorscope.`; every value is an `int64` in `fb2k::configStore`, booleans as 0 or 1, any non-zero reads as true. Colours are the unsigned 32-bit ARGB value widened to `int64`, so they are stored positive; reading casts back to `uint32_t`.
- Keys, enum numbers, theme order and the element and page GUIDs are fixed. Position 0-4 of the Vectorscope meter also index its popup.
- Reads clamp and never write back. A failing store reads as the default; a failing write is silent.
- Level Meter: `show_correlation` and `show_balance` fall back to the older `show_stereo`; text size outside 9/10/12/14 reads as 10; the over level is never below the warning level; the palette background is 0 with glass on; the theme is stored under `theme`, and editing a colour sets it to 0.
- Vectorscope: the theme is not stored but found by comparing all twelve colours; dot size 1-9 reads as auto; style, trace and band modes compare with one value, so an unknown number picks the other choice.
- The defaults differ on purpose: Level Meter starts in Classic (Green), Vectorscope in P4 white.

### Timing and audio

| | Level Meter | Vectorscope |
|---|---|---|
| Longest pull | 0.5 s | 0.05 s |
| Backlog requested | 1.0 s | 0.25 s |
| First pull | 1/60 s | 1/60 s |
| Elapsed time clamp | 0.25 s; `idle` simulates at most 0.1 s | 0.1 s |
| Window covered by another | keeps measuring, stops drawing | keeps ticking |
| Window minimised | the comment in `tick` says it keeps measuring; `docs/vectorscope.md` says minimising sends the disappear callback, which would stop it. Check in the app. | timer stops (per its docs) |
| View disappears | releases the stream | keeps the stream, resets the read position, clears the trace |
| View enters a window | no separate rule; the first tick in a window makes the stream | makes the stream at once, even when hidden (`ensureStream`) |
| View leaves the window | no separate rule | releases the stream |

- If no chunk lies behind the playback position, both ask for the same length ahead of it. If the clock has not moved by 0.1 ms, the previous end time stays.
- Mono is copied to both channels; more channels use the first two. Level Meter also reports the count, which changes loudness, correlation (+1) and the analog face.
- `audio_sample` is `float` or `double` depending on the target. The cast to `float` stays in the SDK layer.
- Level Meter replaces non-finite samples with 0 before the detectors. Vectorscope drops such points and resets the correlation window.
- Any settings change, even a colour, reconfigures both engines: the Vectorscope band meters and filters restart, the PPM needle falls to rest. What does **not** restart: broadband correlation and auto gain; and in Level Meter the loudness measurement, the VU needle (unless the ballistics change), the held peaks, and the RMS window unless its length or the sample rate changed. Keep this in the move and change it separately if wanted.
- Streams must be gone when `on_quit` returns, and none may be created after it.
- Notifications are delivered synchronously. The Level Meter page sends itself as the sender and ignores its own notification, so a slider being dragged is not reloaded; the panel's style menu sends none, so the page follows it. That page also reloads each time it appears. The Vectorscope page loads once. A shared broadcast must carry the sender.
- A sample rate or mono/stereo change keeps the integrated loudness; only the filters and the open 10 ms block restart. Pauses feed silence to momentary and short-term but not to integrated or range.
- The clip light latches at 0 dBFS and above (`>=`), although the comment in `MeterEngine.h` says "above".

### Drawing

- Fixed numbers: bar easing 80 ms, held range release 250 ms, range alpha 0.35, quarter-scale guide from radius 80, trace energy `brightness * 2 * side^1.5 / (rate * persistence)`, white-hot core only with dark colours.
- The trace keeps its glow while a resize stays within a 16-pixel step and clears when it does not.
- A silent row keeps its bar until it has eased to zero, then shows `--`.
- Level Meter hit areas are 3 pt larger than the parts. Loudness areas are tested before level areas, so they win where the enlarged areas meet. The analog style resets peaks anywhere.
- Colours are Display P3 numbers (`docs/theme-colours.md`). The trace is built in the window's colour space.
- Level Meter's three layers must add up to one full draw (`preview.sh --stack`, float difference at most 1).
- With glass on, the Level Meter background is `0`, and two places turn it into opaque black with `| 0xFF000000`: the LED gaps (174) and the Theme face (476), in light mode too. Keep this in the move.
- `isDarkMode` asks the application's appearance (`NSApp`), not the panel's. The pinned Light and Dark modes are therefore resolved from the setting, never from the view.
- System red (`systemRedColor`) depends on the appearance pinned by the controller, so the pin and the colour set must change together.

### Text

No Unicode normalization, UTF-16 indexing, collation or JSON is involved. What matters:

- Decimal point is always `.`: `stringWithFormat:` without a locale ignores the user's locale. `snprintf` follows the C locale, so use a formatter that does not, or `std::to_chars`.
- `formatDb`: at or below -99, or not finite, gives an en dash (U+2013); within 0.05 of zero gives `0.0` without a sign; otherwise `%.1f`. Correlation uses `%+.2f`, which can print `-0.00`.
- The minus sign on the VU face is U+2212; tick labels use the ASCII hyphen. MSVC needs `/utf-8`.
- Theme names are UTF-8 C strings and appear in menus as they are.

### Numbers

- Clang on arm64 may join a multiply and an add into one step within an expression; MSVC on x64 with `/fp:precise` does not. The filters, detectors and trace will therefore differ in the last bits between platforms. Cross-platform tests need tolerances; only Mac-before against Mac-after can be byte-exact.
- Do not enable fast floating point: both engines test for NaN and infinity.
- The core uses `std::min` and `std::max`, also in headers. The SDK does not define `NOMINMAX`, so the Windows projects must, wherever these headers meet `windows.h`. Check that the WTL headers in use accept it.

## Dependencies on other components

- **Used from `shared/`:** `ThemeColor.h`, `UIStyles.h` (only `isDarkMode`), `PixelSnap.h`, `PreferencesCommon.h` (all native); `common_about.h`, `component_info.h`, `version.h` (macros; the NSArray part of `component_info.h` is native).
- **Themes.** The trace, background and grid colours of the 14 Vectorscope presets equal Spectrum's (compared value by value; the never-applied Custom rows differ). Level Meter has the same names and order, and the same light and dark backgrounds. The Seekbar has the same names. Each component keeps its own table. One shared table is possible later; it is not needed for the port.
- **Filters.** Three `Biquad` structs exist: `meter::` (double in and out), `stereo::` (float in and out) and the Seekbar's in `TrackAnalyzer.h`. Merging them changes rounding. Leave them apart in the move. The Seekbar comment says its crossovers follow Vectorscope's defaults (160 and 2000 Hz).
- **Stream sources.** Spectrogram's source is a different shape (reads windows around a time), so a common `VisPull` serves Vectorscope and Level Meter. Spectrum's source code was not read for this.
- **JL Shell** offers Vectorscope as a visualiser under the layout name `vectorscope` and shows it in a square pane. Keep the name. It does not mention Level Meter.

## Facilities needed

| Facility | Used by |
|---|---|
| Plain `Rect` and `Point` with `double`, one origin convention per component | layout, pictures; both components have their own `Rect` today |
| `Canvas` interface with text measuring, multi-part path strokes, gradients, shadows and clips | MeterPicture, ScopePicture |
| Reference images and pixel comparison (preview tool, a like driver for Vectorscope) | extraction checks |
| Locale-independent number formatting | readouts, scales, preferences |
| Settings store: read and write `int64` by key, with a map-backed fake for tests | both settings files |
| Settings-changed broadcast: synchronous, with sender; new-track event | panels, preferences pages |
| Settings descriptor (kind, key, range, step, choices, rules) for preferences pages | both pages |
| P3 colour conversion, both ways, to sRGB | Windows drawing and colour pickers |
| Native colour match for a table of premultiplied pixels and three band colours, with invalidation | ScopeEngine |
| Light/dark query from the host, and pinning it per panel | both panels |
| Panel registry with `initquit` and shutdown flag | both SDK layers |
| Open own preferences page (`ui_control`), playing/paused query, console line | context menus, stream timing lines |
| Visualisation stream pull with explicit window, backlog and lifetime policy | both sources |
| Shared SDK include header, test harness, `run_tests.sh` and generator that accept `shared/` folders | build |

Not needed: JSON, HTTP, files, threads, Unicode normalization, locale compare.

## What the Windows version must supply natively

- A Default UI element (`ui_element`, visualisation subclass) with its own window, painting without flicker, minimum size, DPI changes and visibility. Level Meter must keep measuring while covered; for minimised see the timing table.
- A timer near 60 Hz and a monotonic clock.
- Direct2D canvas. Vectorscope needs only rectangles, lines, dashes, text and one bitmap. Level Meter's analog face also needs gradients, clips to rounded rectangles and blurred shadows (peak light glow, needle shadow, window shadow). A plain window render target has no shadow effect: use a device context from the start, or draw the shadows as gradients and accept a different look.
- The three Level Meter layers as cached bitmaps, so scale text is not laid out every frame.
- DirectWrite text with fixed-width digits. System font metrics differ, so label fit has to be checked again at every text size.
- RGBA to premultiplied BGRA for the trace, rows top first as produced.
- Colours from P3 to the screen, light and dark mode from the host, pinned Light and Dark. The Vectorscope's negative bar uses the Mac system red; Windows needs a fixed pair of reds.
- Preferences pages with Apply, Cancel and Reset (`preferences_page_v3`). The Mac pages write at once, so a Windows page edits a draft and previews it.
- Popup menus, left click to reset, right click left to the host in layout editing mode.
- No counterpart planned: glass (hide the setting), pixel snapping (child windows sit on whole pixels), the "?" details popover.

## Suggested order of extraction

Each step leaves both Mac components building through `Scripts/build.sh` with all tests passing. Take Vectorscope first as the design says, then repeat with Level Meter. Steps 1 to 3 suit both at once.

1. **References.** Record before any change: stored-setting tables (each key missing, in range, out of range), trace pixels and bar readings of the Vectorscope for fixed input and times, and the preview tool's images for Level Meter. The Vectorscope needs a small driver like `MeterPreview.mm`.
2. **Move the plain files** with their tests to `shared/<name>/core/`. The generators list `src/Core`, `src/UI` and `src/Integration` by name, without subfolders, and `run_tests.sh` links `src/Core/<Module>.cpp` by convention; teach both the shared folder. `preview.sh` compiles `src/Core/*.cpp` and `src/UI/MeterRenderer.mm` by path as C++17, and the coverage report in `run_tests.sh` lists `src/Core`; update both. Tests compile as C++17 and the product as gnu++20: move the tests to C++20. Build the tests with MSVC here.
3. **Settings.** Split both config headers and the Vectorscope themes into struct, schema and store. Views and controllers read one struct instead of the store. Add tests for clamping, the legacy key, theme match and apply.
4. **SDK layer.** Move the sources, ids, registry, quit handler and track callback. Keep every pull and lifetime number per component. Check quitting while playing and while hidden.
5. **ScopeEngine.** Move trace, easing and tick logic out of the Vectorscope view and controller. Compare with the pixels of step 1. The Windows pilot can start here.
6. **Canvas and ScopePicture.** Smallest use of the interface: grid, labels, bars.
7. **MeterSession.** Tick, settle and new-track rules, with tests.
8. **MeterPicture.** Bars and stereo strips, then scales and figures, then the analog face, each compared with the preview images. Fix the layout once per resize and add hit tests.
9. **Preferences descriptors.** Level Meter first, because its page is already a table; then Vectorscope. Last, because it is visible and works today.

## Oddities found while reading

Not changed. Each would be its own commit. None was reproduced in the app.

- Level Meter releases its stream whenever the view disappears and makes a new one when it returns. Vectorscope 1.1.2 stopped doing this because a new stream has no audio at first (about 3 s seen in Spectrum). Level Meter probably still has that gap, and it does not measure loudness while its tab is hidden, although the comment in `tick` says it misses nothing. A common stream class must not change this by accident; fixing it on purpose looks worthwhile.
- Vectorscope `color_mode` is clamped in the view but not in `updateColorMode`. A stored value above 2 draws the dark colours while the panel's appearance follows the system.
- An unknown Vectorscope meter position draws at the bottom, while the preferences popup shows Auto. In Level Meter, a range or target that is not in its popup is used by the meter while the popup shows the first item.
- Unused: `kTargetChoices`, `BarScale::floorDb()`, and the snapshot fields `psrDb` and `measuredSeconds`, which no drawing code reads. `RmsWindow::_filled` is counted but never affects a result.
- `QuasiPeak::configure` runs half a second of sine for each channel on every settings change, also with the VU needle selected. Dragging a slider repeats it per step.
- Level Meter's `Auto` and `Two faces` needle layouts draw the same picture: `drawAnalog` treats only `Single` differently.
- With glass on, the LED gaps and the Theme face are opaque black, see "Drawing". Probably not intended in light mode.
