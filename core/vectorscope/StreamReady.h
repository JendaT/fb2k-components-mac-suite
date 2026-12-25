#pragma once
#include "common/DateTime.h"

JL_COMPONENT_BEGIN(vectorscope)

// How long a new stream took to have sound, once per stream. Timed from the first attempt to read it that found
// playback running; one that finds it stopped starts over. Attempts come only while the panel is shown, so a stream
// that warmed up while it was hidden reports about 0 ms. A hide in between doesn't start over: that time counts too.
class StreamReady {
public:
    void newStream() { waiting_ = true; from_.reset(); }
    bool waiting() const { return waiting_; }

    // One attempt, begun and ended at these times. Gives the whole time when it brought the first sound.
    std::optional<Millis> attempt(bool playing, bool sound, MonoTime begun, MonoTime ended) {
        if (!waiting_) return std::nullopt;
        if (!playing) { from_.reset(); return std::nullopt; }
        if (!from_) from_ = begun;
        if (!sound) return std::nullopt;
        waiting_ = false;
        return std::chrono::duration_cast<Millis>(ended - *from_);
    }

private:
    bool waiting_ = false;
    std::optional<MonoTime> from_;
};

JL_COMPONENT_END
