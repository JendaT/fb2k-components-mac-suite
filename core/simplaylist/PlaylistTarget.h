//
//  PlaylistTarget.h
//  foo_simplaylist_mac
//
//  The playlist a bound panel shows, whichever one is active (p7-design 3.1, D205). A panel without one follows the
//  active playlist, which is today's code path: PlaylistViewportSession::target() is then the host's activePlaylist(),
//  and PlaylistCommands with a nil target read the active playlist as they always have. A layout's jl_bind gives a panel
//  one (W5). tests/PlaylistViewportSessionTests.cpp has a fake.
//
//  No SDK here. Main thread only.
//

#pragma once

#include "PlaylistRef.h"
#include "common/Base.h"

#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

class PlaylistTarget {
public:
    virtual ~PlaylistTarget() = default;
    // The playlist this panel shows now; nullopt = none (gone, not found, Browsing off). Main thread.
    virtual std::optional<PlaylistRef> resolve() = 0;
};

JL_COMPONENT_END
