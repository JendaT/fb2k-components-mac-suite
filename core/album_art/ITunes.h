#pragma once

#include "album_art/ArtworkSource.h"

JL_COMPONENT_BEGIN(album_art)

std::string iTunesUrl(const TrackInfo& track);
std::vector<RemoteArtwork> iTunesArtwork(std::string_view reply);

inline constexpr AlbumSearch kITunes{"itunes", "iTunes", iTunesUrl, iTunesArtwork};

JL_COMPONENT_END
