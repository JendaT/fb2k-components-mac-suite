//
//  SpectrumAnalyzer.h
//  foo_jl_spectrum_mac
//
//  Reads PCM from the foobar2000 visualisation stream (through
//  SpectrumReader), runs a windowed FFT
//  on it (Hann or Blackman-Harris) or a fractional-octave filter bank
//  (FilterBank.h), and maps the result into a fixed number of frequency bars,
//  with temporal smoothing and falling peak caps. Pure C++ (no Cocoa), driven
//  once per display frame; all dynamics scale with the frame's duration, so
//  any refresh rate works.
//

#pragma once

#include "spectrum/FilterBank.h"
#include "SpectrumReader.h"
#include "common/Base.h"
#include "common/RealFft.h"
#include <chrono>
#include <deque>
#include <memory>
#include <vector>

namespace filterbank = jl::spectrum::filterbank;

// Hidden: its signatures name types of core, which the component must not export.
class JL_HIDDEN SpectrumAnalyzer {
public:
    struct Settings {
        int    analysis   = 0;       // spectrum_config::Analysis
        int    bandFraction = 3;     // filter bank: bands per octave (1, 3, 6 or 12)
        int    drawMode   = 0;       // spectrum_config::DrawMode; filter bank: Bars reads one band per bar
        int    barCount   = 48;
        int    fftSize    = 4096;    // power of 2
        int    window     = 0;       // spectrum_config::WindowType
        int    minHz      = 40;
        int    maxHz      = 18000;
        int    smoothing  = 60;      // attack/decay: 0-100, higher = smoother
        int    smoothingMode = 0;    // spectrum_config::SmoothingMode
        int    rmsMs      = 125;     // RMS: power averaging time constant (ms)
        int    stereoMode = 0;       // spectrum_config::StereoMode
        int    octaveFraction = 0;   // 0 = per-bin detail, N = average power over 1/N octave per bar
        float  slopeDbPerOct = 0.0f; // level tilt around 1 kHz (0 = flat)
        int    freqScale  = 0;       // spectrum_config::FreqScale
        bool   peakHold    = true;
        float  topDb      = 0.0f;    // level at bar height 1
        float  rangeDb    = 80.0f;   // dB from bar height 1 down to 0

        // Fall dynamics (concrete rates per 1/60 s frame; the UI maps friendly
        // 0-100 sliders to these). Each layer should fall slower than the one below.
        float  shadowFall    = 0.012f;   // shadow band linear fall per frame
        float  peakFall      = 0.0025f;  // peak line linear fall per frame, after its hold
        float  peakHoldSec   = 0.4f;     // how long a peak holds before falling
    };

    explicit SpectrumAnalyzer(std::unique_ptr<SpectrumReader> reader);
    SpectrumAnalyzer(const SpectrumAnalyzer&) = delete;
    SpectrumAnalyzer& operator=(const SpectrumAnalyzer&) = delete;

    // Apply new settings. Rebuilds internal band tables when needed.
    void configure(const Settings& settings);

    // Pull the latest audio and advance smoothing/peak state by `dt` seconds
    // (the time since the previous tick). Safe to call when nothing is playing
    // (bars decay toward zero).
    // Returns true if live audio data was read, false if idle/decaying.
    bool tick(double dt);

    // The visualisation stream's lifetime. A stream created during playback
    // has no audio for the current time at first (vis.h: "shortly after
    // visualisation_stream creation data for currently played audio might not
    // be available yet"); presumably until the audio already queued for
    // output when it was created has played (about 3 s seen with a 3391 ms
    // output buffer). So the stream is kept while the view is in a window,
    // hidden or not, and a hide only resets the display state.
    //
    // Create the stream if there is none, with the backlog the FFT size
    // needs. Never throws. tick() calls it too, so a failed attempt is retried.
    void ensureStream();
    // Clear levels, RMS power, peaks, peak history and the filter bank's
    // state; keep the stream.
    void reset();
    // reset() and release the stream (the view left its window, or quit).
    void suspend();

    // Current normalized bar magnitudes (0..1), one per bar.
    const std::vector<float>& bars() const { return _bars; }

    // Slow-decaying dim fill behind the bars (0..1) for the "shadow" depth look.
    const std::vector<float>& shadow() const { return _shadow; }

    // Current normalized peak-cap positions (0..1), one per bar.
    const std::vector<float>& peaks() const { return _peaks; }

    // Side-channel level (0..1) per bar in Mid + side mode, else empty.
    const std::vector<float>& side() const { return _sideBars; }

    // True while any bar or peak is still above zero (view keeps redrawing).
    bool isActive() const { return _active; }

    // Sample rate the bands are laid out for (44.1 kHz until audio is read).
    double sampleRate() const { return _lastSampleRate > 0 ? _lastSampleRate : 44100.0; }

private:
    void rebuildBands();
    // rebuildBands() in filter-bank mode: bars and curve points into band bins.
    void mapFilterBankBands();
    // Display level (0..1) of one bar, read off the first `binCount` bins of
    // `mag`; `cumPow` is the running sum of mag^2 (needed for octave smoothing).
    float barTarget(int bar, const std::vector<float>& mag, const std::vector<double>& cumPow, int binCount) const;
    // The "stream ready" line's timing, after each read attempt until logged.
    void noteReadAttempt(bool hasTime, bool gotData, std::chrono::steady_clock::time_point attemptAt);
    // Fill _mid (and _side) with fftSize samples around stream time `t`.
    bool readAudio(double t);
    // Filter bank: feed the audio up to stream time `now` that was not fed
    // yet. True while live, the band powers holding when nothing is new.
    bool readFilterBank(double now);
    // Filter bank: zero filters, detectors and band powers; restart reading.
    void resetFilterBank();
    // Filter bank: band levels from `bank` into bins 1..N of `mag`.
    void bandLevels(const filterbank::FilterBank& bank, std::vector<float>& mag) const;
    // Windowed amplitude spectrum of `in` (fftSize samples) into `mag`.
    void computeSpectrum(const std::vector<float>& in, std::vector<float>& mag);
    // Advance one bar layer (bars or side) from its bin magnitudes.
    void updateLayer(std::vector<float>& layer, std::vector<float>& mag, std::vector<float>& pow,
                     bool live, int binCount, float attackKeep, float decayKeep, float rmsKeep);
    void updatePeaks(double dtSec);
    void clearPeakHistory();

    Settings _settings;
    const std::unique_ptr<SpectrumReader> _reader;
    double _backlogSec = 0.0;     // history requested from the stream
    // The "stream ready" console line: once per created stream, on its first
    // read with audio, timed from the first read attempt during playback.
    bool _readyLogged = true;
    bool _readyTiming = false;
    std::chrono::steady_clock::time_point _readyFrom;

    // FFT
    std::unique_ptr<jl::RealFft<float>> _fft;
    std::vector<float> _window;      // analysis window, fftSize
    float _windowSum = 1.0f;
    std::vector<float> _windowed;    // scratch, fftSize
    std::vector<float> _re, _im;     // spectrum scratch, fftSize/2
    std::vector<float> _mid, _side;  // PCM for one FFT frame

    // Filter bank. Band i's level goes into bin i + 1 of _binMag, so the bar,
    // RMS, shadow and peak code below runs unchanged (bin 0 stays zero, as
    // DC does in FFT mode).
    std::vector<filterbank::Band> _fbBands;  // for the fraction and range below
    int _fbFraction = 0, _fbMinHz = 0, _fbMaxHz = 0;
    filterbank::FilterBank _fbMid, _fbSide;
    double _fbRate = 0.0;        // sample rate the filters are designed for; 0: none yet
    unsigned _fbChannels = 0;    // channel count of the audio last fed
    double _fbEnd = -1.0;        // stream time up to which audio was fed; negative: restart
    double _fbPrevNow = 0.0;     // the previous read's playback time
    std::vector<float> _fbIn, _fbInSide;  // one read, as mid and side

    // Per-bar frequency bin ranges into the FFT magnitude array.
    std::vector<int> _binLo;   // inclusive
    std::vector<int> _binHi;   // inclusive
    // Fractional bin position of the band centre for bands narrower than one
    // FFT bin (low end), or -1 for bands that aggregate whole bins.
    std::vector<float> _binCenter;
    std::vector<float> _barGain;  // per-bar linear gain from the spectral slope
    // Octave smoothing: averaging window per bar in fractional bin units
    // (bin b spans b-0.5..b+0.5), or a negative start when the bar is read the
    // normal way (no smoothing, or a window narrower than one bin).
    std::vector<double> _avgFrom, _avgTo;
    std::vector<double> _cumPow;  // scratch: running sum of power per bin

    std::vector<float> _binMag, _binMagSide;  // per-bin magnitude the bars are read from
    std::vector<float> _binPow, _binPowSide;  // RMS mode: time-averaged power per bin

    std::vector<float> _bars;     // fast: instantaneous level
    std::vector<float> _shadow;   // medium: falls slower than the bar
    std::vector<float> _peaks;    // slowest: holds, then falls at a steady rate
    std::vector<float> _sideBars; // side channel, smoothed like _bars

    // Peak line history. The peak is the highest level within the hold
    // window, or what an older level has fallen to since its hold ran out;
    // levels leave the window into _peakQ, a linear-fall envelope of
    // everything older (see updatePeaks).
    std::deque<std::vector<float>> _peakRing;
    std::deque<double> _peakTimes;
    std::vector<std::vector<float>> _peakPool;  // recycled ring entries
    std::vector<float> _peakQ;
    double _peakQTime = 0.0;
    double _clock = 0.0;

    bool _bandsDirty = true;
    bool _active = false;
    double _lastSampleRate = 0.0;
};
