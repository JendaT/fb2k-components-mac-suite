//
//  PlaylistFindIndex.h
//  foo_simplaylist_mac
//
//  core/simplaylist/fb2k/FindIndex.h with the own engine's text (LocalSearch.h's ownSearchText, its eight fields joined
//  and folded), built on a serial utility lane, the shutdown gate held (Core/ShutdownGate.h).
//

#pragma once

#include "../fb2k_sdk.h"
#include "simplaylist/TextIndex.h"
#include "../Core/CoreNames.h"

#include <atomic>
#include <memory>

namespace simplaylist::find {

using IndexReady = void (^)(std::shared_ptr<const TextIndex> index);

// Builds the index of the host's playlist at that index, then calls ready on main with it, or with nullptr when the
// build failed. Not called at all once cancel is set, nor after the host has begun to shut down. An index past the
// playlist count gives an empty index. Main.
void buildPlaylistFindIndex(t_size playlist, std::shared_ptr<std::atomic<bool>> cancel, IndexReady ready);

}  // namespace simplaylist::find
