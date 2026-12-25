#pragma once

#include "album_art/ArtworkSource.h"

JL_COMPONENT_BEGIN(album_art)

std::string deezerUrl(const TrackInfo& track);
std::vector<RemoteArtwork> deezerArtwork(std::string_view reply);

inline constexpr AlbumSearch kDeezer{"deezer", "Deezer", deezerUrl, deezerArtwork};

JL_COMPONENT_END
