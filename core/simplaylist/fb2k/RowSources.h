//
//  RowSources.h
//  foo_simplaylist_mac
//
//  What a panel's rows and covers read from the host while they are drawn.
//
//  Main thread.
//

#pragma once

#include "simplaylist/PanelCovers.h"
#include "simplaylist/PlaylistHost.h"
#include "simplaylist/QuitGate.h"

#include <SDK/foobar2000.h>

#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// What art::CoverView::track is to answer. None: there's no such place.
std::optional<art::CoverTrack> coverTrackAt(size_t playlist, size_t index, const QuitGate &gate);

// The tracks at these places of one of the host's lists.
metadb_handle_list handlesAt(const TrackList &tracks, const std::vector<IndexRange> &places);

JL_COMPONENT_END
