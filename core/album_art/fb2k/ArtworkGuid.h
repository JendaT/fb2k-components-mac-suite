#pragma once

#include <SDK/foobar2000.h>
#include "album_art/ArtworkType.h"

JL_COMPONENT_BEGIN(album_art)

GUID artworkGuid(ArtworkType type);
ArtworkType artworkTypeOf(const GUID& guid);

JL_COMPONENT_END
