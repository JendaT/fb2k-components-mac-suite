//
//  ComponentNames.h
//  foo_simplaylist_mac
//
//  Names this component is known by: its file, its layout element and that element's GUID. Macros, as shared/component_info.h
//  and the About text need them so.
//

#pragma once

#include "common/Codec.h"

#define JL_COMPONENT_FILE "foo_jl_simplaylist"
#define JL_LAYOUT_NAME "simplaylist"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "SimPlaylist", "sim_playlist", "Simple Playlist", \
    "foo_simplaylist", "foo_jl_simplaylist", "jl_simplaylist"
#define JL_LAYOUT_PARAMETERS ""

JL_COMPONENT_BEGIN(simplaylist)

// The layout element's GUID, {8FE5C4B4-619D-4D89-8567-1D96C32E2162}. Saved layouts have it.
inline constexpr Uuid kElementId{{0x8F, 0xE5, 0xC4, 0xB4, 0x61, 0x9D, 0x4D, 0x89, 0x85, 0x67, 0x1D, 0x96, 0xC3, 0x2E, 0x21, 0x62}};

// It as the writer a drag's entity list names (shared/jl_pasteboard.h's src, p7-design 3.10): upper case with no braces.
inline std::string componentGuidText() {
    return kElementId.text(true);
}

JL_COMPONENT_END
