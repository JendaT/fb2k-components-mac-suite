#pragma once

//
// Names this component is known by: the About text and the layout element's
// match_name read them from here.
//

#include "../../../../shared/version.h"

#define JL_COMPONENT_FILE "foo_jl_playlist_tabs"
#define JL_COMPONENT_VERSION PLAYLIST_TABS_VERSION
#define JL_LAYOUT_NAME "playlist-tabs"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "playlist_tabs", "Playlist Tabs", "foo_jl_playlist_tabs", \
    "jl_playlist_tabs"
#define JL_LAYOUT_PARAMETERS ""
#define JL_PREFERENCES_PATH "none"

#include "../../../../shared/component_info.h"
