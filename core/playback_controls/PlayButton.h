#pragma once
#include "common/Geometry.h"

// The stacked layout's Play button: a circle with the symbol cut out of it.
JL_COMPONENT_BEGIN(playback_controls)
namespace play_button {

Rect circle(const Rect& bounds, double diameter);              // centred, no larger than the bounds
Rect icon(const Rect& circle, Size icon, bool pause);          // on whole points
double alpha(bool enabled, bool pressed);
constexpr double kIconSize = 13;                               // of the symbol, bold, in a circle of 32
constexpr double iconSize(double diameter) { return kIconSize * diameter / 32; }
constexpr const char* label(bool pause) { return pause ? "Pause" : "Play"; }   // read out

}
JL_COMPONENT_END
