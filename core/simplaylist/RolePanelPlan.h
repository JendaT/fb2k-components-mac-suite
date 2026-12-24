//
//  RolePanelPlan.h
//  foo_simplaylist_mac
//
//  What a role panel (jl_bind=role:browser or role:nowplaying, p7-design W14) shows and does, from what the controller
//  reads (UI/SimPlaylistController+Binding.mm): its band's state (Core/RoleBandText.h), and whether it asks the router to
//  make its playlist, ensure(role, PanelOpen), one hop later (K17: never from inside an open).
//
//  - Before the router has applied the mode (its start hop, a hop after on_init, D230) the panel waits, empty, with an
//    empty band: it doesn't know the mode yet. The router's event then comes (K4) and the panel asks again.
//  - Browsing off (mode 0): "Browsing is off" over an empty list, and nothing is made or read (D226, 3.12); while Browsing
//    isn't offered (D250) the band says "Browsing isn't available yet" instead, and every install is in this state.
//  - Browsing on with the role's playlist found: that playlist, under "Browser" or "Now Playing", and for Now Playing while
//    it is the playlist playing "Playing from" (W17, D224). [Save] while the playlist has tracks.
//  - Browsing on with none found and no owner ever recorded: the panel's open is a need (D211), so the router makes it;
//    the band waits for it.
//  - Browsing on with the owner recorded and gone: the user removed it, and a panel open doesn't make it again (D211,
//    section 9: playlists may load late, and a re-made one would be a duplicate). "Browser was removed" with [Create].
//
//  The router's own rule (jl_router::mayCreate) answers the same for PanelOpen; this says when the panel asks at all, so
//  that mode 0 asks nothing. Pure C++. Tested by Tests/RolePanelPlanTests.cpp.
//

#pragma once

#include "RoleBandText.h"
#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

enum class PanelRole { Browser, NowPlaying };

// Why a role panel asks the router for its playlist: its open (D211: only while no owner was ever recorded), or the band's
// [Create] (always). Integration/PlayRouterService.h maps it to the router's CreateWhy.
enum class RoleEnsure { PanelOpen, UserAsked };

// What the controller read, in this order, each only when the ones before ask for it.
struct RolePanelFacts {
    bool routerApplied = false;  // the router has applied the mode at least once (its start hop)
    bool browsingOn = false;     // mode 1, as the router last applied it; read once routerApplied
    bool found = false;          // the role's playlist resolved (the router's find); read only in mode 1
    bool ownerRecorded = false;  // the role's owner key holds a GUID; read only in mode 1 with none found
    // W17's, read only with the playlist found and on screen: it has tracks; and for a Now Playing panel, it is the
    // playlist playing (the playing item's place is in it, paused included).
    bool hasTracks = false;
    bool playingHere = false;
};

struct RolePanelPlan {
    RoleBandState band = RoleBandState::Waiting;
    bool ensurePanelOpen = false;  // ask the router for the role's playlist (ensure, PanelOpen), one hop later
    bool save = false;             // the band offers [Save] (W17): its playlist found, with tracks
};

inline RoleBandState roleBandFound(PanelRole role) {
    return role == PanelRole::Browser ? RoleBandState::Browser : RoleBandState::NowPlaying;
}

inline RoleBandState roleBandRemoved(PanelRole role) {
    return role == PanelRole::Browser ? RoleBandState::BrowserRemoved : RoleBandState::NowPlayingRemoved;
}

inline RolePanelPlan rolePanelPlan(PanelRole role, const RolePanelFacts &facts) {
    if (!facts.routerApplied) return RolePanelPlan{RoleBandState::Waiting, false};
    if (!facts.browsingOn) return RolePanelPlan{RoleBandState::BrowsingOff, false};
    if (facts.found) {
        const bool playing = role == PanelRole::NowPlaying && facts.playingHere;
        return RolePanelPlan{playing ? RoleBandState::PlayingFrom : roleBandFound(role), false, facts.hasTracks};
    }
    if (!facts.ownerRecorded) return RolePanelPlan{RoleBandState::Waiting, true};
    return RolePanelPlan{roleBandRemoved(role), false};
}

JL_COMPONENT_END
