#pragma once
#include <SDK/foobar2000.h>
#include "common/Base.h"
JL_COMPONENT_BEGIN(cloud_streamer)
// Main thread. Puts the location at the end of the active playlist, or of the first if none is active, or of a new one, and
// plays it if asked to. foobar2000 makes the track in the background, so it comes later.
void addToActivePlaylist(const std::string& location, bool play);
JL_COMPONENT_END
