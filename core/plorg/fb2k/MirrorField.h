//
//  MirrorField.h
//  foo_plorg
//
//  %plorg_mirror_status%: per track, whether its file is on the mirror SSD.
//
//  The field only looks the path up in the current snapshot (no I/O, no other
//  foobar2000 calls, no metadb lock). Callers cache the texts, so after each
//  published snapshot a refresh pass finds the tracks whose value changed and
//  hands them to metadb_io::dispatch_refresh in ONE call: SimPlaylist rebuilds
//  its view on every refresh notification.
//

#pragma once

#include "common/Executor.h"
#include "plorg/MirrorIndex.h"

#include <cstddef>
#include <functional>
#include <memory>

JL_COMPONENT_BEGIN(plorg)

// Each platform defines this. Any thread, never waits for a disk. Null before
// the mirror's start.
std::shared_ptr<const MirrorSnapshot> currentMirrorSnapshot();

// Main thread only. It has to outlive its passes: make one that is never destroyed.
class MirrorRefresh {
public:
    struct Pass {
        double seconds = 0;
        size_t collected = 0, unique = 0, changed = 0;
    };
    struct Services {
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        std::function<void(const Pass &)> passed = nullptr;  // for measuring
    };
    explicit MirrorRefresh(Services services);

    // To be called after every published snapshot. Those of one turn of the
    // main thread make one pass.
    void schedule();
    void stop() { quitting_.cancel(); }  // when foobar2000 quits; never waits for a pass

private:
    struct Work;
    void start();
    void finish(Work *work);

    Services services_;
    std::shared_ptr<Lane> lane_;
    CancelToken quitting_;
    std::shared_ptr<const MirrorSnapshot> last_;  // what the tracks were refreshed for; null: nothing yet
    bool scheduled_ = false, running_ = false, pending_ = false;
};

// Main thread only. Playlist entries (all playlists, duplicates counted) whose
// path lies under the share folder or its link target. The preferences show it
// to catch a share folder that matches nothing.
size_t playlistTracksUnderShare();

JL_COMPONENT_END
