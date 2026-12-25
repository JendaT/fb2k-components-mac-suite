//
//  LiveData.h
//  foo_wave_seekbar_mac
//
//  What is playing right now, from foobar2000's visualisation stream, in the
//  form GpuWaveView's liveData block wants. Main thread only.
//

#pragma once

#include "common/Base.h"
#include <memory>

JL_COMPONENT_BEGIN(wave_seekbar)

class LiveData {
public:
    LiveData();
    ~LiveData();
    LiveData(const LiveData&) = delete;
    LiveData& operator=(const LiveData&) = delete;

    // 512 bands and 2048 stereo pairs around now. False when there is no audio
    // (paused, stopped, just started): the buffers keep what they hold.
    // The stream is made at the first call.
    bool read(float* bands, float* stereo);

    // Lets go of the stream; the next read makes a new one.
    void release();
    // For initquit::on_quit: release, and never make a stream again.
    void shutdown();

private:
    struct State;
    std::unique_ptr<State> _state;
};

JL_COMPONENT_END
