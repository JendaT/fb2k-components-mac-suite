//
//  SpectrumMath.h
//  foo_jl_spectrum_mac
//
//  Small per-bar and per-bin steps of the analyzer that need neither the SDK
//  nor vDSP, kept here so Tests/SpectrumMathTests.cpp can check them
//  standalone. Levels are display values (0..1 across the dB range).
//

#pragma once

#include <algorithm>
#include <cstddef>

namespace spectrum_math {

// Peak smoothing: a level rises to `target` at once and otherwise falls in a
// straight line by `fall` (display units this step), never below the target.
inline float peakRelease(float prev, float target, float fall) {
    if (target >= prev) return target;
    return std::max(target, prev - fall);
}

// Louder of two channels per FFT bin: `a` becomes max(a, b), element by
// element, over `n` bins.
inline void louderOf(float* a, const float* b, size_t n) {
    for (size_t k = 0; k < n; ++k) a[k] = std::max(a[k], b[k]);
}

} // namespace spectrum_math
