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
constexpr double kUserBlendSeconds = 1.7;     // key-triggered changes (MilkDrop 2 fBlendTimeUser)

// MilkDrop 2 defaults: fTimeBetweenPresets 16 s plus fTimeBetweenPresetsRand 0-10 s per preset.
constexpr double kAutoAdvanceDefaultSeconds = 16.0;
constexpr double kAutoAdvanceRandomMinSeconds = 0.0;
constexpr double kAutoAdvanceRandomMaxSeconds = 30.0;
constexpr double kAutoAdvanceRandomDefaultSeconds = 10.0;

inline double clampBlendSeconds(double s) {
    if (!std::isfinite(s)) return kBlendDefaultSeconds;
    return s < kBlendMinSeconds ? kBlendMinSeconds : (s > kBlendMaxSeconds ? kBlendMaxSeconds : s);
}

inline double clampAutoAdvanceRandomSeconds(double s) {
    if (!std::isfinite(s)) return kAutoAdvanceRandomDefaultSeconds;
    return s < kAutoAdvanceRandomMinSeconds ? kAutoAdvanceRandomMinSeconds
                                            : (s > kAutoAdvanceRandomMaxSeconds ? kAutoAdvanceRandomMaxSeconds : s);
}

// When the current preset's change is due: interval plus a per-preset random extra.
// unit01 is a uniform draw in [0, 1] made once per preset load (injected for tests).
inline double presetDueSeconds(double intervalSeconds, double randomExtraMaxSeconds, double unit01) {
    if (!std::isfinite(unit01) || unit01 < 0) unit01 = 0;
    if (unit01 > 1) unit01 = 1;
    return intervalSeconds + unit01 * clampAutoAdvanceRandomSeconds(randomExtraMaxSeconds);
}

// MilkDrop-style timing: the auto-advance interval decides WHEN a change is due; with beat
// changes on, the first strong beat after that picks the moment (projectM hard_cut_duration is
// set to the due time), and the timer only forces it kBeatGraceSeconds later if no beat came.
inline double autoAdvanceDeadline(double dueSeconds, bool changeOnBeat) {
    return changeOnBeat ? dueSeconds + kBeatGraceSeconds : dueSeconds;
}

// A beat (projectM hard cut) request becomes a blended preset change only when the
// setting is on, the view is the animating active renderer, presets exist, the preset is
// not locked and the preset's due time has elapsed.
inline bool acceptBeatChange(bool changeOnBeat, bool activeAndAnimating, bool hasPresets, bool locked,
                             double secondsOnPreset, double dueSeconds) {
    return changeOnBeat && activeAndAnimating && hasPresets && !locked && secondsOnPreset >= dueSeconds;
}

// A view taking over rendering adopts the shared current preset when it shows a different one.
inline bool shouldAdoptSharedPreset(const std::string &viewPreset, const std::string &sharedPreset) {
    return !sharedPreset.empty() && sharedPreset != viewPreset;
}

} // namespace milk
