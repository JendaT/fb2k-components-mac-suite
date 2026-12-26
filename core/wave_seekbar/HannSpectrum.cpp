//
//  HannSpectrum.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/HannSpectrum.h"
#include <bit>
#include <cmath>
#include <numbers>

JL_COMPONENT_BEGIN(wave_seekbar)

HannSpectrum::HannSpectrum(size_t length)
    : mag(length / 2), _fft(static_cast<int>(std::bit_width(length)) - 1), _window(length), _buffer(length), _re(length / 2),
      _im(length / 2) {
    // Unit power, as vDSP_HANN_NORM: the window's mean square is 1
    const float half = static_cast<float>(std::sqrt(8.0 / 3.0) / 2.0);
    for (size_t i = 0; i < length; ++i) {
        const double turn = static_cast<double>(i) / static_cast<double>(length);
        _window[i] = half - half * static_cast<float>(std::cos(2.0 * std::numbers::pi * turn));
    }
}

void HannSpectrum::run(const float* samples) {
    for (size_t i = 0; i < _buffer.size(); ++i) _buffer[i] = samples[i] * _window[i];
    _fft.forward(_buffer.data(), _re.data(), _im.data());
    _im[0] = 0.0f;              // the highest frequency's bin is packed there
    const float scale = 1.0f / static_cast<float>(_buffer.size());
    for (size_t i = 0; i < mag.size(); ++i) mag[i] = std::sqrt(_im[i] * _im[i] + _re[i] * _re[i]) * scale;
}

JL_COMPONENT_END
