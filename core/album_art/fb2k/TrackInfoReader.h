#pragma once

#include <SDK/foobar2000.h>
#include "album_art/TrackInfo.h"

JL_COMPONENT_BEGIN(album_art)

// Only the first value of a field counts. Nothing without a track; one whose tags aren't known has its file alone.
std::optional<TrackInfo> trackInfoOf(const metadb_handle_ptr& track);

JL_COMPONENT_END
