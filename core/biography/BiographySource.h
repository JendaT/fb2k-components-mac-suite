#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// Where a text or an image comes from. The numbers are in the database.
enum class BiographySource : std::int32_t { Unknown = 0, LastFm = 1, Wikipedia = 2, AudioDb = 3, FanartTv = 4, Deezer = 5, Cache = 6, WikimediaCommons = 7,
                                            MusicBrainz = 8 };
JL_COMPONENT_END
