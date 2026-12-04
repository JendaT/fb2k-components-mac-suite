//
//  StepVolume.h
//  foo_jl_playback_controls_ext
//
//  What the volume control shows. Most outputs take a dB volume, and the
//  slider sets it. Some, such as UPnP renderers, use foobar2000's custom
//  volume instead: device units that set_volume() doesn't reach, which the
//  core changes one unit at a time with volume_up() and volume_down(). The
//  SDK asks never to offer those as a slider the user can drag straight to
//  the maximum, so the control shows "-", the value and "+" there, as
//  foobar2000's own volume control does.
//
//  The stepper sits inside VolumeSliderView, in the width the host gives the
//  slider, so it is never wider than the slider it replaces.
//
//  Plain C++, no SDK. Tested by Tests/StepVolumeTests.cpp.
//

#pragma once

namespace playback_controls_volume {

struct VolumeDisplay {
    bool stepped = false;      // "-" value "+" in place of the slider
    float db = 0;              // the slider's volume, when not stepped
    int value = 0;             // the device's volume, when stepped
    bool canStepDown = true;
    bool canStepUp = true;
};

// customActive, value, min and max from playback_control_v3; db from
// get_volume(). A device that reports no usable range (max <= min) leaves
// both buttons on: the core ignores a step it can't take.
inline VolumeDisplay displayFor(bool customActive, float db, int value, int min, int max) {
    VolumeDisplay d;
    if (!customActive) {
        d.db = db;
        return d;
    }
    d.stepped = true;
    d.value = value;
    if (max > min) {
        d.canStepDown = value > min;
        d.canStepUp = value < max;
    }
    return d;
}

// The stepper's measurements, in points: "-" gap value gap "+". The value
// takes what the buttons leave.
namespace stepper {
constexpr double kButtonWidth = 16;
constexpr double kButtonHeight = 20;
constexpr double kGap = 2;
constexpr double kValueMinWidth = 24;  // three digits at 11 pt, with the label's insets
constexpr double kMinWidth = 2 * kButtonWidth + 2 * kGap + kValueMinWidth;  // 60
}  // namespace stepper

}  // namespace playback_controls_volume
