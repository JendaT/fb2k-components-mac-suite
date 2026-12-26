#pragma once
#include "common/Base.h"

JL_COMPONENT_BEGIN(playback_controls)

// The file of the playing track's front cover, from foobar2000's own loader. Nothing if there is none, or it is still
// being loaded: PlayerUpdates tells when that has changed. All panels share one copy. Main thread.
SharedBytes playingCover();

JL_COMPONENT_END
