//
//  MixcloudParser.cpp
//  cloud_streamer
//
//  Pure parsing/building of Mixcloud GraphQL API payloads.
//

#include "cloud_streamer/MixcloudParser.h"
#include "cloud_streamer/JsonFields.h"
#include "common/Url.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

// A character with an accent on it is another one, and stays.
std::string replaced(std::string text, std::string_view character, std::string_view with) {
    for (size_t from = 0; text.find(character, from) != std::string::npos;) {
        const auto match = text::find(text, character, 0, from);
        if (!match) break;
        text.replace(match->at, match->length, with);
        from = match->at + with.size();
    }
    return text;
}

std::optional<Json> parseObject(std::string_view body) {
    if (!text::isValidUtf8(body)) return std::nullopt;
    auto json = parseJson(body);
    if (!json || !json.value().asObject()) return std::nullopt;
    return std::move(json.value());
}

// What "data" has under that name, nullptr if that is no object.
const Json* objectInData(const Json& json, std::string_view key) {
    const Json* data = json.find("data");
    if (!data) return nullptr;
    if (!data->asObject()) throw std::invalid_argument("Mixcloud: data is no object");
    return objectIn(*data, key);
}

} // anonymous namespace

std::string MixcloudParser::buildSearchQuery(const std::string& term, int maxResults) {
    // GraphQL query for searching cloudcasts
    // The query structure discovered via API introspection:
    // viewer { search { searchQuery(term:) { cloudcasts(first:) { edges { node { ... } } } } } }

    auto text = textOf(term);
    if (!text) return "";

    // Escape for the GraphQL string; the backslash first
    text = replaced(replaced(std::move(*text), "\\", "\\\\"), "\"", "\\\"");

    const std::string query =
        "{viewer{search{searchQuery(term:\"" + *text + "\"){cloudcasts(first:" + std::to_string(maxResults) + "){edges{node{"
        "name slug audioLength "
        "owner{username displayName} "
        "picture(width:200,height:200){url}"
        "}}}}}}}";

    // Encode the whole text once, and only here. The set for queries would
    // leave "&", "+" and others as they are, which end or change the value.
    return url::encode(query, url::Allowed::Unreserved);
}

std::string MixcloudParser::buildTracklistQuery(const std::string& username,
                                                const std::string& slug) {
    // GraphQL query for tracklist lookup, sent as a JSON POST body.
    // Uses cloudcastLookup and inline fragments for TrackSection.
    return "{\"query\":\"{cloudcastLookup(lookup:{username:\\\"" + textOf(username).value_or("(null)") + "\\\",slug:\\\"" +
           textOf(slug).value_or("(null)") +
           "\\\"}){name owner{displayName} sections{... on TrackSection{startSeconds songName artistName}}}}\"}";
}

std::optional<std::vector<MixcloudTrackInfo>> MixcloudParser::parseSearchResponse(std::optional<std::string_view> body) {
    const auto json = body ? parseObject(*body) : std::nullopt;
    if (!json || json->find("errors")) return std::nullopt;

    // Navigate: data -> viewer -> search -> searchQuery -> cloudcasts -> edges
    const Json* at = objectInData(*json, "viewer");
    for (const std::string_view key : {"search", "searchQuery", "cloudcasts"}) {
        if (at) at = objectIn(*at, key);
    }
    const Json* edges = at ? at->find("edges") : nullptr;
    if (!edges || !edges->asArray()) return std::nullopt;

    std::vector<MixcloudTrackInfo> tracks;
    tracks.reserve(edges->asArray()->size());

    for (const Json& edge : *edges->asArray()) {
        const Json* node = objectIn(edge, "node");
        if (!node) continue;

        MixcloudTrackInfo info;
        info.name = textIn(*node, "name");
        info.slug = textIn(*node, "slug");
        info.duration = numberIn(*node, "audioLength");
        if (const Json* owner = objectIn(*node, "owner")) {
            info.username = textIn(*owner, "username");
            info.displayName = textIn(*owner, "displayName");
        }
        if (const Json* picture = objectIn(*node, "picture")) info.thumbnailURL = textIn(*picture, "url");

        // Only add if we have minimum required data
        if (!info.name.empty() && !info.slug.empty() && !info.username.empty()) {
            tracks.push_back(std::move(info));
        }
    }

    return tracks;
}

MixcloudTracklistResult MixcloudParser::parseTracklistResponse(std::optional<std::string_view> body) {
    MixcloudTracklistResult result;

    if (!body) {
        result.errorMessage = "Empty response";
        return result;
    }

    const auto json = parseObject(*body);
    if (!json) {
        result.errorMessage = "Failed to parse JSON response";
        return result;
    }

    if (json->find("errors")) {
        result.errorMessage = "GraphQL error";
        return result;
    }

    const Json* cloudcast = objectInData(*json, "cloudcastLookup");
    if (!cloudcast) {
        result.errorMessage = "Cloudcast not found";
        return result;
    }

    result.cloudcastName = textIn(*cloudcast, "name");
    if (const Json* owner = objectIn(*cloudcast, "owner")) result.uploaderName = textIn(*owner, "displayName");

    for (const Json& entry : arrayIn(*cloudcast, "sections")) {
        // Only process TrackSection entries (they have songName)
        const auto songName = textAt(entry, "songName");
        if (!songName || songName->empty()) continue;

        MixcloudSection section;
        section.songName = untilNul(*songName);
        section.startSeconds = numberIn(entry, "startSeconds");
        section.artistName = textIn(entry, "artistName");
        result.sections.push_back(std::move(section));
    }

    result.success = true;
    return result;
}

JL_COMPONENT_END
