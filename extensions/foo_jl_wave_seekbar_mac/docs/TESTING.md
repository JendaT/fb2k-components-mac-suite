# Testing

Unit tests cover the SDK-free logic in `src/Core/` and `core/wave_seekbar/`
(repository root; its tests are in its own `tests/`). They gate the build:
`Scripts/build.sh` runs `Scripts/run_tests.sh` first and aborts if anything
fails.

```bash
./Scripts/run_tests.sh              # compile + run (~1s)
./Scripts/run_tests.sh --coverage   # per-file line coverage for src/Core
```

## Why it is this shape

There is no test framework and no Xcode test target. Each test is a plain
`main()` compiled directly by clang against Foundation (or nothing at all).
That is what keeps the suite fast enough to run on every build, and it only
works because the modules under test have no foobar2000 SDK and no AppKit
dependency. Anything needing `metadb_handle`, `configStore`, or a `CGContext`
cannot be tested this way (the reference tests below are the exception) — which is the point: it is pressure to keep logic
out of the SDK and UI layers.

Tests run under ASan and UBSan. UBSan findings abort rather than warn, so
they gate like any other failure. The component build itself is never
sanitized.

## Adding a test

Drop `Tests/FooTests.cpp` (or `.mm`) next to the others; discovery is
automatic. Conventions:

- `Tests/FooTests.cpp` links `src/Core/Foo.cpp` when that file exists.
  Header-only modules need nothing.
- Extra sources: `// TEST_DEPS: src/Core/Foo.cpp` (project-relative,
  no spaces in paths).
- Extra link flags: `// TEST_LIBS: -lz`.
- `// TEST_SDK: yes` adds the foobar2000 SDK, for `PlaybackCallbackTests` and the
  reference tests: they run the real view and its mixer, cache, analysis
  service and "Beat loop" DSP against images, a database and logs in `Tests/fixtures/reference`,
  with `FakeHost.h` as foobar2000 and `FakeServices.h` for core's SDK layer.
  On another macOS than the recorded one the images may differ by a small
  tolerance. If more differs there although the view hasn't changed, record
  again with `WAVESEEK_RECORD=1`, from a commit that passed on the old one.
- The markers need exactly one space after `//`, or they are silently
  ignored and you get a link error instead.
- `.cpp` compiles as plain C++, `.mm` as Objective-C++ with Foundation.

Use `TestSupport.h` (the redesign's suites still use the older `TestHarness.h`
with `CHECK` / `CHECK_EQ` / `CHECK_FLOAT_EQ` and `TEST_MAIN_END()`; both work):
`TEST_CASE("name")` labels the section, `CHECK(cond,
"what")` and `CHECK_NEAR(actual, expected, epsilon, "what")` assert, and
`testsupport::summarize("SuiteName")` returns the exit code from `main()`.
`CHECK_NEAR` fails on NaN, which a bare inequality would let through.

## What is covered

| Module | Covers |
|--------|--------|
| `TrackAnalyzer` | integrated loudness and gating, LRA, true peak, clip runs, Lo/Mid/Hi bands, correlation, column aggregation (whole track and a zoomed part, which must equal the matching slice) and mixdown, fine detail (block sizes, values against the samples, nesting in the normal blocks, segment joins, cache round trip, a single-sample transient landing in its own column only with detail), segments joining into one sequential pass (including clip runs at boundaries), the v2 cache round trip and rejection of truncated/corrupt blobs |
| `LayeredShape` | dBFS fractions, peak and loudness-body heights, tint positions |
| `SimpleShape` | linear lanes, asymmetric min/max, RMS core, one-lane mixdown |
| `ThemeTokens` | OKLCH conversion and gamut mapping, derived deep / hot / guide colours, the body tint ramp |
| `OverlayText` | number and clock formats, ruler intervals (with the zoomed-in steps under 10 s) |
| `WaveformGeometry` | channel layouts, bucket-to-pixel mapping, band ranges and alpha, pointer-to-seek clamping, redraw threshold |
| `WaveformColorMap` | heat map and rainbow ramps, gamut bounds, exact ARGB round trip, BPM sync, oscillator bounds |
| `GradientBandTable` | index/value round trip, out-of-range and unknown stored values |
| `CachePolicy` | eviction count and bounds, prune cutoff, age, cache key identity, which files count as missing |
| `WaveformDatabase` | the cache in a real database file: round trips, damaged rows, expiry, size limit, missing files, clearing |
| `SeekbarSettings`, `WaveformThemes` | defaults, values outside their range, colours by appearance, locked sizes, themes |
| `SlotPresentation` | how the seekbar looks in each JL Shell slot |
| `LoopDeck` | what passes between the seekbars and the "Beat loop" DSP, what lapses, the mixer's output buffer |
| `BeatJump` | beat numbers, jumps, the nearest beat, loops and what they ask of playback |
| `MixerController` | clicks, drags, jumps and loops through the real `LoopEngine` on a player of the test's own (`MixerBench.h`): what is asked of the DSP and the player, what is heard and where the cursor is, against the log recorded from the view |
| `SeekbarScene` | a frame, clicks, drags, the wheel, the bar, its menus and the settings, with a canvas and a painter that only take notes (`PictureFakes.h`) |
| `SeekbarSession` | tracks, waveforms, details and grids that come or are late, position checks, the watchdog, locked sizes, the look, the context menu; the Mac's `SeekbarControllerTests` runs the same through the real controller against a recorded log |
| `SeekbarSettingsPage` | what each preference shows, stores and allows, and the cache's texts; the Mac's `WaveformPreferencesTests` has the page with its controls |
| `RenderPlan` | when the masks and the picture are made again, how wide, what each style paints; live resize |
| `OverlayModel` | texts and places of the scales, chip, markers, badges, readout and bar; the menus; the spoken position |
| `CursorEffectModel` | what each cursor effect asks the painter for, its tempo, sparks, fire and cracks |
| `SeekbarLayout` | the waveform between ruler, gutter and margins, lanes, the bar's stages |
| `ViewFollow` | zoom, pan and the spot the cursor is kept at, through clicks and jumps |
| `ZoomRange` | zoom about the pointer, edges and limits (including a view narrowed past the maximum), pan, invalid input, maximum zoom per track |
| `MaskPaths` | Layered half shapes and Simple bands, filled in runs of columns, against the exact pixel coverage of the whole outline (within 3/255); no seam along a lane's centre line or where runs meet |

## What these tests do not cover

The controller, the preferences page, real decoders and real output still need
the running host. When changing render or scan behaviour, the
useful check is a differential one: transcribe the previous implementation
next to the new one and compare outputs over generated inputs. That is how
the Core extraction was validated — the binner was confirmed bit-identical
across chunk boundaries and short tracks (and again, after the parallel
segment scan moved into it; the analysis pass in `TrackAnalyzer` has since
replaced the binner, against that implementation across segment
counts, chunk sizes, over/under-length decodes, the rate-change fallback and
float/double samples, with a ThreadSanitizer run over concurrent segments),
and the rendering restructure was
confirmed to emit the same segments, comparing within-band order loosely
since a band is stroked as a single path. Those harnesses were throwaway and
are not in the repo; rebuild one when the situation calls for it rather than
trusting a visual glance.
