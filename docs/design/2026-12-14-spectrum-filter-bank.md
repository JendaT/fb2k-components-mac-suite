# Spectrum: filter-bank analysis (plan)

Status: draft v3, 2026-12-14. Reviewed twice by fresh agents (both approve with fixes, all applied). v2 added the user's answers (1/6 and 1/12 octave with a CPU note, Curve mode too, no outside source). Size: medium. Branch `dev/spectrum`, Spectrum 1.2.0.

## What will be done

Spectrum gets a second analysis method next to the FFT: a filter bank. The audio runs through one band-pass filter per band, the bands spaced in fractions of an octave: 1 octave (10 bands), 1/3 (31), 1/6 (60) or 1/12 (120) over 20 Hz-20 kHz. Each band's level is the RMS of its filter's output. This is how hardware real-time analysers work, and how RME's DIGICheck and ADI-2 analysers work (RME: "no FFT is used ... a true bandpass filter calculation").

Bars mode draws one bar per band. Curve mode draws a smooth curve through the band levels. 1/6 and 1/12 octave show a small grey note that they use more CPU, most with hi-res audio. FFT stays the default and is unchanged.

Why it differs from the current "RTA, 1/3 octave" preset (FFT 8192, averaged over 1/3 octave):
- One FFT window serves all frequencies. At 44.1 kHz, 8192 points is a 186 ms window with 5.4 Hz bins. The 25 Hz band (22.4-28.2 Hz) is narrower than the Blackman-Harris main lobe (about 43 Hz), so the 20-50 Hz bands share energy, while the 10 kHz band reacts as slowly as the 25 Hz band.
- A filter bank gives each band its own trade-off. The 25 Hz band (1/3 octave) is 5.8 Hz wide and settles in about 0.4 s; the 10 kHz band in about 1 ms. A 25 Hz tone lights its own bar, with its neighbours about 18 dB lower.

## Steps

1. Core module `src/Core/FilterBank.{h,cpp}` (pure C++, no SDK, no AppKit): band table with labels, filter design, processing, per-band power. Unit tests `Tests/FilterBankTests.cpp`. A separate -Os benchmark (not in the test suite). The first build after adding the file uses `build.sh --regenerate` (the project generator globs sources).
2. Analyzer: contiguous audio reader for filter-bank mode, resets, band levels into the existing bar, shadow and peak code; Bars and Curve mapping.
3. Config, effective display settings (one function used by controller, view and preferences), preferences rows and note, preset, `writeDefaults()`.
4. Docs: `docs/spectrum.md`, README feature line, component and global CHANGELOG.
5. Build with `./Scripts/build.sh` (runs the tests); orchestrator reviews the diff, installs, and checks in the app after the user's OK to restart.

One implementation agent (opus) in the Spectrum worktree runs steps 1-4 in order, a commit per step.

## Implementation details

### Settings
- `kKeyAnalysis`: 0 = FFT (default), 1 = Filter bank. `kKeyFilterBankFraction`: 1, 3, 6 or 12 (default 3). New keys, so existing configs stay on FFT. Both reset in `writeDefaults()` (`SpectrumPreferences.mm:89-126`), so every preset sets them.
- `SpectrumAnalyzer::Settings` gains `analysis` and `bandFraction`.

### Band table (IEC 61260-1 base-10)
- G = 10^(3/10), reference 1000 Hz. Odd b (1, 3): fm = 1000 * G^(x/b). Even b (6, 12): fm = 1000 * G^((2x+1)/(2b)). Edges f1 = fm * G^(-1/(2b)), f2 = fm * G^(1/(2b)).
- A band is in the table when fm lies within [0.98 x Min Hz, 1.02 x Max Hz]. The tolerance covers exact vs nominal centres (the "20 Hz" band is 19.95 Hz). Defaults 20-20000 give 10 / 31 / 60 / 120 bands (1 octave: 31.5 ... 16k; 1/3: 20 ... 20k).
- The table does not depend on the sample rate, so the bar count is known when settings are applied. At least 1 band: if the range selects none, take the band nearest the range's geometric centre.
- Labels: IEC nominal values for 1 and 1/3 octave (31.5, 63, 125 ... and 20, 25, 31.5, 40 ... 12.5k, 16k, 20k); for 1/6 and 1/12 the exact centre rounded as the view's `compactHz` does.
- At the current sample rate: a band whose f2 exceeds 0.95 x Nyquist gets f2 clamped to 0.95 x Nyquist (the 20 kHz band at 44.1 kHz); a band whose fm exceeds 0.95 x Nyquist gets no filter and reads zero (16k and 20k at 32 kHz).

### Filters
- 6th-order Butterworth band-pass per band (3rd-order prototype, 3 biquads), bilinear transform with both edges pre-warped. The usual design for IEC 61260 class 1; we test the figures below and do not claim compliance.
- Filters are designed and reset only when the fraction, Min/Max Hz or sample rate change, not on `_bandsDirty`, which `configure` sets on every Curve resize (`SpectrumAnalyzer.cpp:196`, via `SpectrumController.mm:438-441`).
- Double-precision coefficients and state, transposed direct form II. Plain C++ loops, state laid out per section across bands so the compiler can vectorise over bands.
- Expected response (any fraction): adjacent band about -18 dB, two bands away about -37 dB (band spacing in units of bandwidth is the same for every fraction).
- Mid + side: a second filter bank on the side signal.

### Level detection and calibration
- Per band, the squared output goes through a one-pole with tau = 1 / f1 (56 ms for the 20 Hz 1/3-octave band, 1 ms at 1 kHz). It removes the ripple at twice the band frequency that a 1/60 s frame does not average out in the lowest bands. The tick's value is the mean of that over the samples processed in the tick.
- Level = sqrt(2 x power): a full-scale sine at a band centre reads 0 dB, as in FFT mode, so Top, Range and the dB scale work unchanged.
- The existing smoothing modes apply on top: RMS average (one-pole on power, `rmsMs`) or attack/decay on the display value.
- Slope applies at each bar's or curve point's centre frequency, as now. Pink noise reads flat in filter-bank mode (each band sums power over a constant fraction of an octave) and falls 3 dB/octave in FFT mode; the docs say so.

### Audio reading
Pattern from Level Meter's `MeterSource::pull` (`extensions/foo_jl_levelmeter_mac/src/Integration/MeterSource.cpp`), with two corrections: no audio is fed twice, and catch-up is short.
- State: `end`, the stream time up to which audio has been fed.
- Each tick: `now` from `get_absolute_time`. Read [end, now] and feed it; `end` = the end of what was read.
- Stream reset (zero the filter and detector state, then set `end` = now - 0.1 s as pre-roll) when: there is no `end` yet; `now` < the previous tick's `now` - 0.01 s (absolute time restarts at every playback start or seek, vis.h:7, so a seek in either direction shows as time going back); `now - end` > 0.1 s (stall or gap); sample rate or channel count changed.
- [end, now] not available (just started or seeked, no backlog): read [now, now + 0.1 s] instead and set `end` to the end of that read. While `now` < `end` (ahead of playback), feed nothing.
- No new samples (paused, or ahead): report live with the previous band powers, so bars hold as in FFT mode (it re-reads the same frame). Do not return "no data", which would make them decay.
- Worst case per tick: 0.1 s of audio plus the 0.1 s pre-roll.
- Mid and side as in FFT mode (channel average, half the difference of the first two channels); non-finite or absurd samples read as silence.
- A stream reset keeps the averaged band power (`_binPow`/`_binPowSide`), so a stall or seek does not make the RMS bars dip, as in FFT mode. Full reset (filters, detector and averaged power) on: analysis, band fraction, Min/Max Hz or stereo mode change; `reset()`; `suspend()`. Today `configure` clears `_binPow` only on FFT size or window changes (`SpectrumAnalyzer.cpp:151-174`).
- Stream lifetime and start-delay logic (`ensureStream`, `reset`, `suspend`) otherwise unchanged.

### Mapping into the existing bar code
The band levels go into the per-bin vector that `updateLayer` reads, with band i at bin i + 1 (bin 0 stays zero, because `rebuildBands` and the interpolation treat bin 0 as DC, `SpectrumAnalyzer.cpp:241` and the `plain()` reader). `tick` passes N + 1 as the bin count in filter-bank mode, not `fftSize / 2` (`SpectrumAnalyzer.cpp:518`). RMS averaging, attack/decay, shadow, peaks and slope then run unchanged.
- Bars: bar i reads bin i + 1 (lo = hi = i + 1, no interpolation, no octave window).
- Curve: point j at frequency fc reads fractional bin 1 + log(fc / fm_0) / log(G^(1/b)), clamped to [1, M] where M is the last band with a filter at the current sample rate, through the existing monotone-cubic (Steffen) interpolation in dB. `_binLo` and `_binHi` are set to the clamped bin for every point: `plain()` interpolates only below `binCount - 1` (`SpectrumAnalyzer.cpp:85`) and otherwise reads `_binLo.._binHi`, so the curve holds the end band's level instead of dropping to bin 0. No octave window (Curve detail does not apply).

### Effective display settings
One function in `SpectrumConfig.h` returns, from the stored settings: analysis, draw mode, frequency scale, auto bars, bar count, Min/Max Hz, and whether the view caps the axis at Nyquist. Controller (`applySettings`, `_autoBars`), view (`reloadSettings`, `setFrameSize:`, axis) and preferences (row visibility) all use it.
- Filter bank, Bars: logarithmic scale, bar count = band count, not view-sized (a resize does not change it), axis from f1 of the first band to f2 of the last, no Nyquist cap, no 4-bar minimum (`configure`, `SpectrumAnalyzer.cpp:135`). The view labels each bar (`SpectrumView.mm:449-473`) with the band's label from the band table instead of `compactHz(hzForFraction(...))`.
- Filter bank, Curve: the user's scale, Min/Max Hz and Nyquist cap; points view-sized as today.
- FFT: unchanged.

### Preferences
- Analysis section: "Analysis" popup (FFT, Filter bank) and "Bands" popup (1 octave, 1/3 octave, 1/6 octave, 1/12 octave), one-sentence tooltips.
- With 1/6 or 1/12 selected, a grey secondary-colour note next to the Bands popup: "More CPU on hi-res audio". `refresh` lays out no value field for popup rows (`SpectrumPreferences.mm:667-671`; notes exist only for disabled rows, 677-680), so this needs a popup-note case; keep it inside `kPageWidth`.
- Filter-bank mode hides the rows that do not apply: Bars, Curve detail, FFT size, Window, and Frequency scale in Bars mode. Rows that depend on draw mode keep working, since both draw modes are supported.
- New preset "Filter bank, 1/3 octave": Filter bank, 1/3 octave, Bars, RMS average 250 ms, Slope 0, peak hold on. Other presets unchanged apart from the two keys reset by `writeDefaults()`.
- The page resizes to its content in `refresh` (`SpectrumPreferences.mm:706`); nothing to do there.
- No brand names in the UI.

### Tests (`Tests/FilterBankTests.cpp`, run by `run_tests.sh` under ASan/UBSan at -O1)
Total run time under 10 s; the agent reports it.
- Band table: counts 10 / 31 / 60 / 120 over 20-20000; 1-octave and 1/3-octave centres within 1% of the nominal values; the count is the same at 32, 44.1, 48, 96 and 192 kHz; at 44.1 kHz the 20 kHz band is clamped and kept; at 32 kHz the 16k and 20k bands read zero; a range that selects no band yields 1 band.
- Poles: every pole radius below 1 for every band, fraction and sample rate (design only, cheap).
- Calibration: full-scale sine at the band centre, settle for max(1 s, 4 / bandwidth) (the lowest 1/12-octave band is 1.2 Hz wide and still rings at 1 s), then mean power over 1 s: 0 dB +/-0.3 dB (+/-1 dB for a clamped band). Coverage: every 1/3-octave band at 48 kHz; lowest, nearest-1 kHz and highest band at 44.1, 96 and 192 kHz; lowest, nearest-1 kHz and highest band of 1 octave, 1/6 and 1/12 at 48 kHz.
- Selectivity: a sine at the fm of the band nearest 1 kHz (even fractions have no band at 1 kHz: 1/6 has 944 and 1059 Hz), 48 kHz, every fraction: adjacent bands at most -15 dB, two away at most -33 dB.
- White noise (1/3 octave, 48 kHz, fixed seed, 20 s): band level minus 10 x log10(bandwidth) equal across bands within +/-0.5 dB, for bands at 200 Hz and up.
- DC: 1/3 octave, 48 kHz, after 2 s settle, every band below -100 dB.
- Reset: zero input after `reset()` gives exactly zero output.

### CPU
- Rough cost: 1/3 octave, Mid + side, 48 kHz = 31 x 3 x 2 x 48000, about 9 M biquad steps/s. 1/12 octave, Mid + side, 192 kHz is about 15 times that. The analyzer runs in the display tick on the main thread.
- Benchmark: `FilterBank.cpp` plus a small main, built with clang -Os (Release's level; no sanitizers) in the agent's scratch folder, not committed. It reports ms per 1/60 s of audio for every fraction at 48, 96 and 192 kHz, mono and Mid + side.
- Budget: 1/3 octave, Mid + side, 96 kHz under 0.5 ms per frame. If 1/12, Mid + side, 192 kHz is over 3 ms per frame, report it before adding decimation for the low bands.

### In-app check
- Test files in the scratchpad: sines at 25, 31.5, 40 and 1000 Hz, pink noise, a 20 Hz-20 kHz sweep.
- Compare "RTA, 1/3 octave" with "Filter bank, 1/3 octave". Expected: the 25 Hz sine lights one bar (neighbours about -18 dB) in filter-bank mode and several in FFT mode; pink noise reads flat. Curve mode and 1/12 octave once each; seek during playback and drag the seekbar (no stuck or doubled transients, no dip in RMS mode); bar labels read 125, 160, 315 ... at 1/3 octave.
- Screenshot if capture works; otherwise say it was not checked visually.

## Out of scope
- Decimation for low bands (only if the benchmark is over budget, after reporting).
- A peak detector per band (RME offers peak and RMS).
- Band labels on the axis (gridlines stay as they are).
- Changes to FFT mode.
