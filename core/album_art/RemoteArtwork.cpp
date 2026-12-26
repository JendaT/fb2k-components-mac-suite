#include "album_art/RemoteArtwork.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

const char* remoteTypeName(RemoteType type) {
    switch (type) {
        case RemoteType::Front:   return "Front";
        case RemoteType::Back:    return "Back";
        case RemoteType::Disc:    return "Disc";
        case RemoteType::Icon:    return "Icon";
        case RemoteType::Artist:  return "Artist";
        case RemoteType::Booklet: return "Booklet";
        case RemoteType::Other:   return "Other";
    }
    return "Other";
}

const char* remoteTypeDisplayName(RemoteType type) {
    switch (type) {
        case RemoteType::Front: return "Front Cover";
        case RemoteType::Back:  return "Back Cover";
        default:                return remoteTypeName(type);
    }
}

const char* remoteTypeFileName(RemoteType type) {
    switch (type) {
        case RemoteType::Front:   return "front";
        case RemoteType::Back:    return "back";
        case RemoteType::Disc:    return "disc";
        case RemoteType::Icon:    return "icon";
        case RemoteType::Artist:  return "artist";
        case RemoteType::Booklet: return "booklet";
        case RemoteType::Other:   return "artwork";
    }
    return "artwork";
}

std::string RemoteArtwork::resolutionText() const {
    if (resolution.w == 0 && resolution.h == 0) return "Unknown";
    return num::fixed(resolution.w, 0) + "x" + num::fixed(resolution.h, 0);
}

std::string RemoteArtwork::typeText() const {
    const std::string base = remoteTypeDisplayName(type);
    return variants.empty() ? base : base + " (" + text::join(variants, ", ") + ")";
}

bool RemoteArtwork::operator==(const RemoteArtwork& other) const {
    if (imageHash && other.imageHash) return *imageHash == *other.imageHash;
    return fullUrl && other.fullUrl && *fullUrl == *other.fullUrl;
}

std::size_t shownAtFirst(const std::vector<RemoteArtwork>& results) {
    const auto n = std::ranges::count_if(results, [](const RemoteArtwork& a) { return a.match.level != MatchLevel::Wrong; });
    return n ? static_cast<std::size_t>(n) : results.size();
}

JL_COMPONENT_END
