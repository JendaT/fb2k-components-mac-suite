// Token and refresh responses (with refresh-token rotation), item lists, the "item" wrapper of favorites and playlists, listing
// pages, folders and exact ISRC matching.
#include "tidal/AnswerParser.h"
#include "tidal/ReleaseDate.h"
#include "common/tests/Check.h"
#include <stdexcept>

using namespace jl;
using namespace jl::tidal;

namespace {

const WallTime now = fromUnixSeconds(1778307200);

Json json(const std::string& text) { return parseJson(text, {.allowFragment = true}).value(); }

template <class Read> auto from(Read read, const std::string& text) {
    const Json value = json(text);
    return read(&value);
}

std::optional<Session> token(const std::string& text, ClientKind kind = ClientKind::DeviceCode) {
    return readTokenAnswer(json(text), kind, now);
}

// One track with these fields added to its id and title.
Track track(const std::string& fields, const std::string& title = "Song") {
    const Json value = json("[{\"id\":\"1\",\"title\":\"" + title + "\"" + (fields.empty() ? "" : ",") + fields + "}]");
    return *readTracks(&value).at(0);
}

Session current(ClientKind kind) {
    return {.accessToken = "old-acc", .refreshToken = "old-ref", .expiry = expiryAfter(-10, now), .userId = "u1",
            .username = "name", .email = "name@example.org", .countryCode = "CZ", .clientKind = kind};
}

const std::string kTrack = R"("duration":200,"artist":{"name":"Artist"},"album":{"id":77,"title":"Album","cover":"ab-cd"})";

}

TEST(tokenAnswer) {
    auto s = token(R"({"access_token":"acc","refresh_token":"ref","expires_in":3600,
                       "user":{"userId":12345,"username":"name","countryCode":"CZ"}})");
    CHECK(s.has_value());
    CHECK_EQ(s->accessToken, "acc");
    CHECK_EQ(s->refreshToken, "ref");
    CHECK(s->userId == "12345");
    CHECK(s->username == "name");
    CHECK(s->countryCode == "CZ");
    CHECK(s->isValid(now));
    CHECK(s->expiry == now + std::chrono::hours(1));

    CHECK(!token(R"({"refresh_token":"ref"})"));
    CHECK(!token(R"({"access_token":"acc"})"));

    const std::string bare = R"({"access_token":"a","refresh_token":"r"})";
    s = token(bare);
    CHECK(s && !s->userId);
    CHECK(s->expiry == now + std::chrono::hours(24));
    CHECK(s->clientKind == ClientKind::DeviceCode);
    CHECK(token(bare, ClientKind::Pkce)->clientKind == ClientKind::Pkce);
}

TEST(tokensThatAreNoText) {
    for (const char* bad : {R"({"access_token":null,"refresh_token":"r"})", R"({"access_token":"a","refresh_token":7})",
                            R"({"access_token":"a","refresh_token":"r","expires_in":null})"}) {
        bool isRefused = false;
        try {
            token(bad);
        } catch (const std::invalid_argument&) {
            isRefused = true;
        }
        CHECK(isRefused);
    }
}

// The client kind must survive every rebuild of the session, or the next refresh goes to the wrong client and the user is signed out.
TEST(refreshKeepsClientKind) {
    const Session session = current(ClientKind::Pkce);
    auto s = readRefreshAnswer(json(R"({"access_token":"new-acc","refresh_token":"new-ref","expires_in":3600})"), session, session.clientKind, now);
    CHECK(s->clientKind == ClientKind::Pkce);
    CHECK_EQ(s->refreshToken, "new-ref");
    CHECK(s->email == "name@example.org");

    s = readRefreshAnswer(json(R"({"access_token":"new-acc","expires_in":3600})"), session, session.clientKind, now);
    CHECK(s->clientKind == ClientKind::Pkce);
    CHECK_EQ(s->refreshToken, "old-ref");

    // The client that answered the fallback is recorded.
    s = readRefreshAnswer(json(R"({"access_token":"x"})"), session, ClientKind::DeviceCode, now);
    CHECK(s->clientKind == ClientKind::DeviceCode);
    const Session device = current(ClientKind::DeviceCode);
    s = readRefreshAnswer(json(R"({"access_token":"b","refresh_token":"r2"})"), device, device.clientKind, now);
    CHECK(s->clientKind == ClientKind::DeviceCode);
}

TEST(refreshAnswer) {
    const Session session = current(ClientKind::DeviceCode);
    const auto refresh = [&](const char* text) { return readRefreshAnswer(json(text), session, session.clientKind, now); };
    auto s = refresh(R"({"access_token":"new-acc","refresh_token":"new-ref","expires_in":3600})");
    CHECK_EQ(s->accessToken, "new-acc");
    CHECK_EQ(s->refreshToken, "new-ref");
    CHECK(s->userId == "u1");
    CHECK(s->countryCode == "CZ");
    CHECK(s->isValid(now));
    s = refresh(R"({"access_token":"new-acc2","expires_in":3600})");
    CHECK_EQ(s->accessToken, "new-acc2");
    CHECK_EQ(s->refreshToken, "old-ref");
    CHECK(s->username == "name");
    CHECK(!refresh(R"({"refresh_token":"x"})"));
}

TEST(sessionsAnswer) {
    Session bare = current(ClientKind::Pkce);
    bare.userId = bare.countryCode = std::nullopt;
    const auto apply = [](const Session& session, const char* text) {
        const Json value = json(text);
        return readSessionsAnswer(&value, session);
    };
    const auto filled = apply(bare, R"({"sessionId":"sid","userId":987654,"countryCode":"CZ"})");
    CHECK(filled->userId == "987654");
    CHECK(filled->countryCode == "CZ");
    CHECK(filled->clientKind == ClientKind::Pkce);
    CHECK(filled->expiry == bare.expiry);
    CHECK_EQ(filled->accessToken, "old-acc");

    CHECK(!apply(current(ClientKind::Pkce), R"({"userId":2,"countryCode":"US"})"));
    CHECK(!readSessionsAnswer(nullptr, bare));
    CHECK(!apply(bare, "[1]"));
    CHECK(!apply(bare, R"({"userId":null})"));
}

TEST(plainLists) {
    const auto tracks = from(readTracks, "[{\"id\":\"1\",\"title\":\"One\"," + kTrack + "},{\"id\":\"2\",\"title\":\"Two\"," + kTrack + "}]");
    CHECK_EQ(tracks.size(), 2u);
    CHECK_EQ(tracks[0]->id, "1");
    CHECK_EQ(tracks[1]->title, "Two");
    CHECK(tracks[0]->artist == "Artist");
    CHECK(tracks[0]->albumId == "77");
    CHECK(tracks[0]->bpm == 0);
    CHECK(!tracks[0]->key && !tracks[0]->keyScale);
    CHECK(readTracks(nullptr).empty());
    CHECK(from(readTracks, "[]").empty());

    const auto albums = from(readAlbums, R"([{"id":9,"title":"LP","numberOfTracks":10}])");
    CHECK_EQ(albums.size(), 1u);
    CHECK_EQ(albums[0]->id, "9");
    const auto artists = from(readArtists, R"([{"id":7,"name":"Band"}])");
    CHECK_EQ(artists.size(), 1u);
    CHECK_EQ(artists[0]->name, "Band");
    const auto playlists = from(readPlaylists, R"([{"uuid":"pl-1","title":"Mix","numberOfTracks":3}])");
    CHECK_EQ(playlists.size(), 1u);
    CHECK_EQ(playlists[0]->uuid, "pl-1");
}

TEST(tempoAndKey) {
    const Track tempo = track(R"("bpm":127.6,"key":"FSharp","keyScale":"MINOR")");
    CHECK(tempo.bpm == 127.6);
    CHECK(tempo.key == "FSharp");
    CHECK(tempo.keyScale == "MINOR");
    const Track none = track(R"("bpm":null,"key":"UNKNOWN","keyScale":"UNKNOWN")");
    CHECK(none.bpm == 0);
    CHECK(!none.key && !none.keyScale);
}

TEST(artistId) {
    CHECK(!track(R"("artist":{"name":"Artist"})").artistId);
    const std::string both = R"("artists":[{"id":8,"name":"First"},{"id":9,"name":"Second"}])";
    CHECK(track(R"("artist":{"name":"Artist"},)" + both).artistId == "8");
    CHECK(track(R"("artist":{"id":7,"name":"Artist"},)" + both).artistId == "7");
    CHECK(track(R"("artist":null,)" + both).artistId == "8");
    CHECK(!track(R"("artist":null,"artists":[{"id":null,"name":"First"}])").artistId);
}

TEST(displayTitle) {
    CHECK_EQ(track("", "Breakfast").displayTitle(), "Breakfast");
    // Remixes on one album differ.
    const std::string version = R"("version":"Example Remix")";
    CHECK_EQ(track(version, "Breakfast").displayTitle(), "Breakfast (Example Remix)");
    CHECK_EQ(track(version, "Breakfast (Example remix)").displayTitle(), "Breakfast (Example remix)");
    CHECK_EQ(track(R"("version":null)", "Breakfast").displayTitle(), "Breakfast");
}

TEST(wrappedLists) {
    const auto tracks = from(readWrappedTracks, R"([{"item":{"id":"10","title":"Wrapped"},"created":"2026-01-01"},{"id":"11","title":"Bare"}])");
    CHECK_EQ(tracks.size(), 2u);
    CHECK_EQ(tracks[0]->id, "10");
    CHECK_EQ(tracks[1]->id, "11");
    const auto albums = from(readWrappedAlbums, R"([{"item":{"id":5,"title":"FavLP"}}])");
    CHECK_EQ(albums.size(), 1u);
    CHECK_EQ(albums[0]->title, "FavLP");
}

TEST(listingPages) {
    const auto playlists = [](const std::string& text, bool strict) {
        const Json value = json(text);
        return readPlaylistPage(&value, strict);
    };
    const auto tracks = [](const std::string& text, bool strict) {
        const Json value = json(text);
        return readTrackPage(&value, strict);
    };
    auto page = playlists(R"({"items":[{"uuid":"pl-1","title":"Mix"},{"uuid":"pl-2","title":"Mix"}],"totalNumberOfItems":7})", true);
    CHECK(page && page->entries.size() == 2 && page->itemCount == 2 && page->total == 7);
    page = playlists(R"({"items":[]})", true);
    CHECK(page && page->itemCount == 0 && page->total == -1);

    const std::string gap = R"({"items":[{"uuid":"pl-1","title":"Mix"},{"title":"No id"}]})";
    CHECK(!playlists(gap, true));
    page = playlists(gap, false);
    CHECK(page && page->entries.size() == 1 && page->itemCount == 2);

    for (const char* text : {"{}", R"({"items":null})", "[]", "null"}) {
        CHECK(!tracks(text, true));
        const auto lenient = tracks(text, false);
        CHECK(lenient && lenient->itemCount == 0);
    }

    // A video is no track; a withdrawn track is one; a null entry is a gap.
    const std::string mixed = R"({"item":{"id":"1","title":"A"},"type":"track"},{"item":{"id":2,"title":"Clip"},"type":"video"},
        {"id":4,"title":"Clip","type":"Music Video"},{"id":3,"title":"Gone","streamReady":false,"allowStreaming":false})";
    const auto read = tracks("{\"items\":[" + mixed + "]}", true);
    CHECK(read && read->itemCount == 4 && read->entries.size() == 2);
    CHECK_EQ(read->entries.back()->id, "3");
    CHECK(!tracks("{\"items\":[" + mixed + R"(,{"item":null,"type":"track"}]})", true));
}

// GET /v1/albums/<id>: the saver files and tags downloads by this artist, title and release date.
TEST(singleAlbum) {
    const auto album = readAlbum(json(R"({"id":4242,"title":"Set: 42","numberOfTracks":19,"releaseDate":"2025-03-14",
        "artist":{"id":2935,"name":"Various Artists","type":"MAIN"},"artists":[{"id":2935,"name":"Various Artists","type":"MAIN"}]})"));
    CHECK(album.has_value());
    CHECK_EQ(album->id, "4242");
    CHECK(album->artist == "Various Artists");
    CHECK_EQ(album->title, "Set: 42");
    CHECK(album->releaseDate && utcCivil(*album->releaseDate).date == Date(2025, 3, 14));

    const auto noArtist = readAlbum(json(R"({"id":1,"title":"LP","artist":null,"releaseDate":null})"));
    CHECK(noArtist && !noArtist->artist);
    CHECK(!noArtist->releaseDate);
    CHECK(!readAlbum(json("{}")));
}

// Item shapes follow the live v2 response captured on 2026-11-14 (docs/research/2026-11-14-v2-folders-redirect.md).
TEST(folderItems) {
    const auto folders = from(readFolders, R"([
        {"itemType":"FOLDER","data":{"id":"f-1","name":"Rock","itemType":"FOLDER"},"trn":"trn:folder:f-1","name":"Rock"},
        {"itemType":"PLAYLIST","trn":"trn:playlist:pl-9","name":"Mix","data":{"uuid":"pl-9","title":"Mix"}},
        {"itemType":"FOLDER","data":{"itemType":"FOLDER"},"trn":"trn:folder:f-2","name":"Jazz"},
        {"itemType":"FOLDER","data":{"name":"NoID"}},
        {"type":"FOLDER","id":"f-old","name":"Old","items":[{"type":"PLAYLIST","data":{"uuid":"pl-old"}}]},
        "not an object"])");
    CHECK_EQ(folders.size(), 2u);
    CHECK_EQ(folders[0].id, "f-1");
    CHECK_EQ(folders[0].name, "Rock");
    CHECK_EQ(folders[1].id, "f-2");
    CHECK_EQ(folders[1].name, "Jazz");

    const auto numeric = readPlaylistFolder(json(R"({"itemType":"FOLDER","data":{"id":42}})"));
    CHECK_EQ(numeric->id, "42");
    CHECK_EQ(numeric->name, "Untitled Folder");
}

TEST(playlistItems) {
    const auto uuids = from(readPlaylistUuids, R"([
        {"itemType":"PLAYLIST","trn":"trn:playlist:ignored","data":{"uuid":"pl-1"}},
        {"itemType":"PLAYLIST","trn":"trn:playlist:pl-2","data":{"title":"no uuid"}},
        {"itemType":"PLAYLIST","trn":"trn:playlist:pl-3"},
        {"itemType":"PLAYLIST","trn":"trn:folder:not-a-playlist"},
        {"itemType":"PLAYLIST","trn":"trn:playlist:"},
        {"itemType":"PLAYLIST","data":{"uuid":""}},
        {"itemType":"FOLDER","data":{"id":"f-1","name":"Rock"}},
        {"itemType":"MIX","data":{"uuid":"mix-1"}}])");
    CHECK_EQ(uuids.size(), 3u);
    CHECK_EQ(uuids[0], "pl-1");
    CHECK_EQ(uuids[1], "pl-2");
    CHECK_EQ(uuids[2], "pl-3");
}

TEST(folderListing) {
    auto listing = from(readFolderListing, R"({"cursor":"next-1","lastModifiedAt":"2026-11-14T00:00:00Z","totalNumberOfItems":3,"items":[
        {"itemType":"FOLDER","data":{"id":"f-1","name":"Rock"}},{"itemType":"PLAYLIST","data":{"uuid":"pl-1"}},{"itemType":"MIX","data":{}}]})");
    CHECK(listing.has_value());
    CHECK_EQ(listing->folders.size(), 1u);
    CHECK_EQ(listing->playlistUuids.size(), 1u);
    CHECK(listing->cursor == "next-1");
    CHECK_EQ(listing->malformedItemCount, 0);

    for (const char* last : {R"({"cursor":"","items":[]})", R"({"cursor":null,"items":[]})", R"({"items":[]})"}) {
        listing = from(readFolderListing, last);
        CHECK(listing && !listing->cursor);
    }
    CHECK(from(readFolderListing, R"({"cursor":7,"items":[]})")->cursor == "7");

    listing = from(readFolderListing, R"({"items":[{"itemType":"FOLDER","data":{"name":"NoID"}},
        {"itemType":"PLAYLIST","data":{"title":"no uuid"}},{"itemType":"PLAYLIST","data":{"uuid":"pl-ok"}}]})");
    CHECK_EQ(listing->malformedItemCount, 2);
    CHECK_EQ(listing->playlistUuids.size(), 1u);

    for (const char* bad : {R"({"error":"bad"})", R"({"items":"x"})", "[]"}) CHECK(!from(readFolderListing, bad));
    CHECK(!readFolderListing(nullptr));
}

TEST(isrc) {
    const Json items = json(R"([{"id":"1","isrc":"USABC1234567"},{"id":"2","isrc":"GBXYZ7654321"},{"id":"3"},{"id":"4","isrc":"USABC1234567"}])");
    const auto matches = readTracksWithIsrc(&items, "USABC1234567");
    CHECK_EQ(matches.size(), 2u);
    CHECK_EQ(matches[0]->id, "1");
    CHECK_EQ(matches[1]->id, "4");
    CHECK(readTracksWithIsrc(&items, "NOPE").empty());
}
