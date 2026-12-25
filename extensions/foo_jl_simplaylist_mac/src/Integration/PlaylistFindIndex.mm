//
//  PlaylistFindIndex.mm
//  foo_simplaylist_mac
//
//  See PlaylistFindIndex.h.
//

#include "PlaylistFindIndex.h"

#include "../Core/ShutdownGate.h"
#include "HostServices.h"
#include "LocalSearch.h"
#include "simplaylist/fb2k/FindIndex.h"

#include <utility>

namespace simplaylist::find {

void buildPlaylistFindIndex(t_size playlist, std::shared_ptr<std::atomic<bool>> cancel, IndexReady ready) {
    // Never destroyed, as a build may still be queued at exit().
    static auto *lane = new std::shared_ptr<jl::Lane>(hostExecutor().makeLane("jl.simplaylist.find", jl::Priority::Utility));
    IndexReady done = [ready copy];
    jl::simplaylist::FindIndexRequest request;
    request.playlist = playlist;
    request.cancel = std::move(cancel);
    request.textOf = [](const metadb_handle_ptr &track) { return simplaylist::search::ownSearchText(track); };
    request.ready = [done](std::shared_ptr<const TextIndex> index) { done(std::move(index)); };
    jl::simplaylist::buildPlaylistFindIndex(hostExecutor(), **lane, hostShutdownGate(), std::move(request));
}

}  // namespace simplaylist::find
