//
//  AnswerParser.cpp
//

#include "tidal/AnswerParser.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "tidal/JsonValues.h"
#include "tidal/TidalLog.h"
#include <span>

JL_COMPONENT_BEGIN(tidal)

constexpr double kDefaultTokenLifetime = 86400;

static std::span<const Json> itemsOf(const Json *items) {
    const Json::Array *array = items ? items->asArray() : nullptr;
    return array ? std::span<const Json>(*array) : std::span<const Json>();
}

template <class Model> using Reader = std::optional<Model> (*)(const Json &);

template <class Model> static Shared<Model> readItem(const Json &item, Reader<Model> read) {
    if (!item.asObject()) return nullptr;
    auto model = read(item);
    return model ? std::make_shared<const Model>(*std::move(model)) : nullptr;
}

template <class Model> static Shared<Model> readWrappedItem(const Json &item, Reader<Model> read) {
    const Json *inner = item.find("item");
    return readItem(inner && inner->asObject() ? *inner : item, read);
}

template <class Model, class Read> static ListOf<Model> readList(const Json *items, Read read) {
    ListOf<Model> models;
    for (const Json &item : itemsOf(items)) {
        if (auto model = read(item)) models.push_back(std::move(model));
    }
    return models;
}

std::vector<std::string> readDataIds(const Json *data) {
    std::vector<std::string> ids;
    for (const Json &entry : itemsOf(data)) {
        if (auto id = nonEmptyTextOf(entry.find("id"))) ids.push_back(*std::move(id));
    }
    return ids;
}

std::optional<Session> readTokenAnswer(const Json &json, ClientKind kind, WallTime now) {
    if (!json.find("access_token") || !json.find("refresh_token")) return std::nullopt;
    auto accessToken = requiredTextOf(json.find("access_token"));
    auto refreshToken = requiredTextOf(json.find("refresh_token"));

    double lifetime = kDefaultTokenLifetime;
    if (const Json *expiresIn = json.find("expires_in")) {
        const auto number = expiresIn->numberAsDouble();
        const auto s = textOf(expiresIn);
        if (!number && !s) refuseValue("a lifetime that is neither a number nor text");
        lifetime = number ? *number : num::leadingDouble(*s);
    }

    const Json *user = json.find("user");
    const Json *userId = member(user, "userId");
    return Session{.accessToken = *std::move(accessToken),
                   .refreshToken = *std::move(refreshToken),
                   .expiry = expiryAfter(lifetime, now),
                   .userId = userId && !userId->isNull() ? std::optional(idOf(userId)) : std::nullopt,
                   .username = textOf(member(user, "username")),
                   .email = textOf(member(user, "email")),
                   .countryCode = textOf(member(user, "countryCode")),
                   .clientKind = kind};
}

std::optional<Session> readRefreshAnswer(const Json &json, const Session &current, ClientKind kind, WallTime now) {
    auto accessToken = textOf(json.find("access_token"));
    if (!accessToken) return std::nullopt;
    const Json *expiresIn = json.find("expires_in");
    const double lifetime = isNumber(expiresIn) ? *expiresIn->numberAsDouble() : kDefaultTokenLifetime;

    Session session = current.withAccessToken(*std::move(accessToken), lifetime, now);
    // Carried explicitly: a session without it would refresh with the
    // device-code client next time.
    session.clientKind = kind;
    if (auto rotated = nonEmptyTextOf(json.find("refresh_token"))) {
        logDebug("Refresh token rotated");
        session.refreshToken = *std::move(rotated);
    }
    return session;
}

std::optional<Session> readSessionsAnswer(const Json *json, const Session &session) {
    const Json *rawUserId = member(json, "userId");
    OptionalText userId;
    if (isNumber(rawUserId) || nonEmptyTextOf(rawUserId)) userId = idOf(rawUserId);
    const OptionalText countryCode = nonEmptyTextOf(member(json, "countryCode"));
    const auto adds = [](const OptionalText &current, const OptionalText &found) {
        return (!current || current->empty()) && found;
    };
    if (!adds(session.userId, userId) && !adds(session.countryCode, countryCode)) return std::nullopt;
    return session.filled(userId, countryCode);
}

ListOf<Track> readTracks(const Json *items) {
    return readList<Track>(items, [](const Json &item) { return readItem(item, readTrack); });
}

ListOf<Album> readAlbums(const Json *items) {
    return readList<Album>(items, [](const Json &item) { return readItem(item, readAlbum); });
}

ListOf<Artist> readArtists(const Json *items) {
    return readList<Artist>(items, [](const Json &item) { return readItem(item, readArtist); });
}

ListOf<Playlist> readPlaylists(const Json *items) {
    return readList<Playlist>(items, [](const Json &item) { return readItem(item, readPlaylist); });
}

ListOf<Track> readWrappedTracks(const Json *items) {
    return readList<Track>(items, [](const Json &item) { return readWrappedItem(item, readTrack); });
}

ListOf<Album> readWrappedAlbums(const Json *items) {
    return readList<Album>(items, [](const Json &item) { return readWrappedItem(item, readAlbum); });
}

ListOf<Track> readTracksWithIsrc(const Json *items, std::string_view isrc) {
    ListOf<Track> tracks = readTracks(items);
    std::erase_if(tracks, [&](const Shared<Track> &track) { return track->isrc != isrc; });
    return tracks;
}

// {"item": {...}, "type": "video"}, or a bare video object ("Music Video").
static bool isVideo(const Json &entry) {
    for (const Json *type : {entry.find("type"), member(entry.find("item"), "type")}) {
        const auto s = textOf(type);
        if (s && text::find(*s, "video", text::FoldCase)) return true;
    }
    return false;
}

static bool isNever(const Json &) { return false; }

template <class Model, class Read>
static std::optional<ListingPage<Model>> readPage(const Json *json, bool strict, bool (*isSkipped)(const Json &), Read read) {
    const Json *items = member(json, "items");
    ListingPage<Model> page;
    if (!items || !items->asArray()) return strict ? std::nullopt : std::optional(std::move(page));
    for (const Json &item : itemsOf(items)) {
        ++page.itemCount;
        if (isSkipped(item)) continue;
        if (Shared<Model> model = read(item)) {
            page.entries.push_back(std::move(model));
        } else if (strict) {
            return std::nullopt;
        }
    }
    const Json *total = json->find("totalNumberOfItems");
    if (isNumber(total)) page.total = *total->numberAsInt();
    return page;
}

std::optional<ListingPage<Track>> readTrackPage(const Json *json, bool strict) {
    return readPage<Track>(json, strict, isVideo, [](const Json &item) { return readWrappedItem(item, readTrack); });
}

std::optional<ListingPage<Album>> readAlbumPage(const Json *json, bool strict) {
    return readPage<Album>(json, strict, isNever, [](const Json &item) { return readWrappedItem(item, readAlbum); });
}

std::optional<ListingPage<Playlist>> readPlaylistPage(const Json *json, bool strict) {
    return readPage<Playlist>(json, strict, isNever, [](const Json &item) { return readItem(item, readPlaylist); });
}

static bool hasItemType(const Json &item, std::string_view type) { return textOf(item.find("itemType")) == type; }

// A playlist item's data keys were not captured live, hence the fallback.
static OptionalText playlistUuidOf(const Json &item) {
    if (auto uuid = nonEmptyTextOf(member(item.find("data"), "uuid"))) return uuid;
    constexpr std::string_view prefix = "trn:playlist:";
    const auto trn = textOf(item.find("trn"));
    if (trn && trn->starts_with(prefix) && trn->size() > prefix.size()) return trn->substr(prefix.size());
    return std::nullopt;
}

std::vector<PlaylistFolder> readFolders(const Json *items) {
    std::vector<PlaylistFolder> folders;
    for (const Json &item : itemsOf(items)) {
        if (!hasItemType(item, "FOLDER")) continue;
        if (auto folder = readPlaylistFolder(item)) folders.push_back(*std::move(folder));
    }
    return folders;
}

std::vector<std::string> readPlaylistUuids(const Json *items) {
    std::vector<std::string> uuids;
    for (const Json &item : itemsOf(items)) {
        if (!hasItemType(item, "PLAYLIST")) continue;
        if (auto uuid = playlistUuidOf(item)) uuids.push_back(*std::move(uuid));
    }
    return uuids;
}

std::optional<FolderListing> readFolderListing(const Json *json) {
    const Json *items = member(json, "items");
    if (!items || !items->asArray()) return std::nullopt;
    FolderListing listing{.folders = readFolders(items), .playlistUuids = readPlaylistUuids(items)};

    std::int64_t placeable = 0;
    for (const Json &item : itemsOf(items)) {
        if (hasItemType(item, "FOLDER") || hasItemType(item, "PLAYLIST")) ++placeable;
    }
    listing.malformedItemCount =
        placeable - static_cast<std::int64_t>(listing.folders.size() + listing.playlistUuids.size());

    // A number cursor is still a cursor; null, "" and absence end the list.
    const Json *cursor = json->find("cursor");
    listing.cursor = isNumber(cursor) ? cursor->numberString() : nonEmptyTextOf(cursor);
    return listing;
}

JL_COMPONENT_END
