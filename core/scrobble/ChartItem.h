//
//  ChartItem.h
//  foo_jl_scrobble_mac
//
//  One album, artist or track of a Last.fm chart
//

#pragma once

#include "common/Json.h"

JL_COMPONENT_BEGIN(scrobble)

enum class ChartKind { Albums, Artists, Tracks };

struct ChartItem {
    std::string name;
    std::string artist;
    std::int64_t playcount = 0;
    std::int64_t rank = 0;
    std::string imageUrl;                           // as Last.fm wrote it; empty: none
    std::string pageUrl;                            // the same
    std::optional<std::string> musicBrainzId;
    std::optional<std::string> albumName;           // for tracks: the album this track belongs to
};

/// An entry of user.getTopAlbums, getTopArtists or getTopTracks; nothing without a name
std::optional<ChartItem> chartItemFrom(const Json& entry);

/// The largest of an "image" list (extralarge > large > medium > small), or "".
/// Also "" if that one is Last.fm's placeholder for artists.
std::string bestImageUrl(const Json* images);

JL_COMPONENT_END
