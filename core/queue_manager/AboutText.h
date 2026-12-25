#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(queue_manager)
constexpr const char* kComponentName = "Queue Manager";            // of the component, its panel and its preferences page
JL_COMPONENT_END

// A literal, since the component's About text is put together by the compiler.
#define JL_QUEUE_MANAGER_FEATURES                                      \
    "Features:\n"                                                      \
    "- View, play and remove queued tracks, updated live\n"            \
    "- Drag & drop reordering, several rows at once\n"                 \
    "- Drag tracks in from SimPlaylist\n"                              \
    "- Queue restored after restart\n"                                 \
    "- Stop After Queue in the Playback menu and right-click menu\n"   \
    "- Optional one-shot mode for Stop After Queue"
