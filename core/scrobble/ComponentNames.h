//
//  ComponentNames.h
//  foo_jl_scrobble_mac
//
//  What this component is known by: its file, its layout element, its
//  preferences page and their GUIDs. Macros where shared/component_info.h and
//  the About text, which the compiler puts together, need them.
//

#pragma once

#include "common/Codec.h"

#define JL_COMPONENT_FILE "foo_jl_scrobble"
// Of the component, its layout element and its preferences page
#define JL_COMPONENT_TITLE "Last.fm Scrobbler"
#define JL_LAYOUT_NAME "lastfm_scrobbler"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "Last.fm Scrobbler", "lastfm-scrobbler", "foo_jl_scrobble", \
    "jl_scrobble", "scrobbler"
#define JL_LAYOUT_PARAMETERS ""
#define JL_PREFERENCES_PATH "Tools > " JL_COMPONENT_TITLE
#define JL_COMPONENT_SUMMARY "Scrobbles to Last.fm and other services, and shows your Last.fm stats in a layout widget."
#define JL_COMPONENT_FEATURES \
    "Features:\n" \
    "- Automatic scrobbling after 50% or 4 minutes played\n" \
    "- Now Playing notifications\n" \
    "- Last.fm, Libre.fm, ListenBrainz, Rocksky, teal.fm, Maloja, Koito, Pleroma and compatible servers\n" \
    "- Browser-based Last.fm authentication\n" \
    "- Offline queue with automatic retry\n" \
    "- Scrobble queue viewer in preferences\n" \
    "- Stats widget: top albums, artists and tracks\n" \
    "- Recent tracks view with live Now Playing\n" \
    "- Grid or bubble styles, glass or custom background\n" \
    "- Listening streak and daily scrobble count\n\n" \
    "Based on foo_scrobble for Windows by gix."

JL_COMPONENT_BEGIN(scrobble)

// {9C3E5B2A-1D4F-6E8A-BCDE-23456789ABCD}. The Mac's saved layouts have it: for the Mac's element only.
inline constexpr Uuid kElementId{{0x9C, 0x3E, 0x5B, 0x2A, 0x1D, 0x4F, 0x6E, 0x8A, 0xBC, 0xDE, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD}};
// {7A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D}
inline constexpr Uuid kPreferencesId{{0x7A, 0x1B, 0x2C, 0x3D, 0x4E, 0x5F, 0x6A, 0x7B, 0x8C, 0x9D, 0x0E, 0x1F, 0x2A, 0x3B, 0x4C, 0x5D}};

JL_COMPONENT_END
