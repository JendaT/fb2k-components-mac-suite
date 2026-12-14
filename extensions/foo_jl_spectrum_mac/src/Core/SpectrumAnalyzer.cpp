//
//  SpectrumAnalyzer.cpp
//  foo_jl_spectrum_mac
//

#include "SpectrumAnalyzer.h"
#include "SpectrumConfig.h"
#include <Accelerate/Accelerate.h>
#include <cmath>
#include <algorithm>
#include <chrono>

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

    // Peak history keeps at most one entry per 1/60 s; faster frames merge.
    constexpr double kPeakHistoryStep = 1.0 / 60.0;

    // Samples beyond this (+60 dBFS), NaN or infinite are garbage from a broken
    // decoder or DSP and read as silence; one of them would otherwise turn
    // every bin into NaN and keep the averaged spectrum NaN from then on.
    inline float cleanSample(audio_sample v) {
        const float f = (float)v;
        return std::fabs(f) <= 1000.0f ? f : 0.0f;
    }

    // Mid is the channel average (what the core's mono mode shows); side is
    // half the difference of the first two channels. `side` may be null.
    void splitMidSide(const audio_sample* data, unsigned channels, size_t count, float* mid, float* side) {
        const float invCh = 1.0f / (float)channels;
        for (size_t i = 0; i < count; ++i) {
            const audio_sample* f = data + i * channels;
            float sum = 0.0f;
            for (unsigned c = 0; c < channels; ++c) sum += cleanSample(f[c]);
            mid[i] = sum * invCh;
            if (side) side[i] = channels >= 2 ? 0.5f * (cleanSample(f[0]) - cleanSample(f[1])) : 0.0f;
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

SpectrumAnalyzer::SpectrumAnalyzer() {
    configure(Settings{});
}

SpectrumAnalyzer::~SpectrumAnalyzer() {
    if (_fftSetup) vDSP_destroy_fftsetup(_fftSetup);
}

float SpectrumAnalyzer::barTarget(int i, const std::vector<float>& mag, const std::vector<double>& cumPow,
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

void SpectrumAnalyzer::configure(const SpectrumAnalyzer::Settings& settings) {
    const Settings old = _settings;
    const int oldFftSize = old.fftSize;
    const int oldWindow = old.window;
    _settings = settings;

    // Sanitize
    const bool filterBank = _settings.analysis == spectrum_config::AnalysisFilterBank;
    if (!filterBank) _settings.analysis = spectrum_config::AnalysisFft;
    if (!filterbank::isValidFraction(_settings.bandFraction)) _settings.bandFraction = 3;
    // Curve detail averages FFT bins; filter-bank bands are fractional-octave already.
    if (filterBank) _settings.octaveFraction = 0;
    // A filter-bank bar is one band, and a narrow range holds only one.
    const int minBars = filterBank ? 1 : 4;
    if (_settings.barCount < minBars) _settings.barCount = minBars;
    if (_settings.barCount > spectrum_config::kMaxBarCount) _settings.barCount = spectrum_config::kMaxBarCount;
    _settings.fftSize = nextPow2(std::max(256, std::min(_settings.fftSize, 32768)));
    if (_settings.minHz < 10)     _settings.minHz = 10;
    if (_settings.maxHz <= _settings.minHz + 100) _settings.maxHz = _settings.minHz + 100;
    if (_settings.smoothing < 0)   _settings.smoothing = 0;
    if (_settings.smoothing > 100) _settings.smoothing = 100;
    _settings.rmsMs = std::max(0, std::min(_settings.rmsMs, spectrum_config::kMaxRmsMs));
    if (_settings.shadowFall < 0.0005f) _settings.shadowFall = 0.0005f;
    if (_settings.peakFall < 0.0001f) _settings.peakFall = 0.0001f;
    // The peak history grows with the hold time.
    _settings.peakHoldSec = std::max(0.0f, std::min(_settings.peakHoldSec,
                                                    spectrum_config::kMaxPeakHoldMs / 1000.0f));
    if (_settings.rangeDb < 10.0f) _settings.rangeDb = 10.0f;

    // FFT setup and analysis window for the current size.
    if (!_fftSetup || _settings.fftSize != oldFftSize || _settings.window != oldWindow) {
        const int n = _settings.fftSize;
        if (_fftSetup) vDSP_destroy_fftsetup(_fftSetup);
        _fftLog2 = (int)std::lround(std::log2((double)n));
        _fftSetup = vDSP_create_fftsetup((vDSP_Length)_fftLog2, kFFTRadix2);   // null on failure: tick() then reads nothing
        _window.resize((size_t)n);
        // Periodic (DFT-even) window. Blackman-Harris (4-term, -92 dB
        // sidelobes) gives a cleaner floor than Hann at the cost of wider peaks.
        for (int k = 0; k < n; ++k) {
            const double x = 2.0 * M_PI * k / n;
            _window[(size_t)k] = (float)(_settings.window == spectrum_config::WindowBlackmanHarris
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
    if (_settings.stereoMode == spectrum_config::StereoMidSide) {
        resampleTo(_sideBars, n);
    } else {
        _sideBars.clear();
        _binPowSide.clear();
    }
    if (_settings.smoothingMode != spectrum_config::SmoothingRms) {
        _binPow.clear();
        _binPowSide.clear();
    }
    _bandsDirty = true;  // bin ranges depend on sample rate, computed lazily
}

void SpectrumAnalyzer::releaseStream() {
    _stream.release();
}

void SpectrumAnalyzer::mapFilterBankBands() {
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

    if (_settings.drawMode != spectrum_config::DrawModeCurve) {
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
    const double posMin = spectrum_config::freqScalePos(scale, minHz);
    const double posMax = spectrum_config::freqScalePos(scale, maxHz);
    const double bandStep = std::log(std::pow(10.0, 0.3 / _settings.bandFraction));   // ln of G^(1/b)
    const double firstFm = _fbBands.front().fm;
    for (int i = 0; i < bars; ++i) {
        const double fc = spectrum_config::freqScaleHz(scale, posMin + (posMax - posMin) * ((double)i + 0.5) / bars);
        double x = 1.0 + std::log(std::max(fc, 1e-3) / firstFm) / bandStep;
        x = std::max(1.0, std::min(x, (double)lastBin));
        // barTarget interpolates only below the last bin; at the last bin it
        // reads _binLo.._binHi, which must not be bin 0.
        _binCenter[i] = (float)x;
        _binLo[i] = _binHi[i] = (int)std::lround(x);
        _barGain[i] = slopeGain(fc);
    }
}

void SpectrumAnalyzer::rebuildBands() {
    if (_settings.analysis == spectrum_config::AnalysisFilterBank) {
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
    const double posMin = spectrum_config::freqScalePos(scale, minHz);
    const double posMax = spectrum_config::freqScalePos(scale, maxHz);
    const auto hzAt = [&](double t) {
        return spectrum_config::freqScaleHz(scale, posMin + (posMax - posMin) * t);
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

bool SpectrumAnalyzer::readAudio(double t) {
    const int n = _settings.fftSize;

    // Centre the FFT frame on the playback position, like the core's own
    // spectrum. Without enough look-ahead fall back to the frame ending there;
    // right after a start or seek, with no history, to the one starting there.
    const auto read = [&](double len) {
        // The frame ending at t needs a full frame of history; the default
        // second is too short for large FFTs at low sample rates.
        const double backlog = std::max(1.0, len + 0.1);
        if (backlog > _backlogSec) {
            _stream->request_backlog(backlog);
            _backlogSec = backlog;
        }
        return _stream->get_chunk_absolute(_chunk, t - len * 0.5, len) ||
               _stream->get_chunk_absolute(_chunk, t - len, len) ||
               _stream->get_chunk_absolute(_chunk, t, len);
    };

    // The frame length depends on the sample rate, which only a chunk tells:
    // after a change (or on the first read), read once more at the new rate.
    for (int attempt = 0; attempt < 2; ++attempt) {
        const double sr = _lastSampleRate > 0 ? _lastSampleRate : 44100.0;
        if (!read(n / sr)) return false;
        const double chunkRate = _chunk.get_sample_rate();
        if (chunkRate <= 0 || chunkRate == _lastSampleRate) break;
        _lastSampleRate = chunkRate;
        _bandsDirty = true;
        if (chunkRate == sr) break;   // the assumed rate was right
    }

    const unsigned channels = _chunk.get_channel_count();
    const size_t frames = _chunk.get_sample_count();
    const audio_sample* data = _chunk.get_data();
    if (channels == 0 || frames == 0 || data == nullptr) return false;

    const bool wantSide = _settings.stereoMode == spectrum_config::StereoMidSide;
    const size_t count = std::min(frames, (size_t)n);
    splitMidSide(data, channels, count, _mid.data(), wantSide ? _side.data() : nullptr);
    // A short chunk (start of a track) is zero-padded.
    std::fill(_mid.begin() + (long)count, _mid.end(), 0.0f);
    if (wantSide) std::fill(_side.begin() + (long)count, _side.end(), 0.0f);
    return true;
}

// The filters need every sample once, in order, so unlike the FFT frame this
// reads on from where the previous tick stopped (`_fbEnd`) to the playback
// position. The pattern of Level Meter's MeterSource::pull, except that no
// audio is fed twice and the catch-up is short.
bool SpectrumAnalyzer::readFilterBank(double now) {
    const bool wantSide = _settings.stereoMode == spectrum_config::StereoMidSide;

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
        double from = _fbEnd;
        bool ok = _stream->get_chunk_absolute(_chunk, from, now - from);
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
            ok = _stream->get_chunk_absolute(_chunk, from, kFbPreRoll);
        }
        const double rate = ok ? (double)_chunk.get_sample_rate() : 0.0;
        const unsigned channels = ok ? _chunk.get_channel_count() : 0;
        const audio_sample* data = ok ? _chunk.get_data() : nullptr;
        if (!(rate > 0.0) || channels == 0 || data == nullptr) {
            _fbEnd = -1.0;   // retry from scratch next tick
            return false;
        }
        const size_t frames = _chunk.get_sample_count();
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
            if (wantSide) _fbInSide.resize(frames);
            splitMidSide(data, channels, frames, _fbIn.data(), wantSide ? _fbInSide.data() : nullptr);
            _fbMid.process(_fbIn.data(), frames);
            if (wantSide) _fbSide.process(_fbInSide.data(), frames);
            _fbEnd = from + (double)frames / rate;
        }
    }

    // The band powers become the mean over what was fed; with nothing new
    // they hold, so paused bars stay up as in FFT mode, which re-reads the
    // same frame.
    _fbMid.update();
    if (wantSide) _fbSide.update();
    return _fbRate > 0.0;
}

void SpectrumAnalyzer::resetFilterBank() {
    _fbMid.reset();
    _fbSide.reset();
    _fbEnd = -1.0;
}

void SpectrumAnalyzer::bandLevels(const filterbank::FilterBank& bank, std::vector<float>& mag) const {
    // Level sqrt(2 x power): a full-scale sine at a band centre reads 1.0
    // (0 dB), as in FFT mode, so Top, Range and the dB scale apply unchanged.
    const std::vector<double>& power = bank.power();
    mag.assign(_fbBands.size() + 1, 0.0f);
    const size_t n = std::min(power.size(), _fbBands.size());
    for (size_t i = 0; i < n; ++i) mag[i + 1] = (float)std::sqrt(2.0 * std::max(0.0, power[i]));
}

void SpectrumAnalyzer::computeSpectrum(const std::vector<float>& in, std::vector<float>& mag) {
    const int n = _settings.fftSize;
    const int half = n / 2;
    // Remove DC first. Zeroing bin 0 afterwards is not enough: the window
    // spreads an offset into the lowest bins, where it reads as bass.
    // Subtracting the window-weighted mean makes the windowed frame's DC term
    // exactly zero.
    float weighted = 0.0f;
    vDSP_dotpr(in.data(), 1, _window.data(), 1, &weighted, (vDSP_Length)n);
    const float offset = -weighted / _windowSum;
    vDSP_vsadd(in.data(), 1, &offset, _windowed.data(), 1, (vDSP_Length)n);
    vDSP_vmul(_windowed.data(), 1, _window.data(), 1, _windowed.data(), 1, (vDSP_Length)n);

    DSPSplitComplex split{_re.data(), _im.data()};
    vDSP_ctoz(reinterpret_cast<const DSPComplex*>(_windowed.data()), 2, &split, 1, (vDSP_Length)half);
    vDSP_fft_zrip(_fftSetup, &split, 1, (vDSP_Length)_fftLog2, kFFTDirection_Forward);

    // vDSP's real FFT returns twice the DFT. Amplitude of bin k is
    // 2|X[k]| / sum(window), so a full-scale sine reads 1.0: with the factor
    // of two from vDSP that is |zrip[k]| / sum(window).
    mag.resize((size_t)half);
    vDSP_zvabs(&split, 1, mag.data(), 1, (vDSP_Length)half);
    const float scale = 1.0f / _windowSum;
    vDSP_vsmul(mag.data(), 1, &scale, mag.data(), 1, (vDSP_Length)half);
    mag[0] = 0.0f;  // packed DC/Nyquist, never displayed
}

void SpectrumAnalyzer::updateLayer(std::vector<float>& layer, std::vector<float>& mag, std::vector<float>& pow,
                                   bool live, int binCount, float attackKeep, float decayKeep, float rmsKeep) {
    const int bars = (int)layer.size();
    const bool rms = _settings.smoothingMode == spectrum_config::SmoothingRms;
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
void SpectrumAnalyzer::updatePeaks(double dtSec) {
    _clock += dtSec;
    const size_t n = _bars.size();
    const double hold = _settings.peakHoldSec;
    const double fallPerSec = _settings.peakFall * 60.0;

    // An entry keeps the time of its first frame. Moving it to the latest
    // merged frame would let a fast display (every frame under 1/60 s apart)
    // merge into one entry forever, which never ages out of the hold window
    // and pins the peak line at the loudest level since.
    if (!_peakTimes.empty() && _clock - _peakTimes.back() < kPeakHistoryStep) {
        std::vector<float>& last = _peakRing.back();
        vDSP_vmax(last.data(), 1, _bars.data(), 1, last.data(), 1, (vDSP_Length)n);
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
        const float negFall = -(float)(std::max(0.0, s - _peakQTime) * fallPerSec);
        const std::vector<float>& v = _peakRing.front();
        vDSP_vsadd(_peakQ.data(), 1, &negFall, _peakQ.data(), 1, (vDSP_Length)n);
        vDSP_vmax(_peakQ.data(), 1, v.data(), 1, _peakQ.data(), 1, (vDSP_Length)n);
        _peakQTime = s;
        _peakPool.push_back(std::move(_peakRing.front()));
        _peakRing.pop_front();
        _peakTimes.pop_front();
    }

    // Entry by entry across all bars (vectorised) rather than bar by bar
    // across the ring: up to bars x entries in the hold window per frame.
    const float negQFall = -(float)(std::max(0.0, (_clock - hold) - _peakQTime) * fallPerSec);
    vDSP_vsadd(_peakQ.data(), 1, &negQFall, _peaks.data(), 1, (vDSP_Length)n);
    for (const std::vector<float>& v : _peakRing)
        vDSP_vmax(_peaks.data(), 1, v.data(), 1, _peaks.data(), 1, (vDSP_Length)n);
    const float zero = 0.0f;
    vDSP_vthr(_peaks.data(), 1, &zero, _peaks.data(), 1, (vDSP_Length)n);
}

void SpectrumAnalyzer::clearPeakHistory() {
    for (auto& entry : _peakRing) _peakPool.push_back(std::move(entry));
    _peakRing.clear();
    _peakTimes.clear();
    std::fill(_peakQ.begin(), _peakQ.end(), 0.0f);
    _peakQTime = _clock;
}

bool SpectrumAnalyzer::tick(double dt) {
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

    bool gotData = false;
    const bool filterBank = _settings.analysis == spectrum_config::AnalysisFilterBank;
    if (_stream.is_empty()) ensureStream();
    try {
        if (_stream.is_valid()) {
            const auto attemptAt = _readyLogged ? std::chrono::steady_clock::time_point{}
                                                : std::chrono::steady_clock::now();
            double t = 0;
            const bool hasTime = _stream->get_absolute_time(t);
            if (hasTime) gotData = filterBank ? readFilterBank(t) : readAudio(t);
            else _fbEnd = -1.0;   // stopped: the filter bank restarts with playback
            if (!_readyLogged) noteReadAttempt(hasTime, gotData, attemptAt);
        }
    } catch (...) {
        gotData = false;
        _fbEnd = -1.0;
    }

    if (!filterBank && !_fftSetup) gotData = false;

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
    const bool wantSide = _settings.stereoMode == spectrum_config::StereoMidSide;

    if (gotData && filterBank) {
        bandLevels(_fbMid, _binMag);
        if (wantSide) bandLevels(_fbSide, _binMagSide);
    } else if (gotData) {
        computeSpectrum(_mid, _binMag);
        if (wantSide) computeSpectrum(_side, _binMagSide);
    }
    updateLayer(_bars, _binMag, _binPow, gotData, binCount, attackKeep, decayKeep, rmsKeep);
    if (wantSide) updateLayer(_sideBars, _binMagSide, _binPowSide, gotData, binCount, attackKeep, decayKeep, rmsKeep);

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

    bool anyActive = false;
    for (int i = 0; i < bars && !anyActive; ++i) {
        if (_bars[i] > 0.0f || _shadow[i] > 0.0f || _peaks[i] > 0.0f) anyActive = true;
    }
    for (float v : _sideBars) {
        if (anyActive) break;
        if (v > 0.0f) anyActive = true;
    }
    _active = anyActive;
    return gotData;
}

void SpectrumAnalyzer::ensureStream() {
    if (_stream.is_valid()) return;
    try {
        auto vm = visualisation_manager::get();
        if (vm.is_valid()) {
            vm->create_stream(_stream, 0);
            if (_stream.is_valid()) {
                _stream->set_channel_mode(visualisation_stream_v2::channel_mode_default);
                // The history one frame needs, asked for now so a stream kept
                // while hidden has it when first read. readAudio() raises it
                // for lower sample rates.
                _backlogSec = 0.0;
                const double backlog = std::max(1.0, _settings.fftSize / 44100.0 + 0.1);
                _stream->request_backlog(backlog);
                _backlogSec = backlog;
                _readyLogged = false;
                _readyTiming = false;
            }
        }
    } catch (...) {
        // No visualisation manager or no v2 stream: no audio, tick() retries.
    }
}

void SpectrumAnalyzer::noteReadAttempt(bool hasTime, bool gotData,
                                       std::chrono::steady_clock::time_point attemptAt) {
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
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - _readyFrom).count();
    FB2K_console_formatter() << "[Spectrum] stream ready after " << (int64_t)ms << " ms";
}

void SpectrumAnalyzer::reset() {
    std::fill(_bars.begin(), _bars.end(), 0.0f);
    std::fill(_shadow.begin(), _shadow.end(), 0.0f);
    std::fill(_peaks.begin(), _peaks.end(), 0.0f);
    std::fill(_sideBars.begin(), _sideBars.end(), 0.0f);
    std::fill(_binPow.begin(), _binPow.end(), 0.0f);
    std::fill(_binPowSide.begin(), _binPowSide.end(), 0.0f);
    resetFilterBank();
    clearPeakHistory();
    _active = false;
}

void SpectrumAnalyzer::suspend() {
    // Lets the core stop the visualisation backend once no stream is left.
    // Never per idle frame: a new stream would have to warm up again.
    reset();
    releaseStream();
}
