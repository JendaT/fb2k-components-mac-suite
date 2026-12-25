#pragma once
#include "biography/BiographySource.h"
#include "common/DateTime.h"
JL_COMPONENT_BEGIN(biography)
// The numbers are in the database.
enum class BiographyImageType : std::int32_t { Thumb = 0, Background = 1, Logo = 2, Banner = 3 };

struct SimilarArtist {
    std::string name;
    std::optional<std::string> thumbnailUrl, mbid;
    bool operator==(const SimilarArtist&) const = default;
};

// What is known of an artist. A text that a source left out isn't the same as an empty one: the database keeps the difference.
struct Biography {
    std::string artistName;
    std::optional<std::string> mbid, biography, summary, language, imageUrl, genre, country;
    BiographySource source = BiographySource::Unknown, imageSource = BiographySource::Unknown;
    BiographyImageType imageType = BiographyImageType::Thumb;
    std::optional<std::vector<std::string>> tags;
    std::optional<std::vector<SimilarArtist>> similar;
    std::int64_t listeners = 0, playcount = 0;                     // Last.fm's
    WallTime fetchedAt{};
    bool fromCache = false;
    bool stale = false;                                            // too old, but better than nothing

    bool hasBiography() const { return (biography && !biography->empty()) || (summary && !summary->empty()); }
};
JL_COMPONENT_END
