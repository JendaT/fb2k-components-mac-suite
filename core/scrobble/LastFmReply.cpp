#include "scrobble/LastFmReply.h"

#include "scrobble/LastFmErrors.h"
#include "scrobble/ReplyValues.h"

JL_COMPONENT_BEGIN(scrobble)
namespace LastFmReply {

/// The value at a path of object keys, or nullptr
static const Json* at(const Json& reply, std::initializer_list<std::string_view> path) {
    const Json* value = &reply;
    for (const std::string_view key : path) {
        value = value->find(key);
        if (!value) return nullptr;
    }
    return value;
}

Reply decode(std::string_view body) {
    Reply reply;
    Result<Json> json = parseJson(body);
    if (!json) return reply;
    reply.json = std::move(json.value());
    if (!reply.json.asObject()) {
        reply.kind = Reply::Kind::NotAnObject;
        return reply;
    }
    const Json* error = reply.json.find("error");
    if (!error) {
        reply.kind = Reply::Kind::Answer;
        return reply;
    }
    reply.kind = Reply::Kind::ApiError;
    const Json* code = error->asObject() ? error->find("code") : error;
    // An error without a readable code says nothing about the track: retriable
    const std::int64_t number = countOf(code);
    reply.errorCode = number > 0 ? number : LastFmErrorOperationFailed;
    reply.message = (error->asObject() ? textIn(*error, "#text") : textIn(reply.json, "message")).value_or("Unknown error");
    return reply;
}

std::optional<ScrobbleCounts> scrobbleCounts(const Json& reply) {
    const Json* accepted = at(reply, {"scrobbles", "@attr", "accepted"});
    // A number to Foundation is also true or false
    if (!accepted || !(accepted->asString() || accepted->numberAsInt())) return std::nullopt;
    return ScrobbleCounts{countOf(accepted), countOf(at(reply, {"scrobbles", "@attr", "ignored"}))};
}

bool confirmsNowPlaying(const Json& reply) {
    return reply.find("nowplaying") != nullptr;
}

std::optional<std::string> token(const Json& reply) {
    return notEmpty(textIn(reply, "token"));
}

std::optional<Session> session(const Json& reply) {
    // { "session": { "name": "...", "key": "...", "subscriber": 0/1 } }
    const Json* value = reply.find("session");
    if (!value) return std::nullopt;
    Session session{textIn(*value, "key").value_or(""), textIn(*value, "name").value_or("")};
    if (session.key.empty() || session.username.empty()) return std::nullopt;
    if (const Json* subscriber = value->find("subscriber")) session.isSubscriber = subscriber->numberAsDouble().value_or(0) != 0;
    return session;
}

std::optional<std::string> username(const Json& reply) {
    return textOf(at(reply, {"user", "name"}));
}

std::string userImageUrl(const Json& reply) {
    const Json* images = at(reply, {"user", "image"});
    const Json::Array* list = images ? images->asArray() : nullptr;
    std::string result;
    if (!list) return result;
    // We want "large" (174x174), upgraded to "extralarge" (300x300) when present
    for (const Json& image : *list) {
        const std::optional<std::string> size = textIn(image, "size");
        if (size != "large" && size != "extralarge") continue;
        const std::string url = textIn(image, "#text").value_or("");
        if (url.empty()) continue;
        result = url;
        if (size == "extralarge") break;
    }
    return result;
}

Json::Array recentTracks(const Json& reply) {
    Json::Array entries;
    const Json* track = at(reply, {"recenttracks", "track"});
    if (!track) return entries;
    if (const Json::Array* list = track->asArray()) {
        for (const Json& entry : *list) {
            if (entry.asObject()) entries.push_back(entry);
        }
    } else if (track->asObject()) {
        entries.push_back(*track);
    }
    return entries;
}

std::int64_t totalPages(const Json& reply) {
    return countOf(at(reply, {"recenttracks", "@attr", "totalPages"}));
}

std::int64_t totalTracks(const Json& reply) {
    return countOf(at(reply, {"recenttracks", "@attr", "total"}));
}

bool containsActualScrobbles(std::span<const Json> entries) {
    for (const Json& entry : entries) {
        if (entry.asObject() && !at(entry, {"@attr", "nowplaying"})) return true;
    }
    return false;
}

std::vector<ChartItem> topItems(const Json& reply, std::string_view rootKey, std::string_view itemKey, bool asArtists) {
    std::vector<ChartItem> items;
    const Json* entries = at(reply, {rootKey, itemKey});
    const Json::Array* list = entries ? entries->asArray() : nullptr;
    if (!list) return items;
    for (const Json& entry : *list) {
        std::optional<ChartItem> item = chartItemFrom(entry);
        if (!item) continue;
        if (asArtists) item->artist = item->name;
        items.push_back(std::move(*item));
    }
    return items;
}

std::string albumImageUrl(const Json& reply) {
    return bestImageUrl(at(reply, {"album", "image"}));
}

TrackInfo trackInfo(const Json& reply) {
    return {textOf(at(reply, {"track", "album", "title"})), bestImageUrl(at(reply, {"track", "album", "image"}))};
}

} // namespace LastFmReply
JL_COMPONENT_END
