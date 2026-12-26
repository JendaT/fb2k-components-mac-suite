#include "album_art/TidalRows.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr std::string_view kImages = "https://resources.tidal.com/images/", kGivenSize = "/320x320.jpg";

int wholeNumber(std::string_view s) {
    const auto n = num::parseUInt(s);
    return n && *n > 0 && *n < 10000 ? static_cast<int>(*n) : 0;
}

// "1979 · 26 tracks", or only one of the two
void readDetail(std::string_view detail, AlbumClaim& claim) {
    constexpr std::string_view kDot = " \xC2\xB7 ";
    for (std::size_t from = 0; from <= detail.size();) {
        const std::size_t end = std::min(detail.find(kDot, from), detail.size());
        const std::string_view part = detail.substr(from, end - from);
        const std::size_t space = part.find(' ');
        if (space == part.npos) {
            if (part.size() == 4) claim.year = wholeNumber(part);
        } else if (const auto unit = part.substr(space + 1); unit == "tracks" || unit == "track") {
            claim.trackCount = wholeNumber(part.substr(0, space));
        }
        from = end + kDot.size();
    }
}

}  // namespace

std::optional<RemoteArtwork> tidalRowArtwork(const TidalRow& row) {
    if (!row.artwork.starts_with(kImages)) return std::nullopt;
    const auto given = url::cleanLikeNSURL(row.artwork);
    if (!given) return std::nullopt;
    RemoteArtwork artwork{.sourceId = "tidal", .sourceName = "TIDAL", .thumbnailUrl = given, .fullUrl = given, .resolution = {}, .imageHash = {}, .variants = {},
                          .claim = {.id = row.id, .artist = row.subtitle, .album = row.title}};
    readDetail(row.detail, artwork.claim);

    // The server has the picture in several sizes, by name. A link that isn't named that way is used as it is.
    std::string_view id = std::string_view(row.artwork).substr(kImages.size());
    if (!id.ends_with(kGivenSize)) return artwork;
    id.remove_suffix(kGivenSize.size());
    if (id.empty() || id.find_first_not_of("0123456789abcdefABCDEF/") != id.npos) return artwork;
    const auto sized = [&](const char* size) { return std::string(kImages) + std::string(id) + "/" + size + ".jpg"; };
    artwork.largerUrls = {sized("origin"), sized("1280x1280")};
    artwork.fullUrl = sized("640x640");
    artwork.resolution = {1280, 1280};                             // what nearly all have, as TIDAL doesn't say
    return artwork;
}

std::optional<SourceError> tidalFailure(jl_source_status status, std::string_view message) {
    const auto error = [&](ArtworkError code, const char* otherwise) { return SourceError{code, message.empty() ? otherwise : std::string(message)}; };
    switch (status) {
        case jl_source_ok:           return std::nullopt;
        case jl_source_signed_out:   return error(ArtworkError::SignedOut, "Signed out");
        case jl_source_offline:      return error(ArtworkError::NetworkUnavailable, "Offline");
        case jl_source_rate_limited: return error(ArtworkError::RateLimited, "Rate limited");
        case jl_source_timeout:      return error(ArtworkError::Timeout, "Timed out");
        default:                     return error(ArtworkError::ApiError, "Failed");
    }
}

TidalState tidalState(std::optional<jl_source_state> component, bool developerKeys) {
    if (!component) return developerKeys ? TidalState::DeveloperAccount : TidalState::NotInstalled;
    switch (*component) {
        case jl_state_signed_out: case jl_state_needs_setup: return TidalState::SignedOut;
        case jl_state_offline:                               return TidalState::Offline;
        default:                                             return TidalState::Ready;
    }
}

JL_COMPONENT_END
