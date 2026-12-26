#pragma once

#include "album_art/ArtworkSource.h"

JL_COMPONENT_BEGIN(album_art)

std::string deezerUrl(const TrackInfo& track);
// Without the fields, which find nothing by some artists: Björk, U2 and most Czech ones.
std::string deezerWiderUrl(const TrackInfo& track);
std::vector<RemoteArtwork> deezerArtwork(std::string_view reply);
std::string deezerTracksUrl(std::string_view albumId);
TrackPage deezerTracks(std::string_view reply);
std::optional<SourceError> deezerRefusal(std::string_view reply);

inline constexpr AlbumSearch kDeezer{"deezer", "Deezer", deezerUrl, deezerArtwork, deezerTracksUrl, deezerTracks, deezerRefusal, deezerWiderUrl};

JL_COMPONENT_END
