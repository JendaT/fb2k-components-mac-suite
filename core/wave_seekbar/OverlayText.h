//
//  OverlayText.h
//  foo_wave_seekbar_mac
//
//  Number and time formatting for the overlays and scales, and where the
//  hover readout goes. Numbers use the Unicode minus (U+2212). Header-only,
//  tested standalone.
//

#pragma once

#include "common/Numbers.h"
#include <cmath>
#include <cstdint>
#include <string>

JL_COMPONENT_BEGIN(wave_seekbar)
namespace overlay {

// Hover readout box, in points at the 10 pt text size (scaled with the text)
constexpr double kReadoutWidth = 186.0;
constexpr double kReadoutTop = 10.0;        // from the top edge
constexpr double kReadoutGap = 10.0;        // from the mouse
constexpr double kReadoutFlipMargin = 24.0; // past the box: it goes left this close to the right edge

// "−12.4", "+0.72" with `plus`, "0.0" for anything that rounds to zero,
// "−∞" / "+∞", and "—" for NaN (undefined, e.g. correlation of silence).
inline std::string formatNumber(double v, int decimals, bool plus = false) {
    if (std::isnan(v)) return "—";
    if (std::isinf(v)) return v < 0 ? "−∞" : "+∞";
    const std::string digits = jl::num::fixed(std::fabs(v), decimals);
    if (digits.find_first_not_of("0.") == std::string::npos) return digits;
    if (v < 0) return "−" + digits;
    return plus ? "+" + digits : digits;
}

// At least two digits in front of the decimal point
inline std::string twoDigits(std::string number) {
    return number.size() < 2 || number[1] == '.' ? "0" + number : number;
}

// m:, or h:mm: from an hour on
inline std::string clockMinutes(std::int64_t wholeSeconds) {
    const std::int64_t minutes = wholeSeconds / 60;
    if (minutes < 60) return std::to_string(minutes) + ":";
    return std::to_string(minutes / 60) + ":" + twoDigits(std::to_string(minutes % 60)) + ":";
}

// m:ss, or m:ss.s with `tenths` (tenths truncate, so 59.96 is 0:59.9);
// h:mm:ss from an hour on.
inline std::string formatClock(double seconds, bool tenths = false) {
    if (!(seconds > 0.0)) seconds = 0.0;
    const double t = tenths ? std::floor(seconds * 10.0 + 1e-9) / 10.0 : std::floor(seconds);
    const std::int64_t whole = jl::num::toInt64(t);
    const double s = t - (double)(whole - whole % 60);
    return clockMinutes(whole) + twoDigits(jl::num::fixed(s, tenths ? 1 : 0));
}

// m:ss.cc, a point in time to the nearest hundredth (a beat's time; 59.996
// is 1:00.00); h:mm:ss.cc from an hour on
inline std::string formatClockCentis(double seconds) {
    if (!(seconds > 0.0)) seconds = 0.0;
    const std::int64_t centis = jl::num::toInt64(std::round(seconds * 100.0));
    return clockMinutes(centis / 100) + twoDigits(std::to_string(centis / 100 % 60)) + "."
         + twoDigits(std::to_string(centis % 100));
}

// Time ruler: the smallest major interval (seconds) that keeps labels at
// least kRulerLabelSpacing points apart. Minor ticks go at a quarter of it.
// Past the spec's 10 min, longer intervals keep long mixes readable.
// Zoomed in (`fine`), steps under 10 s come first.
constexpr double kRulerLabelSpacing = 110.0;
constexpr double kRulerFineIntervals[] = { 1, 2, 5 };
constexpr double kRulerIntervals[] = { 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600 };

inline double rulerInterval(double durationSeconds, double widthPoints, bool fine = false) {
    if (!(durationSeconds > 0.0) || !(widthPoints > 0.0)) return kRulerIntervals[0];
    const double pointsPerSecond = widthPoints / durationSeconds;
    if (fine) {
        for (double interval : kRulerFineIntervals) {
            if (interval * pointsPerSecond >= kRulerLabelSpacing) return interval;
        }
    }
    for (double interval : kRulerIntervals) {
        if (interval * pointsPerSecond >= kRulerLabelSpacing) return interval;
    }
    // Past the list (many hours in a narrow view): whole hours
    return 3600.0 * std::ceil(kRulerLabelSpacing / (3600.0 * pointsPerSecond));
}

// Left edge of the readout box: right of the mouse, or left of it near the
// right edge (within the box's width plus a margin), and never off the
// view's left.
inline double readoutX(double mouseX, double viewWidth, double boxWidth = kReadoutWidth) {
    const double flipZone = boxWidth + kReadoutFlipMargin;
    double x = mouseX > viewWidth - flipZone ? mouseX - kReadoutGap - boxWidth : mouseX + kReadoutGap;
    return std::fmax(0.0, x);
}

} // namespace overlay
JL_COMPONENT_END
