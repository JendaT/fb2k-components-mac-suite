//
//  PlaybackEvents.h
//  foo_wave_seekbar_mac
//
//  Playback events from foobar2000 to the seekbars, each on a turn of its own
//  of the main thread.
//

#pragma once

#include "common/Base.h"
#include <SDK/foobar2000.h>
#include <memory>
#include <mutex>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// The tempo in a track's tags, 0 without one. The first field there is counts, readable or not.
double extractBpmFromInfo(const file_info& info);

// One seekbar's ears
class PlaybackListener {
public:
    virtual ~PlaybackListener() = default;
    virtual void onNewTrack(const metadb_handle_ptr& track, double duration, double bpm) = 0;
    // `startingAnother`: the next track follows at once
    virtual void onStop(bool startingAnother) = 0;
    virtual void onSeek(double time) = 0;
    virtual void onPause(bool paused) = 0;
    // At once, before anything is torn down: what draws by itself stops
    virtual void onQuit() {}
};

class PlaybackEvents {
public:
    static PlaybackEvents& instance();

    // `owner` names the seekbar; a second one of the same name is ignored.
    // The list stays locked while the seekbars are told: from another thread
    // these wait, from inside an event they would for ever.
    void add(const void* owner, std::shared_ptr<PlaybackListener> listener);
    void remove(const void* owner);

    void newTrack(const metadb_handle_ptr& track);
    void stop(bool startingAnother);    // cancels the scans at once
    void seek(double time);
    void pause(bool paused);
    // From initquit::on_quit, before the service shuts down
    void quit();

private:
    template <class Event> void tell(Event event);

    std::mutex m_mutex;
    std::vector<std::pair<const void*, std::shared_ptr<PlaybackListener>>> m_listeners;
};

JL_COMPONENT_END
