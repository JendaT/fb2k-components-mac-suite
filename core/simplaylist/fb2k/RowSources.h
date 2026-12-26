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

JL_COMPONENT_END
