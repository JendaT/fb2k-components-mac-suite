//
//  LiveSpectrum.h
//  foo_wave_seekbar_mac
//
//  The live data of the GPU designs, worked out from plain samples: 512 log
//  bands from 30 Hz to 16 kHz, 0..1 (-85 to -5 dB, +3 dB per octave), and the
//  2048 stereo samples around now. No foobar2000 SDK.
//

#pragma once

#include "wave_seekbar/FloatSums.h"
#include "wave_seekbar/HannSpectrum.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

class LiveSpectrum {
public:
    static constexpr size_t kBands = 512, kSamples = 2048, kBaseSize = 4096;

    // Frames wanted at a sample rate: 4096 at 44.1 and 48 kHz, and the same
    // stretch of time at the multiples of those.
    static size_t frameCount(double rate) {
        return rate > 280000 ? kBaseSize * 8 : rate > 140000 ? kBaseSize * 4 : rate > 70000 ? kBaseSize * 2 : kBaseSize;
    }

    // Interleaved samples, `frames` of them (missing ones count as silence).
    // Writes kBands values and kSamples left and right pairs.
    template <class Sample>
    bool compute(const Sample* data, size_t frames, size_t channels, double rate, float* bands, float* stereo) {
        const size_t n = frameCount(rate);
        if (!data || !frames || !channels || !(rate > 0) || !prepare(n, rate)) return false;
        frames = std::min(frames, n);
        if (channels == 2) split<2>(data, frames, channels);    // the compiler makes much faster code of it
        else split<0>(data, frames, channels);
        std::fill(_left.begin() + (ptrdiff_t)frames, _left.end(), 0.0f);
        std::fill(_right.begin() + (ptrdiff_t)frames, _right.end(), 0.0f);
        for (size_t i = 0; i < n; ++i) _mono[i] = (_left[i] + _right[i]) * 0.5f;
        _spectrum->run(_mono.data());
        writeBands(bands);

        // The middle of the frame, averaged down at the higher rates
        const size_t step = n / kBaseSize, start = n / 2 - kSamples * step / 2;
        for (size_t i = 0; i < kSamples; ++i) {
            float l = 0, r = 0;
            for (size_t k = 0; k < step; ++k) { l += _left[start + i * step + k]; r += _right[start + i * step + k]; }
            stereo[2 * i] = l / (float)step;
            stereo[2 * i + 1] = r / (float)step;
        }
        return true;
    }

private:
    static float clean(float v) { return std::isfinite(v) ? std::clamp(v, -8.0f, 8.0f) : 0.0f; }

    // The first two channels (or the one there is), one after the other
    template <size_t Channels, class Sample>
    void split(const Sample* data, size_t frames, size_t channels) {
        const size_t stride = Channels ? Channels : channels, right = stride > 1 ? 1 : 0;
        float* l = _left.data();
        float* r = _right.data();
        for (size_t i = 0; i < frames; ++i) {
            l[i] = clean((float)data[i * stride]);
            r[i] = clean((float)data[i * stride + right]);
        }
    }

    // Where a band reads the spectrum: the highest of `count` bins, or a point
    // between two; no bins above what a low sample rate holds
    struct Band {
        uint32_t first = 0, count = 0;
        bool between = false;
        float mix = 0;
        float octaves = 0;              // from 1 kHz, for the tilt
    };

    bool prepare(size_t n, double rate) {
        if (_rate != rate || _n != n) placeBands(n, rate);
        _rate = rate;
        if (_n != n) {
            _spectrum = std::make_unique<HannSpectrum>(n);
            for (auto* v : {&_mono, &_left, &_right}) v->assign(n, 0);
            _n = n;
        }
        return _spectrum->ready();
    }

    void placeBands(size_t n, double rate) {
        const size_t last = n / 2 - 1;
        for (size_t b = 0; b < kBands; ++b) {
            const double f0 = 30 * std::pow(16000.0 / 30, (double)b / kBands), f1 = 30 * std::pow(16000.0 / 30, (double)(b + 1) / kBands);
            const double k0 = f0 * (double)n / rate, k1 = f1 * (double)n / rate;
            Band& band = _bands[b] = Band();
            band.octaves = (float)std::log2(f0 / 1000);
            if (k0 > (double)last) continue;
            if (k1 - k0 < 1.5) {
                const double k = std::min((k0 + k1) / 2, (double)last);
                band.first = (uint32_t)k;
                band.count = band.first < last ? 2 : 1;
                band.between = true;
                band.mix = (float)(k - (double)band.first);
            } else {
                band.first = (uint32_t)k0;
                band.count = (uint32_t)std::min((size_t)k1, last) - band.first + 1;
            }
        }
    }

    void writeBands(float* bands) const {
        for (size_t b = 0; b < kBands; ++b) {
            const Band& band = _bands[b];
            const float* mag = _spectrum->mag.data() + band.first;
            float m = 0;
            if (band.between) {
                m = mag[0] * (1 - band.mix) + mag[band.count - 1] * band.mix;
            } else if (band.count) {
                m = sums::highest(mag, band.count);
            }
            const float db = 20 * std::log10(std::max(m, 1e-9f)) + 3 * band.octaves;
            bands[b] = std::clamp((db + 85) / 80, 0.0f, 1.0f);
        }
    }

    std::unique_ptr<HannSpectrum> _spectrum;
    size_t _n = 0;
    double _rate = 0;
    std::array<Band, kBands> _bands;
    std::vector<float> _mono, _left, _right;
};

JL_COMPONENT_END
