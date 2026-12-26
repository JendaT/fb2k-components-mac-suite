// Makes every call in fixtures/requests.tsv and compares what the client sends, logs and delivers with what is
// recorded there: a line per request with its headers and body, then the log, then the outcome.

#include "ClientHarness.h"
#include "Recorded.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include "common/tests/Check.h"
#include "tidal/TidalLog.h"
#include <cmath>

using namespace jl;
using namespace jl::tidal;
using Texts = std::vector<std::string>;

namespace {

Texts g_log;

std::string text(const OptionalText &s) { return s.value_or("~"); }

std::string shown(const std::optional<Failure> &failure) {
    return "error " + std::to_string(static_cast<int>(*failure->code)) + " " + failure->message;
}

std::string requestLine(const HttpRequest &r) {
    std::string out = r.method + " " + url::cleanLikeNSURL(r.url).value_or("~");
    for (const char *name : {"Accept", "Authorization", "Content-Type", "If-None-Match"}) {
        const std::string_view value = header(r.headers, name);
        if (!value.empty()) out += " " + std::string(name) + "=" + std::string(value);
    }
    if (r.body.empty()) return out;
    // The fields of a form are in no particular order.
    Texts pairs;
    for (const auto pair : text::split(std::string_view(reinterpret_cast<const char *>(r.body.data()), r.body.size()), "&")) {
        pairs.emplace_back(pair);
    }
    std::ranges::sort(pairs);
    return out + " " + text::join(pairs, "&");
}

/// "200 {json}", "200 ETag:x {json}" or "fail -1001".
Result<HttpResponse> answer(const std::string &line) {
    const std::size_t space = line.find(' ');
    const std::string first = line.substr(0, space);
    std::string rest = space == std::string::npos ? "" : line.substr(space + 1);
    if (first == "fail") {
        return Error{rest == "-1001" ? ErrorKind::Timeout : rest == "-999" ? ErrorKind::Cancelled : ErrorKind::Unreachable, std::stoi(rest),
                     "The operation couldn\u2019t be completed. (NSURLErrorDomain error " + rest + ".)"};
    }
    Headers headers;
    const std::size_t colon = rest.find(':'), end = rest.find(' ');
    if (!rest.empty() && rest[0] != '{' && colon != std::string::npos && end != std::string::npos) {
        headers.emplace_back(rest.substr(0, colon), rest.substr(colon + 1, end - colon - 1));
        rest.erase(0, end + 1);
    }
    HttpResponse response = FakeHttp::text(std::stoi(first), rest);
    response.headers = std::move(headers);
    return response;
}

struct Call {
    ClientHarness &harness;
    const ApiClient &api;
    Texts args;
    std::function<void(std::string)> done;
    std::string arg(std::size_t i) const { return i < args.size() ? args[i] : ""; }
    std::int64_t number(std::size_t i) const { return num::leadingInt(arg(i)); }
};

template <class T, class Show> Done<T> result(const Call &c, Show show) {
    return [done = c.done, show](const T *value, const std::optional<Failure> &failure) { done(value ? show(*value) : shown(failure)); };
}

template <class Model> Done<ListOf<Model>> list(const Call &c, std::string Model::*id) {
    return result<ListOf<Model>>(c, [id](const ListOf<Model> &items) {
        Texts ids;
        for (const auto &item : items) ids.push_back((*item).*id);
        return "list " + text::join(ids, ",");
    });
}

Done<ListOf<Track>> tracks(const Call &c) { return list(c, &Track::id); }
Done<ListOf<Album>> albums(const Call &c) { return list(c, &Album::id); }

ApiClient::Finished success(const Call &c) {
    return [done = c.done](const std::optional<Failure> &failure) { done(failure ? shown(failure) : "yes"); };
}

Done<Json> data(const Call &c) {
    return result<Json>(c, [](const Json &json) {
        Texts names;
        for (const auto &member : *json.asObject()) names.push_back(member.key);
        std::ranges::sort(names);
        return "data " + text::join(names, ",");
    });
}

Done<Session> session(const Call &c) {
    return result<Session>(c, [&h = c.harness](const Session &s) {
        return "session " + s.accessToken + " " + s.refreshToken + " " + text(s.userId) + " " + text(s.countryCode) + " " +
               std::to_string(static_cast<int>(s.clientKind)) + " " +
               std::to_string(std::llround(unixSeconds(s.expiry) - unixSeconds(h.executor->clock().wall())));
    });
}

std::string nodes(const std::vector<FolderNode> &folders) {
    std::string out;
    for (const auto &f : folders) out += "[" + f.id + " " + f.name + " " + std::to_string(f.playlistUuids.size()) + nodes(f.subfolders) + "]";
    return out;
}

Texts commaList(const std::string &s) {
    Texts out;
    if (!s.empty()) {
        for (const auto part : text::split(s, ",")) out.emplace_back(part);
    }
    return out;
}

void call(const std::string &f, const Call &c) {
    const ApiClient &api = c.api;
    if (f == "deviceCode") {
        api.requestDeviceCode(result<DeviceCode>(c, [](const DeviceCode &d) {
            return "code " + d.deviceCode + " " + d.userCode + " " + d.verificationUrl + " " + text(d.verificationUrlComplete) + " " +
                   std::to_string(std::llround(d.expiresIn)) + " " + std::to_string(std::llround(d.interval));
        }));
    } else if (f == "poll") {
        api.pollForToken(c.arg(0), session(c));
    } else if (f == "refresh") {
        if (c.args.empty()) {
            api.setSession(std::nullopt);
        } else {
            Session old = testSession("old-access", "1", "US", c.harness.inSeconds(60));
            old.refreshToken = c.arg(0);
            old.clientKind = static_cast<ClientKind>(c.number(1));
            api.setSession(old);
        }
        api.refreshToken(session(c));
    } else if (f == "exchange") {
        api.exchangeCode(c.arg(0), PkceState("invented-verifier", "0123456789abcdef", WallTime()), session(c));
    } else if (f == "playbackInfo") {
        api.playbackInfo(c.arg(0), static_cast<Quality>(c.number(1)), data(c));
    } else if (f == "metadata") {
        api.trackMetadata(c.arg(0), data(c));
    } else if (f == "radio") {
        api.trackRadio(c.arg(0), c.number(1), tracks(c));
    } else if (f == "searchTracks") {
        api.searchTracks(c.arg(0), c.number(1), c.number(2), tracks(c));
    } else if (f == "searchAlbums") {
        api.searchAlbums(c.arg(0), c.number(1), c.number(2), albums(c));
    } else if (f == "searchArtists") {
        api.searchArtists(c.arg(0), c.number(1), c.number(2), list(c, &Artist::id));
    } else if (f == "search") {
        api.search(c.arg(0), static_cast<SearchKinds>(c.number(1)), c.number(2), c.number(3), result<SearchResults>(c, [](const SearchResults &r) {
            return "results " + std::to_string(r.requested) + " " + std::to_string(r.present) + " " + std::to_string(r.tracks.items.size()) + " " +
                   std::to_string(r.albums.items.size()) + " " + std::to_string(r.artists.items.size()) + " " +
                   std::to_string(r.playlists.items.size());
        }));
    } else if (f == "album") {
        api.album(c.arg(0), result<Album>(c, [](const Album &a) { return "album " + a.id + " " + text(a.artist); }));
    } else if (f == "albumPage") {
        api.albumTracks(c.arg(0), c.number(1), c.number(2), tracks(c));
    } else if (f == "albumTracks" || f == "completeAlbumTracks") {
        api.allAlbumTracks(c.arg(0), f != "albumTracks", tracks(c));
    } else if (f == "topTracks") {
        api.artistTopTracks(c.arg(0), c.number(1), tracks(c));
    } else if (f == "artistAlbums") {
        api.artistAlbums(c.arg(0), c.number(1), albums(c));
    } else if (f == "favoriteTracks") {
        api.favoriteTracks(c.number(0), c.number(1), tracks(c));
    } else if (f == "allFavoriteTracks") {
        api.allFavoriteTracks(tracks(c));
    } else if (f == "favoriteAlbums") {
        api.favoriteAlbums(c.number(0), c.number(1), albums(c));
    } else if (f == "allFavoriteAlbums") {
        api.allFavoriteAlbums(albums(c));
    } else if (f == "addFavorite") {
        api.addFavoriteTrack(c.arg(0), success(c));
    } else if (f == "removeFavorite") {
        api.removeFavoriteTrack(c.arg(0), success(c));
    } else if (f == "playlists") {
        api.userPlaylists(list(c, &Playlist::uuid));
    } else if (f == "playlistPage") {
        api.playlistTracks(c.arg(0), c.number(1), c.number(2), tracks(c));
    } else if (f == "playlistTracks" || f == "completePlaylistTracks") {
        api.allPlaylistTracks(c.arg(0), f != "playlistTracks", tracks(c));
    } else if (f == "createPlaylist") {
        api.createPlaylist(c.arg(0), c.arg(1), result<Playlist>(c, [](const Playlist &p) { return "playlist " + p.uuid; }));
    } else if (f == "addTracks") {
        api.addTracks(commaList(c.arg(0)), c.arg(1), c.arg(2), success(c));
    } else if (f == "removeTracks") {
        std::set<std::int64_t> indexes;
        for (const std::string &n : commaList(c.arg(0))) indexes.insert(num::leadingInt(n));
        api.removeTracks({indexes.begin(), indexes.end()}, c.arg(1), c.arg(2), success(c));
    } else if (f == "deletePlaylist") {
        api.deletePlaylist(c.arg(0), success(c));
    } else if (f == "etag") {
        api.playlistETag(c.arg(0), result<std::string>(c, [](const std::string &tag) { return "etag " + tag; }));
    } else if (f == "folderTree") {
        api.playlistFolderTree(result<FolderTree>(c, [](const FolderTree &t) {
            return "tree " + nodes(t.folders) + " in " + std::to_string(t.requestCount);
        }));
    } else if (f == "isrc") {
        api.tracksByIsrc(c.arg(0), tracks(c));
    } else {
        c.done("no such call");
    }
}

std::string run(const recorded::Call &recordedCall) {
    const Texts answers = recorded::items(recordedCall.args[2]);
    const bool isUnordered = recordedCall.function == "artistAlbums";
    ClientHarness h;
    Texts requests, outcomes;
    g_log.clear();

    const auto signedIn = [&h](const std::string &who) -> std::optional<Session> {
        if (who == "nobody") return std::nullopt;
        return testSession("access", who == "no user" ? std::nullopt : OptionalText("1"),
                           who == "no country" ? std::nullopt : OptionalText("US"), h.inSeconds(who == "expired" ? -10 : 3600));
    };
    h.http->setAnswer([&](const HttpRequest &r) -> Result<HttpResponse> {
        std::size_t n = requests.size();
        requests.push_back(requestLine(r));
        // Three requests at once: each has an answer of its own.
        if (isUnordered) n = r.url.find("EPSANDSINGLES") != std::string::npos ? 1 : r.url.find("COMPILATIONS") != std::string::npos ? 2 : 0;
        // The last answer stands for all that follow.
        return answers.empty() ? answer("500") : answer(answers[std::min(n, answers.size() - 1)]);
    });
    h.api.setSession(signedIn(*recordedCall.args[0]));
    int refreshes = 0;
    h.api.setRefreshHandler([&](bool force, const std::function<void(bool)> &done) {
        g_log.push_back(force ? "(refresh, forced)" : "(refresh)");
        if (++refreshes == 1) h.api.setSession(signedIn("user"));
        done(refreshes == 1);
    });
    h.api.setAlbumNoter([](const ListOf<Album> &albums) {
        Texts ids;
        for (const auto &album : albums) ids.push_back(album->id);
        g_log.push_back("(noted " + text::join(ids, ",") + ")");
    });

    call(recordedCall.function, {h, h.api, recorded::items(recordedCall.args[1]), [&](std::string s) { outcomes.push_back(std::move(s)); }});
    h.runUntil([&] { return !outcomes.empty(); });
    CHECK_EQ(h.gates->shared.inUse(), 0);

    if (isUnordered) {
        std::ranges::sort(requests);
        std::ranges::sort(g_log);
    }
    Texts out = requests;
    out.insert(out.end(), g_log.begin(), g_log.end());
    for (const std::string &s : outcomes) out.push_back("-> " + s);
    return recorded::escaped(recorded::listed(out));
}

}

TEST(requests) {
    debugLoggingCacheRef() = true;
    setLogBackend([](LogLevel, const char *message) { g_log.emplace_back(message); });
    const auto calls = recorded::read(JL_FIXTURES "/requests.tsv");
    CHECK_EQ(calls.size(), 190u);
    for (const auto &recordedCall : calls) {
        const std::string now = run(recordedCall);
        const bool same = now == recordedCall.result;
        CHECK(same);
        if (!same) {
            std::printf("  requests.tsv:%d %s\n  got      %s\n  recorded %s\n", recordedCall.line, recordedCall.function.c_str(),
                        now.c_str(), recordedCall.result.c_str());
        }
    }
    setLogBackend(nullptr);
}
