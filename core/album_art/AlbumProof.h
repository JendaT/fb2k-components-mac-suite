#pragma once

#include "album_art/ArtworkSource.h"

JL_COMPONENT_BEGIN(album_art)

// Compares what a source has found with the album, first by the names, then by the track lists of the likeliest albums among it.
// Main thread. done: once, maybe inside the call, with the same artwork, matched; the error is that of the first track list
// that failed, also if another one was compared. Not at all
// after the source's cancel, and the source must live until one of the two.
inline constexpr std::size_t kMostFinalists = 2;                   // whose track lists are asked for
void proveAlbum(ArtworkSource& source, AlbumFacts album, std::vector<RemoteArtwork> artwork,
                std::function<void(std::vector<RemoteArtwork> artwork, std::optional<SourceError> error)> done);

// Only by the names.
void matchArtwork(const AlbumFacts& album, std::vector<RemoteArtwork>& artwork);

JL_COMPONENT_END
