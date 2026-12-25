//
//  URLUtils.cpp
//

#include "tidal/URLUtils.h"

#include "common/Text.h"
#include "common/Url.h"
#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <unordered_set>

JL_COMPONENT_BEGIN(tidal)

static bool isDigit(char c) { return c >= '0' && c <= '9'; }
static bool isHexDigit(char c) { return isDigit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); }

// Extracted IDs are spliced verbatim into authenticated API URL paths, so
// validate them at the parse boundary. The path of a URL is percent-decoded,
// meaning a crafted entry like "tidal://track/1%2F..%2Fusers" arrives here with
// a literal "/" in the ID — accepting it would let a playlist entry redirect
// an authenticated request to an attacker-chosen path/query.
static bool isValidContentId(ContentType type, std::string_view id) {
    if (id.empty()) return false;
    // Numeric IDs only; for playlists a UUID's hex digits and dashes
    return std::ranges::all_of(id, [type](char c) {
        return type == ContentType::Playlist ? isHexDigit(c) || c == '-' : isDigit(c);
    });
}

static ContentType contentType(std::string_view name) {
    const std::string lower = text::lower(name);
    if (lower == "track") return ContentType::Track;
    if (lower == "album") return ContentType::Album;
    if (lower == "playlist") return ContentType::Playlist;
    if (lower == "artist") return ContentType::Artist;
    return ContentType::Unknown;
}

static std::optional<std::string> decodedPath(const url::Parts &parts) {
    std::optional<std::string> path = url::decode(parts.path);
    if (path && path->size() > 1 && path->back() == '/') path->pop_back();
    return path;
}

static std::string decodedHost(const url::Parts &parts) {
    return text::lower(url::decode(parts.host).value_or(""));
}

// Read the "q=" pin off a tidal:// entry. Anything that is not one of the five
// exact quality tokens is ignored rather than rejected: a malformed pin should
// cost the entry its pin, not its playability, and the token never reaches an
// API request unless it matched the allowlist.
static std::optional<Quality> pinnedQuality(const url::Parts &parts) {
    for (const auto &[name, value] : url::parseQuery(parts.query)) {
        if (name != "q") continue;
        const std::optional<Quality> quality = value ? qualityFromName(*value) : std::nullopt;
        if (!quality) logDebug("parseURL: ignoring unrecognized q= value");
        return quality;
    }
    return std::nullopt;
}

std::optional<TidalUrl> parseUrl(std::string_view url) {
    url = url.substr(0, url.find('\0'));
    if (url.empty()) {
        logDebug("parseURL: empty URL");
        return std::nullopt;
    }

    TidalUrl result;
    result.originalUrl = url;

    const std::optional<url::Parts> parts = url::splitLikeNSURL(withoutByteOrderMark(url));
    if (!parts) {
        logDebug("parseURL: NSURL creation failed for: " + std::string(url));
        return std::nullopt;
    }

    const std::string scheme = text::lower(parts->scheme);
    const std::string host = decodedHost(*parts);
    const std::optional<std::string> path = decodedPath(*parts);

    // parseUrl runs per playlist item in hot paths; skip the eager
    // formatting unless debug logging is actually enabled.
    if (isDebugLoggingCached()) {
        logDebug("parseURL: scheme=" + (scheme.empty() ? "(nil)" : scheme) + ", host=" + (host.empty() ? "(nil)" : host) +
                 ", path=" + path.value_or("(nil)"));
    }

    if (scheme == "tidal") {
        // tidal://track/123456
        // Host is the content type, path has the ID. A query is no part of the
        // path, so a "?q=" pin does not disturb ID extraction or its validation.
        result.type = contentType(host);
        if (path && path->size() > 1) result.id = path->substr(1);
        result.quality = pinnedQuality(*parts);
    } else if (scheme == "https" && host.ends_with("tidal.com")) {
        // https://tidal.com or https://listen.tidal.com
        // Path format: /browse/track/123456 or /track/123456
        std::vector<std::string_view> names;
        if (path) names = splitText(*path, "/");
        // Without a path there are no names, and one less than none is a count that is never reached.
        for (std::size_t i = 0; i < names.size() - 1; ++i) {
            const ContentType type = contentType(i < names.size() ? names[i] : std::string_view());
            if (type == ContentType::Unknown) continue;
            result.type = type;
            result.id = names[i + 1];
            break;
        }
    }

    result.id = result.id.substr(0, result.id.find('\0'));
    if (!result.isValid()) return std::nullopt;
    if (!isValidContentId(result.type, result.id)) {
        logDebug("parseURL: rejected ID with invalid characters in: " + std::string(url));
        return std::nullopt;
    }
    return result;
}

std::string externalUrl(const TidalUrl &url) {
    std::string_view type;
    switch (url.type) {
        case ContentType::Track: type = "track"; break;
        case ContentType::Album: type = "album"; break;
        case ContentType::Playlist: type = "playlist"; break;
        case ContentType::Artist: type = "artist"; break;
        default: return url.originalUrl;
    }
    return "https://tidal.com/browse/" + std::string(type) + "/" + url.id;
}

std::string trackUrl(std::string_view trackId, std::optional<Quality> quality) {
    std::string url = "tidal://track/" + std::string(trackId);
    if (quality) url += "?q=" + std::string(qualityName(*quality));
    return url;
}

std::string trackShareUrl(std::string_view trackId) {
    TidalUrl url;
    url.type = ContentType::Track;
    url.id = trackId;
    return externalUrl(url);
}

std::vector<std::string> trackShareUrls(std::span<const std::string> paths) {
    std::vector<std::string> links;
    std::unordered_set<std::string> seen;
    for (const std::string &path : paths) {
        // Same test as isPlayableTrackUrl, without parsing twice.
        if (!isTidalUrl(path)) continue;
        const auto parsed = parseUrl(path);
        if (!parsed || parsed->type != ContentType::Track) continue;
        std::string link = externalUrl(*parsed);
        if (seen.insert(link).second) links.push_back(std::move(link));
    }
    return links;
}

bool isPlayableTrackUrl(std::string_view path) {
    if (!isTidalUrl(path)) return false;
    const auto parsed = parseUrl(path);
    return parsed && parsed->type == ContentType::Track;
}

bool isTidalUrl(std::string_view path) {
    path = path.substr(0, path.find('\0'));
    if (path.starts_with("tidal://")) return true;
    if (!path.starts_with("https://")) return false;

    const auto parts = url::splitLikeNSURL(path);
    if (!parts) return false;
    // The user-facing hosts. Not CDN URLs such as lgf.audio.tidal.com.
    const std::string host = decodedHost(*parts);
    return host == "tidal.com" || host == "www.tidal.com" || host == "listen.tidal.com";
}

bool mayBeTidalUrl(std::string_view text) {
    const std::string_view head = text::prefixUtf16(withoutByteOrderMark(text), 8);
    return beginsWith(head, "tidal:", text::FoldCase) || beginsWith(head, "https:", text::FoldCase);
}

std::optional<std::vector<std::string>> urlPathParts(std::string_view url) {
    const auto parts = url::splitLikeNSURL(url);
    const auto path = parts ? decodedPath(*parts) : std::nullopt;
    if (!path) return std::nullopt;
    const auto names = splitText(*path, "/");
    return std::vector<std::string>(names.begin(), names.end());
}

std::string loggedHost(std::string_view url) {
    const auto parts = url::splitLikeNSURL(url);
    const auto host = parts ? url::decode(parts->host) : std::nullopt;
    return host && !host->empty() ? *host : "?";
}

std::string loggedFileName(std::string_view url) {
    auto names = urlPathParts(url).value_or(std::vector<std::string>());
    std::erase(names, "");
    return names.empty() ? "?" : names.back();
}

JL_COMPONENT_END
