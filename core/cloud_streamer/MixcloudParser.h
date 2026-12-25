//
//  MixcloudParser.h
//  cloud_streamer
//
//  Pure parsing/building of Mixcloud GraphQL API payloads. No network -
//  unit-testable standalone. MixcloudAPI handles the HTTP transport.
//

#pragma once

#include "common/Base.h"
#include <string>
#include <vector>
#include <optional>

JL_COMPONENT_BEGIN(cloud_streamer)

// Search result track info
struct MixcloudTrackInfo {
    std::string name;
    std::string slug;
    std::string username;
    std::string displayName;
    std::string thumbnailURL;
    double duration = 0.0;  // seconds

    // Computed properties
    std::string webURL() const {
        return "https://www.mixcloud.com/" + username + "/" + slug + "/";
    }

    std::string internalURL() const {
        return "mixcloud://" + username + "/" + slug;
    }
};

// Tracklist section (individual track in a mix)
struct MixcloudSection {
    double startSeconds = 0.0;
    std::string songName;
    std::string artistName;
};

// Tracklist result
struct MixcloudTracklistResult {
    bool success = false;
    std::string errorMessage;
    std::string cloudcastName;     // Name of the mix
    std::string uploaderName;      // Display name of uploader
    std::vector<MixcloudSection> sections;
};

class MixcloudParser {
public:
    // Build the URL-encoded GraphQL search query string (goes after "?query=").
    // "" when the term isn't valid UTF-8.
    static std::string buildSearchQuery(const std::string& term, int maxResults);

    // Build the JSON POST body for a cloudcast tracklist lookup.
    static std::string buildTracklistQuery(const std::string& username,
                                           const std::string& slug);

    // Both take the body of the answer, nullopt if there is none, and throw if
    // "data" is there but no object.

    // Parse a search response. Returns nullopt on malformed JSON or GraphQL
    // errors. Entries missing name, slug, or username are dropped.
    static std::optional<std::vector<MixcloudTrackInfo>> parseSearchResponse(std::optional<std::string_view> body);

    // Parse a tracklist response. Sections without a songName (non-track
    // sections) are skipped. On failure returns success=false with a message.
    static MixcloudTracklistResult parseTracklistResponse(std::optional<std::string_view> body);
};

JL_COMPONENT_END
