#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(album_art)

// The longer side, at most, that the Hero decodes an image at: once for the cover, and the start image again for its
// palette and backdrop. A smaller image keeps its own size.
inline constexpr int kHeroDisplayPixels = 2048;
inline constexpr int kHeroThumbPixels = 256;

JL_COMPONENT_END
