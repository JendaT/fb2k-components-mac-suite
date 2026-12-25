#include "biography/ArtistSources.h"
#include "biography/BiographyText.h"
#include "biography/LastFmReply.h"
#include "common/tests/Fakes.h"
#include "Recorded.h"
#include <algorithm>
#include <map>
using namespace jl;
using namespace jl::biography;

namespace {
struct Lines final : Log {
    std::vector<std::string> all;
    void line(std::string_view s) override { all.emplace_back(s); }
};

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ManualExecutor executor{clock};
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    ArtistSources sources{http, executor, clock, log, {"KEY", "KEY", "KEY"}};

    void settle() {
        do { executor.runAll(); http->deliverAll(); } while (http->waiting() > 0 || hasWork());
    }
    // The second request to Wikipedia is posted from the answer to the first.
    bool hasWork() { const std::size_t before = http->requests().size(); executor.runAll(); return http->requests().size() != before; }
    void pass(int ms) { for (int i = 0; i < ms; i += 10) { executor.advance(Millis(10)); executor.runAll(); } }
};

// ---- Values as the record has them

Json described(const std::vector<ArtistImage>& images) {
    Json out = Json::array();
    for (const ArtistImage& i : images) {
        Json one = Json::object();
        one.set("url", Json::string(i.url));
        one.set("thumbnail", textOrNull(i.thumbnailUrl));
        one.set("type", Json::integer(static_cast<int>(i.type)));
        one.set("source", Json::integer(static_cast<int>(i.source)));
        one.set("likes", Json::integer(i.likes));
        one.set("width", Json::number(i.originalSize.w));
        one.set("height", Json::number(i.originalSize.h));
        out.push(std::move(one));
    }
    return out;
}

Json described(const Biography& b) {
    Json out = Json::object();
    const auto text = [&](const char* key, const std::optional<std::string>& s) { if (s) out.set(key, Json::string(*s)); };
    text("name", b.artistName); text("mbid", b.mbid); text("biography", b.biography); text("summary", b.summary); text("language", b.language);
    text("image", b.imageUrl); text("genre", b.genre); text("country", b.country); text("sourceName", std::string(sourceName(b.source)));
    out.set("source", Json::integer(static_cast<int>(b.source)));
    out.set("imageSource", Json::integer(static_cast<int>(b.imageSource)));
    out.set("imageType", Json::integer(static_cast<int>(b.imageType)));
    // The record has them without a sign.
    const auto count = [](std::int64_t n) { return parseJson(std::to_string(static_cast<std::uint64_t>(n)), {.allowFragment = true}).value(); };
    out.set("listeners", count(b.listeners));
    out.set("playcount", count(b.playcount));
    out.set("hasBiography", Json::boolean(b.hasBiography()));
    if (b.tags) {
        Json tags = Json::array();
        for (const std::string& t : *b.tags) tags.push(Json::string(t));
        out.set("tags", std::move(tags));
    }
    if (b.similar) {
        Json all = Json::array();
        for (const SimilarArtist& s : *b.similar) {
            Json one = Json::object();
            one.set("name", Json::string(s.name));
            one.set("thumbnail", textOrNull(s.thumbnailUrl));
            one.set("mbid", textOrNull(s.mbid));
            all.push(std::move(one));
        }
        out.set("similar", std::move(all));
    }
    return out;
}
Json described(const std::string& s) { return Json::string(s); }
Json described(const std::optional<std::string>& s) { return textOrNull(s); }

// The record has the numbers and the domain that each service had of its own.
Json described(const Error& e, const std::string& source) {
    using enum Problem;
    static const std::map<std::string, std::vector<Problem>> numbers{
        {"lastfm", {Other, Network, InvalidReply, NotFound, RateLimited, Cancelled}},
        {"musicbrainz", {Other, Network, InvalidReply, NotFound, RateLimited, Cancelled}},
        {"wikipedia", {Other, Network, InvalidReply, NotFound, Cancelled}},
        {"fanarttv", {Other, Network, InvalidReply, NotFound, RateLimited, Timeout, Cancelled, NoId}},
        {"audiodb", {Other, Network, InvalidReply, NotFound, OtherArtist, RateLimited, Timeout, Cancelled}}};
    Json out = Json::object();
    out.set("message", Json::string(e.message));
    const auto known = numbers.find(source);
    std::ptrdiff_t code = e.code;
    if (known != numbers.end()) code = std::ranges::find(known->second, static_cast<Problem>(e.code)) - known->second.begin();
    out.set("error", Json::string(known == numbers.end() ? "NSURLErrorDomain" : "com.foobar2000.biography." + source));
    out.set("code", Json::integer(code));
    return out;
}

Result<HttpResponse> answer(const HttpRequest& r, const Json& reply) {
    if (const std::int64_t failure = reply.intOr("failure", 0))
        return Error{failure == -1001 ? ErrorKind::Timeout : ErrorKind::Unreachable, static_cast<int>(failure), r.url + ": no luck"};
    return FakeHttp::text(static_cast<int>(reply.intOr("status", 200)), reply.stringOr("body"));
}
}

// ---- On record

TEST(recorded_requests) {
    int asked = 0;
    for (const Json& c : recorded("requests.json")) {
        if (c.stringOr("what") != "ask") continue;
        ++asked;
        const Json& in = *c.find("in");
        const Json& out = *c.find("out");
        const std::string source = in.stringOr("source"), name = in.stringOr("name");
        World w;
        std::size_t next = 0;
        const Json::Array& replies = *in.find("replies")->asArray();
        w.http->setAnswer([&](const HttpRequest& r) { return answer(r, next < replies.size() ? replies[next++] : Json::object()); });
        CancelToken cancel;
        if (const Json* cancelled = in.find("cancelled"); cancelled && cancelled->asBool().value()) cancel.cancel();

        int answers = 0;
        Json got;
        const auto done = [&](const auto& result) {
            ++answers;
            got = result ? described(result.value()) : described(result.error(), source == "musicbrainz-links" ? "musicbrainz" : source);
        };
        if (source == "lastfm") w.sources.lastFmBiography(name, cancel, done);
        else if (source == "musicbrainz") w.sources.lookUpArtistId(name, cancel, done);
        else if (source == "musicbrainz-links") w.sources.lookUpWikidataId(name, cancel, done);
        else if (source == "wikipedia") w.sources.wikipediaText(name, cancel, done);
        else if (source == "fanarttv") w.sources.imagesFromFanartTv(name, cancel, done);
        else if (source == "audiodb") w.sources.imagesFromAudioDb(name, cancel, done);
        else if (source == "deezer") w.sources.imagesFromDeezer(name, cancel, done);
        w.settle();

        const std::string what = source + " " + writeJson(in);
        CHECK_EQ(answers, 1);
        same(got, *out.find("result"), what, __LINE__);
        Json requests = Json::array();
        for (const HttpRequest& r : w.http->requests()) {
            requests.push(Json::string(r.method + " " + r.url));
            CHECK_EQ(r.idleTimeout.count(), out.intOr("timeout", 0) * 1000);
            CHECK_EQ(r.totalTimeout.count(), 0);
            CHECK_EQ(header(r.headers, "Accept"), out.find("headers")->stringOr("Accept"));
        }
        same(requests, *out.find("requests"), what, __LINE__);
    }
    CHECK_EQ(asked, 216);
}

TEST(recorded_artists_of_lastfm) {
    int read = 0;
    for (const Json& c : recorded("requests.json")) {
        if (c.stringOr("what") != "parse") continue;
        ++read;
        const Json& out = *c.find("out");
        const auto b = readLastFmArtist(*c.find("in")->find("artist"), "Asked For", WallTime());
        Json expected = out;
        if (out.asString()) expected = Json();                     // stopped the program: refused
        // So did a tag without a name, once the panel showed it: left out.
        else if (const Json* tags = out.find("tags"); tags && *tags == json("[null]")) expected.set("tags", Json::array());
        same(b ? described(*b) : Json(), expected, writeJson(c), __LINE__);
    }
    CHECK_EQ(read, 15);
}

// ---- Waiting. Fanart.tv lets 5 through at once and then 2 a second.

constexpr const char* kId = "0a1b2c3d-1111-2222-3333-444455556666";

TEST(requests_wait_for_their_turn_in_order) {
    World w;
    std::vector<int> done;
    for (int i = 0; i < 8; ++i) w.sources.imagesFromFanartTv(kId, {}, [&done, i](const auto&) { done.push_back(i); });
    CHECK_EQ(w.http->requests().size(), 0);                        // never inside the call
    w.executor.runAll();
    CHECK_EQ(w.http->requests().size(), 5);
    w.pass(480);
    CHECK_EQ(w.http->requests().size(), 5);
    w.pass(40);
    CHECK_EQ(w.http->requests().size(), 6);
    w.pass(1000);
    CHECK_EQ(w.http->requests().size(), 8);
    w.http->deliverAll();
    CHECK(done == std::vector<int>({0, 1, 2, 3, 4, 5, 6, 7}));
}

TEST(services_do_not_wait_for_each_other) {
    World w;
    for (int i = 0; i < 9; ++i) w.sources.imagesFromFanartTv(kId, {}, [](const auto&) {});
    w.sources.imagesFromAudioDb("Quiet Harbour", {}, [](const auto&) {});
    w.sources.lookUpArtistId("Quiet Harbour", {}, [](const auto&) {});
    w.sources.lookUpWikidataId(kId, {}, [](const auto&) {});       // the same service as the one before
    w.executor.runAll();
    CHECK_EQ(w.http->requests().size(), 5 + 1 + 1);
    w.pass(1020);
    CHECK_EQ(w.http->requests().size(), 7 + 1 + 2);
}

// TheAudioDB gives one more in 2 seconds, but a wall clock that was set back gives none.
TEST(after_five_seconds_a_request_goes_anyway) {
    World w;
    for (int i = 0; i < 7; ++i) w.sources.imagesFromAudioDb("Quiet Harbour", {}, [](const auto&) {});
    w.executor.runAll();
    CHECK_EQ(w.http->requests().size(), 5);
    w.clock->setWall(w.clock->wall() - std::chrono::hours(1));
    w.pass(4900);
    CHECK_EQ(w.http->requests().size(), 5);
    w.pass(200);
    CHECK_EQ(w.http->requests().size(), 6);
    w.pass(4700);
    CHECK_EQ(w.http->requests().size(), 6);
    w.pass(300);
    CHECK_EQ(w.http->requests().size(), 7);
}

TEST(cancelled_while_it_waits) {
    World w;
    for (int i = 0; i < 5; ++i) w.sources.imagesFromFanartTv(kId, {}, [](const auto&) {});
    const CancelToken cancel;
    std::vector<std::string> ends;
    w.sources.imagesFromFanartTv(kId, cancel, [&](const auto& r) { ends.push_back(r ? "images" : r.error().message); });
    w.sources.imagesFromFanartTv(kId, {}, [](const auto&) {});
    w.executor.runAll();
    cancel.cancel();
    w.pass(120);                                                   // seen within a tenth of a second
    CHECK(ends == std::vector<std::string>({"Request cancelled"}));
    CHECK_EQ(w.http->requests().size(), 5);
    w.pass(400);                                                   // and the next one has the token it didn't take
    CHECK_EQ(w.http->requests().size(), 6);
    w.http->deliverAll();
    CHECK_EQ(ends.size(), 1);
}

TEST(cancelled_while_it_is_answered) {
    World w;
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"artist": {"name": "Quiet Harbour"}})"); });
    const CancelToken cancel;
    std::vector<Error> ends;
    w.sources.lastFmBiography("Quiet Harbour", cancel, [&](const Result<Biography>& r) { if (!r) ends.push_back(r.error()); });
    w.executor.runAll();
    CHECK_EQ(w.http->waiting(), 1);
    cancel.cancel();
    w.http->deliverAll();
    CHECK(ends.size() == 1 && ends[0].kind == ErrorKind::Cancelled && ends[0].code == static_cast<int>(Problem::Cancelled));
}

TEST(cancelled_between_the_two_requests_to_wikipedia) {
    World w;
    const CancelToken cancel;
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": "Quiet Harbour"}}}}})"); });
    int cancelled = 0;
    w.sources.wikipediaText("Q1", cancel, [&](const Result<std::string>& r) { cancelled += !r && r.error().kind == ErrorKind::Cancelled; });
    w.executor.runAll();
    w.http->deliver();
    cancel.cancel();
    w.settle();
    CHECK_EQ(cancelled, 1);
    CHECK_EQ(w.http->requests().size(), 1);
}

TEST(sources_that_are_gone_before_the_second_request) {
    ManualExecutor executor;
    const auto http = std::make_shared<FakeHttp>([](const HttpRequest&) {
        return FakeHttp::text(200, R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": "Quiet Harbour"}}}}})");
    });
    int cancelled = 0;
    {
        ArtistSources sources(http, executor, std::make_shared<ManualClock>(), std::make_shared<Lines>(), {});
        sources.wikipediaText("Q1", {}, [&](const Result<std::string>& r) { cancelled += !r && r.error().kind == ErrorKind::Cancelled; });
        executor.runAll();
    }
    http->deliverAll();
    executor.runAll();
    CHECK_EQ(cancelled, 1);
}

TEST(sources_that_are_gone_send_nothing_more) {
    const auto clock = std::make_shared<ManualClock>();
    ManualExecutor executor(clock);
    const auto http = std::make_shared<FakeHttp>();
    int answered = 0, cancelled = 0;
    {
        ArtistSources sources(http, executor, clock, std::make_shared<Lines>(), {});
        for (int i = 0; i < 9; ++i)
            sources.imagesFromFanartTv(kId, {}, [&](const Result<std::vector<ArtistImage>>& r) {
                ++answered;
                cancelled += !r && r.error().kind == ErrorKind::Cancelled;
            });
        executor.runAll();
        CHECK_EQ(http->requests().size(), 5);
    }
    for (int i = 0; i < 50; ++i) { executor.advance(Millis(100)); executor.runAll(); }
    CHECK_EQ(http->requests().size(), 5);
    CHECK_EQ(cancelled, 4);
    http->deliverAll();                                            // those that were sent are answered as ever
    CHECK_EQ(answered, 9);
    CHECK_EQ(cancelled, 4);
}

// ---- Nothing to ask for: answered at once

TEST(without_a_name) {
    World w;
    std::vector<std::string> ends;
    const auto end = [&](const auto& r) { ends.push_back(r ? "none" : r.error().message); };
    w.sources.lookUpArtistId("", {}, end);
    w.sources.lookUpWikidataId("not-an-id", {}, end);
    w.sources.wikipediaText("", {}, end);
    w.sources.imagesFromFanartTv("", {}, end);
    w.sources.imagesFromAudioDb("", {}, end);
    w.sources.imagesFromDeezer("", {}, end);
    CHECK(ends == std::vector<std::string>({"Artist name required", "Malformed MusicBrainz ID", "Wikidata QID required", "MusicBrainz ID required",
                                            "Artist name required", "none"}));
    w.settle();
    CHECK_EQ(w.http->requests().size(), 0);
}

// ---- The keys are in addresses only

TEST(no_key_in_a_message_or_the_log) {
    const std::pair<std::string, std::string> cases[] = {              // what the connection says, what is shown
        {"URL: The Internet connection appears to be offline.", "The Internet connection appears to be offline."},
        {"https://redirected.example/?api_key=SECRET: No.", "No."}, {"URL: see https://elsewhere.example/?api_key=SECRET", "The connection failed."},
        {"URL", "The connection failed."}, {"", "The connection failed."}, {"other: https://elsewhere.example/?api_key=SECRET", "The connection failed."}};
    for (const auto& [said, shown] : cases) {
        auto http = std::make_shared<FakeHttp>();
        const auto log = std::make_shared<Lines>();
        ManualExecutor executor;
        ArtistSources sources(http, executor, std::make_shared<ManualClock>(), log, {"SECRET", "SECRET", "SECRET"});
        http->setAnswer([&](const HttpRequest& r) -> Result<HttpResponse> {
            return Error{ErrorKind::Unreachable, -1009, said.starts_with("URL") ? r.url + said.substr(3) : said};
        });
        std::vector<std::string> messages;
        const auto end = [&](const auto& r) { messages.push_back(r ? "" : r.error().message); };
        sources.lastFmBiography("Quiet Harbour", {}, end);
        sources.imagesFromFanartTv(kId, {}, end);
        sources.imagesFromAudioDb("Quiet Harbour", {}, end);
        sources.imagesFromDeezer("Quiet Harbour", {}, end);
        executor.runAll();
        http->deliverAll();
        CHECK(messages == std::vector<std::string>(4, shown));
        CHECK(!log->all.empty());
        for (const std::string& line : log->all) CHECK(line.find("SECRET") == line.npos);
    }
}

TEST(timeouts) {
    World w;
    w.http->setAnswer([](const HttpRequest& r) -> Result<HttpResponse> { return Error{ErrorKind::Timeout, 0, r.url}; });
    std::vector<std::string> messages;
    const auto end = [&](const auto& r) { messages.push_back(r ? "" : r.error().message); };
    w.sources.lastFmBiography("Quiet Harbour", {}, end);
    w.sources.imagesFromFanartTv(kId, {}, end);
    w.executor.runAll();
    w.executor.advance(Millis(10250));
    w.http->deliverAll();
    CHECK(messages == std::vector<std::string>({"The request timed out.", "Request timed out"}));
    CHECK(w.log->all == std::vector<std::string>({"[Biography] Network error: The request timed out.", "[Gallery/FanartTV] Timeout after 10.25s"}));
}

TEST(log_of_the_galleries) {
    World w;
    w.http->setAnswer([](const HttpRequest& r) {
        if (r.url.find("deezer") != r.url.npos) return FakeHttp::text(200, R"({"data": [{"name": "Quiet Harbour", "picture_xl": "https://img.example/a.jpg"}]})");
        return FakeHttp::text(200, R"({"artists": [{"strArtist": "Loud Mountain"}]})");
    });
    w.sources.imagesFromAudioDb("Quiet Harbour", {}, [](const auto&) {});
    w.settle();
    w.sources.imagesFromDeezer("Quiet Harbour", {}, [](const auto&) {});
    w.settle();
    CHECK(w.log->all == std::vector<std::string>({
        "[Gallery/AudioDB] Artist mismatch: 'Loud Mountain' vs 'Quiet Harbour', discarding",
        "[Gallery/Deezer] Searching: https://api.deezer.com/search/artist?q=Quiet%20Harbour&limit=5",
        "[Gallery/Deezer] Matched: Quiet Harbour", "[Gallery/Deezer] 1 images for Quiet Harbour"}));
}
