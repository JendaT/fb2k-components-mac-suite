#pragma once
#include "common/Numbers.h"
#include <algorithm>

JL_COMPONENT_BEGIN(vectorscope)

// The display timer of one panel: how far each frame moves the picture on, and how long the panel was shown before the
// first sound came. Seconds from any start.
class FrameTiming {
public:
    // The most one frame moves on. Real time drives the afterglow and the bars, so a late frame doesn't slow the fade;
    // the limit keeps the first one after a pause from wiping everything at once.
    static constexpr double kMaxStep = 0.1;
    static constexpr double kFramesPerSecond = 60;
    static constexpr double kWorthTelling = 0.25;

    void start(double now) { stop(); last_ = now; startedAt_ = now; }   // the timer; it counts as shown from here if the first frame is
    void stop() { drawing_ = false; startedAt_.reset(); shownAt_.reset(); }   // also for a frame that nobody sees

    struct Frame { double dt = 0; bool first = false; };           // first: tell shown() next
    Frame frame(double now) {
        const Frame f{std::min(std::max(now - last_, 0.0), kMaxStep), !drawing_};
        last_ = now;
        if (f.first) {
            drawing_ = true;
            shownAt_ = startedAt_ ? *startedAt_ : now;
            startedAt_.reset();
        }
        return f;
    }
    void shown(bool playing) { playing_ = playing; }

    // The frame has sound. Gives the milliseconds since the panel was shown if this is the first one, playback ran
    // already then, and it took long. A stream outlives a hide, so a panel that is shown again has nothing to tell; one
    // that enters a window during playback has a new stream, which waits about one output buffer for sound.
    std::optional<std::int64_t> live(double now) {
        if (!shownAt_) return std::nullopt;
        const double ms = (now - *shownAt_) * 1000.0;
        shownAt_.reset();
        return playing_ && ms > kWorthTelling * 1000.0 ? std::optional(num::toInt64(ms)) : std::nullopt;
    }

private:
    double last_ = 0;
    std::optional<double> startedAt_;                              // until the first frame
    std::optional<double> shownAt_;                                // until there is sound
    bool playing_ = false, drawing_ = false;
};

JL_COMPONENT_END
