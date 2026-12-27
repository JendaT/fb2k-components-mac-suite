//
//  SpectrumEngine.cpp
//

#include "spectrum/SpectrumEngine.h"
#include <cmath>
#include <algorithm>
#include <bit>
#include <cstddef>
#include <numbers>
#include <tuple>
#include <utility>

JL_COMPONENT_BEGIN(spectrum)

namespace {
    // Convert a normalized magnitude (a full-scale sine reads 1.0) into a
    // display value by mapping a dB window to 0..1. This gives the familiar
    // spectrum-analyzer look where quiet detail is still visible.
    inline float magnitudeToDisplay(float mag, float topDb, float rangeDb) {
        if (!(mag > 1e-7f)) return 0.0f;   // also NaN
        float db = 20.0f * std::log10(mag);
        float v = (db - (topDb - rangeDb)) / rangeDb;
        if (v < 0.0f) v = 0.0f;
        if (v > 1.0f) v = 1.0f;
        return v;
    }

    inline int nextPow2(int v) {
        int p = 1;
        while (p < v) p <<= 1;
        return p;
    }

    // Nearest-neighbour resample along the frequency axis (bars share the same
    // fractional layout at any count). Empty input yields zeros.
    template <typename T>
    void resampleTo(std::vector<T>& v, size_t n) {
        const size_t old = v.size();
        if (old == n) return;
        if (old == 0) { v.assign(n, T{}); return; }
        std::vector<T> out(n);
        for (size_t i = 0; i < n; ++i) {
            out[i] = v[std::min(old - 1, (size_t)(((double)i + 0.5) * old / n))];
        }
        v.swap(out);
    }

    // Sum of a[i] * b[i]; `n` is a multiple of 32. Added up in this order the
    // result has the last bits of vDSP_dotpr on arm64, and the loop over the
    // partial sums can be vectorised.
    float dotProduct(const float* a, const float* b, size_t n) {
        constexpr size_t kLanes = 32;
        float sum[kLanes] = {};
        for (size_t i = 0; i < n; i += kLanes) {
            for (size_t k = 0; k < kLanes; ++k) sum[k] += a[i + k] * b[i + k];
        }
        float quad[4];
        for (size_t k = 0; k < 4; ++k) {
            quad[k] = ((sum[8 + k] + sum[12 + k]) + (sum[16 + k] + sum[20 + k])) +
                      ((sum[24 + k] + sum[28 + k]) + (sum[4 + k] + sum[k]));
        }
        return (quad[0] + quad[1]) + (quad[2] + quad[3]);
    }

    // out[i] = f(a[i], b[i]); `out` may be `a` or `b`. Four at a time with the
    // results stored last: that is vectorised at -Os (the Mac's Release build)
    // too, where a plain loop over pointers that may overlap is not.
    template <typename F>
    void combine(const float* a, const float* b, float* out, size_t n, F f) {
        size_t i = 0;
        for (; i + 4 <= n; i += 4) {
            float result[4];
            for (size_t k = 0; k < 4; ++k) result[k] = f(a[i + k], b[i + k]);
            for (size_t k = 0; k < 4; ++k) out[i + k] = result[k];
        }
        for (; i < n; ++i) out[i] = f(a[i], b[i]);
    }

    void raiseTo(std::vector<float>& level, const std::vector<float>& other) {
        combine(level.data(), other.data(), level.data(), level.size(),
                [](float x, float y) { return std::max(x, y); });
    }

    // Peak history keeps at most one entry per 1/60 s; faster frames merge.
    constexpr double kPeakHistoryStep = 1.0 / 60.0;

    // Samples beyond this (+60 dBFS), NaN or infinite are garbage from a broken
    // decoder or DSP and read as silence; one of them would otherwise turn
    // every bin into NaN and keep the averaged spectrum NaN from then on.
    inline float cleanSample(double v) {
        const float f = (float)v;
        return std::fabs(f) <= 1000.0f ? f : 0.0f;
    }

    // What the spectrum is of, and a second signal if `second` isn't null.
    // Mono is the channel average (what the core's mono mode shows); Mid + side
    // adds half the difference of the first two channels. Left and Right are
    // the first and the second channel, Louder of L / R both. A mono source has
    // one for all of them.
    void splitChannels(int mode, const double* data, unsigned channels, size_t count, float* first, float* second) {
        const unsigned right = channels >= 2 ? 1 : 0;
        if (mode == StereoLeft || mode == StereoRight || mode == StereoLouder) {
            const unsigned shown = mode == StereoRight ? right : 0;
            for (size_t i = 0; i < count; ++i) {
                first[i] = cleanSample(data[i * channels + shown]);
                if (second) second[i] = cleanSample(data[i * channels + right]);
            }
            return;
        }
        const float invCh = 1.0f / (float)channels;
        for (size_t i = 0; i < count; ++i) {
            const double* f = data + i * channels;
            float sum = 0.0f;
            for (unsigned c = 0; c < channels; ++c) sum += cleanSample(f[c]);
            first[i] = sum * invCh;
            if (second) second[i] = right ? 0.5f * (cleanSample(f[0]) - cleanSample(f[1])) : 0.0f;
        }
    }

    // Filter-bank reading. A gap longer than kFbMaxCatchUp (a stall, a hidden
    // panel) restarts the filters instead of catching up; a restart first
    // feeds kFbPreRoll of the audio before the playback position. So no tick
    // feeds more than 0.1 s of audio plus the 0.1 s pre-roll.
    constexpr double kFbMaxCatchUp = 0.1;
    constexpr double kFbPreRoll = 0.1;
    // Playback time that goes back by more than this is a seek or a new start.
    constexpr double kFbTimeBack = 0.01;
}

SpectrumEngine::SpectrumEngine(std::unique_ptr<SpectrumReader> reader, std::shared_ptr<const Clock> clock)
    : _reader(std::move(reader)), _time(std::move(clock)) {
    configure(Settings{});
}

float SpectrumEngine::barTarget(int i, const std::vector<float>& mag, const std::vector<double>& cumPow,
                                  int binCount) const {
    const int lo = _binLo[i];
    int hi = _binHi[i];
    if (hi >= binCount) hi = binCount - 1;
    // If the clamp leaves lo > hi, the band loop runs zero times and the bar
    // reads zero.

    const float gain = _barGain[i];
    const float topDb = _settings.topDb, rangeDb = _settings.rangeDb;

    // Unsmoothed level. A bar narrower than a bin is interpolated at its
    // centre, in dB (so the curve does not sag towards the quieter bin), along
    // a monotone cubic through the neighbouring bins: straight segments would
    // show the coarse bin spacing of the bass as corners, and Steffen's
    // tangents round them without ever overshooting a bin's level. A wider bar
    // reads the peak across its bins (punchier than the average).
    const auto plain = [&]() {
        const float centre = _binCenter[i];
        if (centre >= 1.0f && centre < (float)(binCount - 1)) {
            const int b0 = (int)centre;
            const float t = centre - (float)b0;
            const auto at = [&](int b) { return magnitudeToDisplay(mag[b] * gain, topDb, rangeDb); };
            const float d0 = at(b0), d1 = at(b0 + 1);
            const float dPrev = b0 > 1 ? at(b0 - 1) : d0;          // bin 0 is DC
            const float dNext = b0 + 2 < binCount ? at(b0 + 2) : d1;
            const auto tangent = [](float s0, float s1) {
                if (s0 * s1 <= 0.0f) return 0.0f;                   // extremum or flat
                const float limit = std::min({std::fabs(s0), std::fabs(s1), 0.25f * std::fabs(s0 + s1)});
                return (s0 > 0.0f ? 2.0f : -2.0f) * limit;
            };
            const float m0 = tangent(d0 - dPrev, d1 - d0);
            const float m1 = tangent(d1 - d0, dNext - d1);
            const float t2 = t * t, t3 = t2 * t;
            return (2 * t3 - 3 * t2 + 1) * d0 + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * d1 + (t3 - t2) * m1;
        }
        float m = 0.0f;
        for (int b = lo; b <= hi; ++b) {
            if (mag[b] > m) m = mag[b];
        }
        return magnitudeToDisplay(m * gain, topDb, rangeDb);
    };

    if (_avgFrom[i] < 0.0 || (int)cumPow.size() != binCount + 1) return plain();

    // Octave smoothing: mean power over the window, counting the bins at its
    // edges in proportion to their overlap, so the level slides smoothly from
    // one bar to the next.
    const auto cumAt = [&](double x) {
        const double e = x + 0.5;                 // bin b spans b-0.5..b+0.5
        const int k = std::max(0, std::min((int)e, binCount - 1));
        const double p = (double)mag[k] * mag[k];
        return cumPow[k] + (e - k) * p;
    };
    const double x0 = _avgFrom[i], x1 = _avgTo[i];
    const double meanPow = (cumAt(x1) - cumAt(x0)) / (x1 - x0);
    const float smoothed = magnitudeToDisplay((float)std::sqrt(std::max(0.0, meanPow)) * gain, topDb, rangeDb);
    // Windows of one to two bins blend in from the plain reading, so there is
    // no kink where smoothing takes over at the low end.
    const float w = (float)std::min(1.0, x1 - x0 - 1.0);
    return w >= 1.0f ? smoothed : plain() * (1.0f - w) + smoothed * w;
}

void SpectrumEngine::configure(const SpectrumEngine::Settings& settings) {
    const Settings old = _settings;
    const int oldFftSize = old.fftSize;
    const int oldWindow = old.window;
    _settings = settings;

    // Sanitize
    const bool filterBank = _settings.analysis == AnalysisFilterBank;
    if (!filterBank) _settings.analysis = AnalysisFft;
    if (!filterbank::isValidFraction(_settings.bandFraction)) _settings.bandFraction = 3;
    // Curve detail averages FFT bins; filter-bank bands are fractional-octave already.
    if (filterBank) _settings.octaveFraction = 0;
    // A filter-bank bar is one band, and a narrow range holds only one.
    const int minBars = filterBank ? 1 : 4;
    if (_settings.barCount < minBars) _settings.barCount = minBars;
    if (_settings.barCount > kMaxBarCount) _settings.barCount = kMaxBarCount;
    _settings.fftSize = nextPow2(std::max(256, std::min(_settings.fftSize, 32768)));
    if (_settings.minHz < 10)     _settings.minHz = 10;
    if (_settings.maxHz <= _settings.minHz + 100) _settings.maxHz = _settings.minHz + 100;
    if (_settings.smoothing < 0)   _settings.smoothing = 0;
    if (_settings.smoothing > 100) _settings.smoothing = 100;
    _settings.rmsMs = std::max(0, std::min(_settings.rmsMs, kMaxRmsMs));
    if (_settings.releaseFall < 0.0001f) _settings.releaseFall = 0.0001f;
    if (_settings.shadowFall < 0.0005f) _settings.shadowFall = 0.0005f;
    if (_settings.peakFall < 0.0001f) _settings.peakFall = 0.0001f;
    // The peak history grows with the hold time.
    _settings.peakHoldSec = std::max(0.0f, std::min(_settings.peakHoldSec,
                                                    kMaxPeakHoldMs / 1000.0f));
    if (_settings.rangeDb < 10.0f) _settings.rangeDb = 10.0f;

    // Transform and analysis window for the current size.
    if (!_fft || _settings.fftSize != oldFftSize || _settings.window != oldWindow) {
        const int n = _settings.fftSize;
        _fft = std::make_unique<RealFft<float>>(std::countr_zero((unsigned)n));   // size 0 on failure: tick() then reads nothing
        _window.resize((size_t)n);
        // Periodic (DFT-even) window. Blackman-Harris (4-term, -92 dB
        // sidelobes) gives a cleaner floor than Hann at the cost of wider peaks.
        for (int k = 0; k < n; ++k) {
            const double x = 2.0 * std::numbers::pi * k / n;
            _window[(size_t)k] = (float)(_settings.window == WindowBlackmanHarris
                ? 0.35875 - 0.48829 * std::cos(x) + 0.14128 * std::cos(2 * x) - 0.01168 * std::cos(3 * x)
                : 0.5 - 0.5 * std::cos(x));
        }
        _windowSum = 0.0f;
        for (float w : _window) _windowSum += w;
        _windowed.resize((size_t)n);
        _re.resize((size_t)n / 2);
        _im.resize((size_t)n / 2);
        _mid.assign((size_t)n, 0.0f);
        _side.assign((size_t)n, 0.0f);
        _binPow.clear();
        _binPowSide.clear();
    }

    // Filter bank: the band table follows the fraction and range. The filters
    // are designed at the next read, which tells the sample rate. Not on a
    // bar count change alone: Curve mode configures on every resize.
    if (filterBank && (_fbBands.empty() || _fbFraction != _settings.bandFraction ||
                       _fbMinHz != _settings.minHz || _fbMaxHz != _settings.maxHz)) {
        _fbBands = filterbank::bandTable(_settings.bandFraction, _settings.minHz, _settings.maxHz);
        _fbFraction = _settings.bandFraction;
        _fbMinHz = _settings.minHz;
        _fbMaxHz = _settings.maxHz;
        _fbRate = 0.0;
    }
    // Another analysis, other bands or another channel setup start from
    // silence: filter state, detectors and averaged power all describe the old ones.
    if (old.analysis != _settings.analysis ||
        (filterBank && (old.bandFraction != _settings.bandFraction || old.minHz != _settings.minHz ||
                        old.maxHz != _settings.maxHz || old.stereoMode != _settings.stereoMode))) {
        resetFilterBank();
        _binPow.clear();
        _binPowSide.clear();
    }

    // Keep the current levels across reconfiguration, resampled when the bar
    // count changes, so a settings tweak or an "Auto" bar count tracking a
    // resize does not blank the display.
    const size_t n = static_cast<size_t>(_settings.barCount);
    resampleTo(_bars, n);
    resampleTo(_shadow, n);
    resampleTo(_peaks, n);
    resampleTo(_peakQ, n);
    for (auto& entry : _peakRing) resampleTo(entry, n);
    _peakPool.clear();
    if (_settings.stereoMode == StereoMidSide) {
        resampleTo(_sideBars, n);
    } else {
        _sideBars.clear();
        _binPowSide.clear();
    }
    if (_settings.smoothingMode != SmoothingRms) {
        _binPow.clear();
        _binPowSide.clear();
    }
    _bandsDirty = true;  // bin ranges depend on sample rate, computed lazily

    // Held peaks never fall, so they would stay where another scale or another
    // signal put them, or stay on after the option is off.
    const auto measure = [](const Settings& s) {
        return std::tuple(s.peakHold && s.peakHoldForever, s.topDb, s.rangeDb, s.slopeDbPerOct, s.minHz, s.maxHz, s.freqScale,
                          s.analysis, s.bandFraction, s.stereoMode);
    };
    if (old.peakHold && old.peakHoldForever && measure(old) != measure(_settings)) resetPeaks();
}

void SpectrumEngine::mapFilterBankBands() {
    const int bars = _settings.barCount;
    const int bands = (int)_fbBands.size();
    _binLo.assign(bars, 1);
    _binHi.assign(bars, 1);
    _binCenter.assign(bars, -1.0f);
    _barGain.assign(bars, 1.0f);
    _avgFrom.assign(bars, -1.0);   // no octave window: the bands are one already
    _avgTo.assign(bars, -1.0);
    _bandsDirty = false;
    if (bands == 0) return;

    const auto slopeGain = [&](double hz) {
        if (_settings.slopeDbPerOct == 0.0f) return 1.0f;
        return (float)std::pow(10.0, _settings.slopeDbPerOct * std::log2(hz / 1000.0) / 20.0);
    };

    if (_settings.drawMode != DrawModeCurve) {
        // Bars: one band per bar, read as it is.
        for (int i = 0; i < bars; ++i) {
            const int band = std::min(i, bands - 1);
            _binLo[i] = _binHi[i] = band + 1;
            _barGain[i] = slopeGain(_fbBands[(size_t)band].fm);
        }
        return;
    }

    // Curve: each point reads the band levels at its own frequency, between
    // the band centres (evenly spaced in log frequency) along the same
    // monotone cubic FFT mode runs between bins. Outside the bands it holds
    // the end band's level; at the top, the last band with a filter at this
    // sample rate.
    const double sr = _lastSampleRate > 0 ? _lastSampleRate : 44100.0;
    int lastBin = 1;
    for (int b = 0; b < bands; ++b) {
        if (filterbank::filterEdges(_fbBands[(size_t)b], sr).active) lastBin = b + 1;
    }
    const double nyquist = sr * 0.5;
    const double minHz = std::min<double>(_settings.minHz, nyquist - 1);
    const double maxHz = std::min<double>(_settings.maxHz, nyquist);
    const int scale = _settings.freqScale;
    const double posMin = freqScalePos(scale, minHz);
    const double posMax = freqScalePos(scale, maxHz);
    const double bandStep = std::log(std::pow(10.0, 0.3 / _settings.bandFraction));   // ln of G^(1/b)
    const double firstFm = _fbBands.front().fm;
    for (int i = 0; i < bars; ++i) {
        const double fc = freqScaleHz(scale, posMin + (posMax - posMin) * ((double)i + 0.5) / bars);
        double x = 1.0 + std::log(std::max(fc, 1e-3) / firstFm) / bandStep;
        x = std::max(1.0, std::min(x, (double)lastBin));
        // barTarget interpolates only below the last bin; at the last bin it
        // reads _binLo.._binHi, which must not be bin 0.
        _binCenter[i] = (float)x;
        _binLo[i] = _binHi[i] = (int)std::lround(x);
        _barGain[i] = slopeGain(fc);
    }
}

void SpectrumEngine::rebuildBands() {
    if (_settings.analysis == AnalysisFilterBank) {
        mapFilterBankBands();
        return;
    }
    const int bars = _settings.barCount;
    const int fftSize = _settings.fftSize;
    const int binCount = fftSize / 2;               // magnitude bins available
    const double sr = _lastSampleRate > 0 ? _lastSampleRate : 44100.0;
    const double nyquist = sr * 0.5;

    _binLo.assign(bars, 0);
    _binHi.assign(bars, 0);
    _binCenter.assign(bars, -1.0f);
    _barGain.assign(bars, 1.0f);
    _avgFrom.assign(bars, -1.0);
    _avgTo.assign(bars, -1.0);
    const double octaveHalf = _settings.octaveFraction > 0
        ? std::pow(2.0, 0.5 / _settings.octaveFraction) : 0.0;

    const double minHz = std::min<double>(_settings.minHz, nyquist - 1);
    const double maxHz = std::min<double>(_settings.maxHz, nyquist);
    const double hzPerBin = sr / fftSize;

    const int scale = _settings.freqScale;
    const double posMin = freqScalePos(scale, minHz);
    const double posMax = freqScalePos(scale, maxHz);
    const auto hzAt = [&](double t) {
        return freqScaleHz(scale, posMin + (posMax - posMin) * t);
    };

    for (int i = 0; i < bars; ++i) {
        const double f0 = hzAt((double)i / bars);
        const double f1 = hzAt((double)(i + 1) / bars);

        // The bins whose centre (b * hzPerBin) lies in [f0, f1).
        int lo = (int)std::ceil(f0 / hzPerBin);
        int hi = (int)std::ceil(f1 / hzPerBin) - 1;

        // Ensure every bar covers at least one bin and stays in range. The DC
        // skip must come before hi is raised to lo: a band entirely below bin 1
        // (e.g. 20 Hz at FFT 2048, 21.5 Hz/bin) would otherwise read DC (~0).
        if (lo < 1) lo = 1;                          // skip DC bin
        if (hi < lo) hi = lo;
        if (hi >= binCount) hi = binCount - 1;
        if (lo > hi) lo = hi;

        _binLo[i] = lo;
        _binHi[i] = hi;

        // At the low end several bands can fall inside one FFT bin and would
        // all read the same value, drawing flat steps. Sample those bands at
        // their centre frequency, interpolated between neighbouring bins.
        if (f1 - f0 < hzPerBin) {
            const double fc = hzAt(((double)i + 0.5) / bars);
            // Below bin 1 there is nothing to interpolate towards except DC;
            // hold at bin 1 so the lowest bands read flat instead of dropping.
            _binCenter[i] = (float)std::max(1.0, fc / hzPerBin);
        }

        // Octave smoothing window around the bar's centre, in bin units. Where
        // it is narrower than one bin (the low end) the bar is read the normal
        // way above, interpolated between bins.
        if (octaveHalf > 0.0) {
            const double fc = hzAt(((double)i + 0.5) / bars);
            double x0 = fc / octaveHalf / hzPerBin, x1 = fc * octaveHalf / hzPerBin;
            if (x1 - x0 >= 1.0) {
                x0 = std::max(x0, 0.5);                  // skip the DC bin
                x1 = std::min(x1, binCount - 0.5);
                if (x1 > x0) { _avgFrom[i] = x0; _avgTo[i] = x1; }
            }
        }

        if (_settings.slopeDbPerOct != 0.0f) {
            const double fc = hzAt(((double)i + 0.5) / bars);
            _barGain[i] = (float)std::pow(10.0, _settings.slopeDbPerOct * std::log2(fc / 1000.0) / 20.0);
        }
    }

    _bandsDirty = false;
}

bool SpectrumEngine::readAudio(double t) {
    const int n = _settings.fftSize;
    SpectrumAudio audio;

    // Centre the FFT frame on the playback position, like the core's own
    // spectrum. Without enough look-ahead fall back to the frame ending there;
    // right after a start or seek, with no history, to the one starting there.
    const auto read = [&](double len) {
        // The frame ending at t needs a full frame of history; the default
        // second is too short for large FFTs at low sample rates.
        const double backlog = std::max(1.0, len + 0.1);
        if (backlog > _backlogSec) {
            _reader->requestHistory(backlog);
            _backlogSec = backlog;
        }
        return _reader->read(t - len * 0.5, len, audio) ||
               _reader->read(t - len, len, audio) ||
               _reader->read(t, len, audio);
    };

    // The frame length depends on the sample rate, which only a chunk tells:
    // after a change (or on the first read), read once more at the new rate.
    for (int attempt = 0; attempt < 2; ++attempt) {
        const double sr = _lastSampleRate > 0 ? _lastSampleRate : 44100.0;
        if (!read(n / sr)) return false;
        const double chunkRate = audio.rate;
        if (chunkRate <= 0 || chunkRate == _lastSampleRate) break;
        _lastSampleRate = chunkRate;
        _bandsDirty = true;
        if (chunkRate == sr) break;   // the assumed rate was right
    }

    const unsigned channels = audio.channels;
    const size_t frames = audio.frames;
    const double* data = audio.samples;
    if (channels == 0 || frames == 0 || data == nullptr) return false;

    const bool two = readsTwo();
    const size_t count = std::min(frames, (size_t)n);
    splitChannels(_settings.stereoMode, data, channels, count, _mid.data(), two ? _side.data() : nullptr);
    // A short chunk (start of a track) is zero-padded.
    std::fill(_mid.begin() + (std::ptrdiff_t)count, _mid.end(), 0.0f);
    if (two) std::fill(_side.begin() + (std::ptrdiff_t)count, _side.end(), 0.0f);
    return true;
}

// The filters need every sample once, in order, so unlike the FFT frame this
// reads on from where the previous tick stopped (`_fbEnd`) to the playback
// position. The pattern of Level Meter's MeterSource::pull, except that no
// audio is fed twice and the catch-up is short.
bool SpectrumEngine::readFilterBank(double now) {
    const bool two = readsTwo();

    // Absolute time restarts at every playback start or seek (vis.h), so a
    // seek either way shows as time going back.
    const bool restart = _fbEnd < 0.0 || now < _fbPrevNow - kFbTimeBack || now - _fbEnd > kFbMaxCatchUp;
    _fbPrevNow = now;
    if (restart) {
        // The averaged power (_binPow) stays, so the RMS bars do not dip.
        _fbMid.resetStream();
        _fbSide.resetStream();
        _fbEnd = std::max(0.0, now - kFbPreRoll);
    }

    // Ahead of playback (see below) or paused: nothing new to feed.
    if (now > _fbEnd) {
        SpectrumAudio audio;
        double from = _fbEnd;
        bool ok = _reader->read(from, now - from, audio);
        if (!ok) {
            // No audio behind the playback position (just started or
            // seeked): take what is buffered ahead of it, and feed nothing
            // more until playback has caught up. That skips audio, so the
            // filters start over.
            if (!restart) {
                _fbMid.resetStream();
                _fbSide.resetStream();
            }
            from = now;
            ok = _reader->read(from, kFbPreRoll, audio);
        }
        const double rate = ok ? audio.rate : 0.0;
        const unsigned channels = ok ? audio.channels : 0;
        const double* data = ok ? audio.samples : nullptr;
        if (!(rate > 0.0) || channels == 0 || data == nullptr) {
            _fbEnd = -1.0;   // retry from scratch next tick
            return false;
        }
        const size_t frames = audio.frames;
        if (frames > 0) {
            if (rate != _fbRate) {
                // The first audio, a new sample rate or a new band table.
                _fbMid.design(_fbBands, rate);
                _fbSide.design(_fbBands, rate);
                _fbRate = rate;
                if (rate != _lastSampleRate) {
                    _lastSampleRate = rate;
                    _bandsDirty = true;
                }
            } else if (channels != _fbChannels) {
                _fbMid.resetStream();
                _fbSide.resetStream();
            }
            _fbChannels = channels;
            _fbIn.resize(frames);
            if (two) _fbInSide.resize(frames);
            splitChannels(_settings.stereoMode, data, channels, frames, _fbIn.data(), two ? _fbInSide.data() : nullptr);
            _fbMid.process(_fbIn.data(), frames);
            if (two) _fbSide.process(_fbInSide.data(), frames);
            _fbEnd = from + (double)frames / rate;
        }
    }

    // The band powers become the mean over what was fed; with nothing new
    // they hold, so paused bars stay up as in FFT mode, which re-reads the
    // same frame.
    _fbMid.update();
    if (two) _fbSide.update();
    return _fbRate > 0.0;
}

void SpectrumEngine::resetFilterBank() {
    _fbMid.reset();
    _fbSide.reset();
    _fbEnd = -1.0;
}

void SpectrumEngine::bandLevels(const filterbank::FilterBank& bank, std::vector<float>& mag) const {
    // Level sqrt(2 x power): a full-scale sine at a band centre reads 1.0
    // (0 dB), as in FFT mode, so Top, Range and the dB scale apply unchanged.
    const std::vector<double>& power = bank.power();
    mag.assign(_fbBands.size() + 1, 0.0f);
    const size_t n = std::min(power.size(), _fbBands.size());
    for (size_t i = 0; i < n; ++i) mag[i + 1] = (float)std::sqrt(2.0 * std::max(0.0, power[i]));
}

void SpectrumEngine::computeSpectrum(const std::vector<float>& in, std::vector<float>& mag) {
    const size_t n = (size_t)_settings.fftSize;
    const size_t half = n / 2;
    // Remove DC first. Zeroing bin 0 afterwards is not enough: the window
    // spreads an offset into the lowest bins, where it reads as bass.
    // Subtracting the window-weighted mean makes the windowed frame's DC term
    // exactly zero.
    const float offset = -dotProduct(in.data(), _window.data(), n) / _windowSum;
    combine(in.data(), _window.data(), _windowed.data(), n, [offset](float x, float w) { return (x + offset) * w; });

    _fft->forward(_windowed.data(), _re.data(), _im.data());

    // RealFft returns twice the DFT. Amplitude of bin k is
    // 2|X[k]| / sum(window), so a full-scale sine reads 1.0: with the factor
    // of two from RealFft that is |re, im| / sum(window).
    mag.resize(half);
    const float scale = 1.0f / _windowSum;
    combine(_re.data(), _im.data(), mag.data(), half, [scale](float re, float im) {
        // Two statements, so that the same one of the squares is rounded first
        // wherever multiply and add are fused.
        const float square = re * re;
        return std::sqrt(im * im + square) * scale;
    });
    mag[0] = 0.0f;  // packed DC/Nyquist, never displayed
}

void SpectrumEngine::updateLayer(std::vector<float>& layer, std::vector<float>& mag, std::vector<float>& pow,
                                   bool live, int binCount, float attackKeep, float decayKeep, float rmsKeep,
                                   float release) {
    const int bars = (int)layer.size();
    const bool rms = _settings.smoothingMode == SmoothingRms;
    const bool peak = _settings.smoothingMode == SmoothingPeak;
    // Running power sums for octave smoothing, taken from `mag` once it holds
    // the values the bars are read from.
    const auto prepare = [&](int bins) {
        if (_settings.octaveFraction <= 0) { _cumPow.clear(); return; }
        _cumPow.resize((size_t)bins + 1);
        _cumPow[0] = 0.0;
        for (int b = 0; b < bins; ++b) _cumPow[b + 1] = _cumPow[b] + (double)mag[b] * mag[b];
    };

    if (live && rms) {
        // Average power per bin over time and read the bars off the
        // averaged spectrum, so transients decay at one rate everywhere.
        resampleTo(pow, (size_t)binCount);
        for (int b = 0; b < binCount; ++b) {
            pow[b] = pow[b] * rmsKeep + mag[b] * mag[b] * (1.0f - rmsKeep);
            mag[b] = std::sqrt(pow[b]);
        }
        prepare(binCount);
        for (int i = 0; i < bars; ++i) layer[i] = barTarget(i, mag, _cumPow, binCount);
    } else if (live && peak) {
        // Up at once, down in a straight line and no further than the new level.
        prepare(binCount);
        for (int i = 0; i < bars; ++i) layer[i] = std::max(barTarget(i, mag, _cumPow, binCount), layer[i] - release);
    } else if (live) {
        prepare(binCount);
        for (int i = 0; i < bars; ++i) {
            const float target = barTarget(i, mag, _cumPow, binCount);
            const float prev = layer[i];
            const float keep = (target > prev) ? attackKeep : decayKeep;
            layer[i] = prev * keep + target * (1.0f - keep);
        }
    } else if (rms && !pow.empty()) {
        // No live audio: let the averaged spectrum run down at its own rate.
        const int bins = (int)pow.size();
        mag.resize((size_t)bins);
        for (int b = 0; b < bins; ++b) {
            pow[b] *= rmsKeep;
            mag[b] = std::sqrt(pow[b]);
        }
        prepare(bins);
        for (int i = 0; i < bars; ++i) layer[i] = barTarget(i, mag, _cumPow, bins);
    } else if (peak) {
        for (float& level : layer) level = std::max(0.0f, level - release);
    } else {
        // No live audio: decay everything toward zero.
        for (int i = 0; i < bars; ++i) {
            layer[i] *= decayKeep;
            if (layer[i] < 0.0015f) layer[i] = 0.0f;
        }
    }
}

// The peak line at time t is the highest of every past level L(s), each held
// for the hold time and then falling at the peak fall rate:
//     peak(t) = max over s <= t of  L(s) - rate * max(0, t - s - hold)
//             = max( highest L within [t - hold, t],  Q(t - hold) )
// where Q is the plain linear-fall envelope (no hold) of the levels older than
// the hold window. A per-bar "hold timer" that restarts only on a new maximum
// forgets a slightly lower level that arrives during the hold, so neighbouring
// bars end up seconds apart in their fall and the line shows notches; this
// form keeps every level and stays as smooth across frequency as the bars.
void SpectrumEngine::updatePeaks(double dtSec) {
    _clock += dtSec;
    const size_t n = _bars.size();
    if (_settings.peakHoldForever) {
        clearPeakHistory();
        raiseTo(_peaks, _bars);
        return;
    }
    const double hold = _settings.peakHoldSec;
    const double fallPerSec = _settings.peakFall * 60.0;

    // An entry keeps the time of its first frame. Moving it to the latest
    // merged frame would let a fast display (every frame under 1/60 s apart)
    // merge into one entry forever, which never ages out of the hold window
    // and pins the peak line at the loudest level since.
    if (!_peakTimes.empty() && _clock - _peakTimes.back() < kPeakHistoryStep) {
        raiseTo(_peakRing.back(), _bars);
    } else {
        std::vector<float> entry;
        if (!_peakPool.empty()) { entry.swap(_peakPool.back()); _peakPool.pop_back(); }
        entry.assign(_bars.begin(), _bars.end());
        _peakRing.push_back(std::move(entry));
        _peakTimes.push_back(_clock);
    }

    // Levels whose hold has run out fold into the envelope Q.
    if (_peakQ.size() != n) _peakQ.assign(n, 0.0f);
    while (!_peakTimes.empty() && _peakTimes.front() <= _clock - hold) {
        const double s = _peakTimes.front();
        const float fall = (float)(std::max(0.0, s - _peakQTime) * fallPerSec);
        for (float& q : _peakQ) q -= fall;
        raiseTo(_peakQ, _peakRing.front());
        _peakQTime = s;
        _peakPool.push_back(std::move(_peakRing.front()));
        _peakRing.pop_front();
        _peakTimes.pop_front();
    }

    // Entry by entry across all bars rather than bar by bar
    // across the ring: up to bars x entries in the hold window per frame.
    const float qFall = (float)(std::max(0.0, (_clock - hold) - _peakQTime) * fallPerSec);
    for (size_t i = 0; i < n; ++i) _peaks[i] = _peakQ[i] - qFall;
    for (const std::vector<float>& v : _peakRing) raiseTo(_peaks, v);
    for (float& p : _peaks) p = std::max(p, 0.0f);
}

void SpectrumEngine::clearPeakHistory() {
    for (auto& entry : _peakRing) _peakPool.push_back(std::move(entry));
    _peakRing.clear();
    _peakTimes.clear();
    std::fill(_peakQ.begin(), _peakQ.end(), 0.0f);
    _peakQTime = _clock;
}

bool SpectrumEngine::tick(double dt) {
    // All rates are defined per 1/60 s frame; `frames` rescales them to the
    // actual step so motion looks the same at any refresh rate. Clamped so a
    // stall does not turn into one huge step.
    const float frames = (float)std::min(std::max(dt * 60.0, 0.25), 4.0);

    // Smoothing coefficient: fraction of the previous value retained per frame.
    // attack is faster than decay so bars rise quickly and fall smoothly.
    const float s = _settings.smoothing / 100.0f;
    const float decayKeep  = std::pow(0.60f + 0.39f * s, frames);   // ~0.60 .. 0.99 per frame
    const float attackKeep = std::pow(0.10f + 0.50f * s, frames);   // ~0.10 .. 0.60 per frame

    // RMS mode: one-pole average of power with its own time constant.
    const double rmsTauMs = _settings.rmsMs;
    const float rmsKeep = rmsTauMs > 0.0 ? (float)std::exp(-(frames * 1000.0 / 60.0) / rmsTauMs) : 0.0f;

    const float release = _settings.releaseFall * frames;

    bool gotData = false;
    const bool filterBank = _settings.analysis == AnalysisFilterBank;
    if (!_reader->isOpen()) ensureStream();
    try {
        if (_reader->isOpen()) {
            const MonoTime attemptAt = _readyLogged ? MonoTime{} : _time->continuous();
            double t = 0;
            const bool hasTime = _reader->now(t);
            if (hasTime) gotData = filterBank ? readFilterBank(t) : readAudio(t);
            else _fbEnd = -1.0;   // stopped: the filter bank restarts with playback
            if (!_readyLogged) noteReadAttempt(hasTime, gotData, attemptAt);
        }
    } catch (...) {
        gotData = false;
        _fbEnd = -1.0;
    }

    if (!filterBank && _fft->size() == 0) gotData = false;

    // Stopped, and everything has fallen off the display: skip the per-frame
    // work until audio returns. The averaged spectrum is below the display
    // by now, so it restarts from silence.
    if (!gotData && !_active) {
        _binPow.clear();
        _binPowSide.clear();
        clearPeakHistory();
        return false;
    }

    if (_bandsDirty) rebuildBands();
    // Filter bank: bin 0 (zero) and one bin per band.
    const int binCount = filterBank ? (int)_fbBands.size() + 1 : _settings.fftSize / 2;
    const bool wantSide = _settings.stereoMode == StereoMidSide;

    if (gotData && filterBank) {
        bandLevels(_fbMid, _binMag);
        if (readsTwo()) bandLevels(_fbSide, _binMagSide);
    } else if (gotData) {
        computeSpectrum(_mid, _binMag);
        if (readsTwo()) computeSpectrum(_side, _binMagSide);
    }
    // Per bin or band, before any smoothing: a sound panned to one side reads
    // its full level.
    if (gotData && _settings.stereoMode == StereoLouder) raiseTo(_binMag, _binMagSide);
    updateLayer(_bars, _binMag, _binPow, gotData, binCount, attackKeep, decayKeep, rmsKeep, release);
    if (wantSide) updateLayer(_sideBars, _binMagSide, _binPowSide, gotData, binCount, attackKeep, decayKeep, rmsKeep, release);

    // Three timescales, each rising instantly to the bar and falling slower
    // than the layer beneath it: bar (fast) < shadow (medium) < peak (slowest).
    const float kShadowFall = _settings.shadowFall * frames;
    const int bars = _settings.barCount;
    for (int i = 0; i < bars; ++i) {
        // Shadow band: instant rise, steady medium fall.
        const float b = _bars[i];
        if (b >= _shadow[i]) {
            _shadow[i] = b;
        } else {
            _shadow[i] -= kShadowFall;
            if (_shadow[i] < b) _shadow[i] = b;
        }
    }
    if (_settings.peakHold) {
        updatePeaks(frames / 60.0);
    } else {
        // Not drawn: keep nothing that would hold the panel awake.
        clearPeakHistory();
        std::fill(_peaks.begin(), _peaks.end(), 0.0f);
    }

    const bool peaksFall = !holdsPeaks();
    bool anyActive = false;
    for (int i = 0; i < bars && !anyActive; ++i) {
        if (_bars[i] > 0.0f || _shadow[i] > 0.0f || (peaksFall && _peaks[i] > 0.0f)) anyActive = true;
    }
    for (float v : _sideBars) {
        if (anyActive) break;
        if (v > 0.0f) anyActive = true;
    }
    _active = anyActive;
    return gotData;
}

void SpectrumEngine::ensureStream() {
    if (_reader->isOpen()) return;
    try {
        _reader->open();
        if (_reader->isOpen()) {
            // The history one frame needs, asked for now so a stream kept
            // while hidden has it when first read. readAudio() raises it
            // for lower sample rates.
            _backlogSec = 0.0;
            const double backlog = std::max(1.0, _settings.fftSize / 44100.0 + 0.1);
            _reader->requestHistory(backlog);
            _backlogSec = backlog;
            _readyLogged = false;
            _readyTiming = false;
        }
    } catch (...) {
        // No visualisation manager or no v2 stream: no audio, tick() retries.
    }
}

void SpectrumEngine::noteReadAttempt(bool hasTime, bool gotData, MonoTime attemptAt) {
    // Timed from the first attempt the stream reported a playback time for;
    // an attempt with no time restarts it. Attempts come only from ticks
    // while the view is shown and its window uncovered, so a stream that
    // warmed up while hidden, before its first attempt, reports about 0 ms.
    // A hide does not restart the timing: hidden or covered after the first
    // attempt with a time and before audio came, that time counts too.
    if (!hasTime) { _readyTiming = false; return; }
    if (!_readyTiming) { _readyTiming = true; _readyFrom = attemptAt; }
    if (!gotData) return;
    _readyLogged = true;
    _reader->noteReady(std::chrono::duration_cast<Millis>(_time->continuous() - _readyFrom).count());
}

void SpectrumEngine::reset(bool keepHeldPeaks) {
    const bool keep = keepHeldPeaks && holdsPeaks() && anyPeak();
    std::fill(_bars.begin(), _bars.end(), 0.0f);
    std::fill(_shadow.begin(), _shadow.end(), 0.0f);
    if (!keep) std::fill(_peaks.begin(), _peaks.end(), 0.0f);
    std::fill(_sideBars.begin(), _sideBars.end(), 0.0f);
    std::fill(_binPow.begin(), _binPow.end(), 0.0f);
    std::fill(_binPowSide.begin(), _binPowSide.end(), 0.0f);
    resetFilterBank();
    clearPeakHistory();
    _active = keep;                                // one frame, to show them again
}

void SpectrumEngine::resetPeaks() {
    if (!anyPeak()) return;
    clearPeakHistory();
    _peaks = _bars;
    _active = true;                                // a frame, also while stopped
}

bool SpectrumEngine::anyPeak() const {
    return std::any_of(_peaks.begin(), _peaks.end(), [](float p) { return p > 0.0f; });
}

void SpectrumEngine::suspend() {
    // Lets the core stop the visualisation backend once no stream is left.
    // Never per idle frame: a new stream would have to warm up again.
    reset();
    _reader->close();
}

JL_COMPONENT_END
