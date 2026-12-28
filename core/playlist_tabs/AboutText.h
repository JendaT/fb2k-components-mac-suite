#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(playlist_tabs)
constexpr const char* kComponentName = "Playlist Tabs";             // of the component and its panel
JL_COMPONENT_END

// A literal, since the component's About text is put together by the compiler.
#define JL_PLAYLIST_TABS_FEATURES                                      \
    "Features:\n"                                                      \
    "- One tab per playlist, the active one marked, updated live\n"    \
    "- Click to switch, double-click to rename\n"                      \
    "- New, rename, delete and restore from the right-click menu\n"    \
    "- Drag tabs to reorder the playlists\n"                           \
    "- Drop tracks and files on a tab to add them\n"                   \
    "- Scrolls sideways when the tabs don't fit"
