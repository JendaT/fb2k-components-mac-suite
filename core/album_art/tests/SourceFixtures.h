#pragma once

#include "album_art/ArtworkSource.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

#include <fstream>
#include <iterator>

// sources.json was recorded from the Mac component when it still asked with NSURLSession: requests, replies and what
// became of them. What has changed since was edited by hand. All names in it are invented.
namespace fixtures {
using namespace jl;
using namespace jl::album_art;

inline const Json& all() {
    static const Json json = [] {
        std::ifstream file(JL_FIXTURES "/sources.json", std::ios::binary);
        const std::string s{std::istreambuf_iterator<char>(file), {}};
        auto read = parseJson(s);
        return read ? read.value() : Json();
    }();
    return json;
}

inline Json described(const std::vector<RemoteArtwork>& artwork) {
    Json out = Json::array();
    const auto link = [](const std::optional<std::string>& s) { return s ? Json::string(*s) : Json(); };
    for (const RemoteArtwork& a : artwork) {
        Json variants = Json::array();
        for (const std::string& v : a.variants) variants.push(Json::string(v));
        Json one = Json::object({{"source", Json::string(a.sourceId)}, {"name", Json::string(a.sourceName)}, {"thumbnail", link(a.thumbnailUrl)},
                               {"full", link(a.fullUrl)}, {"width", Json::number(a.resolution.w)}, {"height", Json::number(a.resolution.h)},
                               {"type", Json::integer(static_cast<int>(a.type))}, {"variants", variants}});
        if (!a.largerUrls.empty()) {
            Json larger = Json::array();
            for (const std::string& url : a.largerUrls) larger.push(Json::string(url));
            one.set("larger", larger);
        }
        out.push(one);
    }
    return out;
}

inline void checkSame(const Json& got, const Json& expected, const Json& what) {
    CHECK(got == expected);
    if (got != expected) std::printf("  %s\n  got %s\n  expected %s\n", writeJson(what).c_str(), writeJson(got).c_str(), writeJson(expected).c_str());
}

inline void checkParsed(std::string_view parser, std::size_t cases, const std::function<Json(std::string_view reply)>& parse) {
    std::size_t n = 0;
    for (const Json& c : arrayIn(all(), "parsed")) {
        if (c.stringOr("parser") != parser) continue;
        ++n;
        checkSame(parse(c.stringOr("reply")), *c.find("result"), c);
    }
    CHECK_EQ(n, cases);
}
inline void checkArtwork(std::string_view parser, std::size_t cases, std::vector<RemoteArtwork> (*parse)(std::string_view)) {
    checkParsed(parser, cases, [&](std::string_view reply) { return described(parse(reply)); });
}

inline TrackInfo trackOf(const Json& t) {
    TrackInfo info{.artist = t.stringOr("artist"), .albumArtist = t.stringOr("albumArtist"), .album = t.stringOr("album"), .title = {},
                   .releaseId = {}, .releaseGroupId = {}, .discogsReleaseId = {}, .file = {}, .folder = {}};
    if (const auto id = textIn(t, "releaseId")) info.releaseId = *id;
    return completed(std::move(info), "");
}

inline void checkUrls(std::string_view source, const std::function<std::string(const TrackInfo&)>& url) {
    CHECK_EQ(arrayIn(all(), "queries").size(), 12u);
    for (const Json& q : arrayIn(all(), "queries")) CHECK_EQ(url(trackOf(q)), q.stringOr(source));
}

struct Bench {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();

    // Lets all happen that needs no more time than given.
    void run(Millis time = Millis(0)) {
        do { executor->runAll(); } while (http->deliver());
        if (time.count() == 0) return;
        executor->advance(time);
        run();
    }
};

struct Outcome { int calls = 0; std::vector<RemoteArtwork> artwork; std::optional<SourceError> error; };
inline ArtworkSource::Done into(const std::shared_ptr<Outcome>& o) {
    return [o](std::vector<RemoteArtwork> artwork, std::optional<SourceError> error) { ++o->calls; o->artwork = std::move(artwork); o->error = std::move(error); };
}

// Searches whole: the requests in their order, headers included, and how each search ended. They have too little time for
// repeats, which RetryTests has.
inline void checkSearches(std::string_view source, std::size_t cases, const std::function<std::shared_ptr<ArtworkSource>(Bench&)>& make) {
    std::size_t n = 0;
    for (const Json& c : arrayIn(all(), "searches")) {
        if (c.stringOr("source") != source) continue;
        ++n;
        Bench b;
        const auto subject = make(b);
        CHECK_EQ(subject->id(), std::string(source));
        std::size_t next = 0;
        b.http->setAnswer([&](const HttpRequest& r) -> Result<HttpResponse> {
            const Json::Array& replies = arrayIn(c, "replies");
            if (next >= replies.size()) return Error{ErrorKind::Failed, 0, "asked too often"};
            const Json& reply = replies[next++];
            const std::string failure = reply.stringOr("failure");
            if (!failure.empty()) return Error{failure == "timeout" ? ErrorKind::Timeout : failure == "offline" ? ErrorKind::Unreachable : ErrorKind::Failed, 0, r.url + ": " + failure};
            return FakeHttp::text(static_cast<int>(reply.intOr("status", 0)), reply.stringOr("body"));
        });
        Json outcomes = Json::array(), requests = Json::array();
        for (const Json& t : arrayIn(c, "tracks")) {
            const auto outcome = std::make_shared<Outcome>();
            subject->search(trackOf(t), Millis(1000), into(outcome));
            b.run(Millis(10));
            CHECK_EQ(outcome->calls, 1);
            Json o = Json::object({{"artwork", described(outcome->artwork)}});
            if (outcome->error) {
                o.set("code", Json::integer(static_cast<int>(outcome->error->code)));
                o.set("message", Json::string(outcome->error->message));
            }
            outcomes.push(o);
        }
        for (const HttpRequest& r : b.http->requests()) {
            CHECK_EQ(r.idleTimeout.count(), 10000);
            Json headers = Json::object();
            for (const auto& [name, value] : r.headers) headers.set(name, Json::string(value));
            Json request = Json::object({{"method", Json::string(r.method)}, {"url", Json::string(r.url)}, {"headers", headers}});
            if (!r.body.empty()) request.set("body", Json::string(std::string(r.body.begin(), r.body.end())));
            requests.push(request);
        }
        checkSame(requests, *c.find("requests"), c);
        checkSame(outcomes, *c.find("outcomes"), c);
    }
    CHECK_EQ(n, cases);
}
}  // namespace fixtures
