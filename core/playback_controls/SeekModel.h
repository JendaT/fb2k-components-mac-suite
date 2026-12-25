#pragma once
#include "common/Base.h"

JL_COMPONENT_BEGIN(playback_controls)

// Where the player is in the track.
struct SeekDisplay {
    bool enabled = false;                                      // one can go to another place
    double position = 0, length = 0;                           // seconds. No length, as with most streams: 0
    unsigned track = 0;                                        // another number for each track
};

struct SeekTo {
    double second = 0;
    unsigned track = 0;                                        // the one it is meant for, as in SeekDisplay
};

// The slider for the place in the track. The knob goes from 0 to 1. Main thread.
class SeekModel {
public:
    void show(const SeekDisplay& now) { now_ = now; }          // from the player; it doesn't move the knob during a drag

    // From the user. A drag counts only for the track in which it began.
    void begin() { drag_ = Drag{now_.track, {}}; }
    void drag(double knob);
    std::optional<SeekTo> release();                           // where to go, if the knob was moved

    double knob() const;
    std::string timeAt(double knob) const;                     // "1:23", or "" without a length
    std::string text() const;                                  // read out: "1:23 of 4:56"

private:
    struct Drag { unsigned track; std::optional<double> knob; };
    bool dragged() const { return drag_ && drag_->knob && drag_->track == now_.track; }

    SeekDisplay now_;
    std::optional<Drag> drag_;
};

JL_COMPONENT_END
