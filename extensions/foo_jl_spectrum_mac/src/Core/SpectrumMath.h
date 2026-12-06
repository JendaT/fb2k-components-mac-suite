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

} // namespace spectrum_math
