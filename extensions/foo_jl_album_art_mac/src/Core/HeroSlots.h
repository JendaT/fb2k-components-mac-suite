//
//  HeroSlots.h
//  foo_jl_album_art_mac
//
//  album_art/HeroSettings.h's rules for a slot of ShellHostParams.h: the key a
//  panel's view is stored under, and the track it follows.
//
//  Tested by Tests/HeroSlotsTests.mm.
//

#pragma once

#include "ShellHostParams.h"
#include "album_art/HeroSettings.h"

#include <string>

namespace albumart_hero {

inline std::string viewKey(albumart_host::HostSlot slot) {
    return jl::album_art::viewKey(albumart_host::inShell(slot) ? albumart_host::contextName(slot) : "");
}

inline jl::album_art::TrackSource trackSourceFor(albumart_host::HostSlot slot, jl::album_art::ViewChoice view,
                                                 bool pageFollowsPlayback = jl::album_art::kPageFollowsPlayback) {
    return jl::album_art::trackSourceFor(slot == albumart_host::HostSlot::Page, view, pageFollowsPlayback);
}

}  // namespace albumart_hero
