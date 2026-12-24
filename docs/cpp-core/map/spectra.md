# Extraction map: Spectrum Analyzer and Spectrogram

Slice: `extensions/foo_jl_spectrum_mac` (17 source files, 4,950 lines) and `extensions/foo_jl_spectrogram_mac` (19 source files, 3,649 lines), read on `dev/cpp-core`. All source files were read. Nothing was built or run, except a syntax check of the `src/Core` files and `SpectrogramSource` as plain C++20 without SDK paths. That check says nothing about MSVC.

## Result in short

| | Total | Core | SDK layer | Native |
|---|---:|---:|---:|---:|
| Spectrum | 4,950 | 2,900 | 333 | 1,717 |
| Spectrogram | 3,649 | 1,742 | 312 | 1,595 |
| **Both** | **8,599** | **4,642** | **645** | **3,312** |

The split columns are estimates, counted in today's lines.

- **Nothing here needs Foundation in the analysis code.** The blockers are vDSP, the SDK stream held inside `SpectrumAnalyzer`, and layout computed while drawing.
- **The FFT is the one technical decision** (see "FFT decision"). BPM Analyzer uses vDSP too, so decide it once for the suite.
- **`SpectrumAnalyzer` has no tests.** Its 819 lines are the most valuable and most delicate part. Record reference output before touching it.
- **About 1,030 lines of layout, axis, label and colour rules** sit in the two views, also untested.
- **The two views repeat each other**: compact frequency text, note names, P3 mixing, ink and label colours, axis steps, readout box placement. They are similar but not equal, so sharing needs parameters.

## Files

Target paths are a proposal, in line with the Vectorscope design and the Waveform Seekbar map:

- `sp/` = `shared/spectrum/`, `sg/` = `shared/spectrogram/`, each with `core/` and `fb2k/`
- `vis/` = `shared/visuals/`, for what both use (and later Vectorscope and Level Meter), also with `core/` and `fb2k/`
- `mac/` = the component's own `src/`

Classes: P = already plain C++; M = mechanical conversion; S = split needed; F = SDK layer for both platforms; N = native only. "C/F/N" is the estimated split into core / SDK layer / native lines. The Spectrogram engine is the only class M: vDSP goes behind an interface and nothing else leaves the file.

### Spectrum Analyzer

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `Core/FilterBank.h` | 112 | P | `sp/core/` | 112/0/0 | Nothing | FilterBankTests.cpp |
| `Core/FilterBank.cpp` | 282 | P | `sp/core/` | 282/0/0 | `M_PI` (130, 131; no `_USE_MATH_DEFINES`) and `__restrict__` (217-224) do not compile on MSVC. The comment at 212 says why it is not `__restrict`: use a macro per compiler. `compactHz` (93-114) moves to `vis/core/FrequencyText`. | FilterBankTests.cpp (9 tests) |
| `Core/ShellHostParams.h` | 113 | S | `vis/core/HostSlot.h` + `mac/` | 98/0/15 | `fromParameters` (96-111) under `__OBJC__`. The rest is identical to Spectrogram's copy apart from comments and namespace. | ShellHostParamsTests.mm |
| `Core/SpectrumAnalyzer.h` | 194 | S | `sp/core/SpectrumEngine.h`, `sp/fb2k/SpectrumSource.h` | 165/29/0 | Includes the SDK; owns the stream and an `audio_chunk_impl`; `OpaqueFFTSetup` | none |
| `Core/SpectrumAnalyzer.cpp` | 819 | S | as above | 690/129/0 | vDSP; `M_PI` (190); SDK stream; `steady_clock`; console. See "Splits". | none |
| `Core/SpectrumConfig.h` | 392 | S | `sp/core/SpectrumSettings.h`, `sp/fb2k/SpectrumIds.h`, `vis/fb2k/ConfigStore` | 345/44/3 | Page GUID (20-23), configStore access (230-257), notification name (225-227). The getters 262-390 are pure rules that read the store directly: give them a reader or a raw settings struct. | none |
| `Core/SpectrumThemes.h` | 93 | S | `vis/core/Themes.h`, `sp/core/` | 83/10/0 | `applyThemeToConfig` (82-91) writes the store. Return the six colours instead. | none |
| `Integration/ComponentInfo.h` | 19 | F | stays, used by both | 0/19/0 | Nothing. The layout aliases matter only on Mac. | none |
| `Integration/Main.mm` | 76 | S | `sp/fb2k/SpectrumIds.h`, `mac/Main.mm` | 0/30/46 | Element GUID, name and About text can be shared (the About text says "macOS" and "Display P3"). `VALIDATE_COMPONENT_FILENAME("foo_jl_spectrum.component")` (37) is empty on the Mac but checks the DLL name on Windows and stops the start of foobar2000 when it differs: Windows needs `foo_jl_spectrum.dll`. `ui_element_mac` and the NSDictionary are Mac. | none |
| `UI/SpectrumController.h` | 27 | N | `mac/` | 0/0/27 | NSViewController | none |
| `UI/SpectrumController.mm` | 552 | S | `sp/core/`, `vis/fb2k/`, `mac/` | 75/45/432 | See "Splits" | none |
| `UI/SpectrumPreferences.h` | 18 | N | `mac/` | 0/0/18 | NSViewController | none |
| `UI/SpectrumPreferences.mm` | 827 | S | `sp/core/SpectrumSettingsPage`, `mac/` | 400/10/417 | See "Splits". SDK layer: the page's name, GUID and parent (815-827); `instantiate()` exists only on the Mac. | none |
| `UI/SpectrumView.h` | 72 | N | `mac/` | 0/0/72 | NSView. `playing` (35) is set by the controller and never read. | none |
| `UI/SpectrumView.mm` | 1,307 | S | `sp/core/SpectrumLayout`, `sp/core/CurvePath.h`, `vis/core/`, `mac/` | 650/0/657 | See "Splits" | none |
| `fb2k_sdk.h` | 17 | F | one shared header in `vis/fb2k/` | 0/17/0 | Sets the legacy cfg_var macro, which these components do not use | none |
| `Prefix.pch` | 30 | N | `mac/` | 0/0/30 | Mac precompiled header. Shared files must include what they use. | none |

### Spectrogram

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `Core/SpectrogramClock.h` | 83 | P | `sg/core/` | 83/0/0 | Nothing | SpectrogramClockTests.cpp |
| `Core/SpectrogramColormaps.h` | 249 | P | `sg/core/` | 249/0/0 | Nothing. `kThemePanels` (153-168) equals the panel colours in Spectrum's theme table (compared by script, all 14): take them from `vis/core/Themes.h`. | SpectrogramColormapsTests.cpp |
| `Core/SpectrogramEngine.h` | 131 | M | `sg/core/` | 131/0/0 | `<Accelerate/Accelerate.h>` in the header; `FFTSetup` member. Passes as C++ on the Mac only because Accelerate is there. | SpectrogramEngineTests.cpp |
| `Core/SpectrogramEngine.cpp` | 335 | M | `sg/core/` | 335/0/0 | vDSP at 49, 53, 179-180, 251-263, 295-298; `M_PI` at 160, 303. No SDK. | SpectrogramEngineTests.cpp |
| `Core/ShellHostParams.h` | 114 | S | `vis/core/HostSlot.h` + `mac/` | 99/0/15 | Second copy, see above | ShellHostParamsTests.mm |
| `Core/SpectrogramConfig.h` | 145 | S | `sg/core/SpectrogramSettings.h`, `sg/fb2k/` | 100/42/3 | Page GUID, store access (116-143), notification name | none |
| `Core/SpectrogramThemes.h` | 71 | S | `sg/core/`, `vis/core/ColorMath.h`, `mac/` | 40/12/19 | `srgbToDisplayP3` (21-39) uses CoreGraphics; `customColor` and `applyColormapToConfig` use the store | none |
| `Integration/ComponentInfo.h` | 18 | F | stays, used by both | 0/18/0 | Nothing | none |
| `Integration/Main.mm` | 73 | S | `sg/fb2k/SpectrogramIds.h`, `mac/Main.mm` | 0/30/43 | As in Spectrum, the file name check (34) included | none |
| `Integration/SpectrogramSource.h` | 58 | F | `sg/fb2k/` | 0/58/0 | Nothing but the relative SDK include | none |
| `Integration/SpectrogramSource.cpp` | 115 | S | `sg/core/WindowReader.h`, `sg/fb2k/` | 35/80/0 | To core: clipping at stream start (47-48), the sticky look-ahead rule (59-67), right alignment and downmix (83-106). The rest is SDK code for both. | none |
| `UI/SpectrogramController.h` | 28 | N | `mac/` | 0/0/28 | NSViewController | none |
| `UI/SpectrogramController.mm` | 509 | S | `sg/core/SpectrogramSession`, `vis/fb2k/`, `mac/` | 60/45/404 | See "Splits" | the clock only |
| `UI/SpectrogramPreferences.h` | 18 | N | `mac/` | 0/0/18 | NSViewController | none |
| `UI/SpectrogramPreferences.mm` | 672 | S | `sg/core/SpectrogramSettingsPage`, `mac/` | 230/10/432 | See "Splits" | none |
| `UI/SpectrogramView.h` | 70 | N | `mac/` | 0/0/70 | NSView | none |
| `UI/SpectrogramView.mm` | 913 | S | `sg/core/SpectrogramLayout`, `sg/core/ColumnStrip`, `vis/core/`, `mac/` | 380/0/533 | See "Splits" | none |
| `fb2k_sdk.h` | 17 | F | shared header | 0/17/0 | As above | none |
| `Prefix.pch` | 30 | N | `mac/` | 0/0/30 | As above | none |

## FFT decision

Core may use only the standard library, and today's output comes from vDSP. Three ways:

| Way | For | Against |
|---|---|---|
| A. Portable FFT in core, used on both | One implementation, one set of references | Float results differ slightly from vDSP, so "unchanged" becomes "within tolerance"; speed at the largest sizes is unknown |
| B. A small `RealFft` interface; vDSP on the Mac, a portable one elsewhere and in tests | Mac output stays the same; the change is reversible | Two transforms to keep in agreement |
| C. vDSP on Mac, a third-party library on Windows | Little own code | A dependency and a licence to track |

**Recommendation: B now.** Test both transforms against each other, then decide on A from measurements. The interface covers a forward real transform, power of two, float, packed output. BPM Analyzer also needs double precision and the inverse.

Contract to fix in tests: the result is **twice the DFT**, DC and Nyquist packed into element 0 of the real and imaginary parts. Sizes run from 256 to 32,768 in Spectrum and 256 to 65,536 in Spectrogram. Spectrogram makes one setup for the largest size and runs up to three sizes on it per column, so the size belongs to the call, or the engine holds one transform per size. A failed setup means "no audio" (Spectrum, 700) or no column (Spectrogram, 243), not a crash.

`vDSP_ctoz` (even and odd samples into the split form) belongs inside the transform. The other vDSP calls are simple loops: `dotpr`, `vsadd`, `vmul`, `vsmul`, `zvabs`, `zvmags`, `vmax`, `vthr`, `vdbcon` (power form, 10 log10). Replacing them can change the last bit of a float sum (`dotpr` above all), so keep them behind the same boundary until the references exist.

**Load to measure:** Spectrogram in Reassigned mode runs two transforms for each of two window sizes per column. At 240 pt/s on a 2x screen that is 480 columns per second.

## Splits

### `SpectrumAnalyzer.cpp`

`SpectrumEngine` (core) takes audio and time and returns levels. `SpectrumSource` (SDK layer) finds the audio.

| Part | Lines | Goes to |
|---|---|---|
| dB mapping, resampling, `cleanSample`, `splitMidSide` | 13-68 | core. `splitMidSide` takes `audio_sample`: template on the sample type. It is `double` in 64-bit builds of the SDK (arm64 and x64) and `float` in 32-bit ones. |
| `barTarget`, `configure`, both band tables | 88-248, 254-391 | core |
| `computeSpectrum`, `bandLevels`, `updateLayer`, peak history | 518-664 | core |
| `readAudio`: frame place and fallbacks | 393-422 | SDK layer. The rule "centred, then ending, then starting at the position" and "read again after a rate change" can be core code over a reader callback. |
| `readAudio`: downmix and padding | 424-435 | core |
| `readFilterBank` | 442-510 | mostly core: restart rule, catch-up limit, pre-roll, reset on a rate or channel change. Only the two `get_chunk_absolute` calls are SDK. |
| `tick` | 666-759 | core, except stream access at 684-698 |
| `ensureStream`, `releaseStream`, ready timing | 250, 761-800 | SDK layer |
| `reset`, `suspend` | 802-819 | engine reset in core, release in the SDK layer |

The reader needs three calls: `now() -> time or none`, `read(from, length) -> samples, channels, frames, rate` and `requestHistory(seconds)`, because the engine raises the backlog for large FFTs at low rates (402-406). SDK exceptions stop in the reader: today `tick` catches them and sets `_fbEnd = -1` (695-698), so a failed `now()` or a thrown read must still restart the filter bank, while a read that returns nothing already does (475-478). A test can then play a fake stream with seeks, pauses, missing history and rate changes, which nothing covers today.

### `SpectrumView.mm`

| Core part | Lines | About |
|---|---|---:|
| Drawing settings from the store, Nyquist limit | 88-147 | 45 |
| Colour rules: P3 mix, hue colours, side colour, label and ink colours, light or dark pair | 178-281, 486-491, 554-575 | 95 |
| Axis mapping both ways, point mapping | 283-307 | 20 |
| Margins, plot length, dB guides, automatic bar count | 332-410 | 60 |
| Plot rectangle | 434-477 | 35 |
| Bar spans on whole pixels, bar and cap rectangles, which layers draw | 509-611 | 65 |
| Curve mode: which layers draw, in which order and strength. Color bars alone draw no peak line, live line or legend, but still the side line | 356-360, 619-659 | 10 |
| Legend place, stripe strength and stops | 664-717 | 40 |
| Curve knots, Steffen tangents, gaps at the floor | 734-810 | 65 |
| dB lines and label overlap | 815-864 | 30 |
| Frequency ticks, tiers, label overlap | 866-980 | 90 |
| Bar labels in one or two lanes | 999-1063 | 45 |
| Readout text, level under the mouse, box and tag placement | 1068-1200 | 50 |

- The curve goes through a path sink (move, line, cubic, close). CoreGraphics and Direct2D both take cubics, so the control points stay the same.
- Text sizes are needed for the dB column width, bar labels, tick labels and the readout. Core gets a measuring function; the results feed `autoBarCount`, so **font metrics decide the number of bars and points**.
- Layout is computed inside drawing today (`_pOx`, `_pFreq`, `_blLanes`, `_freqAxisDrawn`). Turn that round first: compute one layout value, then draw and read out from it.
- Native: paths, gradients, text, tracking area, clicks, window callbacks, the exception guard in `drawRect:` (419-432).

### `SpectrumController.mm`

- **Core, about 75 lines:** settings to engine rates (237-285), including the shadow rate tied to the RMS fall; elapsed time and minimum tick (336, 384, 391); when to redraw (427-438); the 250 ms "first live frame" rule (404-423); whether a new bar count needs a reconfigure (444-448).
- **SDK layer, about 45 lines:** `isPlaybackRunning` (77-84), the quit registry (59-98), opening the preferences page (541-550). Spectrogram has the same three: write them once.
- **Native:** display link, full-screen window, glass, appearance, constraints, menu.

### `SpectrumPreferences.mm`

The page is already a table of rows with get, set, format, visible, enabled and note functions. Changing `NSString *` to `std::string` moves it to core almost whole:

- row predicates (70-84), defaults (91-130), presets (132-175), all rows with their choices, ranges, tooltips and notes (343-633), default colours (647-655), slider steps and "a colour edit means Custom" (763-789), and which rows show and in what order (688-753, without the frames).

Both platforms can then build their page from the same rows.

### `SpectrogramView.mm`

| Core part | Lines | About |
|---|---|---:|
| Constants, decade test | 19-68 | 25 |
| Settings, orientation with the full-screen override, "clear on a new mapping" | 210-264 | 40 |
| Colour rules, level to colour | 298-339 | 30 |
| Layout and size thresholds, wanted rows | 380-423 | 40 |
| Row count held for 0.25 s in a resize | 455-461 | 10 |
| Column store: tiles of 32, level to pixel, orientation, dropping, positions with phase | 470-502, 507-530, 561-591 | 85 |
| Label frequencies by rank and gap | 606-649 | 45 |
| Grid and label placement | 683-728 | 30 |
| dB labels and legend width, legend place | 733-782 | 35 |
| Probe text, line and box placement | 787-864 | 40 |

- `ColumnStrip` holds tiles of pixels and says which tile is dirty and where each one goes. A `CALayer` on the Mac and a Direct2D bitmap on Windows hang off a tile's id.
- `compactHz` (653-670) is a second copy of `filterbank::compactHz`. The arithmetic is the same: delete it once a test over the label frequencies shows equal text.
- `rebuildTileLut` (348-376) stays native: it matches colours to the window's colour space.

### `SpectrogramController.mm`

- **Core, `SpectrogramSession`, about 60 lines:** settings (241-259) and the loop in `tickAt:` (340-375): reset or run, hop, columns due, one retry after a rate change, phase. Its inputs are a source interface, the host time, rows, columns per point and "is playing".
- SDK layer and native parts as in Spectrum.

### `SpectrogramPreferences.mm`

- **Core, about 230 lines:** choices, labels, hints and ranges (241-477), load rules with their fallbacks (485-561), edit rules (569-656).
- This page is written control by control, not from rows. Describe it with the same row type as Spectrum, plus cards. The Mac page must keep its two-column look.

## Behaviour that must not change

**Text**
- No UTF-16 indexing, normalization, collation or JSON in either component. Strings are literals or numbers.
- Frequency text: `21.5`, `147`, `1k14`, `12k5`, `20k`. Axis labels in Spectrum use `%g` and `%gk`.
- The readouts differ on purpose or by history; keep both:

| | Spectrum | Spectrogram |
|---|---|---|
| Frequency | `%.1f kHz` from 10 kHz, `%.2f kHz` from 1 kHz, else `%.0f Hz` | `%.2f kHz` from 1 kHz, `%.0f Hz` from 100 Hz, else `%.1f Hz` |
| Note | `F5 +9¢` | `F5`, empty below MIDI note 0 |
| Box corner, padding | 6; 10 and 6 | 5; 8 and 4 |

- The boxes sit 12 pt (Spectrum) or 10 pt (Spectrogram) from the point. Spectrum keeps its box inside the plot, Spectrogram inside the whole view.
- Some texts are not ASCII: `¢`, `…`, `−`, `—`. Once they are `std::string` literals, MSVC needs `/utf-8`.
- Numbers show a decimal point. `snprintf` follows the C locale, `stringWithFormat:` does not: use a formatter that ignores the locale.

**Stored settings**
- All values are 64-bit integers in configStore, booleans 0 or 1, colours positive numbers above 2^31 (`0xFF......` as unsigned: never pass them through a signed 32-bit int), under `foo_jl_spectrum.` and `foo_jl_spectrogram.`. Keys are listed in `SpectrumConfig.h` 180-221 and `SpectrogramConfig.h` 78-107. Enum numbers and theme and colormap indexes are fixed; new ones go at the end.
- Spectrum: `bar_count` 0 means Auto. `range_db`, `curve_octave_fraction` and `filter_bank_fraction` fall back to the default when the value is not a choice; `top_db`, `rms_ms`, `peak_hold_ms` and the peak fall clamp. An unknown `window` reads as Hann and an unknown `draw_mode` as Bars, although the defaults are Blackman-Harris and Curve. Spectrogram checks little: scroll speed clamps to 10-480, font sizes to 8-16, and an unknown colormap draws the first map.
- **Two migrations from 0.3.0 are read on every load and never written back:** `rms_ms` from `smoothing` when `smoothing_mode` is stored as RMS (262-270; a missing `smoothing` counts as 60, the 0.3.0 default, not today's 82), and `peak_fall_db_s` from `peak_fall_speed` (275-289).
- **"Never stored" and "stored default" are different states**: an unset key follows a new default in a later version. Do not write all settings back after loading them.
- Spectrogram's custom ramp colours, while unset, are computed on every read from Inferno, converted from sRGB to Display P3 with 8-bit rounding (`SpectrogramThemes.h` 21-52). A portable conversion must give the same 8-bit numbers for all nine sRGB maps at the four stops.
- Presets write every setting except `glass_background` and `color_mode`.
- A colour edit in Spectrum sets `color_theme` to 0. In Spectrogram an edit of the four ramp colours sets `colormap` to -1; an edit of the panel colours does not.
- Unknown values in the menus: Spectrum selects the first item, Spectrogram the default, or item 0 for menus stored by position; its FFT size menu (matched by title) keeps its current item. Neither rewrites the stored value.
- Sliders: Spectrum rounds to the step with `lround`; Spectrogram reads `integerValue`, which cuts towards zero (checked with a plain NSSlider: 2.6 gives 2, -2.6 gives -2).
- Lowest and highest frequency stay 100 Hz apart, and both pages move the highest, only when needed. Spectrum writes just the edited key (plus the highest when it moves); Spectrogram writes both keys on every edit, so the other one becomes "stored". The fields take 10-2000 Hz in both, and 1000-24000 Hz in Spectrum but 1000-96000 Hz in Spectrogram.
- Colours are 0xAARRGGBB, read as Display P3. The nine general colormaps are sRGB.

**Analysis**
- A full-scale sine reads 0 dB in both, and in the filter bank at a band centre. Windows are periodic, not symmetric.
- Spectrum removes the window-weighted mean before the transform. Spectrogram does not; it never shows bin 0.
- Spectrum treats samples above 1000, NaN and infinity as silence. Spectrogram does not.
- Mid means the average of **all** channels in Spectrum and of the first two in Spectrogram. Spectrum converts samples to float before subtracting for Side, Spectrogram after.
- Spectrum limits a step to 0.25-4 frames of 1/60 s. The peak history keeps one entry per 1/60 s and keeps the time of its first frame (comment at 619).
- The filter bank keeps its powers while paused; the bars must not drop.
- A settings change or a resize keeps the current levels, resampled to the new bar count. Only another analysis, or in filter-bank mode another band width, range or stereo mode, starts from silence.
- Spectrum's axis stops at half the sample rate, except in filter-bank Bars mode. Spectrogram's axis never does; its rows above that stay at the floor.
- Colours go into the Spectrogram picture when a column is added: a new colormap, level range or analysis mode changes only new columns. A new frequency scale, range, orientation or scroll direction clears the picture.
- During a resize Spectrogram stretches the old tiles; afterwards tiles with different row counts sit side by side.
- Spectrogram doubles its windows above 64 kHz and again above 128 kHz.
- The Spectrogram clock constants (0.5 s gap, 5% correction, 0.05 s delay) and the sticky look-ahead rule.

**Lifecycle**
- The stream lives as long as the view is in a window, also hidden. A new stream has no audio for up to one output buffer.
- Freeze (Spectrogram's menu) belongs to one panel, is not stored, and keeps the picture. Pause and stop do the same; all reset the clock.
- After quit begins, no path may create a stream; otherwise the core throws `exception_service_not_found`.
- On hide, Spectrum clears its levels and Spectrogram keeps its picture and restarts the clock.
- A fully covered window skips drawing. In Spectrogram this also resets the clock.

**Geometry**
- Both views use a bottom-left origin. Rounding differs: Spectrum places lines with `round(x) + 0.5`, Spectrogram with `floor(x) + 0.5` limited to the last pixel.
- Bar edges snap to device pixels and a non-zero gap is at least one pixel.

**Identity**

| | Element GUID | Preferences page GUID |
|---|---|---|
| Spectrum | `6E1B4A83-2C9F-4D51-B73A-0F8264119CE0` | `2F9A7C41-8B3D-4E62-A105-9D773C186E2A` |
| Spectrogram | `3D7F92B6-1E48-4C0A-A65C-2B91E407D358` | `8C4E1D27-5A60-4B9E-931F-4AD270B53E61` |

All layout aliases stay. Attribution to Scannou stays in the sources and the About text.

**Numbers**
- Clang on arm64 may fuse multiply and add, MSVC may not. The filter bank feeds results back into itself, so compare across platforms with a tolerance. Do not use fast floating point: `cleanSample` and `magnitudeToDisplay` test for NaN.

## Dependencies on other components

- **Between the two:** the theme panel colours, and an axis that should line up when the panels sit side by side. The scales themselves are not the same: Spectrum has log, linear, compact bass (values 0, 1, 2); Spectrogram has log, mel, linear (0, 1, 2).
- **Vectorscope:** its theme table repeats the Spectrum colours and adds band colours. `ScopeSource` has the same stream creation and "stream ready" timing as `SpectrumAnalyzer`; Spectrogram and Level Meter have no such timing. Waveform Seekbar's `BeatLoop.mm` (363) also makes a stream, as a clock.
- **Level Meter:** `MeterSource` is the model for the filter bank's reading, with other limits (0.5 s and 1 s of history).
- **BPM Analyzer:** three core files use vDSP, two of them its FFT.
- **JL Shell** passes `jl_host` and `jl_slot`. Album Art, Playback Controls and Waveform Seekbar have their own versions of `ShellHostParams.h`; share only the parsing, not the presentation rules.
- **Shared Mac headers:** `ThemeColor.h`, `PixelSnap.h`, `PreferencesCommon.h`, `UIStyles.h` (`isDarkMode`). `common_about.h` and `version.h` work on both; `component_info.h` too, but its info rows (`JLComponentInfoRows`) are Foundation.

## Facilities needed

| Facility | For |
|---|---|
| Real FFT with a fixed contract, and the small vector loops beside it | both engines, BPM Analyzer |
| Settings reader and writer: configStore version and in-memory version for tests | settings, presets, themes, pages |
| Settings-changed signal in C++ | the two notifications |
| Visualisation stream helper behind the reader interface: create, time, read, backlog, ready timing, release at quit | both, Vectorscope, Level Meter |
| Registry of live panels for quit | the same four |
| Playback state (playing and not paused), console line, opening a preferences page | SDK layer of both |
| Dark mode of the host as an input | colour pair in both views |
| Frame tick in step with the screen, with a steady host time | platform layer of both |
| Monotonic time as a parameter | tick, resize hold, clock |
| Point, size, rectangle, colour types and a path sink | layout and curve |
| Text measuring function (size, weight, fixed width or not) | margins, labels, bar count, readouts in two colours |
| Pixel tiles: 32-bit columns, dirty flag, position | `ColumnStrip` |
| Colour maths: ARGB packing, sRGB to P3 and back, mixing in P3, luminance, HSB both ways | themes, labels, side line, Spectrum bar style |
| Number text that ignores the locale (`%.nf`, `%g`, `%+ld`) | all labels |
| Description of a settings page (rows, choices, rules) | both pages; useful to other components |
| Compiler shims: pi, restrict, `/utf-8` | FilterBank, engines |

Not needed: JSON, HTTP, Unicode normalization, locale compare, file access, threads. Everything runs on the main thread; the only lock guards the quit registry.

## What the Windows version must supply natively

- A Default UI element with a child window, edit mode and visibility messages. `ui_element_mac` has no Windows counterpart, and Windows elements have no layout names or parameters.
- **Frame timing.** The Mac draws in step with the screen at 60 to about 90 frames per second. A window timer is coarse and will show in the Spectrogram's scrolling first. Plan for a timer tied to screen refresh; the core clock takes any steady host time.
- Direct2D drawing: bars as one geometry, the curve, linear gradients. A gradient with one stop per curve point (up to 2,048) needs a test; a one-row bitmap is the alternative.
- Spectrogram tiles as bitmaps, one small upload per frame, moved by a fraction of a pixel. The device can be lost: today the pixels of full tiles are freed after upload (552), so Windows must keep them or accept an empty picture.
- DirectWrite with a fixed-width font in regular, medium and semibold. Other metrics give other margins and bar counts than on the Mac.
- The flip from bottom-left to top-left, in one place. Tile pixels already store the highest frequency first.
- One point becomes one device-independent pixel, so 120 pt/s keeps its meaning. DPI changes clear the picture, as a scale change does on the Mac.
- Colours from Display P3 to the screen, as decided for the Vectorscope.
- Mouse: hover readout with leave tracking (Spectrum), press and drag with capture (Spectrogram), double-click, context menu also from the keyboard.
- Full screen as a borderless window with its own panel, one at a time, left with Esc or a double-click.
- Preferences with WTL, dark mode, Apply and Reset. Mac settings apply at once, so live preview and cancel are new behaviour.
- No counterpart planned: glass background, JL Shell slots, corner radius.

## Suggested order of extraction

Each step leaves both Mac components building through `Scripts/build.sh` with tests passing.

1. **Record references.** Spectrum has none for its FFT path. `SpectrumAnalyzer` cannot be tested without the SDK today, so first put the smallest possible reader callback in front of the stream and change nothing else. Then store levels, shadow and peaks for tones, noise, steps, silence, seek, pause and rate changes, in both analysis modes. Add Spectrogram columns for all three modes, the layout numbers and the seeded custom colours.
2. **Build support.** `generate_xcode_project.rb` lists only `src/Core`, `src/UI` and `src/Integration`, and `run_tests.sh` finds a test's source by itself only in `src/Core`: teach both the shared folders. (Until then a test can name a shared source in `// TEST_DEPS: ../../shared/...`.) Coverage reports cover only `src/Core` too. The tests compile as C++17 and the product as gnu++20: move the tests to C++20.
3. **Move the plain files:** FilterBank, SpectrogramClock, SpectrogramColormaps and the host slot parsing, with their tests. Fix `M_PI` and `__restrict__`. Compile them with MSVC.
4. **FFT interface** with vDSP behind it, in both engines. Output must stay identical. Add the portable transform and compare the two.
5. **Settings.** Split both config headers into values and rules (core) and store access (SDK layer). Test migrations, fallbacks and presets on the in-memory store. One theme table for both.
6. **SpectrumEngine and SpectrumSource.** The largest gain in tests: filter bank restart rules, peak history, bar mapping.
7. **SpectrogramSession**, the window reader and the shared stream helper.
8. **Shared drawing rules:** frequency text, note names, colour maths, box placement, with parameters for the differences above.
9. **Layouts.** SpectrumLayout with the curve path, SpectrogramLayout with ColumnStrip. Compare screenshots at fixed size and scale, in both orientations.
10. **Preferences** from row descriptions. Spectrum first, since its page already works that way.

Windows can start after step 7: Spectrum after 6, Spectrogram after 7, with a plain drawing at first. **Take Spectrum first**; it does not depend on smooth scrolling.

## Observations while reading

Not changed and not reproduced. Any fix should be separate from the moves.

- **Spectrogram and broken audio:** `SpectrogramSource::read` passes NaN and infinity on. They reach float-to-int conversions (`SpectrogramEngine.cpp` 320, `SpectrogramView.mm` 496), which C++ leaves undefined for NaN. The damage should be limited to the columns that contain them. Spectrum has a guard for this.
- **Unknown colormap number:** a stored index of 23 or more draws Inferno (`buildLut` falls back to map 0) but reads its numbers as Display P3, because `isDisplayP3Map` tests only `index >= 9`. Only a damaged setting shows it.
- **Range limits differ:** the Spectrogram engine raises the lowest frequency to 5 Hz, the view uses the stored number. The page allows 10 Hz at the least, so only a damaged setting shows it.
- **`SpectrumView.playing`** is never read.
- **`FOOBAR2000_HAVE_CFG_VAR_LEGACY`** is defined in both components, and neither uses cfg_var.
