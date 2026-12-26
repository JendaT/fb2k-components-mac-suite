#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(album_art)

// The kinds of picture a file can hold, in the order of the SDK's album_art_ids. The numbers are menu tags and the
// order of a slideshow.
enum class ArtworkType : int { Front = 0, Back = 1, Disc = 2, Icon = 3, Artist = 4, Count = 5 };

const char* artworkTypeName(ArtworkType type);

// The layout's type=, without ASCII case: front, back, disc, icon, artist and a few longer names. Anything else is Front.
ArtworkType parseArtworkType(std::string_view s);

// Classic's arrows: the type before (by < 0) or after the current one, around the ends. If the track hasn't got the current
// one, the last or the first. Nothing if it has none.
std::optional<int> typeBeside(const std::vector<int>& available, int current, int by);

JL_COMPONENT_END
