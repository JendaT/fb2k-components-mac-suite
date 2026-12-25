#pragma once
#include "biography/ArtistImage.h"
#include "common/Json.h"
JL_COMPONENT_BEGIN(biography)
// What isn't an address, or has another type than it should, is left out.
std::vector<ArtistImage> audioDbImages(const Json& artist);        // one entry of "artists"
std::vector<ArtistImage> fanartTvImages(const Json& reply);
std::optional<ArtistImage> deezerImage(const Json& artist);        // one entry of "data"; nothing for the grey silhouette
JL_COMPONENT_END
