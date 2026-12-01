//
//  TransitionCore.h
//  foo_jl_milkvanced_mac
//
//  Pure preset-transition rules (no SDK, no AppKit): blend length, beat-change
//  acceptance and the preset handover when a view becomes the active renderer.
//

#pragma once

#include <cmath>
#include <string>

namespace milk {

constexpr double kBlendMinSeconds = 1.0;
constexpr double kBlendMaxSeconds = 10.0;
constexpr double kBlendDefaultSeconds = 5.0;
constexpr double kBeatMinGapSeconds = 10.0;   // projectM hard_cut_duration: minimum gap between beat changes

inline double clampBlendSeconds(double s) {
    if (!std::isfinite(s)) return kBlendDefaultSeconds;
    return s < kBlendMinSeconds ? kBlendMinSeconds : (s > kBlendMaxSeconds ? kBlendMaxSeconds : s);
}

// A beat (projectM hard cut) request becomes a blended preset change only when the
// setting is on, the view is the animating active renderer, presets exist and the
// preset is not locked. The minimum gap is enforced by projectM (kBeatMinGapSeconds).
inline bool acceptBeatChange(bool changeOnBeat, bool activeAndAnimating, bool hasPresets, bool locked) {
    return changeOnBeat && activeAndAnimating && hasPresets && !locked;
}

// A view taking over rendering adopts the shared current preset when it shows a different one.
inline bool shouldAdoptSharedPreset(const std::string &viewPreset, const std::string &sharedPreset) {
    return !sharedPreset.empty() && sharedPreset != viewPreset;
}

} // namespace milk
