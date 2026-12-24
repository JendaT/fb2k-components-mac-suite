# Effects DSP

Slice: `extensions/foo_jl_effects_dsp_mac`, 78 source files, 10,127 lines, at `492ccaa1`. The component's own 45 files were
read in full. Of the vendored SoundTouch (28 files), `STTypes.h`, `cpu_detect_x86.cpp` and most of `SoundTouch.cpp` were read;
the other files were searched for includes, compiler and platform conditions, `long` and `#pragma`. A second reader checked the map
against the code and also read `TDStretch.cpp`, `FIRFilter.cpp`, `AAFilter.cpp`, `RateTransposer.cpp`, `FIFOSampleBuffer.cpp`,
`InterpolateCubic.cpp`, `sse_optimized.cpp` and Freeverb in full.

Nothing was built or run for this map. Splits are estimates from reading.

| | Own code | Vendored | Total |
|---|---:|---:|---:|
| Core (plain C++20) | about 1,216 | 7,224 | about 8,440 |
| fb2k (SDK, both platforms) | about 989 | 0 | about 989 |
| Stays native | about 698 | 0 | about 698 |

**Main finding.** The effects are already C++ and contain no Apple calls. The only Apple parts are the `Configure...DSP` hooks and
the settings views. What is missing is the line between signal code and SDK: each `on_chunk` mixes the two, so nothing can be
tested alone, and the component has **no tests at all**. The 11 settings views are one screen with 11 parameter tables written
out by hand, 33 sliders in all. One table in core replaces them and also drives the Windows dialog.

**Bugs to decide on first**, because moving the code either keeps or fixes them (see "Existing defects"): tag overrides
never work, Echo plays old audio after a seek, the stretch effects throw above 192 kHz even when set to 0, and SoundTouch's active
asserts can abort the Mac host.

## Files

Classes: P plain C++ already, M mechanical, S split, F SDK layer, N native only. Target names are proposals in today's folders:
`src/Core` for core, `src/Integration` for fb2k. If the shared tree gets another root, only the prefix changes.
No file has a test, hence "none" throughout the last column.

### Core, Integration, top level

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `src/Core/BiquadFilter.h` | 92 | P | stays | Nothing. `biquad_type_names` is a `static` array in a header, one copy per file; make it `inline constexpr`. | none |
| `src/Core/BiquadFilter.cpp` | 169 | P | stays | Nothing. | none |
| `src/Core/LFO.h` | 72 | P | stays | Nothing. | none |
| `src/Core/MetadataReader.h` | 21 | F | `src/Integration/TagOverride.h` | SDK header and a static `metadb_handle_ptr`, so it breaks the rule for `src/Core`. | none |
| `src/Core/MetadataReader.cpp` | 31 | S | `src/Integration/TagOverride.cpp`; number rule to `src/Core/TagNumber.h` | Core, about 8: lines 24-28, `strtof` prefix parse with a default. The `get_info_ref` lookup stays with the SDK. | none |
| `src/Integration/Main.mm` | 40 | F | `src/Integration/Main.cpp` | No Objective-C in it. Only line 40, the file name check, differs per platform, and the SDK macro is empty on Mac, so only Windows needs it (`.dll`). | none |
| `src/fb2k_sdk.h` | 16 | F | delete, or make it the one SDK include | No file includes it. | none |
| `src/Prefix.pch` | 32 | N | stays | Mac precompiled header. It hides missing includes, see "Facilities". | none |

### Effects

Every header has the same three parts: `Params` with defaults (core), GUID with `make_preset` and `parse_preset` (fb2k), and the
`Configure...DSP` declaration under `__APPLE__` (native, 3 lines). Every `.cpp` has a signal part (core) and the DSP class with
its factory (fb2k); `g_show_config_popup` (6 lines) is native.

| File | Lines | Class | Target | What moves to core | Existing tests |
|---|---:|:-:|---|---|---|
| `src/Effects/Echo.h` | 37 | S | `src/Core/EffectParams.h`, `src/Integration/EffectPresets.h` | `Params` 15-19 | none |
| `src/Effects/Echo.cpp` | 95 | S | `src/Core/EchoProcessor.h`, `src/Integration/EffectDsps.cpp` | About 50: `on_chunk` 20-52, `flush` 60-65, state 86-90 | none |
| `src/Effects/Tremolo.h` | 36 | S | as Echo.h | `Params` 15-18 | none |
| `src/Effects/Tremolo.cpp` | 73 | S | `src/Core/TremoloProcessor.h` | About 25: 23-37, `flush`, phase | none |
| `src/Effects/IIRFilter.h` | 38 | S | as Echo.h | `Params` 15-20 | none |
| `src/Effects/IIRFilter.cpp` | 83 | S | `src/Core/IIRFilterProcessor.h` | About 35: 21-37, `flush`, `configure_filter` 67-74, state | none |
| `src/Effects/Phaser.h` | 39 | S | as Echo.h | `Params` 15-21 | none |
| `src/Effects/Phaser.cpp` | 113 | S | `src/Core/PhaserProcessor.h` | About 60: limits 13-14, 29-72, `flush` 80-84, state | none |
| `src/Effects/WahWah.h` | 39 | S | as Echo.h | `Params` 15-21 | none |
| `src/Effects/WahWah.cpp` | 83 | S | `src/Core/WahWahProcessor.h` | About 40: constructor 10-11, 23-44, `flush`, state | none |
| `src/Effects/Chorus.h` | 39 | S | as Echo.h | `Params` 15-21 | none |
| `src/Effects/Chorus.cpp` | 123 | S | `src/Core/ChorusProcessor.h` | About 75: limits 9-11, 28-79, `flush` 87-93, state | none |
| `src/Effects/Vibrato.h` | 36 | S | as Echo.h | `Params` 15-18 | none |
| `src/Effects/Vibrato.cpp` | 115 | S | `src/Core/VibratoProcessor.h` | About 65: limits 9-11, 28-71, `flush` 79-85, state | none |
| `src/Effects/Reverb.h` | 39 | S | as Echo.h | `Params` 15-21 | none |
| `src/Effects/Reverb.cpp` | 95 | S | `src/Core/ReverbProcessor.h` | About 50: mono and multichannel paths 21-49, `apply_params` 79-85, buffers | none |
| `src/Effects/PitchShift.h` | 35 | S | as Echo.h | `Params` 15-17 | none |
| `src/Effects/PitchShift.cpp` | 115 | S | `src/Core/StretchProcessor.{h,cpp}` | About 60: format change 22-27, bypass at 0, feed and drain 38-67, latency 82-86, buffers | none |
| `src/Effects/TempoShift.h` | 35 | S | as Echo.h | `Params` 15-17 | none |
| `src/Effects/TempoShift.cpp` | 112 | S | `src/Core/StretchProcessor.{h,cpp}` | Same 60 lines again; only `setTempoChange` and the tag name differ | none |
| `src/Effects/RateShift.h` | 35 | S | as Echo.h | `Params` 15-17 | none |
| `src/Effects/RateShift.cpp` | 112 | S | `src/Core/StretchProcessor.{h,cpp}` | Same 60 lines again; only `setRateChange` and the tag name differ | none |

`diff` confirms the three SoundTouch files differ only in names, comments, the setter and the tag. One core class with a mode
replaces them.

### Settings views

| File | Lines | Class | Target | What moves, what blocks it | Existing tests |
|---|---:|:-:|---|---|---|
| `src/UI/ParameterSlider.h` | 25 | N | stays | `NSView` interface | none |
| `src/UI/ParameterSlider.mm` | 102 | S | stays; rules to `src/Core/ParamModel.h` | About 15: default format 30, value to text 83-87, typed value clamped 95-100. Controls and Auto Layout stay. | none |
| `src/UI/EffectConfigBase.h` | 30 | N | stays | `NSViewController` interface | none |
| `src/UI/EffectConfigBase.mm` | 56 | N | stays, becomes the one generic view | Stack view and constraints only | none |
| `src/UI/EchoConfigView.mm` | 58 | S | `src/Core/EffectSchema.{h,cpp}`, `src/Integration/EffectConfigSession.h` | 3 rows, `pushPreset` 38-47 | none |
| `src/UI/TremoloConfigView.mm` | 51 | S | same | 2 rows, `pushPreset` | none |
| `src/UI/IIRFilterConfigView.mm` | 110 | S | same | 3 rows, the type choice 36-38, gain relevance 80-85, `pushPreset` 87-97. The popup row layout stays. | none |
| `src/UI/PhaserConfigView.mm` | 72 | S | same | 5 rows, whole-number stages, `pushPreset` 50-61 | none |
| `src/UI/WahWahConfigView.mm` | 72 | S | same | 5 rows, `pushPreset` | none |
| `src/UI/ReverbConfigView.mm` | 72 | S | same | 5 rows, `pushPreset` | none |
| `src/UI/ChorusConfigView.mm` | 72 | S | same | 5 rows, `pushPreset` | none |
| `src/UI/VibratoConfigView.mm` | 51 | S | same | 2 rows, `pushPreset` | none |
| `src/UI/PitchShiftConfigView.mm` | 44 | S | same | 1 row, `pushPreset` | none |
| `src/UI/TempoShiftConfigView.mm` | 44 | S | same | 1 row, `pushPreset` | none |
| `src/UI/RateShiftConfigView.mm` | 44 | S | same | 1 row, `pushPreset` | none |

Across the 15 files: about 230 lines to core (the tables and the value rules), 110 to fb2k (read the preset, build and send the
new one), 563 native. The native part then shrinks, because the 11 view classes become one.

### Vendored code

All of it is class P with target "stays, compiled by both platforms", and has no tests here. No edits are expected.

| File | Lines | Class | Target | Note | Existing tests |
|---|---:|:-:|---|---|---|
| `src/ThirdParty/Freeverb/allpass.h` | 39 | P | stays | Global class name `allpass` | none |
| `src/ThirdParty/Freeverb/comb.h` | 45 | P | stays | Global class name `comb` | none |
| `src/ThirdParty/Freeverb/revmodel.h` | 77 | P | stays | `long` sample count, 32 bits on Windows, enough for a chunk | none |
| `src/ThirdParty/Freeverb/revmodel.cpp` | 199 | P | stays | The constructor calls `update()` before every member is set; later setters overwrite the result | none |
| `src/ThirdParty/Freeverb/tuning.h` | 54 | P | stays | Fixed sample counts for 44.1 kHz | none |
| `src/ThirdParty/SoundTouch/AAFilter.cpp` | 222 | P | stays | | none |
| `src/ThirdParty/SoundTouch/AAFilter.h` | 93 | P | stays | | none |
| `src/ThirdParty/SoundTouch/BPMDetect.h` | 205 | P | leave out on Windows | Unused; its `.cpp` isn't in the tree | none |
| `src/ThirdParty/SoundTouch/FIFOSampleBuffer.cpp` | 275 | P | stays | | none |
| `src/ThirdParty/SoundTouch/FIFOSampleBuffer.h` | 180 | P | stays | | none |
| `src/ThirdParty/SoundTouch/FIFOSamplePipe.h` | 230 | P | stays | Throws `std::runtime_error` above 16 channels | none |
| `src/ThirdParty/SoundTouch/FIRFilter.cpp` | 315 | P | stays | Picks the SSE version at run time | none |
| `src/ThirdParty/SoundTouch/FIRFilter.h` | 140 | P | stays | | none |
| `src/ThirdParty/SoundTouch/InterpolateCubic.cpp` | 196 | P | stays | | none |
| `src/ThirdParty/SoundTouch/InterpolateCubic.h` | 69 | P | stays | | none |
| `src/ThirdParty/SoundTouch/InterpolateLinear.cpp` | 296 | P | stays | | none |
| `src/ThirdParty/SoundTouch/InterpolateLinear.h` | 98 | P | stays | | none |
| `src/ThirdParty/SoundTouch/InterpolateShannon.cpp` | 181 | P | stays | | none |
| `src/ThirdParty/SoundTouch/InterpolateShannon.h` | 74 | P | stays | | none |
| `src/ThirdParty/SoundTouch/PeakFinder.cpp` | 277 | P | leave out on Windows | Compiled on Mac, used by nothing | none |
| `src/ThirdParty/SoundTouch/PeakFinder.h` | 90 | P | leave out on Windows | As above | none |
| `src/ThirdParty/SoundTouch/RateTransposer.cpp` | 313 | P | stays | | none |
| `src/ThirdParty/SoundTouch/RateTransposer.h` | 164 | P | stays | | none |
| `src/ThirdParty/SoundTouch/STTypes.h` | 190 | P | stays | Turns SSE on for x64. Global `uint` and `ulong` typedefs | none |
| `src/ThirdParty/SoundTouch/SoundTouch.cpp` | 538 | P | stays | `long` output counter, see "Risks" | none |
| `src/ThirdParty/SoundTouch/SoundTouch.h` | 348 | P | stays | | none |
| `src/ThirdParty/SoundTouch/TDStretch.cpp` | 1088 | P | stays | `long` accumulators only in the integer build, which isn't used | none |
| `src/ThirdParty/SoundTouch/TDStretch.h` | 279 | P | stays | | none |
| `src/ThirdParty/SoundTouch/cpu_detect.h` | 55 | P | stays | | none |
| `src/ThirdParty/SoundTouch/cpu_detect_x86.cpp` | 130 | P | stays | Has a branch for `_M_X64` | none |
| `src/ThirdParty/SoundTouch/mmx_optimized.cpp` | 396 | P | leave out on Windows | Compiles to nothing with float samples | none |
| `src/ThirdParty/SoundTouch/soundtouch_config.h` | 3 | P | stays | Empty stub, included only where `__GNUC__` is defined | none |
| `src/ThirdParty/SoundTouch/sse_optimized.cpp` | 365 | P | stays | Needed for x64 | none |

### Build files

`Scripts/build.sh` (11), `Scripts/install.sh` (18), `Scripts/generate_xcode_project.rb` (674) and `Resources/Info.plist` (37) stay Mac
only. `build.sh` takes no flags, runs no tests and prints no banner. The generator lists only the local `src/Core`, `Effects`, `UI`,
`Integration` and the two vendored folders, and keys files by base name, so two files may not share a name.

## Proposed shape

- **Processor (core).** Per effect: `configure(Params)`, `process(double* data, size_t frames, unsigned channels, unsigned rate)`,
  `reset()`. The SDK's `audio_sample` is `double` in every 64-bit build, on both platforms; the fb2k layer asserts that.
- **Stretch (core).** One class for pitch, tempo and rate. `process` returns "keep unchanged", "replaced by N frames" or "nothing
  yet". The caller passes the amount, after it has read the tag.
- **Schema (core).** Per effect: ordered rows of label, minimum, maximum, decimals, and how to get and set the value in `Params`; plus the
  optional choice list (filter type) and the rule that dims Gain.
- **DSP template (fb2k).** One class template over processor and preset codec. It holds the name, GUID, default preset,
  `need_track_change_mark`, latency and factory. The popup hook is the only platform condition.
- **Config session (fb2k).** Takes the starting preset and a function that sends one, holds the values, sends a preset per change. The Mac wraps
  `dsp_preset_edit_callback_v2`. That type exists on Windows too, but only the v3 popup receives it; the v2 popup proposed below doesn't.

### Parameter table as shipped

This is the content of the schema. Labels and ranges are taken from the views, not from `docs/FOUNDATION.md`, which differs for Phaser
feedback, WahWah and Chorus.

| Effect | Rows in order: label, range, printf format |
|---|---|
| Echo | Delay (ms) 1 to 5000 `%.0f`; Feedback 0 to 1 `%.2f`; Wet/Dry Mix 0 to 1 `%.2f` |
| Tremolo | Rate (Hz) 0.1 to 20 `%.1f`; Depth 0 to 1 `%.2f` |
| IIR Filter | Filter Type (12 names); Frequency (Hz) 20 to 20000 `%.0f`; Q / Bandwidth 0.01 to 100 `%.3f`; Gain (dB) -30 to 30 `%.1f` |
| Phaser | Rate (Hz) 0.05 to 5 `%.2f`; Depth 0 to 1 `%.2f`; Feedback 0 to 0.99 `%.2f`; Stages 2 to 12 `%.0f`; Wet/Dry Mix 0 to 1 `%.2f` |
| WahWah | Rate (Hz) 0.1 to 10 `%.2f`; Depth 0 to 1 `%.2f`; Resonance 0.5 to 10 `%.1f`; Center Freq (Hz) 200 to 5000 `%.0f`; Freq Range (Hz) 100 to 3000 `%.0f` |
| Reverb | Room Size, Damping, Wet Level, Dry Level, Stereo Width, each 0 to 1 `%.2f` |
| Chorus | Delay (ms) 1 to 50 `%.1f`; Rate (Hz) 0.05 to 5 `%.2f`; Depth 0 to 1 `%.2f`; Feedback 0 to 0.95 `%.2f`; Wet/Dry Mix 0 to 1 `%.2f` |
| Vibrato | Rate (Hz) 0.1 to 14 `%.1f`; Depth 0 to 1 `%.2f` |
| Pitch Shift | Pitch (semitones) -12 to 12 `%.1f` |
| Tempo Shift | Tempo (%) -50 to 100 `%.1f` |
| Rate Shift | Rate (%) -50 to 100 `%.1f` |

## Behaviour that must not change

### Stored presets

The host stores presets in its DSP chains, by GUID, so both the GUID and the bytes are a file format. Fields are written little-endian in
this order with no version and no length. All are 32-bit floats except the two marked int32.

| Effect | GUID | Fields | Defaults | Bytes |
|---|---|---|---|---:|
| Echo | `93A68A15-0A09-47A2-9C5C-EDA13BC4E0A0` | delay_ms, feedback, wet_dry | 200, 0.5, 0.5 | 12 |
| Tremolo | `0EF6493A-650E-46EC-82EB-9E6B9CC833E7` | freq, depth | 5, 0.5 | 8 |
| IIR Filter | `2E238F95-BCC6-4EC1-93D2-3E86B99751BC` | filter_type (int32), freq, q, gain_db | 0, 1000, 0.707, 0 | 16 |
| Phaser | `1C290907-4B8D-4EA3-9C16-4566FBD70857` | rate, depth, feedback, stages (int32), wet_dry | 0.5, 0.7, 0.7, 6, 0.5 | 20 |
| WahWah | `62815E4B-BB3E-4E13-9B0C-B00B86892A74` | rate, depth, resonance, center_freq, freq_range | 1.5, 0.7, 2.5, 700, 500 | 20 |
| Reverb | `B4474EA6-FB9F-449C-81BB-4B9B84AD6C47` | room_size, damping, wet, dry, width | 0.5, 0.5, 0.3, 1, 1 | 20 |
| Chorus | `621A5048-F2BB-4CE1-9395-FA610FE4E8C1` | delay_ms, rate, depth, feedback, wet_dry | 20, 0.5, 0.5, 0, 0.5 | 20 |
| Vibrato | `31219EB8-B0DD-4119-83D7-6F3FF302D800` | rate, depth | 5, 0.5 | 8 |
| Pitch Shift | `E420DF53-927C-46E7-8021-B260179B4793` | pitch_semitones | 0 | 4 |
| Tempo Shift | `C2651CE9-08CE-4F08-871F-14A6C1D7136F` | tempo_pct | 0 | 4 |
| Rate Shift | `B88692A2-EFC3-4FBB-962D-1656D7206A16` | rate_pct | 0 | 4 |

- A short preset keeps the fields read so far and the defaults for the rest. Extra bytes are ignored. No error is reported.
- Nothing is validated on load. An unknown filter type passes audio through. More than 12 phaser stages act as 12; zero or fewer mean no
  stages. Other values reach the signal code as stored.
- There are no config keys: the component stores nothing outside the presets. Filter type numbers are part of the format.
- The SDK doesn't offer live preset changes to these classes (`dsp_v2`), so each settings change makes a new DSP and drops its
  buffers. Moving to `dsp_v3` would change what the user hears while dragging a slider; that is a separate decision.

### Signal

- Keep each expression as written, with its mix of `float` and `double`. Compilers may fuse multiply and add inside one
  expression on arm64, so splitting an expression can change the last bits.
- **Channels.** Chorus, Vibrato and Phaser process the first 8 and leave the rest untouched. Echo, Tremolo, IIR and WahWah process all.
  Reverb processes the first two, duplicates mono, and leaves the rest except for a round trip through `float`. The stretch
  effects take up to 15 safely; 16 passes the library's check but hits an `assert` on Mac (see "Existing defects").
- **Precision.** IIR and WahWah pass every sample through `float`, also for an unknown filter type, so "passes through" is not bit-exact
  there. Chorus, Vibrato, Reverb and the stretch effects also work in `float`. Echo, Tremolo and Phaser mix `float` factors with `double` samples.
- **What resets on a format change.** Echo, Chorus and Vibrato clear buffers on a new rate or channel count, but not the LFO phase.
  Phaser and WahWah only pass on the new rate. IIR and WahWah clear filter state when the channel count changes. Reverb ignores the rate, so a
  room sounds smaller at higher rates. The stretch effects clear nothing: audio still buffered comes out labelled with the new rate, and after
  a new channel count SoundTouch reads the same buffered values as differently interleaved frames.
- **Limits.** Chorus clamps its delay to 1 to 9,599 samples and Vibrato to 1 to 3,839, whatever the rate. Echo passes audio through if the delay
  is zero or longer than 5 s. WahWah clamps the sweep to 20 to 20,000 Hz.
  Neither IIR nor WahWah limits the frequency to half the sample rate. The stretch amount isn't limited at all.
- **Argument order of the clamps.** `std::max(lo, std::min(x, hi))` in Chorus, Vibrato and WahWah turns a NaN into `lo`; `std::clamp` would
  pass it on, and Chorus and Vibrato then use it as a buffer index. Keep the order.
- WahWah's LFO is a triangle that starts at -1, the others are sines that start at 0. Tremolo has its own phase counter and gains up to
  1 + depth on half of the cycle.
- **Stretch.** Amount 0 returns the chunk untouched without draining SoundTouch. A chunk that yields no output is removed from the stream. The
  output buffer holds twice the input; what doesn't fit waits for the next chunk. Latency is reported once a format is known, at amount 0 too.
- End of playback calls SoundTouch's `flush()` but inserts no chunk, so the tail isn't played there.
- Only the three stretch effects ask for track change marks. The host then calls `on_endofplayback` (not `flush`) on the DSPs before them at each
  track change, so gapless playback may suffer. With two stretch effects in a chain, the first one gets this at every track change: its tail, padded
  with silence, waits and comes out with the next track's first chunk. The effects don't use the mark: `on_endoftrack` is empty.

### Settings

- The value a slider holds is separate from the slider's own position. A stored value outside the range is shown as text and sent back
  unchanged when another slider moves, until the user touches that slider. Opening the popup sends nothing.
- Dragging sends a preset on every step. Typing sends on the field's action, clamped to the range. `floatValue` reads a leading
  number, so "12 ms" is 12 and "abc" is 0 before the clamp. Which decimal separators it takes wasn't tested.
- When the field's action fires on unedited text, the held value is replaced by the rounded, clamped text and sent.
- The filter type is not held separately: the popup's selected index is sent back. What the popup does with a stored type outside 0 to 11 wasn't
  tested; the schema needs its own rule for it.
- The displayed text is rounded and the value sent is not. Phaser stages show with `%.0f`, which rounds halves to even, but are sent with
  `roundf`, which rounds them away from zero: 2.5 shows "2" and sends 3.
- The Gain slider is dimmed to 40% for types that ignore gain, but still works.
- Preset changes go through `set_preset` at once. The views never call `dsp_dialog_done`.
- Effect names shown in the DSP Manager: Echo, Tremolo, IIR Filter, Phaser, WahWah, Reverb, Chorus, Vibrato, Pitch Shift, Tempo Shift, Rate Shift.

There is no other string handling here: no UTF-16 indexes, normalization, collation or JSON.

## Existing defects

Found while reading. None is confirmed by running. Each needs a decision, because "unchanged behaviour" would carry it to Windows.

| Defect | Evidence | Recommendation |
|---|---|---|
| **Tag overrides never apply.** `pitch_amt`, `tempo_amt` and `pbrate_amt` are advertised in the changelog. | `MetadataReader::on_new_track` is the only writer of the track, and nothing calls it, so `read_float` always returns the default | Fix in its own commit. `dsp_impl_base` already offers `get_cur_file()`, valid inside `on_chunk`. That also removes the static shared by all instances. The fix must also check the tag: `strtof` accepts "nan", "inf" and any size, and a rate of -100 or less makes SoundTouch loop forever or abort. It must also decide what happens to buffered audio when the amount goes to or from 0 between tracks. |
| **Echo plays old audio after a seek.** | `flush` clears `size * sizeof(float)` bytes of a `vector<audio_sample>`, and `audio_sample` is `double`: the second half of the 5 s buffer stays. Once more than 2.5 s have played, a delay up to 2.5 s repeats old audio at once, and a longer delay does so after (delay - 2.5 s). | Fix in its own commit, with a test: `std::fill` |
| The tail of a stretched stream is cut. | `on_endofplayback` never calls `insert_chunk`. A later chunk may bring the tail out unless a flush comes first. | Decide later; audible at most as a short cut at the end |
| **Above 192 kHz the three stretch effects throw on the audio thread, even at amount 0.** | `TDStretch::setParameters` throws "Excessive samplerate", and `on_chunk` calls `setSampleRate` before it checks for 0. The new format is stored before the throw, so the next chunk skips the setup: at 0 it passes through, otherwise `putSamples` throws again or runs with the old format. What the host does with the exception wasn't tested. | Check rate and channels first and pass such chunks through |
| More than 16 channels throws the same way. | `verifyNumberOfChannels`, also before the check for 0 | Pass such chunks through |
| **SoundTouch's asserts can abort the Mac host** (`NDEBUG` isn't defined). | `FIRFilter.cpp`: exactly 16 channels fails `assert(numChannels < 16)`. Stereo on arm64 fails `assert(numSamples > ilength)` when the filter holds exactly 64 frames, for example with Tempo Shift when the first chunks after a start or seek add up to 31 frames (33 are prefilled). The SSE version has no such check. | Define `NDEBUG` for the library, and limit channels to 15 or test 16 without asserts |
| Stored amounts aren't checked. | A preset with a rate of -100 or less, or NaN, reaches SoundTouch: a zero rate never advances in `InterpolateCubic`, a negative one fails `assert(cutoffFreq >= 0)`. The sliders can't produce it. | Clamp in core with the tag fix |
| IIR Filter and WahWah become unstable above half the sample rate. | Between half and the full sample rate `sin(w0)` is negative, so `alpha` is too and the second-order poles leave the unit circle. The slider reaches 20 kHz, so a 32 kHz file is enough. | Decide; a limit just below half the rate changes only broken cases |
| Allocation on the audio thread, though the changelog says there is none. | `resize` in Reverb and the stretch effects, when a chunk is larger than any before | Leave |
| SoundTouch is called MIT in `docs/FOUNDATION.md`. | Its file headers and the About text say LGPL 2.1 | Correct the document |

## Dependencies on other components

None at run time, and no other component uses this one or its SoundTouch copy. From `shared/`: `version.h` and `common_about.h`, both plain
macros, plus `sdk_config.rb` for the generator. The About text and the release scripts name only the Mac product.

## Facilities needed

- **From the common library:** almost nothing. No JSON, HTTP, files, dates, collation, threads or timers.
- **SDK header** that both platforms include in place of the precompiled header.
- **Missing includes.** `Phaser.cpp` and `WahWah.cpp` use `std::min` and `std::max` without `<algorithm>`; the Mac precompiled header hides it.
- **`NOMINMAX`** on Windows: the SDK's `pfc-lite.h` includes `windows.h`, whose macros break `std::min(` and `std::max(`. `cmake/fb2k_sdk.cmake` doesn't define it yet.
- **Name scoping.** `kMaxDelaySamples` is 9,600 in Chorus and 3,840 in Vibrato, in the same namespace. Fine in separate `.cpp` files, not in headers:
  make them class constants.
- **Number formatting and parsing** with fixed decimals and a point, independent of locale, shared by both settings screens.
- **Settings callback adapter.** The Mac popup gets `dsp_preset_edit_callback_v2` (`get_preset`, `set_preset`); the Windows v2 entry gets the starting
  preset and a `dsp_preset_edit_callback` (`on_preset_changed`). The shared session takes a starting preset and a "send" function.
- **Slider mapping** in core: value to integer step and back for the Windows trackbar, without writing the rounded value back.
- **Format guard** in core for SoundTouch: sample rate, channel count and amount, checked before the library is called.
- **Pi constant.** Four files define `M_PI` themselves if missing. `std::numbers::pi` is the same `double`.
- **Test helpers:** synthetic signals (impulse, sine, seeded noise), a chunk feeder with irregular sizes, and reference comparison with a tolerance.
- **Test gate:** a `run_tests.sh` and a `build.sh` with the usual flags and banner, as other components have.

## What the Windows version must supply natively

- **The popup entry.** The SDK's Windows interface differs: with `dsp_entry_v2`, which `dsp_factory_t` uses by default,
  `g_show_config_popup(const dsp_preset&, HWND, dsp_preset_edit_callback&)` blocks until the dialog closes. `dsp_entry_v3` adds an asynchronous form
  that takes the same `dsp_preset_edit_callback_v2` as the Mac, and also needs `g_get_display_name` and the blocking form. Start with v2, as the SDK's
  `dsp_sample.cpp` does. Changing the Mac entry to v3 could change the names in the DSP list, so keep it on v2.
- **OK and Cancel.** The SDK sample sends the original preset back on Cancel. The Mac view has no such buttons.
- **One generic WTL dialog** built from the schema: label, trackbar, edit field, and a combo box for the filter type. Dark mode through
  `fb2k::CDarkModeHooks`. No Direct2D is needed. Mac metrics to start from: width 400, padding 16, row gap 10, label 100, value 70, row height 24 (26 for the type).
- **Trackbars are integers.** They need a value-to-step mapping in core. Setting the position must not write the rounded value back, or opening the
  dialog would change stored presets.
- **DLL basics:** file name check for `.dll`, resources, and its own version entry. Nothing is drawn, so there is no DPI work beyond the dialog.

The GUIDs differ from those in a public fork of the original Windows `foo_dsp_effect` (`ptytb/foo_dsp_effect`; the address in our README returned 404),
so both can be installed together. Effects then appear twice under similar names, and presets of the original can't be read.

## Risks

- **Results differ between processors.** x64 uses SoundTouch's SSE code and arm64 its plain C++, and only arm64 fuses multiply and add by default.
  Compare exactly on one architecture before and after the move, and with a tolerance between Mac arm64 and Windows x64. The Mac's Intel build is the closer
  reference. Feedback effects magnify small differences, so keep the test signals short.
- **Asserts.** The Mac project doesn't define `NDEBUG`, so `assert` in SoundTouch is active in Mac release builds. A CMake release build turns it off.
  So the two platforms differ on bad input: an abort on Mac, a silent wrong result on Windows.
- **Denormals.** This Freeverb copy has no denormal protection, and IIR, Echo and Phaser feedback decay the same way. On x64 the tail into silence may cost
  much more CPU than on arm64. Whether the host sets flush-to-zero wasn't checked; measure on Windows.
- **`long` is 32 bits on Windows.** SoundTouch counts output frames in one. At 192 kHz it overflows after about 3 hours without a `clear()`. It is used only by `flush()`.
- **No baseline exists.** Reference output has to be recorded from today's code before anything moves.
- **LGPL.** SoundTouch is linked statically. The source is public, but the Windows package needs the notice as well.

## Suggested order

Each step leaves the Mac component building, and from step 1 on, tested.

1. **Test gate and baseline.** Add `Scripts/run_tests.sh`, call it from `build.sh`, add the usual flags and banner. Tests for `BiquadFilter`, `LFO`,
   Freeverb and SoundTouch need no source change. Record reference output for all 11 effects from the current classes, linked against the SDK, once.
2. **Params and preset codecs.** Split the 11 headers into core and fb2k. Test the bytes against the table above, short and long presets included.
3. **Echo as the pattern.** Move its signal code, bug included, and compare with the baseline. Introduce the DSP template with Echo as its only user.
4. **The simple effects,** one commit each: Tremolo, IIR Filter, WahWah, Phaser, Chorus, Vibrato, Reverb.
5. **Stretch.** Replace the three copies with one class. Settle the assert question first: feeding stereo 1 frame at a time reaches the 64-frame
   assert on arm64. Then test chunk sizes from 1 frame up, rates above 192 kHz, 15 to 17 channels, amounts at both ends, zero, and a change of format.
6. **The fixes,** if approved: Echo's `flush`, the tag overrides with their limits, the format guard and the filter frequency limit, each with its own test and changelog line.
7. **Schema and settings.** Move the 33 rows and the value rules to core, then replace the 11 Mac views with one. Check each popup against today's
   by eye, since nothing tests them.
8. **`Main.cpp`,** moved `MetadataReader`, and the SDK header in place of `fb2k_sdk.h`. Core now has no SDK include.
9. **Windows.** Compile core and its tests first, then fb2k, then the dialog.

This is a good first component for the Windows DLL work: no panel, no drawing, no network, and one dialog.
