#include "playback_controls/PlayButton.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(playback_controls)
namespace play_button {

Rect circle(const Rect& bounds, double diameter) {
    const double d = std::min(diameter, std::min(bounds.w, bounds.h));
    const Point centre = bounds.centre();
    return {centre.x - d / 2, centre.y - d / 2, d, d};
}

Rect icon(const Rect& circle, Size icon, bool pause) {
    const double nudge = pause ? 0 : 1;                        // a triangle looks centred a little to the right
    const Point centre = circle.centre();
    return {std::round(centre.x - icon.w / 2 + nudge), std::round(centre.y - icon.h / 2), icon.w, icon.h};
}

double alpha(bool enabled, bool pressed) {
    if (!enabled) return 0.35;
    return pressed ? 0.7 : 1.0;
}

}
JL_COMPONENT_END
