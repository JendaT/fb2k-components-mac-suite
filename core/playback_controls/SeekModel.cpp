#include "playback_controls/SeekModel.h"
#include "common/DateTime.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

void SeekModel::drag(double knob) {
    if (drag_ && drag_->track == now_.track) drag_->knob = std::clamp(knob, 0.0, 1.0);
}

std::optional<SeekTo> SeekModel::release() {
    const bool counts = dragged() && now_.enabled && now_.length > 0;
    const double to = knob() * now_.length;
    drag_.reset();
    if (!counts) return std::nullopt;
    now_.position = to;                                        // the knob stays there until the player reports it
    return SeekTo{to, now_.track};
}

double SeekModel::knob() const {
    if (dragged()) return *drag_->knob;
    return now_.length > 0 ? std::clamp(now_.position / now_.length, 0.0, 1.0) : 0;
}

std::string SeekModel::timeAt(double knob) const {
    return now_.length > 0 ? clockLength(std::clamp(knob, 0.0, 1.0) * now_.length) : std::string();
}

std::string SeekModel::text() const {
    return now_.length > 0 ? timeAt(knob()) + " of " + clockLength(now_.length) : std::string();
}

JL_COMPONENT_END
