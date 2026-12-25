# foo_jl_bpm

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/bpm.md)** | **[Changelog](CHANGELOG.md)**

---

Tempo (BPM) analysis and tagging for foobar2000 macOS. Adds a **BPM** context menu: Analyze BPM..., Double BPM, Halve BPM. Also finds each track's beat grid (bars and phrases) for Waveform Seekbar's phrase markers, using the Beat This! network on Core ML.

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- Optional: the Tidal component, for TIDAL's tempo on tracks with an ISRC tag

## Quick Start

```bash
# From this directory
./Scripts/build.sh --install            # Run tests, build Release and install
./Scripts/build.sh --clean --install    # Clean rebuild and install
./Scripts/build.sh --regenerate --install  # After adding/removing source files
```

## Build Scripts

| Script | Purpose |
|--------|---------|
| `build.sh` | Run tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the Core unit tests standalone (`--coverage`) |
| `install.sh` | Install a pre-built component (`--config Debug`) |
| `clean.sh` | Remove build artifacts |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/` |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Project Structure

```
core/bpm/                          # The analysis, plain C++ (from the repository's root)
├── TempoEstimator.h/cpp           # Onset envelope + tempo estimation
├── BpmValue.h/cpp                 # BPM tag parsing, formatting, comparison
├── BeatGridAnalyzer.h/cpp         # Beat grid: regions, master grid, bars, phrases
├── BeatGridStore.h/cpp            # Stored grid blob
├── GridTypes.h                    # Grid values, as in shared/jl_beatgrid_types.h
├── NetworkBeats.h/cpp             # Beat This! chunking and peak picking
├── LogMelSpectrogram.h/cpp        # Beat This! front end (matches torchaudio)
├── ResampleLowpass.h/cpp          # soxr HQ's response at 22.05 kHz
├── MonoResampler.h/cpp            # The decode's rate to 22.05 kHz
├── BeatNetwork.h/cpp              # Beat This!: loaded once, one prediction at a time
├── TrackFeed.h/cpp                # One decode: onset envelope + network beats
├── AnalysisRun.h/cpp              # Rules of an "Analyze BPM" run, its workers
├── ReviewModel.h/cpp              # What the review window shows and writes
├── TrackRow.h                     # A track of a run and its result
├── GridQueue.h                    # Tracks waiting for a beat grid
├── GridLog.h/cpp                  # Console line about a new grid
├── fb2k/                          # The parts that use foobar2000's SDK
│   ├── BpmMenu.cpp                # BPM context menu
│   ├── BpmAnalysis.h/cpp          # TIDAL lookup + local analysis in a threaded_process
│   ├── BpmJob.h/cpp               # The selected tracks and their results
│   ├── BpmTagWriter.h/cpp         # BPM tag writes via metadb_io_v2
│   ├── GridProvider.h/cpp         # Beat grids: storage, worker, shutdown
│   ├── TrackDecode.h/cpp          # Decoding through input_helper
│   └── Platform.h                 # What the Mac side supplies
└── tests/                         # Its unit tests and recorded results (run by build.sh)

foo_jl_bpm_mac/
├── src/
│   ├── Integration/
│   │   ├── Main.mm                # Component registration
│   │   ├── MacPlatform.mm         # Platform.h for the Mac
│   │   ├── BeatGridApi.h          # Grid values to shared/jl_beatgrid_types.h
│   │   ├── BeatGridService.mm     # jl_beatgrid service and its listeners
│   │   ├── TidalLookup.mm         # jl_tidal_lookup client
│   │   ├── BeatThisModel.mm       # The bundled model on Core ML
│   │   └── MacRateConverter.h/mm  # AVAudioConverter for the other rates
│   └── UI/
│       └── BpmResultsWindowController.h/mm  # Review window
├── Resources/
│   └── BeatThisSmall0.mlpackage   # Beat This! small0, compiled by Xcode at build time
├── Tests/                         # Unit tests of the Mac side (run by build.sh)
└── Scripts/
    └── beat_this/                 # Rebuild the model and the front end's test fixture
```

The TIDAL lookup uses the suite-level service declared in `shared/jl_tidal_api.h`, provided by foo_jl_tidal. Without that component everything is analysed locally.

## Beat This!

Beat grids come from Beat This! by Francesco Foscarin, Jan Schlüter and
Gerhard Widmer (Institute of Computational Perception, JKU Linz; "Beat This!
Accurate Beat Tracking Without DBN Postprocessing", ISMIR 2024), the small0
model converted to Core ML (`Scripts/beat_this/`). Where the model cannot run,
the classic onset tracker takes over. Code and weights are under the MIT
license:

```
MIT License

Copyright (c) 2024 Institute of Computational Perception, JKU Linz, Austria

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
