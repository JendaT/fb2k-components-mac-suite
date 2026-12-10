//
//  SpectrumMath.h
//  foo_jl_spectrum_mac
//
//  Small per-bar and per-bin steps of the analyzer, and the 1/3-octave band
//  table, that need neither the SDK nor vDSP, kept here so
//  Tests/SpectrumMathTests.cpp can check them standalone. Levels are display
//  values (0..1 across the dB range).
//

#pragma once

#include <algorithm>
#include <cmath>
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

// --- 1/3-octave bands ---
//
// The ISO 266 1/3-octave bands from 20 Hz to 20 kHz. Band i is centred on
// 1000 * 2^((i - kIsoBand1k) / 3) Hz and spans a sixth of an octave either
// side, so a run of them divides a log axis evenly: the analyzer builds
// exactly these bands from the run's outer edges and count.
constexpr int kIsoBandCount = 31;
constexpr int kIsoBand1k = 17;   // index of the 1 kHz band

// Nominal name of band i (20, 25, 31.5 ... 1k, 1k25 ... 16k, 20k); "" outside.
inline const char* isoBandLabel(int band) {
    static const char* const kNames[kIsoBandCount] = {
        "20",  "25",  "31.5", "40",  "50",  "63",  "80",  "100",  "125", "160", "200",
        "250", "315", "400",  "500", "630", "800", "1k",  "1k25", "1k6", "2k",  "2k5",
        "3k15", "4k", "5k",   "6k3", "8k",  "10k", "12k5", "16k", "20k"};
    return band >= 0 && band < kIsoBandCount ? kNames[band] : "";
}

inline double isoBandCentreHz(int band) { return 1000.0 * std::pow(2.0, (band - kIsoBand1k) / 3.0); }
inline double isoBandLowHz(int band) { return isoBandCentreHz(band) / std::pow(2.0, 1.0 / 6.0); }
inline double isoBandHighHz(int band) { return isoBandCentreHz(band) * std::pow(2.0, 1.0 / 6.0); }

struct IsoBandRange {
    int first = 0;               // index of the lowest band (see isoBandLabel)
    int count = 0;
    double loHz = 0, hiHz = 0;   // outer band edges: low edge of the first, high edge of the last
};

// The bands centred within [minHz, maxHz] (with a little slack: the nominal
// "20" is centred on 19.7 Hz), at least four of them, and only those whose
// high edge is at or below `nyquistHz`: at 44.1 kHz the 20k band (up to
// 22.6 kHz) is dropped, since narrowing it to Nyquist would shift every
// edge off the ISO grid.
inline IsoBandRange isoBandRange(double minHz, double maxHz, double nyquistHz) {
    int top = kIsoBandCount - 1;   // highest band below Nyquist
    while (top > 3 && isoBandHighHz(top) > nyquistHz) --top;
    int first = -1, last = -1;
    for (int i = 0; i <= top; ++i) {
        const double fc = isoBandCentreHz(i);
        if (fc < minHz * 0.97 || fc > maxHz * 1.03) continue;
        if (first < 0) first = i;
        last = i;
    }
    if (first < 0) {
        // No band in range (a narrow range above Nyquist): the one nearest
        // the lowest frequency.
        const int nearest = (int)std::lround(3.0 * std::log2(std::max(minHz, 1.0) / 1000.0)) + kIsoBand1k;
        first = last = std::max(0, std::min(nearest, top));
    }
    while (last - first + 1 < 4) {
        if (last < top) ++last;
        else --first;
    }
    IsoBandRange r;
    r.first = first;
    r.count = last - first + 1;
    r.loHz = isoBandLowHz(first);
    r.hiHz = isoBandHighHz(last);
    return r;
}

} // namespace spectrum_math
