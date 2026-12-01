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
constexpr double kBeatGraceSeconds = 5.0;     // with beat changes on: change anyway this long after the interval if no beat came

inline double clampBlendSeconds(double s) {
    if (!std::isfinite(s)) return kBlendDefaultSeconds;
    return s < kBlendMinSeconds ? kBlendMinSeconds : (s > kBlendMaxSeconds ? kBlendMaxSeconds : s);
}

// MilkDrop-style timing: the auto-advance interval decides WHEN a change is due; with beat
// changes on, the first strong beat after that picks the moment (projectM hard_cut_duration is
// set to the interval), and the timer only forces it kBeatGraceSeconds later if no beat came.
inline double autoAdvanceDeadline(double intervalSeconds, bool changeOnBeat) {
    return changeOnBeat ? intervalSeconds + kBeatGraceSeconds : intervalSeconds;
}

// A beat (projectM hard cut) request becomes a blended preset change only when the
// setting is on, the view is the animating active renderer, presets exist, the preset is
// not locked and the interval has elapsed on the current preset.
inline bool acceptBeatChange(bool changeOnBeat, bool activeAndAnimating, bool hasPresets, bool locked,
                             double secondsOnPreset, double intervalSeconds) {
    return changeOnBeat && activeAndAnimating && hasPresets && !locked && secondsOnPreset >= intervalSeconds;
}

// A view taking over rendering adopts the shared current preset when it shows a different one.
inline bool shouldAdoptSharedPreset(const std::string &viewPreset, const std::string &sharedPreset) {
    return !sharedPreset.empty() && sharedPreset != viewPreset;
}

} // namespace milk
