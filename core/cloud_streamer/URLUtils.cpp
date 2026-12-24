//
//  URLUtils.cpp
//  cloud_streamer
//
//  URL type detection and conversion utilities
//

#include "cloud_streamer/URLUtils.h"
#include "common/Url.h"
#include <algorithm>
#include <cstring>
#include <iterator>
#include <sstream>
#include <vector>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

constexpr const char* kYouTubeShortHost = "youtu.be";

bool isYouTubeHost(const std::string& host) {
    static const char* const hosts[] = {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com",
                                        kYouTubeShortHost, "youtube-nocookie.com", "www.youtube-nocookie.com"};
    return std::any_of(std::begin(hosts), std::end(hosts), [&](const char* known) { return host == known; });
}

// Eleven of A-Z a-z 0-9 - _. Nothing else gets into a location or to yt-dlp.
bool isYouTubeVideoId(const std::string& id) {
    if (id == "videoseries" || id == "live_stream") return false;  // embed pages of that length
    return id.size() == 11 && std::all_of(id.begin(), id.end(), [](unsigned char c) {
        return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
    });
}

// An address ends at a NUL byte, and so does each part of one.
std::string untilNul(std::string_view text) {
    return std::string(text.substr(0, text.find('\0')));
}

} // anonymous namespace

ParsedCloudURL URLUtils::parseURL(const std::string& url) {
    ParsedCloudURL result;
    result.originalURL = url;

    if (url.empty()) {
        return result;
    }

    // Check for internal scheme first
    if (url.find(kMixcloudScheme) == 0) {
        result.service = CloudService::Mixcloud;
        std::string path = url.substr(std::strlen(kMixcloudScheme));

        // Decode URL-encoded characters (e.g., %C5%AF -> ů)
        path = decodeURLComponent(path);

        // Handle malformed URLs like mixcloud://www.mixcloud.com/user/track
        // Strip the host if accidentally included
        if (path.find("www.mixcloud.com/") == 0) {
            path = path.substr(std::strlen("www.mixcloud.com/"));
        } else if (path.find("mixcloud.com/") == 0) {
            path = path.substr(std::strlen("mixcloud.com/"));
        }

        ParsedCloudURL parsed = parseMixcloudURL(path);
        parsed.service = CloudService::Mixcloud;
        parsed.originalURL = url;
        // Rebuild correct internal URL
        if (!parsed.username.empty() && !parsed.slug.empty()) {
            parsed.internalURL = std::string(kMixcloudScheme) + parsed.username + "/" + parsed.slug;
        } else {
            parsed.internalURL = url;
        }
        return parsed;
    }

    if (url.find(kSoundCloudScheme) == 0) {
        result.service = CloudService::SoundCloud;
        std::string path = url.substr(std::strlen(kSoundCloudScheme));

        // Decode URL-encoded characters
        path = decodeURLComponent(path);

        // Handle malformed URLs like soundcloud://soundcloud.com/user/track
        if (path.find("www.soundcloud.com/") == 0) {
            path = path.substr(std::strlen("www.soundcloud.com/"));
        } else if (path.find("soundcloud.com/") == 0) {
            path = path.substr(std::strlen("soundcloud.com/"));
        }

        ParsedCloudURL parsed = parseSoundCloudURL(path);
        parsed.service = CloudService::SoundCloud;
        parsed.originalURL = url;
        // Rebuild correct internal URL
        if (!parsed.username.empty() && !parsed.slug.empty()) {
            parsed.internalURL = std::string(kSoundCloudScheme) + parsed.username + "/" + parsed.slug;
        } else {
            parsed.internalURL = url;
        }
        return parsed;
    }

    if (url.find(kYouTubeScheme) == 0) {
        ParsedCloudURL parsed = parseYouTubeURL(kYouTubeShortHost, url.substr(std::strlen(kYouTubeScheme)), "");
        parsed.originalURL = url;
        parsed.internalURL = url;
        return parsed;
    }

    // Try to parse as web URL
    std::string host = extractHost(url);
    std::string path = extractPath(url);

    if (host == kMixcloudHost || host == kMixcloudWWWHost) {
        ParsedCloudURL parsed = parseMixcloudURL(path);
        parsed.service = CloudService::Mixcloud;
        parsed.originalURL = url;
        if (parsed.type == JLCloudURLType::Track || parsed.type == JLCloudURLType::DJSet) {
            parsed.internalURL = std::string(kMixcloudScheme) + parsed.username + "/" + parsed.slug;
        }
        return parsed;
    }

    if (host == kSoundCloudHost || host == kSoundCloudWWWHost) {
        ParsedCloudURL parsed = parseSoundCloudURL(path);
        parsed.service = CloudService::SoundCloud;
        parsed.originalURL = url;
        if (parsed.type == JLCloudURLType::Track) {
            parsed.internalURL = std::string(kSoundCloudScheme) + parsed.username + "/" + parsed.slug;
        }
        return parsed;
    }

    if (isYouTubeHost(host)) {
        ParsedCloudURL parsed = parseYouTubeURL(host, path, extractQueryValue(url, "v"));
        parsed.originalURL = url;
        if (parsed.type == JLCloudURLType::Track) {
            parsed.internalURL = kYouTubeScheme + parsed.slug;
        }
        return parsed;
    }

    return result;
}

ParsedCloudURL URLUtils::parseMixcloudURL(const std::string& path) {
    ParsedCloudURL result;
    result.service = CloudService::Mixcloud;

    // Remove leading/trailing slashes
    std::string cleanPath = path;
    if (!cleanPath.empty() && cleanPath[0] == '/') {
        cleanPath = cleanPath.substr(1);
    }
    if (!cleanPath.empty() && cleanPath.back() == '/') {
        cleanPath = cleanPath.substr(0, cleanPath.length() - 1);
    }

    if (cleanPath.empty()) {
        result.type = JLCloudURLType::Unknown;
        return result;
    }

    // Split by /
    std::vector<std::string> parts;
    std::stringstream ss(cleanPath);
    std::string part;
    while (std::getline(ss, part, '/')) {
        if (!part.empty()) {
            parts.push_back(part);
        }
    }

    if (parts.empty()) {
        result.type = JLCloudURLType::Unknown;
        return result;
    }

    // Single part = profile
    if (parts.size() == 1) {
        result.type = JLCloudURLType::Profile;
        result.username = parts[0];
        return result;
    }

    // Check for special paths like /discover, /playlists, etc.
    if (parts[0] == "discover" || parts[0] == "search" || parts[0] == "categories") {
        result.type = JLCloudURLType::Unknown;
        return result;
    }

    // Check for playlist URLs
    if (parts.size() >= 2 && parts[1] == "playlists") {
        result.type = JLCloudURLType::Playlist;
        result.username = parts[0];
        if (parts.size() >= 3) {
            result.slug = parts[2];
        }
        return result;
    }

    // Two parts = username/track (DJ set)
    if (parts.size() == 2) {
        result.type = JLCloudURLType::Track;  // Mixcloud uses Track for DJ sets
        result.username = parts[0];
        result.slug = parts[1];
        return result;
    }

    // More parts - could be track with extra path
    result.type = JLCloudURLType::Track;
    result.username = parts[0];
    result.slug = parts[1];
    return result;
}

ParsedCloudURL URLUtils::parseSoundCloudURL(const std::string& path) {
    ParsedCloudURL result;
    result.service = CloudService::SoundCloud;

    // Remove leading/trailing slashes
    std::string cleanPath = path;
    if (!cleanPath.empty() && cleanPath[0] == '/') {
        cleanPath = cleanPath.substr(1);
    }
    if (!cleanPath.empty() && cleanPath.back() == '/') {
        cleanPath = cleanPath.substr(0, cleanPath.length() - 1);
    }

    if (cleanPath.empty()) {
        result.type = JLCloudURLType::Unknown;
        return result;
    }

    // Split by /
    std::vector<std::string> parts;
    std::stringstream ss(cleanPath);
    std::string part;
    while (std::getline(ss, part, '/')) {
        if (!part.empty()) {
            parts.push_back(part);
        }
    }

    if (parts.empty()) {
        result.type = JLCloudURLType::Unknown;
        return result;
    }

    // Single part = profile
    if (parts.size() == 1) {
        result.type = JLCloudURLType::Profile;
        result.username = parts[0];
        return result;
    }

    // Check for sets/playlists
    if (parts.size() >= 2 && parts[1] == "sets") {
        result.type = JLCloudURLType::Playlist;
        result.username = parts[0];
        if (parts.size() >= 3) {
            result.slug = parts[2];
        }
        return result;
    }

    // Check for special paths
    if (parts[0] == "discover" || parts[0] == "search" || parts[0] == "upload" ||
        parts[0] == "stream" || parts[0] == "charts") {
        result.type = JLCloudURLType::Unknown;
        return result;
    }

    // Two parts = username/track
    if (parts.size() == 2) {
        result.type = JLCloudURLType::Track;
        result.username = parts[0];
        result.slug = parts[1];
        return result;
    }

    // More parts - could be track with extra path
    result.type = JLCloudURLType::Track;
    result.username = parts[0];
    result.slug = parts[1];
    return result;
}

ParsedCloudURL URLUtils::parseYouTubeURL(const std::string& host, const std::string& path,
                                         const std::string& videoParameter) {
    ParsedCloudURL result;
    result.service = CloudService::YouTube;

    std::vector<std::string> parts;
    std::stringstream ss(path);
    std::string part;
    while (std::getline(ss, part, '/')) {
        if (!part.empty()) parts.push_back(part);
    }
    if (parts.empty()) return result;

    const std::string& first = parts[0];
    std::string id;
    if (host == kYouTubeShortHost) {
        if (parts.size() == 1) id = first;
    } else if (first == "watch") {
        id = videoParameter;  // a video opened from a playlist is that video
    } else if (first == "shorts" || first == "live" || first == "embed" || first == "v") {
        if (parts.size() >= 2) id = parts[1];
    } else if (first == "playlist") {
        result.type = JLCloudURLType::Playlist;
    } else if (first[0] == '@' || first == "channel" || first == "c" || first == "user") {
        result.type = JLCloudURLType::Profile;
    }

    if (isYouTubeVideoId(id)) {
        result.type = JLCloudURLType::Track;
        result.slug = id;
    }
    return result;
}

bool URLUtils::isInternalScheme(const std::string& url) {
    return url.find(kMixcloudScheme) == 0 || url.find(kSoundCloudScheme) == 0 || url.find(kYouTubeScheme) == 0;
}

bool URLUtils::isCloudWebURL(const std::string& url) {
    std::string host = extractHost(url);
    return host == kMixcloudHost || host == kMixcloudWWWHost ||
           host == kSoundCloudHost || host == kSoundCloudWWWHost || isYouTubeHost(host);
}

std::string URLUtils::webURLToInternalScheme(const std::string& webURL) {
    ParsedCloudURL parsed = parseURL(webURL);
    return parsed.internalURL;
}

std::string URLUtils::internalSchemeToWebURL(const std::string& internalURL) {
    // Use parseURL to normalize (handles malformed URLs with embedded hosts)
    ParsedCloudURL parsed = parseURL(internalURL);

    if (parsed.service == CloudService::Mixcloud &&
        !parsed.username.empty() && !parsed.slug.empty()) {
        return "https://www.mixcloud.com/" + parsed.username + "/" + parsed.slug + "/";
    }

    if (parsed.service == CloudService::SoundCloud &&
        !parsed.username.empty() && !parsed.slug.empty()) {
        return "https://soundcloud.com/" + parsed.username + "/" + parsed.slug;
    }

    if (parsed.service == CloudService::YouTube && parsed.type == JLCloudURLType::Track) {
        return "https://www.youtube.com/watch?v=" + parsed.slug;
    }

    return "";
}

CloudService URLUtils::getService(const std::string& url) {
    if (url.find(kMixcloudScheme) == 0) {
        return CloudService::Mixcloud;
    }
    if (url.find(kSoundCloudScheme) == 0) {
        return CloudService::SoundCloud;
    }
    if (url.find(kYouTubeScheme) == 0) {
        return CloudService::YouTube;
    }

    std::string host = extractHost(url);
    if (host == kMixcloudHost || host == kMixcloudWWWHost) {
        return CloudService::Mixcloud;
    }
    if (host == kSoundCloudHost || host == kSoundCloudWWWHost) {
        return CloudService::SoundCloud;
    }
    if (isYouTubeHost(host)) {
        return CloudService::YouTube;
    }

    return CloudService::Unknown;
}

bool URLUtils::isPlayableType(JLCloudURLType type) {
    return type == JLCloudURLType::Track || type == JLCloudURLType::DJSet;
}

const char* URLUtils::serviceName(CloudService service) {
    switch (service) {
        case CloudService::Mixcloud: return "Mixcloud";
        case CloudService::SoundCloud: return "SoundCloud";
        case CloudService::YouTube: return "YouTube";
        default: return "Unknown";
    }
}

std::string URLUtils::extractHost(const std::string& url) {
    const auto parts = url::splitLikeNSURL(untilNul(url));
    if (!parts) return "";
    std::string_view host = parts->host;
    if (host.starts_with('[') && host.ends_with(']')) host = host.substr(1, host.size() - 2);
    return untilNul(url::decode(host).value_or(""));
}

std::string URLUtils::extractPath(const std::string& url) {
    const auto parts = url::splitLikeNSURL(untilNul(url));
    return parts ? untilNul(url::decode(parts->path).value_or("")) : "";
}

std::string URLUtils::extractQueryValue(const std::string& url, const char* name) {
    // The query as it was given: parseQuery then leaves the escapes in one that also has characters that need them,
    // as NSURLComponents does.
    std::string_view query = std::string_view(url).substr(0, url.find('\0'));
    query = query.substr(0, query.find('#'));
    const size_t mark = query.find('?');
    if (mark == std::string_view::npos) return "";
    for (const auto& [key, value] : url::parseQuery(query.substr(mark + 1))) {
        if (key == name) return untilNul(value.value_or(""));
    }
    return "";
}

std::string URLUtils::decodeURLComponent(const std::string& encoded) {
    const auto decoded = url::decode(untilNul(encoded));
    return decoded ? untilNul(*decoded) : encoded;  // Return original if decoding fails
}

JL_COMPONENT_END
