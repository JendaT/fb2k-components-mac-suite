//
//  HannSpectrum.h
//  foo_wave_seekbar_mac
//
//  Magnitudes of a Hann-windowed block of real samples, for the GPU designs'
//  tables and their live data.
//

#pragma once

#include "common/RealFft.h"
#include <cstddef>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

class HannSpectrum {
public:
    explicit HannSpectrum(size_t length);           // a power of two
    HannSpectrum(const HannSpectrum&) = delete;
    HannSpectrum& operator=(const HannSpectrum&) = delete;

    bool ready() const { return _fft.size() > 0; }  // false: run() must not be called
    size_t length() const { return _window.size(); }
    size_t bins() const { return mag.size(); }
    void run(const float* samples);

    std::vector<float> mag;     // half the length: from 0 Hz to below the highest; 0 dBFS is about 0.8

private:
    RealFft<float> _fft;
    std::vector<float> _window, _buffer, _re, _im;
};

JL_COMPONENT_END
