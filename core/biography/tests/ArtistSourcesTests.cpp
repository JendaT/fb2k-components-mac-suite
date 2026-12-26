#include "biography/ArtistSources.h"
#include "biography/LastFmReply.h"
#include "common/tests/Fakes.h"
#include "Recorded.h"
#include <algorithm>
#include <map>
using namespace jl;
using namespace jl::biography;

namespace {
struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ManualExecutor executor{clock};
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    ArtistSources sources{http, executor, clock, log, {"KEY", "KEY", "KEY"}};

    void settle() {
        do { executor.runAll(); http->deliverAll(); } while (http->waiting() > 0 || hasWork());
    }
    // The second request to Commons is posted from the answer to the first.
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

Json described(const AudioDbArtist& a) { return described(a.images); }
Json described(const DeezerArtist& a) { return described(a.images); }

Json described(const std::vector<Namesake>& all) {
    Json out = Json::array();
    for (const Namesake& n : all) {
        Json one = Json::object();
        one.set("mbid", Json::string(n.mbid));
        one.set("name", Json::string(n.name));
        one.set("note", Json::string(n.note));
        one.set("score", Json::integer(n.score));
        out.push(std::move(one));
    }
    return out;
}

Json described(const ArtistLinks& l) { return l.wikidata.empty() ? Json() : Json::string(l.wikidata); }

// The record has the numbers and the domain that each service has of its own.
Json described(const Error& e, const std::string& source) {
    using enum Problem;
    static const std::map<std::string, std::vector<Problem>> numbers{
        {"lastfm", {Other, Network, InvalidReply, NotFound, Busy, Cancelled}},
        {"musicbrainz", {Other, Network, InvalidReply, NotFound, Busy, Cancelled}},
        {"fanarttv", {Other, Network, InvalidReply, NotFound, Busy, Timeout, Cancelled, NoId}},
        {"audiodb", {Other, Network, InvalidReply, NotFound, OtherArtist, Busy, Timeout, Cancelled}},
        {"deezer", {Other, Network, InvalidReply, NotFound, Busy, Cancelled}}};
    Json out = Json::object();
    out.set("message", Json::string(e.message));
    const auto known = numbers.find(source);
    CHECK(known != numbers.end());
    if (known == numbers.end()) return out;
    const std::ptrdiff_t code = std::ranges::find(known->second, static_cast<Problem>(e.code)) - known->second.begin();
    out.set("error", Json::string("com.foobar2000.biography." + source));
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
        w.http->setAnswer([&](const HttpRequest& r) { return answer(r, replies.empty() ? Json::object() : replies[std::min(next++, replies.size() - 1)]); });
        CancelToken cancel;
        if (const Json* cancelled = in.find("cancelled"); cancelled && cancelled->asBool().value()) cancel.cancel();

        int answers = 0;
        Json got;
        const auto done = [&](const auto& result) {
            ++answers;
            got = result ? described(result.value()) : described(result.error(), source == "musicbrainz-links" ? "musicbrainz" : source);
        };
        if (source == "lastfm") w.sources.lastFmBiography(name, cancel, done);
        else if (source == "musicbrainz") w.sources.namesakes(name, cancel, done);
        else if (source == "musicbrainz-links") w.sources.links(name, cancel, done);
        else if (source == "fanarttv") w.sources.imagesFromFanartTv(name, cancel, done);
        else if (source == "audiodb") w.sources.audioDb({.name = name}, cancel, done);
        else if (source == "deezer") w.sources.deezer({}, name, cancel, done);
        w.settle();
        for (int i = 0; i < 100 && answers == 0; ++i) { w.executor.advance(Millis(100)); w.settle(); }   // until it is asked again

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
    CHECK_EQ(asked, 191);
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

TEST(signs_in_a_name) {
    World w;
    w.sources.audioDb({.name = "Simon & Garfunkel"}, {}, [](const auto&) {});
    w.sources.lastFmBiography("+44", {}, [](const auto&) {});
    w.settle();
    w.sources.wikipediaIntro("en", "AC/DC & co", "Q1", {}, [](const auto&) {});
    w.settle();
    const auto all = w.http->requests();
    CHECK_EQ(all.size(), 3);
    const auto asked = [&](std::string_view part) { return std::ranges::any_of(all, [&](const HttpRequest& r) { return r.url.find(part) != r.url.npos; }); };
    CHECK(asked("/search.php?s=Simon%20%26%20Garfunkel"));
    CHECK(asked("&artist=%2B44&"));
    CHECK(asked("&titles=AC/DC%20%26%20co&"));
}

// ---- By the ID, on replies that were recorded

namespace {
// Answers each request with the first of these whose part is in its address.
struct Replies : World {
    Replies(std::vector<std::pair<std::string, std::string>> all) {
        http->setAnswer([all = std::move(all), recorded = recordedReplies()](const HttpRequest& r) {
            for (const auto& [part, name] : all) if (r.url.find(part) != r.url.npos) return FakeHttp::text(200, writeJson(*recorded.find(name)));
            return FakeHttp::text(404, "");
        });
    }
    std::string asked(std::size_t i) const { return i < http->requests().size() ? http->requests()[i].url : ""; }
};
const std::string kCommons = "https://commons.wikimedia.org/w/api.php?action=query&prop=imageinfo&iiprop=url%7Csize%7Cmime%7Cextmetadata&iiurlwidth=500"
                             "&iiextmetadatafilter=Artist%7CAttribution%7CLicenseShortName%7CLicenseUrl%7CCategories&format=json&formatversion=2&";
}

TEST(from_wikidata_to_wikipedia) {
    Replies w({{"wbgetentities", "wikidata Aes Dana"}, {"en.wikipedia", "wikipedia Aes Dana en"}, {"de.wikipedia", "wikipedia Aes Dana de"}});
    WikidataEntry entry;
    w.sources.wikidata("Q381814", {}, [&](const auto& r) { if (r) entry = r.value(); });
    w.settle();
    CHECK_EQ(entry.id, "Q381814");
    CHECK_EQ(w.asked(0), "https://www.wikidata.org/w/api.php?action=wbgetentities&ids=Q381814&props=sitelinks%7Cclaims&format=json");
    std::vector<std::string> ends;
    const auto end = [&](const Result<ArtistText>& r) { ends.push_back(r ? r.value().language : r.error().message); };
    w.sources.wikipediaIntro("de", entry.articles["de"], entry.id, {}, end);
    w.sources.wikipediaIntro("en", "Aes Dana", entry.id, {}, end);
    w.settle();
    CHECK(ends == std::vector<std::string>({"de", "No article about this artist"}));
    CHECK_EQ(w.asked(1), "https://de.wikipedia.org/w/api.php?action=query&prop=extracts%7Cinfo%7Cpageprops&ppprop=disambiguation%7Cwikibase_item&redirects=1&exintro=1&explaintext=1&inprop=url"
                         "&titles=Aes%20Dana%20(Ambient)&format=json&formatversion=2");
}

TEST(photos_at_commons) {
    Replies w({{"gcmtitle=Category:Asura", "commons Asura"}, {"titles=File:Solar", "commons Solar Fields"}, {"gcmtitle=Category:Murcof", "commons Murcof"}});
    std::vector<std::size_t> found;
    const auto count = [&](const auto& r) { found.push_back(r ? r.value().size() : 99); };
    w.sources.commonsImages({.id = "Q1", .category = "Asura (band)"}, {}, count);
    w.settle();
    CHECK_EQ(w.asked(0), kCommons + "generator=categorymembers&gcmtype=file&gcmlimit=50&gcmtitle=Category:Asura%20(band)");
    w.sources.commonsImages({.id = "Q1", .image = "Solar_Fields.jpg"}, {}, count);
    w.settle();
    CHECK_EQ(w.asked(1), kCommons + "titles=File:Solar%20Fields.jpg");
    w.pass(2000);
    w.sources.commonsImages({.id = "Q1", .image = "Murcof.jpg", .category = "Murcof"}, {}, count);
    w.settle();
    CHECK_EQ(w.http->requests().size(), 3);                        // it was in the category
    w.pass(2000);
    w.sources.commonsImages({.id = "Q1", .image = "Solar Fields.jpg", .category = "Asura (band)"}, {}, count);
    w.settle();
    w.pass(2000);
    w.settle();
    CHECK_EQ(w.http->requests().size(), 5);
    w.sources.commonsImages({.id = "Q1"}, {}, count);
    CHECK(found == std::vector<std::size_t>({8, 1, 1, 8, 0}));
}

TEST(the_right_one_of_four_at_deezer) {
    Replies w({{"/search/", "deezer Biosphere"}, {"/artist/8291", "deezer 8291"}});
    std::vector<DeezerArtist> found;
    const auto keep = [&](const auto& r) { if (r) found.push_back(r.value()); };
    w.sources.deezer({}, "Biosphere", {}, keep);
    w.sources.deezer({"8291", "7"}, "Biosphere", {}, keep);
    w.settle();
    CHECK_EQ(w.asked(1), "https://api.deezer.com/artist/8291");
    CHECK(found.size() == 2 && found[0].id == "8291" && found[1].id == "8291" && found[0].images.size() == 1 && found[0].images == found[1].images);
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"error": {"type": "DataException", "message": "no data", "code": 800}})"); });
    w.sources.deezer({"5"}, "Biosphere", {}, keep);
    w.settle();
    CHECK(found.size() == 3 && found[2].images.empty());
}

// Deezer and MediaWiki send their errors with status 200.
TEST(errors_in_a_reply) {
    using Ask = std::function<void(World&, std::function<void(std::string)>)>;
    const auto end = [](const std::function<void(std::string)>& done) {
        return [done](const auto& r) { done(r ? "found" : std::to_string(r.error().code)); };
    };
    const Ask byId = [&](World& w, auto done) { w.sources.deezer({"5"}, "Biosphere", {}, end(done)); };
    const Ask byName = [&](World& w, auto done) { w.sources.deezer({}, "Biosphere", {}, end(done)); };
    const Ask wikidata = [&](World& w, auto done) { w.sources.wikidata("Q1", {}, end(done)); };
    const Ask wikipedia = [&](World& w, auto done) { w.sources.wikipediaIntro("en", "A", "Q1", {}, end(done)); };
    const Ask category = [&](World& w, auto done) { w.sources.commonsImages({.id = "Q1", .category = "A"}, {}, end(done)); };
    const Ask image = [&](World& w, auto done) { w.sources.commonsImages({.id = "Q1", .image = "A.jpg"}, {}, end(done)); };
    const auto ends = [](const Ask& ask, const std::string& code) {
        World w;
        w.http->setAnswer([&](const HttpRequest&) { return FakeHttp::text(200, R"({"error": {"code": )" + code + R"(, "message": "m"}})"); });
        std::string out;
        ask(w, [&](const std::string& s) { out += s; });
        for (int i = 0; i < 300; ++i) { w.settle(); w.executor.advance(Millis(100)); }
        return out + " " + std::to_string(w.http->requests().size());
    };
    const auto after = [](Problem p, int requests) { return std::to_string(static_cast<int>(p)) + " " + std::to_string(requests); };
    for (const Ask& ask : {byId, byName}) {
        CHECK_EQ(ends(ask, "800"), "found 1");                     // nobody
        for (const char* code : {"4", "700"}) CHECK_EQ(ends(ask, code), after(Problem::Busy, 3));
        CHECK_EQ(ends(ask, "500"), after(Problem::Other, 1));
    }
    for (const Ask& ask : {wikidata, wikipedia, category, image}) {
        for (const char* code : {"\"ratelimited\"", "\"readonly\"", "\"maxlag\""}) CHECK_EQ(ends(ask, code), after(Problem::Busy, 3));
        CHECK_EQ(ends(ask, "\"internal_api_error_DBQueryError\""), after(Problem::Other, 1));
    }
    CHECK_EQ(ends(wikidata, "\"no-such-entity\""), after(Problem::NotFound, 1));
    CHECK_EQ(ends(category, "\"invalidcategory\""), "found 1");    // no pictures
}

TEST(audiodb_by_the_id) {
    World w;
    std::string mbid = "0A1B2C3D-1111-2222-3333-444455556666";
    w.http->setAnswer([&](const HttpRequest&) {
        return FakeHttp::text(200, R"({"artists": [{"strArtist": "Another Name", "strMusicBrainzID": ")" + mbid + R"(", "strBiographyEN": "Slow songs.", "strArtistThumb": "http://a"}]})");
    });
    std::vector<std::string> ends;
    const auto end = [&](const auto& r) { ends.push_back(r ? r.value().texts.at(0).text : std::to_string(r.error().code)); };
    const ArtistIdentity who{.name = "Quiet Harbour", .mbid = "0a1b2c3d-1111-2222-3333-444455556666"};
    w.sources.audioDb(who, {}, end);
    w.settle();
    mbid[0] = 'f';
    w.sources.audioDb(who, {}, end);
    w.settle();
    CHECK(ends == std::vector<std::string>({"Slow songs.", std::to_string(static_cast<int>(Problem::OtherArtist))}));
    CHECK_EQ(w.http->requests().at(0).url, "https://www.theaudiodb.com/api/v1/json/KEY/artist-mb.php?i=0a1b2c3d-1111-2222-3333-444455556666");
}

// ---- By the album

TEST(who_is_on_a_release) {
    World w;
    const std::string credits = R"("artist-credit": [{"name": "J. Murray", "artist": {"id": "0a1b2c3d-1111-2222-3333-444455556666", "name": "James Murray", "disambiguation": "ambient"}}])";
    w.http->setAnswer([&](const HttpRequest& r) {
        return FakeHttp::text(200, r.url.find("/release/") != r.url.npos ? "{" + credits + "}" : R"({"releases": [{"title": "Floods", )" + credits + "}]}");
    });
    std::vector<Namesake> on, by;
    w.sources.artistsOnRelease("AABBCCDD-1111-2222-3333-444455556666", {}, [&](const auto& r) { if (r) on = r.value(); });
    w.settle();
    w.pass(1100);
    w.sources.artistsByAlbum("James \"J\" Murray", "Floods & Co", {}, [&](const auto& r) { if (r) by = r.value(); });
    w.settle();
    const std::string id = "0a1b2c3d-1111-2222-3333-444455556666";
    const std::vector<Namesake> both{{id, "J. Murray", "ambient"}, {id, "James Murray", "ambient"}};
    CHECK(on == both);
    CHECK(by == both);
    const auto all = w.http->requests();
    CHECK_EQ(all.size(), 2);
    CHECK_EQ(all.at(0).url, "https://musicbrainz.org/ws/2/release/AABBCCDD-1111-2222-3333-444455556666?inc=artist-credits&fmt=json");
    CHECK_EQ(all.at(1).url, "https://musicbrainz.org/ws/2/release?query=release:%22Floods%20%26%20Co%22%20AND%20artist:%22James%20%5C%22J%5C%22%20Murray%22&fmt=json&limit=25");
}

TEST(audiodb_says_whose_the_images_are) {
    World w;
    w.http->setAnswer([](const HttpRequest&) {
        return FakeHttp::text(200, R"({"artists": [{"strArtist": "Quiet Harbour", "strMusicBrainzID": "0A1B2C3D-1111-2222-3333-444455556666", "strArtistThumb": "http://a"}]})");
    });
    AudioDbArtist got;
    w.sources.audioDb({.name = "Quiet Harbour"}, {}, [&](const auto& r) { if (r) got = r.value(); });
    w.settle();
    CHECK(got.images.size() == 1 && got.mbid == "0a1b2c3d-1111-2222-3333-444455556666");
    bool refused = false;                                          // an article makes it another artist
    w.sources.audioDb({.name = "The Quiet Harbour"}, {}, [&](const auto& r) { refused = !r && r.error().code == static_cast<int>(Problem::OtherArtist); });
    w.settle();
    CHECK(refused);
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
    w.sources.audioDb({.name = "Quiet Harbour"}, {}, [](const auto&) {});
    w.sources.namesakes("Quiet Harbour", {}, [](const auto&) {});
    w.sources.links(kId, {}, [](const auto&) {});       // the same service as the one before
    w.executor.runAll();
    CHECK_EQ(w.http->requests().size(), 5 + 1 + 1);
    w.pass(1020);
    CHECK_EQ(w.http->requests().size(), 7 + 1 + 2);
}

// ---- Asked again

namespace {
// Answers one status after the other, then 200 for good, and notes what became of a request.
struct Busy : World {
    std::vector<HttpResponse> answers;
    std::string end;
    Busy(std::vector<HttpResponse> all) : answers(std::move(all)) {
        http->setAnswer([this](const HttpRequest&) {
            if (answers.empty()) return FakeHttp::text(200, R"({"artistbackground": [{"url": "https://img.example/1.jpg"}], "artist": {"name": "Quiet Harbour"}})");
            const HttpResponse next = answers.front();
            answers.erase(answers.begin());
            return next;
        });
    }
    auto done() {
        return [this](const auto& r) { CHECK(end.empty()); end = r ? "found" : std::to_string(r.error().code) + " " + r.error().message; };
    }
    std::size_t after(int ms) { for (int i = 0; i < ms; i += 10) { executor.runAll(); http->deliverAll(); executor.advance(Millis(10)); } executor.runAll(); return http->requests().size(); }
};
const std::string kBusy = std::to_string(static_cast<int>(Problem::Busy)) + " The service is busy";
}

TEST(a_busy_service_is_asked_again) {
    Busy w({FakeHttp::text(503, "")});
    w.sources.imagesFromFanartTv(kId, {}, w.done());
    CHECK_EQ(w.after(1400), 1);
    CHECK_EQ(w.end, "");
    w.after(300);
    w.http->deliverAll();
    CHECK_EQ(w.http->requests().size(), 2);
    CHECK_EQ(w.end, "found");
    CHECK_EQ(w.log->all.at(0), "[Gallery/FanartTV] Busy, asking again in 1.50s");
}

TEST(a_service_says_when) {
    HttpResponse later = FakeHttp::text(429, "");
    later.headers = {{"Retry-After", "4"}};
    Busy w({later});
    w.sources.links(kId, {}, w.done());
    CHECK_EQ(w.after(500), 1);
    std::string other;
    w.sources.namesakes("Quiet Harbour", {}, [&](const auto&) { other = "answered"; });   // the same service: waits too
    CHECK_EQ(w.after(3300), 1);
    CHECK_EQ(w.after(400), 2);
    w.after(1500);
    CHECK_EQ(w.http->requests().size(), 3);
    CHECK_EQ(other, "answered");
    CHECK_EQ(w.end, "found");
}

TEST(musicbrainz_refuses_many) {
    HttpResponse soon = FakeHttp::text(503, "");
    soon.headers = {{"Retry-After", "1"}};
    Busy w(std::vector<HttpResponse>(9, soon));
    w.sources.links(kId, {}, w.done());
    CHECK(w.after(4900) <= 5);                                     // no faster than one a second
    CHECK_EQ(w.end, "");
    CHECK_EQ(w.after(6000), 10);
    CHECK_EQ(w.end, "found");
}

TEST(a_service_that_stays_busy) {
    Busy w(std::vector<HttpResponse>(3, FakeHttp::text(503, "")));
    w.sources.lastFmBiography("Quiet Harbour", {}, w.done());
    CHECK_EQ(w.after(4400), 2);
    CHECK_EQ(w.end, "");
    CHECK_EQ(w.after(300), 3);
    CHECK_EQ(w.end, kBusy);
    CHECK_EQ(w.after(20000), 3);
}

TEST(wikimedia_wants_more_time) {
    Busy w({FakeHttp::text(429, "")});
    w.sources.wikidata("Q1", {}, w.done());
    CHECK_EQ(w.after(4900), 1);
    CHECK_EQ(w.after(300), 2);
}

TEST(cancelled_before_it_is_asked_again) {
    Busy w({FakeHttp::text(503, "")});
    const CancelToken cancel;
    w.sources.deezer({}, "Quiet Harbour", cancel, w.done());
    CHECK_EQ(w.after(500), 1);
    cancel.cancel();
    CHECK_EQ(w.after(200), 1);
    CHECK_EQ(w.end, std::to_string(static_cast<int>(Problem::Cancelled)) + " Request cancelled");
    CHECK_EQ(w.after(5000), 1);
}

TEST(a_lost_connection) {
    World w;
    int asked = 0;
    w.http->setAnswer([&](const HttpRequest& r) -> Result<HttpResponse> {
        if (++asked < 3) return Error{ErrorKind::Unreachable, 0, r.url};
        return FakeHttp::text(200, R"({"data": []})");
    });
    bool found = false;
    w.sources.deezer({}, "Quiet Harbour", {}, [&](const auto& r) { found = static_cast<bool>(r); });
    for (int i = 0; i < 50; ++i) { w.executor.runAll(); w.http->deliverAll(); w.pass(100); }
    CHECK_EQ(asked, 3);
    CHECK(found);
}

TEST(sources_that_are_gone_before_another_try) {
    ManualExecutor executor;
    const auto http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(503, ""); });
    int ends = 0;
    {
        ArtistSources sources(http, executor, std::make_shared<ManualClock>(), std::make_shared<Lines>(), {});
        sources.deezer({}, "Quiet Harbour", {}, [&](const auto& r) { ends += !r; });
        executor.runAll();
    }
    http->deliverAll();
    for (int i = 0; i < 50; ++i) { executor.advance(Millis(100)); executor.runAll(); }
    CHECK_EQ(ends, 1);
    CHECK_EQ(http->requests().size(), 1);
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

TEST(cancelled_between_the_two_requests_to_commons) {
    World w;
    const CancelToken cancel;
    w.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, "{}"); });
    int cancelled = 0;
    w.sources.commonsImages({.id = "Q1", .image = "A.jpg", .category = "A"}, cancel, [&](const auto& r) { cancelled += !r && r.error().kind == ErrorKind::Cancelled; });
    w.executor.runAll();
    w.http->deliver();
    cancel.cancel();
    w.settle();
    w.pass(200);
    CHECK_EQ(cancelled, 1);
    CHECK_EQ(w.http->requests().size(), 1);
}

TEST(sources_that_are_gone_before_the_second_request) {
    ManualExecutor executor;
    const auto http = std::make_shared<FakeHttp>([](const HttpRequest&) { return FakeHttp::text(200, "{}"); });
    int cancelled = 0;
    {
        ArtistSources sources(http, executor, std::make_shared<ManualClock>(), std::make_shared<Lines>(), {});
        sources.commonsImages({.id = "Q1", .image = "A.jpg", .category = "A"}, {}, [&](const auto& r) { cancelled += !r && r.error().kind == ErrorKind::Cancelled; });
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
    w.sources.namesakes("", {}, end);
    w.sources.artistsByAlbum("Quiet Harbour", "", {}, end);
    w.sources.artistsOnRelease("not-an-id", {}, end);
    w.sources.links("not-an-id", {}, end);
    w.sources.wikidata("", {}, end);
    w.sources.imagesFromFanartTv("", {}, end);
    w.sources.audioDb({.name = ""}, {}, end);
    w.sources.deezer({}, "", {}, end);
    CHECK(ends == std::vector<std::string>({"Artist name required", "Artist and album required", "Malformed MusicBrainz ID", "Malformed MusicBrainz ID", "Wikidata QID required", "MusicBrainz ID required",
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
        const auto clock = std::make_shared<ManualClock>();
        ManualExecutor executor(clock);
        ArtistSources sources(http, executor, clock, log, {"SECRET", "SECRET", "SECRET"});
        http->setAnswer([&](const HttpRequest& r) -> Result<HttpResponse> {
            return Error{ErrorKind::Unreachable, -1009, said.starts_with("URL") ? r.url + said.substr(3) : said};
        });
        std::vector<std::string> messages;
        const auto end = [&](const auto& r) { messages.push_back(r ? "" : r.error().message); };
        sources.lastFmBiography("Quiet Harbour", {}, end);
        sources.imagesFromFanartTv(kId, {}, end);
        sources.audioDb({.name = "Quiet Harbour"}, {}, end);
        sources.deezer({}, "Quiet Harbour", {}, end);
        for (int i = 0; i < 50; ++i) { executor.runAll(); http->deliverAll(); executor.advance(Millis(100)); }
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
    w.sources.audioDb({.name = "Quiet Harbour"}, {}, [](const auto&) {});
    w.settle();
    w.sources.deezer({}, "Quiet Harbour", {}, [](const auto&) {});
    w.settle();
    CHECK(w.log->all == std::vector<std::string>({
        "[Gallery/AudioDB] Artist mismatch: 'Loud Mountain' vs 'Quiet Harbour', discarding",
        "[Gallery/Deezer] Searching: https://api.deezer.com/search/artist?q=Quiet%20Harbour&limit=5",
        "[Gallery/Deezer] Matched: Quiet Harbour", "[Gallery/Deezer] 1 images for Quiet Harbour"}));
}
