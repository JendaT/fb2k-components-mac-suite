# Extraction map: BPM Analyzer

Slice: `extensions/foo_jl_bpm_mac` (component 0.1.0). Read at branch `dev/cpp-core`. Nothing was built or run for this map. The seven `src/Core/*.cpp` files passed a C++20 syntax check with Apple clang (pedantic, no SDK). The four that don't use Accelerate also gave no diagnostics with clang-cl for Windows x64.

**Result.** 33 files in `src/`, 4,691 lines. About 3,389 lines can be core, 767 the SDK layer and 535 stay native. The analysis core (2,747 lines) is already C++ and well tested; its only Apple dependency is Accelerate in three files. The Objective-C++ part is thin. Most hidden logic is in the review window and the "Analyze BPM" run. The large new item on Windows is running the Beat This! network without Core ML.

Target paths are a proposal, in the same form as `wave-seekbar.md`:

- `shared/bpm/core/` (written `core/` below)
- `shared/bpm/fb2k/` (written `fb2k/`)
- `extensions/foo_jl_bpm_mac/src/` (written `mac/`)

Classes: P = already plain C++; M = mechanical conversion; S = split needed; F = SDK layer for both platforms; N = native only. In this slice M means Accelerate calls to a common FFT/vector library, since there are no Foundation value types in `Core/`. "C/F/N" is the estimated split of the file's lines into core / SDK layer / native.

## Files

### Root

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `src/Prefix.pch` | 29 | N | stays | 0/0/29 | Mac precompiled header with Cocoa. Shared files must include what they use. | none |
| `src/fb2k_sdk.h` | 16 | F | `fb2k/fb2k_sdk.h` | 0/16/0 | Nothing. | none |

### Core

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `BeatGridAnalyzer.h` | 238 | P | `core/` | 238/0/0 | Nothing. Includes `TempoEstimator.h` and `shared/jl_beatgrid_types.h`. | BeatGridAnalyzerTests.cpp |
| `BeatGridAnalyzer.cpp` | 1049 | P | `core/` | 1049/0/0 | Two small things: `__builtin_popcount` in `summariseBars` (use `std::popcount`), and a variable named `near` in `masterGrid` (lines 330-338), an empty macro in `<windows.h>`. `long` indexes: see Behaviour. | BeatGridAnalyzerTests.cpp (791 lines), NetworkBeatsTests.cpp |
| `BeatGridStore.h` | 59 | P | `core/` | 59/0/0 | Nothing. | BeatGridStoreTests.cpp |
| `BeatGridStore.cpp` | 210 | P | `core/` | 210/0/0 | Nothing. Host byte order, little-endian on both platforms. | BeatGridStoreTests.cpp |
| `BpmValue.h` | 42 | P | `core/` | 42/0/0 | Nothing. | BpmValueTests.cpp |
| `BpmValue.cpp` | 82 | P | `core/` | 82/0/0 | Compiles. `strtod` and `snprintf("%.1f")` follow the C locale of the process. | BpmValueTests.cpp |
| `LogMelSpectrogram.h` | 57 | P | `core/` | 57/0/0 | Nothing in code. | LogMelSpectrogramTests.cpp |
| `LogMelSpectrogram.cpp` | 162 | M | `core/` | 162/0/0 | Accelerate: `vDSP_create_fftsetupD`, `vDSP_ctozD`, `vDSP_fft_zripD` (1024 points, double), `vDSP_mmulD`. `M_PI`. | LogMelSpectrogramTests.cpp against torchaudio (`fixtures/logmel_reference.bin`) |
| `NetworkBeats.h` | 97 | P | `core/` | 97/0/0 | Nothing. The network is already an injected `Runner`. | NetworkBeatsTests.cpp |
| `NetworkBeats.cpp` | 174 | P | `core/` | 174/0/0 | Nothing. `chunkInput` duplicates the row arithmetic of `NetworkChunker::runChunk`. | NetworkBeatsTests.cpp |
| `ResampleLowpass.h` | 50 | P | `core/` | 50/0/0 | Nothing. | ResampleLowpassTests.cpp |
| `ResampleLowpass.cpp` | 94 | M | `core/` | 94/0/0 | One Accelerate call, `vDSP_desamp` (a decimating FIR; a plain loop does it). `M_PI`. | ResampleLowpassTests.cpp |
| `TempoEstimator.h` | 91 | P | `core/` | 91/0/0 | Nothing in code. | TempoEstimatorTests.cpp |
| `TempoEstimator.cpp` | 342 | M | `core/` | 342/0/0 | Accelerate: float real FFT forward and inverse, Hann windows (`DENORM` and `NORM`), `vmul`, `zvabs`, `svesq`, `vsmul`, `meanv`, `vsadd`, `vvlog1pf`. | TempoEstimatorTests.cpp, BeatGridAnalyzerTests.cpp |

### Integration

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `BeatGridService.h` | 21 | F | `fb2k/` | 0/21/0 | Nothing. | none |
| `BeatGridService.mm` | 312 | S | `core/GridQueue.h`, `core/GridLog.h`, `fb2k/BeatGridService.cpp` | 90/222/0 | `pthread_set_qos_class_self_np`, `@autoreleasepool`. Uses `std::atomic` and `std::lround` without including `<atomic>` and `<cmath>`; they come from `Prefix.pch`. The rest is SDK: `metadb_index_manager`, `initquit`, `inMainThread`. | none (blob codec only) |
| `BeatThisModel.h` | 24 | P | `core/BeatNetwork.h` | 24/0/0 | Nothing. Already the right platform interface: two functions, no types. | none |
| `BeatThisModel.mm` | 138 | S | `core/BeatNetwork.cpp`, `mac/BeatThisModel.mm` | 30/0/108 | Core ML, `NSBundle`. The rules around the model are portable, see Splits. Windows gets its own backend. | none |
| `BpmAnalysis.h` | 19 | F | `fb2k/` | 0/19/0 | Nothing. | none |
| `BpmAnalysis.mm` | 291 | S | `core/AnalysisRun.{h,cpp}`, `fb2k/BpmAnalysis.cpp` | 110/175/6 | QoS call, `@autoreleasepool`, `strncmp` without `<cstring>`, and the direct call to `BpmResultsWindowController` (inject a "show results" function). | none |
| `BpmJob.h` | 44 | S | `core/ReviewModel.h`, `fb2k/BpmJob.h` | 34/10/0 | `metadb_handle_ptr` inside `TrackRow`. Keep handles in a parallel list, or in a derived SDK struct. | none |
| `BpmMenu.mm` | 82 | F | `fb2k/BpmMenu.cpp` | 0/82/0 | Nothing. Rename. | none |
| `BpmTagWriter.h` | 25 | F | `fb2k/` | 0/25/0 | Nothing. | none |
| `BpmTagWriter.mm` | 64 | S | `core/BpmValue.cpp`, `fb2k/BpmTagWriter.cpp` | 12/52/0 | Nothing Apple. Only the scaling rule of `scaleBpmTags` moves. | none for the rule |
| `Main.mm` | 29 | F | `fb2k/Main.cpp` | 0/29/0 | About text says "macOS" and "component bundle"; filename differs (`.component` / `.dll`). The SDK's filename check is Windows only. | none |
| `MonoResampler.h` | 42 | P | `core/` | 42/0/0 | Header is plain; only its comment names AVAudioConverter. | none |
| `MonoResampler.mm` | 134 | S | `core/MonoResampler.cpp`, `mac/RateConverterMac.mm` | 50/0/84 | `AVAudioConverter`, used for every rate except 22.05, 44.1 and 88.2 kHz. | none |
| `TrackDecode.h` | 48 | S | `core/DecodedTrack.h`, `fb2k/TrackDecode.h` | 25/23/0 | `metadb_handle_ptr` and `abort_callback` in two of three functions. | none |
| `TrackDecode.mm` | 158 | S | `core/NetworkFeed.{h,cpp}`, `fb2k/TrackDecode.cpp` | 75/83/0 | Nothing Apple in the file itself. | none |

### UI

| File | Lines | Class | Target | C/F/N | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| `BpmResultsWindowController.h` | 29 | N | stays | 0/0/29 | `NSWindowController`. | none |
| `BpmResultsWindowController.mm` | 439 | S | `core/ReviewModel.{h,cpp}`, `fb2k/ReviewRows.cpp`, `mac/` | 150/10/279 | Title formatting (`titleformat_compiler`), the path tooltip and the call to `writeBpmTags` are SDK code. `BpmResultItem` is an `NSObject` with `NSString` fields; sorting goes through `NSSortDescriptor`. | none |

### Build files and scripts (not counted above)

| File | Lines | What it needs |
|---|---:|---|
| `Scripts/generate_xcode_project.rb` | 644 | Globs `src/{Core,UI,Integration}` only: add source groups for `shared/bpm`. Links QuartzCore, AVFoundation, sqlite and others. |
| `Scripts/run_tests.sh` | 138 | Compiles as C++17 and finds modules in `src/Core`: change to C++20 and the new folder. The `TEST_DEPS` lines in the tests name `src/Core/` paths too. |
| `Scripts/build.sh`, `install.sh`, `clean.sh` | 59, 33, 19 | Mac only, unchanged. |
| `Scripts/beat_this/convert_beat_this.py` | 93 | Keep for Core ML. Needs a sibling that exports the same wrapped model to ONNX. |
| `Scripts/beat_this/make_logmel_reference.py` | 36 | Unchanged. |
| `Resources/BeatThisSmall0.mlpackage` | 8.8 MB weights | Core ML format, cannot be loaded on Windows. |

## Splits

- **`BeatGridService.mm`, about 90 lines to core.**
  - `GridQueue`: the state behind `get_status` and `request`, worked on string keys: current, queued, failed, stopping; duplicates collapse; urgent moves to the front; a failed track is not retried in the session. The mutex, thread and handles stay outside.
  - `gridLogLine(StoredGrid, seconds)`: the text of `logGrid` without the path.
- **`BpmAnalysis.mm`, about 110 lines to core.**
  - `applyTidalFacts`: only track ID or ISRC matches, BPM above 0, and the two problem texts for streams (`TidalNotify::on_item`).
  - Which rows go to TIDAL (`hasIsrc` or stream) and which are analysed locally, with their problem texts.
  - The result rule in `analyzeRow`: network tempo when the network ran, otherwise the classic estimate; "Too short to analyze" or "No beat found".
  - Worker count (`hardware - 1`, at most 8, at most the number of tracks) and the progress fraction.
- **`BeatThisModel.mm`, about 30 lines to core.** Load once on first use, one prediction at a time, reject more than 1500 rows, zero-pad a short chunk to the model's fixed 1500 x 128 input, report a failed prediction once. A backend then only loads the model and runs one full chunk.
- **`MonoResampler.mm`, about 50 lines to core.** The choice of path (pass through, decimate by 2 or 4, convert then roll off), taking a converter interface with `convert` and `finish`.
- **`TrackDecode.mm`, about 75 lines to core.** `NetworkFeed` (mono mix, resample, log-mel, chunks) and `analyseDecodedTrack`. Take the `Runner` as an argument, so a fake network can drive the whole path in a test.
- **`BpmResultsWindowController.mm`, about 150 lines to core.** A `ReviewModel` of rows:
  - building a row: source text, writable, uncertain, default check mark;
  - `tagText`, comparison text and its colour role (same, octave, different);
  - sort keys and sorting by column;
  - Double and Halve on selected rows, including the check mark rule;
  - the list of values to write;
  - the window title, summary line and write button title;
  - the column table (title, width, sortable, alignment).

## Behaviour that must not change

**Grids and their storage**

- Index GUID `{4C2B7E91-0A36-4F58-B1D4-8E5A27C91F03}`; key is `path|subsong` through `hasher_md5` and `xorHalve`; retention 26 weeks. Changing any of them loses the stored grids.
- Blob: `JLBG`, version 6, unpadded little-endian fields. Any other version or a wrong length reads as "not stored". An unavailable grid is 9 bytes.
- Raising `kStoredGridVersion` re-analyses every track. Do it only if results really change, not for the move to shared code.
- `init_stages::before_config_read` registers the index. `abort_callback_impl` is created with the worker, not in the static service: its constructor needs services that do not exist while the component loads.
- Decode failures are not stored, but the track reads as "unavailable" and is not retried until restart. `on_ready` is sent for failures too. "No steady pulse" is stored.
- The blob is written on the main thread, then consumers are told. Reads can come from any thread.
- A grid from the classic tracker is stored under the same version as a network grid and is never replaced. This matters for a Windows version without the network, see step 8.
- Plorg's `Scripts/shadow_link_migrate.py` recomputes the index key (`bpm_key`), so a change to the hash breaks that script as well.

**Numbers**

- vDSP's forward real FFT returns twice the DFT. `LogMelSpectrogram` removes the factor. `OnsetEnvelope` does not: band energies and the log compression (`1000 / frameSize`) were tuned with it. A portable FFT must reproduce it there.
- `vDSP_hann_window` is periodic (divides by N). `HANN_NORM` in `averageAutocorrelation` multiplies by 0.8165, a constant gain that cancels in the ratio but not in the `1e-12` silence test. The scale of vDSP's forward and unnormalised inverse FFT enters that test the same way.
- The log-mel FFT stays in double precision; float moves quiet bands by a few 1e-4.
- Do not build with fast floating point: the code relies on NaN (`onsetOffset`, `std::isnan`) and infinity.
- Bit-equal results between arm64 and x64 are not to be expected (fused multiply-add). Compare grids by tolerance, and counts and phases exactly.
- `long` is 32-bit on Windows. The three-hour decode limit keeps the largest product (540,000 frames x 128 bands, 69 million) inside it. A wider type is still better in `NetworkBeats` and `BeatGridAnalyzer`, but it is not a search and replace: `std::max(1L, std::lround(...))` and similar calls need both arguments of one type, and `jl_beat_time` and its relatives in the shared header take `long`.

**Tag values**

- Read: first `BPM` value only; comma or point; optional "BPM" suffix in any case; at most 32 characters; result between 0 and 1000, both excluded.
- Write from the review window: whole number, half away from zero (`lround`).
- Double and Halve in the menu: whole number or one decimal (`formatBpmExact`), and nothing written at 1000 or more.
- `formatBpmDisplay` rounds with `%.1f` on the binary value; `formatBpmExact` uses `round(x * 10)`. They can differ on ties such as 62.25, so do not merge them.
- `parseBpm` has no exponent, sign or hex: only digits and one separator.
- An update is skipped only when the text is identical: `128.00` becomes `128` if the row is checked.

**Review window**

- Default check mark: writable, has a value, not uncertain, and the rounded value is 0.5 or more from the tag. After Double or Halve the uncertain rule no longer applies.
- Double and Halve in the window have no upper limit, unlike the menu: 1000 and more can be written. They do not re-sort the table, and the source text keeps "(uncertain)".
- "Tag" sorts by the parsed number, "New" by the unrounded value.
- Equal rows keep their previous order: `sortedArrayUsingDescriptors:` is used as a stable sort. Use `std::stable_sort`.
- Several review windows can be open at once. No window opens for an empty run.
- Rows without a number sort first (key -1).
- Text columns sort with `NSString compare:`, the default selector of `NSSortDescriptor`: case-sensitive, not by locale, and composed and decomposed letters compare as equal. A byte comparison of UTF-8 differs on the last point and on characters outside the basic plane. Record fixtures from the Mac first.
- `NSTableView` keeps earlier clicked columns as secondary sort keys. The model needs an ordered list of keys, not one.
- Text that is not valid UTF-8 shows as empty on the Mac (`@(...)` returns nil).
- "different", "double", "half", "same" are both the displayed text and the sort key.
- Saved window position: `JLBpmAnalysisResults`.

**Analysis run**

- Tracks are deduplicated by handle. TIDAL first, exact matches only. A run cancelled by the user opens no window.
- A worker that meets any exception escaping `analyzeRow` stops; the others continue.
- A sample rate change inside a track is an error for that track. A change of channel count is not.
- Decoding stops after three hours of audio; what was decoded is analysed.
- If the network fails anywhere in a track, the whole track uses the classic tracker. If it ran and found no grid, the row says "No beat found" and the classic estimate is not used.
- Tempo hints (first the BPM tag, then a cached exact TIDAL match) affect only the classic tracker.
- After a cancel, late TIDAL answers can still arrive: the notify object keeps the job alive.
- The four menu GUIDs in `BpmMenu.mm` stay: users' keyboard shortcuts refer to them.

There are no preferences and no configStore keys.

## Dependencies on other components

| Component | Through | Notes |
|---|---|---|
| Waveform Seekbar | provides `jl_beatgrid` (`shared/jl_beatgrid_api.h`) | Main consumer. Also reads `jl_beatgrid_types.h`, which is plain C++ and frozen, with size checks. |
| Tidal | uses `jl_tidal_lookup` (`shared/jl_tidal_api.h`) | Optional. Without a Windows Tidal component every track is analysed locally. |
| Plorg | `Scripts/shadow_link_migrate.py` | Rewrites stored grid keys when paths change. Mac script, outside the component. |
| Waveform Seekbar's installer | `BpmDependency.mm` | Mac only. Compares the release URL and minimum version 0.1.0. |
| Debug stand-in | `shared/jl_beatgrid_fake.h` | Used by Waveform Seekbar's debug build. Never register it next to the real service. |
| Shared headers | `common_about.h`, `version.h` | Usable as they are, apart from wording. |

Both service APIs pass `pfc::array_t` and `pfc::string8` between components. On Windows that requires every component to use the same runtime (`/MD`) and compatible compiler settings.

## Facilities needed

| Facility | Where | Notes |
|---|---|---|
| Real FFT, power of two: float forward and inverse, double forward | TempoEstimator, LogMelSpectrogram | Spectrogram and Spectrum use Accelerate too, so make it common. State the scaling in the interface. |
| Small vector operations | TempoEstimator, ResampleLowpass | Plain loops are enough; measure before optimising. |
| Resampler for any integer rate to 22.05 kHz | MonoResampler | See the next section. |
| Locale-independent number parse and format | BpmValue | `std::from_chars` for `double` needs macOS 26.0 according to the libc++ headers in the installed SDK, and `to_chars` for `double` is also newer than the 12.0 target. Write a small parser and formatter; the accepted input is only digits and one point. |
| String compare matching `NSString compare:` | ReviewModel | Needs canonical equivalence (NFC or NFD). |
| Thread priority | BeatGridService, BpmAnalysis | `pfc::thread::setCurrentPriority` exists on both. `argBackground()` is QoS background on the Mac, lower than today's utility: pass the QoS explicitly. |
| Autorelease pool scope | both worker loops | The SDK has it: `pfc::inAutoReleasePool(f)` (`pfc/threads.h`) makes a pool on the Mac and just calls `f` elsewhere. Dropping the pool on the Mac would let decoder objects pile up. |
| Resampler interface (`convert`, `finish`) | MonoResampler | AVAudioConverter on the Mac, polyphase FIR on Windows. |
| Beat network interface (load, run one chunk) | BeatNetwork | Core ML on the Mac, ONNX Runtime on Windows. |
| Log sink | BeatNetwork, GridLog | Core returns text or takes a function; the SDK layer prints it. |
| Main-thread dispatch, worker with stop and wake | BeatGridService, BpmAnalysis | `fb2k::inMainThread` and `std::thread` work on both. |
| Stable multi-key sort | ReviewModel | `std::stable_sort` with an ordered list of keys. |
| `std::numbers::pi` | LogMelSpectrogram, ResampleLowpass and their two tests | Replaces `M_PI`. |

No JSON, HTTP or database is needed.

## What the Windows version must supply natively

### 1. The Beat This! network

Core ML does not exist on Windows. Documentation checked on 24 December 2026:

| Option | State | Fit |
|---|---|---|
| **ONNX Runtime, CPU provider** | Version 1.32.0, 13 November 2026. C API, x64 package. | **Recommended first.** Runs without a GPU and computes in float32, which this model needs. Its Windows builds need the Visual C++ 2019 runtime or newer. |
| **Windows ML** (`Microsoft.Windows.AI.MachineLearning`) | Microsoft's recommended path for new Windows projects. It is ONNX Runtime with the same API. C and C++ support self-contained deployment only, about 41 MB: `onnxruntime.dll` about 20, `DirectML.dll` about 20, API about 1. | Same code can use it later. Its CMake package leaves `DirectML.dll` out by default, though Microsoft calls running without it not officially supported. The package targets Windows 10 build 18362 or higher. |
| **DirectML provider** | In sustained engineering: supported, no new features. Up to opset 20. Needs memory patterns off, sequential execution, one `Run` at a time per session. | Optional GPU speed. The existing mutex already allows one prediction at a time. |

Work and open points:

- **Model.** Export small0 to ONNX from the wrapped model in `convert_beat_this.py`: input `spect` [1, 1500, 128], outputs `beat` and `downbeat`, float32, opset 20 or lower. The public exports the search found that name a checkpoint use final0, the 78 MB model this component decided against. MIT license and attribution apply as on the Mac.
- **Acceptance.** Logits within 1e-4 of PyTorch and identical beats on the 10 test tracks: the standard the Core ML conversion met. Never float16 or a quantised model without repeating that comparison: float16 moved 1-4% of the beats.
- **Loading.** Windows can have its own `onnxruntime.dll` in `System32`, and several projects report it being picked up instead of the bundled one. Load the bundled file by full path (from `core_api::get_my_full_path()`), get `OrtGetApiBase` from that module, and treat a missing API version as "network unavailable". On Windows the runtime takes the model path as wide characters: convert from UTF-8, or load the model from memory.
- **Fallback.** Any failure returns false, so the classic tracker takes over as on the Mac.
- **Package.** The component archive may carry extra DLLs, which are extracted beside the component. Untested: whether foobar2000 complains about a DLL there that is not a component.
- **Size.** The component grows from about 9 MB to about 30 MB. ONNX Runtime can be built with only this model's operators; its documentation gives no size figures.
- **Speed.** Not measured. The Mac needs 0.9 s per 10-minute track on CPU and GPU together. Limit the runtime's threads so playback is not disturbed.

### 2. Resampling for 48 kHz and other rates

`AVAudioConverter` has no Windows equivalent with the same output. The foobar2000 resampler service depends on what the user installed, so it is not a stable input for the network.

Recommended: a polyphase FIR in core with the design of `ResampleLowpass` (flat to 10.07 kHz, 120 dB down at 11.025 kHz). For 48 kHz the ratio is 147/320. Below 22.05 kHz the cutoff must follow the input rate.

Use it on Windows first and keep `AVAudioConverter` on the Mac, because switching the Mac changes results. The measure is the share of sure beats that differ from soxr; the Mac has 0.17% at 48 kHz.

### 3. User interface and host

- Review window: a WTL dialog with a list view, check boxes, sortable headers, text colours per cell, tooltips, Double, Halve, Cancel, Write Tags, resizing, saved position and dark mode.
- Parent window handling for the modeless progress dialog and the review window.
- `foo_jl_bpm.dll` version resource, filename check, About text without "macOS".
- No panel and no preferences page.

## Suggested order of extraction

Each step leaves the Mac component building with its tests green.

1. **Record references.** Before any change, save grids, bar statistics and tempo results for synthetic tracks at 22.05, 44.1, 48 and 96 kHz, and sort-order fixtures for titles with accents.
2. **Move the plain files** to `shared/bpm/core` with their tests: analyser, store, values, network beats. Update the generator and the test runner. Fix `near` and `__builtin_popcount`. On Windows only the store and value suites can run at this point: the analyser and network suites link `TempoEstimator.cpp`, which still needs Accelerate.
3. **Common FFT interface.** Put today's vDSP calls behind it, then convert `TempoEstimator`, `LogMelSpectrogram` and `ResampleLowpass`. Add the portable backend, run every suite against both, on Windows too, and compare with step 1. `LogMelSpectrogramTests` finds its fixture by the last `/` in `__FILE__`, which fails with Windows paths: pass the folder in. The Mac keeps vDSP until that comparison supports a change.
4. **`NetworkFeed`, `DecodedTrack` and the path choice of `MonoResampler`** to core, with a fake network and a fake converter in new tests.
5. **`ReviewModel`** to core with tests; the Mac window reads from it. This is the largest untested logic in the component.
6. **`AnalysisRun` and `GridQueue`** to core with tests for match rules, problem texts, urgent requests, duplicates and failures.
7. **SDK layer.** Rename the service, menu, tag writer, decode and main files to C++, with the thread-priority helper, `pfc::inAutoReleasePool` and an injected "show results" function. Compile them against the Windows SDK libraries.
8. **Windows, first version:** menu, tag writer, beat grid service and classic tracker, no network. This proves the component in the host. Do not release it: the classic tracker sits half a beat off on 31 of 51 psychill and psytrance tracks. Its grids would also stay stored after the network arrives, so test on a throwaway profile, or make Windows treat stored classic grids as missing once the network is available.
9. **Windows network:** ONNX export, runtime loading, polyphase resampler, parity check.
10. **Windows review window.**

Steps 2 and 3 matter first for Waveform Seekbar, whose phrase markers and beat-synced effects depend on this component. The ONNX export in step 9 has no dependency on the rest and carries the most uncertainty, so try it early.

## Sources

- [Windows ML overview](https://learn.microsoft.com/en-us/windows/ai/new-windows-ml/overview)
- [Install and deploy Windows ML](https://learn.microsoft.com/en-us/windows/ai/new-windows-ml/distributing-your-app)
- libc++ availability: `usr/include/c++/v1/__configuration/availability.h` in the macOS SDK
- [ONNX Runtime install](https://onnxruntime.ai/docs/install/)
- [ONNX Runtime releases](https://github.com/microsoft/onnxruntime/releases)
- [DirectML execution provider](https://onnxruntime.ai/docs/execution-providers/DirectML-ExecutionProvider.html)
- [ONNX Runtime custom builds](https://onnxruntime.ai/docs/build/custom.html)
- [System32 copy of onnxruntime.dll, vstest issue 4700](https://github.com/microsoft/vstest/issues/4700)
- [foobar2000 component archives](https://wiki.hydrogenaudio.org/index.php?title=Foobar2000:Development:Overview)
- [beat_this](https://github.com/CPJKU/beat_this)
