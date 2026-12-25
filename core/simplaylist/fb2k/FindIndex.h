//
//  FindIndex.h
//  foo_simplaylist_mac
//
//  Find's index of one of the host's playlists (simplaylist/FindIndexBuild.h). The tracks are read on main, in one
//  playlist_get_all_items; the texts on a lane, with a place in the shutdown gate. The result comes back on main.
//

#pragma once

#include "simplaylist/FindIndexBuild.h"
#include "common/Executor.h"
#include "common/ShutdownGate.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

struct FindIndexRequest {
    t_size playlist = SIZE_MAX;                                      // past the playlist count: an empty index
    std::shared_ptr<std::atomic<bool>> cancel;                       // set: ready isn't called
    std::function<std::string(const metadb_handle_ptr &)> textOf;    // the folded text of a track, called on the lane
    std::function<void(FindIndexPtr index)> ready;                   // on main; nullptr when the build failed
};

// Main. ready isn't called once the gate has begun to close either.
template <class Gate>
void buildPlaylistFindIndex(Executor &executor, Lane &lane, Gate &gate, FindIndexRequest request) {
    auto tracks = std::make_shared<GateHeld<metadb_handle_list, Gate>>(gate);
    if (!*tracks) return;
    auto manager = playlist_manager::get();
    if (request.playlist < manager->get_playlist_count()) {
        manager->playlist_get_all_items(request.playlist, tracks->value());
    }
    lane.post([&executor, &gate, request = std::move(request), tracks = std::move(tracks)] {
        const auto stopped = [cancel = request.cancel, &gate] { return cancel->load() || gate.isShuttingDown(); };
        const metadb_handle_list &all = tracks->value();
        std::optional<FindIndexPtr> index =
            buildFindIndex(all.get_count(), [&](size_t i) { return request.textOf(all[i]); }, stopped);
        if (!index) return;
        executor.postMain([stopped, ready = request.ready, index = std::move(*index)] {
            if (!stopped()) ready(index);
        });
    });
}

JL_COMPONENT_END
