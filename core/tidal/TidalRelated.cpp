//
//  TidalRelated.cpp
//

#include "tidal/TidalRelated.h"

#include "tidal/URLUtils.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

static constexpr std::string_view kRadioPrefix = "radio:track:";
static constexpr std::string_view kOfTrackPrefix = "of-track:";

static std::optional<std::string> numericIdAfter(std::string_view prefix, std::string_view id) {
    if (!id.starts_with(prefix) || !isNumericId(id.substr(prefix.size()))) return std::nullopt;
    return std::string(id.substr(prefix.size()));
}

bool isNumericId(std::string_view id) {
    return !id.empty() && std::ranges::all_of(id, [](char c) { return c >= '0' && c <= '9'; });
}

std::string radioId(std::string_view trackId) { return std::string(kRadioPrefix) + std::string(trackId); }

std::optional<std::string> trackIdOfRadioId(std::string_view id) { return numericIdAfter(kRadioPrefix, id); }

std::string ofTrackId(std::string_view trackId) { return std::string(kOfTrackPrefix) + std::string(trackId); }

bool isOfTrackId(std::string_view id) { return id.starts_with(kOfTrackPrefix); }

std::optional<std::string> trackIdOfOfTrackId(std::string_view id) { return numericIdAfter(kOfTrackPrefix, id); }

std::optional<RelatedRef> relatedRef(ts_relation relation, std::string_view location,
                                     const std::function<Shared<Track>(const std::string &trackId)> &knownTrack) {
    // parseUrl takes tidal.com links too; those are no track of this source.
    if (!location.starts_with("tidal://")) return std::nullopt;
    const auto parsed = parseUrl(location);
    if (!parsed || parsed->type != ContentType::Track) return std::nullopt;

    if (relation == ts_relation_radio) return RelatedRef{ts_kind_mix, radioId(parsed->id)};
    if (relation != ts_relation_album && relation != ts_relation_artist) return std::nullopt;

    const bool isAlbum = relation == ts_relation_album;
    const Shared<Track> track = knownTrack(parsed->id);
    const std::string id = track ? (isAlbum ? track->albumId : track->artistId).value_or("") : std::string();
    return RelatedRef{isAlbum ? ts_kind_album : ts_kind_artist, isNumericId(id) ? id : ofTrackId(parsed->id)};
}

JL_COMPONENT_END
