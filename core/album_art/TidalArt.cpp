#include "album_art/TidalArt.h"
#include "common/Codec.h"
#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>
#include <cfloat>
#include <cmath>
#include <map>
#include <set>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr double kExpiryMargin = 60;                               // seconds
constexpr std::size_t kMaxAlbums = 5;
constexpr std::size_t kMaxTokenLength = 8192;

// It goes into a header, so nothing may be in it that isn't in a token.
bool isWellFormed(std::string_view token) {
    return !token.empty() && token.size() <= kMaxTokenLength && std::ranges::all_of(token, [](char c) {
        return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || std::string_view("-._~+/=").find(c) != std::string_view::npos;
    });
}

bool isOfType(const Json& resource, std::string_view type) {
    return textIn(resource, "type") == type;
}

double numberIn(const Json& object, std::string_view key) {
    const Json* value = object.find(key);
    return value ? value->numberAsDouble().value_or(0) : 0;
}

const Json& memberOf(const Json& object, std::string_view key) {
    static const Json none;
    const Json* value = object.find(key);
    return value ? *value : none;
}

std::optional<RemoteArtwork> artworkOf(const Json& resource, std::set<std::string>& seen) {
    struct File { std::optional<std::string> link; Size size; };
    File best, thumbnail;
    double bestArea = -1, thumbnailDistance = DBL_MAX;
    for (const Json& file : arrayIn(memberOf(resource, "attributes"), "files")) {
        const auto link = textIn(file, "href");
        if (!link) continue;
        const Json& meta = memberOf(file, "meta");
        const File given{link, {numberIn(meta, "width"), numberIn(meta, "height")}};
        if (const double area = given.size.w * given.size.h; area > bestArea) {
            bestArea = area;
            best = given;
        }
        if (const double distance = std::fabs(given.size.w - 500); distance < thumbnailDistance) {
            thumbnailDistance = distance;
            thumbnail = given;
        }
    }
    if (!best.link || !seen.insert(*best.link).second) return std::nullopt;
    const auto full = url::cleanLikeNSURL(*best.link);
    if (!full) return std::nullopt;
    const auto thumbnailUrl = thumbnail.link ? url::cleanLikeNSURL(*thumbnail.link) : std::nullopt;
    return RemoteArtwork{.sourceId = "tidal", .sourceName = "TIDAL", .thumbnailUrl = thumbnailUrl ? thumbnailUrl : full, .fullUrl = full,
                         .resolution = best.size, .imageHash = {}, .variants = {}};
}

HttpRequest apiRequest(std::string url, const std::string& token) {
    HttpRequest request;
    request.url = std::move(url);
    request.headers = {{"Authorization", "Bearer " + token}, {"Accept", "application/vnd.api+json"}};
    return request;
}

}  // namespace

std::optional<TidalToken> tidalToken(std::string_view reply) {
    const Json json = jsonObject(reply);
    const auto token = textIn(json, "access_token");
    if (!token || !isWellFormed(*token)) return std::nullopt;
    return TidalToken{*token, memberOf(json, "expires_in").numberAsDouble().value_or(300)};
}

std::vector<std::string> tidalAlbumIds(std::string_view reply) {
    std::vector<std::string> ids;
    const auto collect = [&ids](const Json::Array& resources) {
        for (const Json& resource : resources) {
            const auto id = textIn(resource, "id");
            if (id && isOfType(resource, "albums") && ids.size() < kMaxAlbums && std::ranges::find(ids, *id) == ids.end()) ids.push_back(*id);
        }
    };
    const Json json = jsonObject(reply);
    collect(arrayIn(memberOf(memberOf(memberOf(json, "data"), "relationships"), "albums"), "data"));   // in the order of relevance
    collect(arrayIn(json, "included"));
    return ids;
}

std::vector<RemoteArtwork> tidalArtwork(std::string_view reply) {
    std::vector<RemoteArtwork> out;
    const Json json = jsonObject(reply);
    std::map<std::string, const Json*> artworks;                   // of equal ids the last
    for (const Json& resource : arrayIn(json, "included")) {
        const auto id = textOf(memberOf(resource, "id"));
        if (id && isOfType(resource, "artworks")) artworks[*id] = &resource;
    }
    std::set<std::string> seen;
    for (const Json& album : arrayIn(json, "data")) {
        const Json& refs = memberOf(memberOf(memberOf(album, "relationships"), "coverArt"), "data");   // one, or a list
        const auto add = [&](const Json& ref) {
            const auto id = textOf(memberOf(ref, "id"));
            const auto found = id ? artworks.find(*id) : artworks.end();
            if (found == artworks.end()) return;
            if (auto artwork = artworkOf(*found->second, seen)) out.push_back(std::move(*artwork));
        };
        if (const Json::Array* list = refs.asArray()) for (const Json& ref : *list) add(ref);
        else add(refs);
    }
    return out;
}

std::string tidalSearchUrl(const TrackInfo& track, std::string_view country) {
    return "https://openapi.tidal.com/v2/searchResults/" + url::encode(track.albumArtist + " " + track.album, url::Allowed::Unreserved, "-._~") + "?" +
           url::composeQuery({{"countryCode", std::string(country)}, {"include", "albums"}});
}

std::string tidalAlbumsUrl(std::span<const std::string> albumIds, std::string_view country) {
    return "https://openapi.tidal.com/v2/albums?" +
           url::composeQuery({{"countryCode", std::string(country)}, {"filter[id]", text::join(albumIds, ",")}, {"include", "coverArt"}});
}

bool TidalArt::configured() const {
    const TidalCredentials c = credentials_();
    return !c.clientId.empty() && !c.clientSecret.empty();
}

void TidalArt::search(const TrackInfo& track, Done done) {
    renew();
    if (!configured()) {
        done({}, SourceError{ArtworkError::ApiError, "TIDAL credentials not configured"});
        return;
    }
    if (!track.searchable()) {
        done({}, missingNames());
        return;
    }
    obtainToken([this, self = shared_from_this(), track, done = std::move(done)](const std::string& token, const std::optional<SourceError>& error) {
        if (cancelled()) return;
        if (token.empty()) done({}, error);
        else searchAlbums(track, token, done);
    });
}

void TidalArt::cancel() {
    HttpSource::cancel();
    tokenRequest_.cancel();
}

void TidalArt::obtainToken(TokenDone done) {
    if (!token_.empty() && expiresAt_ - unixSeconds(clock_->wall()) > kExpiryMargin) {
        executor_->postMain([this, self = shared_from_this(), done = std::move(done)] { done(std::string(token_), std::nullopt); });
        return;
    }
    const TidalCredentials c = credentials_();
    const std::string pair = c.clientId + ":" + c.clientSecret;
    constexpr std::string_view body = "grant_type=client_credentials";
    HttpRequest request;
    request.method = "POST";
    request.url = "https://auth.tidal.com/v1/oauth2/token";
    request.headers = {{"Content-Type", "application/x-www-form-urlencoded"},
                       {"Authorization", "Basic " + base64({reinterpret_cast<const std::uint8_t*>(pair.data()), pair.size()})}};
    request.body.assign(body.begin(), body.end());
    send(std::move(request), tokenRequest_, [this, done = std::move(done)](const SourceReply& reply) {
        if (reply.error) {
            done({}, reply.error);
            return;
        }
        if (reply.status != 200) {
            done({}, SourceError{ArtworkError::ApiError, "TIDAL auth error: " + std::to_string(reply.status)});
            return;
        }
        const auto token = tidalToken(reply.text());
        if (!token) {
            done({}, SourceError{ArtworkError::ApiError, "TIDAL auth: invalid token response"});
            return;
        }
        token_ = token->text;
        expiresAt_ = unixSeconds(clock_->wall()) + token->expiresIn;
        done(token->text, std::nullopt);
    });
}

void TidalArt::searchAlbums(const TrackInfo& track, const std::string& token, Done done) {
    send(apiRequest(tidalSearchUrl(track, country()), token), [this, token, done = std::move(done)](const SourceReply& reply) {
        if (const auto error = failure(reply)) {
            done({}, error);
            return;
        }
        const std::vector<std::string> ids = tidalAlbumIds(reply.text());
        if (ids.empty()) done({}, std::nullopt);
        else fetchCovers(ids, token, done);
    });
}

void TidalArt::fetchCovers(std::span<const std::string> albumIds, const std::string& token, Done done) {
    send(apiRequest(tidalAlbumsUrl(albumIds, country()), token), [this, done = std::move(done)](const SourceReply& reply) {
        if (const auto error = failure(reply)) done({}, error);
        else done(tidalArtwork(reply.text()), std::nullopt);
    });
}

// After a 401 the next search asks for a new token; this one isn't tried again.
std::optional<SourceError> TidalArt::failure(const SourceReply& reply) {
    if (reply.error) return reply.error;
    if (reply.status == 200) return std::nullopt;
    if (reply.status == 401) token_.clear();
    if (reply.status == 429) return SourceError{ArtworkError::RateLimited, "Rate limited by TIDAL"};
    return SourceError{ArtworkError::ApiError, "TIDAL error: " + std::to_string(reply.status)};
}

std::string TidalArt::country() const {
    const std::string region = region_();
    return text::utf16Length(region) == 2 ? text::upper(region) : "US";
}

JL_COMPONENT_END
