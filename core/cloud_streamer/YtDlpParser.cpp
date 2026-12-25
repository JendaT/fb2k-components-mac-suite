//
//  YtDlpParser.cpp
//  cloud_streamer
//
//  Pure parsing of yt-dlp output, without a subprocess.
//

#include "cloud_streamer/YtDlpParser.h"
#include "cloud_streamer/JsonFields.h"
#include "cloud_streamer/URLUtils.h"
#include "common/Numbers.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

std::optional<Json> parseObject(const std::string& output) {
    const auto text = textOf(output);
    if (!text) return std::nullopt;
    auto json = parseJson(*text);
    if (!json || !json.value().asObject()) return std::nullopt;
    return std::move(json.value());
}

// The first address there is, of the formats with that id if one is given.
std::string firstAddress(const Json::Array& formats, std::optional<std::string_view> wantedId) {
    for (const Json& format : formats) {
        if (!format.asObject()) continue;
        if (wantedId) {
            const Json* id = format.find("format_id");
            if (id && !id->asString()) throw std::invalid_argument("yt-dlp: a format_id that isn't text");
            if (textAt(format, "format_id") != wantedId) continue;
        }
        const auto address = textAt(format, "url");
        if (address && !address->empty()) return untilNul(*address);
    }
    return "";
}

// "large" (100x100) or "t67x67" suit the table best; else the first there is.
std::string thumbnailOf(const Json::Array& thumbnails) {
    for (const std::string_view preferred : {"large", "t67x67", "small", "badge"}) {
        for (const Json& thumbnail : thumbnails) {
            if (textAt(thumbnail, "id") != preferred) continue;
            const auto address = textAt(thumbnail, "url");
            if (!address) continue;
            if (std::string found = untilNul(*address); !found.empty()) return found;
            break;
        }
    }
    for (const Json& thumbnail : thumbnails) {
        const auto address = textAt(thumbnail, "url");
        if (address && !address->empty()) return untilNul(*address);
    }
    return "";
}

} // anonymous namespace

std::optional<TrackInfo> YtDlpParser::parseMetadataJSON(const std::string& json,
                                                        const std::string& originalURL) {
    const auto dict = parseObject(json);
    if (!dict) return std::nullopt;

    TrackInfo info;
    info.internalURL = originalURL;
    info.service = URLUtils::getService(originalURL);

    // Parse common fields
    info.title = textIn(*dict, "title");
    info.uploader = textIn(*dict, "uploader");
    info.artist = textIn(*dict, "artist");
    info.album = textIn(*dict, "album");
    info.description = textIn(*dict, "description");
    info.duration = numberIn(*dict, "duration");
    info.thumbnailURL = textIn(*dict, "thumbnail");
    info.uploadDate = textIn(*dict, "upload_date");
    info.webURL = textIn(*dict, "webpage_url");

    for (const Json& tag : arrayIn(*dict, "tags")) {
        if (const std::string* text = tag.asString()) info.tags.push_back(untilNul(withoutMark(*text)));
    }

    // A song on YouTube says when it came out, which beats its upload date.
    if (info.service == CloudService::YouTube) {
        const std::string released = textIn(*dict, "release_date");
        const int year = num::clampToInt32(num::toInt64(numberIn(*dict, "release_year")));
        if (!released.empty()) {
            info.uploadDate = released;
        } else if (year > 0) {
            info.uploadDate = std::to_string(year);
        }
    }

    // Parse chapters/tracklist
    for (const Json& entry : arrayIn(*dict, "chapters")) {
        Chapter chapter;
        chapter.title = textIn(entry, "title");
        chapter.startTime = numberIn(entry, "start_time");
        chapter.endTime = numberIn(entry, "end_time");
        // Some extractors put artist in a separate field
        chapter.artist = textIn(entry, "artist");
        if (!chapter.title.empty()) info.chapters.push_back(std::move(chapter));
    }

    // Prefer HTTP format (direct download) over HLS/DASH
    // Not for YouTube: its first formats are images. There yt-dlp was given
    // a format, and the top-level "url" is the one it chose.
    if (info.service != CloudService::YouTube) {
        const Json::Array& formats = arrayIn(*dict, "formats");
        info.streamURL = firstAddress(formats, "http");
        if (info.streamURL.empty()) info.streamURL = firstAddress(formats, std::nullopt);
    }
    // Also check for top-level "url" field (simpler extractors)
    if (info.streamURL.empty()) info.streamURL = textIn(*dict, "url");

    info.streamAvailableAt = numberIn(*dict, "available_at");

    // If artist is empty, use uploader
    if (info.artist.empty() && !info.uploader.empty()) {
        info.artist = info.uploader;
    }

    return info;
}

std::vector<YtDlpTrackInfo> YtDlpParser::parseSearchJSON(const std::string& json) {
    std::vector<YtDlpTrackInfo> entries;
    const auto dict = parseObject(json);
    if (!dict) return entries;

    for (const Json& entry : arrayIn(*dict, "entries")) {
        YtDlpTrackInfo info;
        info.title = textIn(entry, "title");
        info.uploader = textIn(entry, "uploader");
        // Prefer webpage_url (actual web page) over url (API endpoint)
        info.webpageUrl = textIn(entry, "webpage_url");
        if (info.webpageUrl.empty()) info.webpageUrl = textIn(entry, "url");
        info.trackId = textIn(entry, "id");
        info.duration = numberIn(entry, "duration");
        info.thumbnailUrl = thumbnailOf(arrayIn(entry, "thumbnails"));

        // Only add entries with at least a title and URL
        if (!info.title.empty() && !info.webpageUrl.empty()) entries.push_back(std::move(info));
    }
    return entries;
}

// A video's id is random text and may hold any of the words looked for below.
static std::string withoutYouTubeId(std::string text) {
    const std::string tag = "[youtube] ";
    const size_t tagAt = text.find(tag);
    const size_t colon = tagAt == std::string::npos ? tagAt : text.find(": ", tagAt);
    if (colon != std::string::npos) text.erase(tagAt + tag.size(), colon - tagAt - tag.size());
    return text;
}

JLCloudError YtDlpParser::parseErrorOutput(const std::string& rawOutput) {
    if (rawOutput.empty()) {
        return JLCloudError::None;
    }
    const std::string errorOutput = withoutYouTubeId(rawOutput);

    // The status line first: yt-dlp repeats the search text in its error, and
    // that text may hold any of the words below.
    if (errorOutput.find("HTTP Error 429") != std::string::npos) {
        return JLCloudError::RateLimited;
    }

    // A search's error line holds the search text, so no word in it counts.
    if (errorOutput.find(":search] ") != std::string::npos) {
        return JLCloudError::YtDlpFailed;
    }

    // Check for common error patterns. Specific patterns first: yt-dlp's
    // "Requested format is not available" would otherwise be swallowed by
    // the broad "not available" check below.
    if (errorOutput.find("no suitable format") != std::string::npos ||
        errorOutput.find("Requested format") != std::string::npos) {
        return JLCloudError::FormatNotFound;
    }

    if (errorOutput.find("This video is not available") != std::string::npos ||
        errorOutput.find("Video unavailable") != std::string::npos ||
        errorOutput.find("video is unavailable") != std::string::npos ||
        errorOutput.find("Private video") != std::string::npos ||
        errorOutput.find("has been removed") != std::string::npos ||
        errorOutput.find("not available") != std::string::npos) {
        return JLCloudError::TrackUnavailable;
    }

    if (errorOutput.find("geo") != std::string::npos ||
        errorOutput.find("country") != std::string::npos ||
        errorOutput.find("region") != std::string::npos) {
        return JLCloudError::GeoRestricted;
    }

    if (errorOutput.find("403") != std::string::npos) {
        return JLCloudError::StreamExpired;
    }

    if (errorOutput.find("login") != std::string::npos ||
        errorOutput.find("sign in") != std::string::npos ||
        errorOutput.find("Sign in") != std::string::npos ||
        errorOutput.find("authentication") != std::string::npos) {
        return JLCloudError::AuthRequired;
    }

    if (errorOutput.find("rate limit") != std::string::npos ||
        errorOutput.find("too many") != std::string::npos) {
        return JLCloudError::RateLimited;
    }

    if (errorOutput.find("Unsupported URL") != std::string::npos) {
        return JLCloudError::UnsupportedURL;
    }

    return JLCloudError::YtDlpFailed;
}

JL_COMPONENT_END
