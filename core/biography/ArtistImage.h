#pragma once
#include "biography/BiographySource.h"
#include "biography/Credit.h"
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(biography)
// The numbers are in the saved galleries.
enum class ArtistImageType : std::int32_t { Background = 0, Thumbnail = 1, Logo = 2, Banner = 3 };

inline bool isPhoto(ArtistImageType type) { return type == ArtistImageType::Background || type == ArtistImageType::Thumbnail; }   // else a logo or a banner

struct ArtistImage {
    std::string url;                                               // as NSURL's absoluteString; an image is the same if this is
    std::optional<std::string> thumbnailUrl;
    ArtistImageType type = ArtistImageType::Background;
    BiographySource source = BiographySource::Unknown;
    std::int64_t likes = 0;                                        // only Fanart.tv counts them
    Size originalSize;                                             // 0 if the service doesn't say
    Credit credit{};
    const std::string& bestThumbnailUrl() const { return thumbnailUrl ? *thumbnailUrl : url; }
    bool operator==(const ArtistImage&) const = default;
};
// The same for the picture at any width, to remember it by: "commons:" and the file's title, or the address without its query.
std::string pictureId(const ArtistImage& image);
JL_COMPONENT_END
