#include "simplaylist/DropPlan.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::simplaylist;
using Kind = DropPlan::Kind;
using Strings = std::vector<std::string>;

namespace {
const std::string kUnreadable = "http://exa mple.com/";

struct Offered final : DropReader {
    std::optional<drag::OrderedDrop> entityList; std::optional<Payload> own; std::optional<Strings> tidal; std::optional<Locations> native;
    std::optional<Strings> fileUrls, addresses; std::optional<std::string> string;
    std::string asked;                                             // the questions' first letters
    std::optional<drag::OrderedDrop> entities() override { asked += 'e'; return entityList; }
    std::optional<Payload> payload() override { asked += 'p'; return own; }
    std::optional<Strings> tidalRows() override { asked += 't'; return tidal; }
    std::optional<Locations> locations() override { asked += 'l'; return native; }
    std::optional<Strings> files() override { asked += 'f'; return fileUrls; }
    std::optional<Strings> webUrls() override { asked += 'w'; return addresses; }
    std::optional<std::string> text() override { asked += 's'; return string; }
};
Offered everything() {
    Offered o;
    o.entityList = drag::OrderedDrop{{"file:///m/e.flac"}, {1}, true, 0};
    o.own = DropReader::Payload{.paths = {"/m/p.flac"}};
    o.tidal = Strings{"tidal://track/1"};
    o.native = DropReader::Locations{{"/m/l.flac"}, {2}};
    o.fileUrls = Strings{"file:///m/f.flac"};
    o.addresses = Strings{"https://example.com/w?sig=secret"};
    o.string = "https://example.com/s";
    return o;
}
}

TEST(theOrder) {
    Offered o = everything();
    auto p = planDrop(o, true, false);
    CHECK(p && p->kind == Kind::Capture && p->move && o.asked.empty());
    p = planDrop(o, true, true);
    CHECK(p && p->kind == Kind::Capture && !p->move && p->notes.empty() && p->debugNotes.empty());

    const auto next = [&](Kind kind, const char* asked) {
        o.asked.clear();
        auto plan = planDrop(o, false, true);
        CHECK(plan && plan->kind == kind && !plan->move);
        CHECK_EQ(o.asked, asked);                                  // nothing after the one taken
        return plan.value_or(DropPlan{});
    };
    DropPlan plan = next(Kind::Locations, "e");
    CHECK((plan.paths == Strings{"file:///m/e.flac"}) && plan.subsongs == std::vector<std::uint32_t>{1});
    CHECK((plan.notes == Strings{"[SimPlaylist] Entity list drop: 1 tracks"}));
    o.entityList.reset();
    plan = next(Kind::Paths, "ep");
    CHECK((plan.paths == Strings{"/m/p.flac"}) && plan.notes.empty());
    CHECK((plan.debugNotes == Strings{"[SimPlaylist] DROP without snapshot: paths=1"}));
    o.own.reset();
    plan = next(Kind::OrderedUrls, "ept");
    CHECK((plan.urls == Strings{"tidal://track/1"} && plan.notes == Strings{"[SimPlaylist] Tidal browser drop: 1 tracks"}));
    o.tidal.reset();
    plan = next(Kind::Locations, "eptl");
    CHECK((plan.paths == Strings{"/m/l.flac"} && plan.notes == Strings{"[SimPlaylist] fb2k locations drop: 1 tracks"}));
    CHECK(plan.subsongs == std::vector<std::uint32_t>{2});
    o.native.reset();
    plan = next(Kind::Urls, "eptlf");
    CHECK((plan.urls == Strings{"file:///m/f.flac"}) && plan.notes.empty());
    o.fileUrls.reset();
    plan = next(Kind::Urls, "eptlfw");
    CHECK((plan.notes == Strings{"[SimPlaylist] received URL drop, scheme: https"}));   // no signature
    o.addresses.reset();
    plan = next(Kind::Urls, "eptlfws");
    CHECK((plan.notes == Strings{"[SimPlaylist] received string URL drop, scheme: https"}));
    o.string.reset();
    CHECK(!planDrop(o, false, false));
}

TEST(entities) {
    Offered o;
    o.entityList = drag::OrderedDrop{{"file:///m/a.flac", kUnreadable, "tidal://track/1"}, {0, 0, 0}, false, 2};
    auto p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::OrderedUrls && (p->urls == Strings{"file:///m/a.flac", "tidal://track/1"}));
    CHECK(p && (p->notes == Strings{"[SimPlaylist] Entity list drop: 3 tracks, 2 left out"}));

    o.entityList = drag::OrderedDrop{{kUnreadable}, {0}, false, 0};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Refused && (p->notes == Strings{"[SimPlaylist] Entity list drop: 1 tracks"}));
    o.entityList = drag::OrderedDrop{{}, {}, false, 1};
    o.tidal = Strings{"tidal://track/2"};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::OrderedUrls);
    CHECK(p && (p->notes == Strings{"[SimPlaylist] Ignoring entity list drop with unexpected shape", "[SimPlaylist] Tidal browser drop: 1 tracks"}));
    o = {};
    o.entityList = drag::OrderedDrop{};                            // an empty list has nothing to say
    CHECK(!planDrop(o, false, false));
}

// A location on this computer stays as it was written: neither a Windows path nor a space makes a URL.
TEST(localTracksBesideARemoteOne) {
    for (const char* local : {R"(file://C:\Music\a.flac)", R"(file://C:\Music\a b.flac)", R"(file://\\nas\music\a.flac)", "file:///m/a b.flac", "mac-volume://ab/c d.flac"}) {
        Offered o;
        o.entityList = drag::OrderedDrop{{local, "tidal://track/1"}, {0, 0}, false, 1};
        const auto p = planDrop(o, false, false);
        CHECK(p && p->kind == Kind::OrderedUrls && (p->urls == Strings{local, "tidal://track/1"}));
        CHECK(p && (p->notes == Strings{"[SimPlaylist] Entity list drop: 2 tracks, 1 left out"}));
    }
}

TEST(theSystemReadsTheAddresses) {
    struct Own final : DropReader {
        std::optional<drag::OrderedDrop> entityList; std::optional<Strings> rows; std::optional<std::string> string;
        std::optional<drag::OrderedDrop> entities() override { return entityList; }
        std::optional<Payload> payload() override { return {}; }
        std::optional<Strings> tidalRows() override { return rows; }
        std::optional<Locations> locations() override { return {}; }
        std::optional<Strings> files() override { return {}; }
        std::optional<Strings> webUrls() override { return {}; }
        std::optional<std::string> text() override { return string; }
        std::optional<std::string> url(const std::string& s) override { return s == "tidal://no" ? std::nullopt : std::optional("read:" + s); }
    };
    const Strings read{"read:tidal://a", "read:tidal://b"};
    Own o;
    o.string = "tidal://a\n tidal://no \n tidal://b ";
    auto p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Urls && p->urls == read);
    o.rows = Strings{"tidal://a", "tidal://no", "tidal://b"};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::OrderedUrls && p->urls == read);
    o.entityList = drag::OrderedDrop{*o.rows, {0, 0, 0}, false, 0};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::OrderedUrls && p->urls == read);
}

TEST(aPayloadThatDoesNotRead) {
    using State = DropReader::Payload::State;
    Offered o;
    o.own = DropReader::Payload{State::Unreadable, "no archive", {}};
    auto p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Refused && p->debugNotes.empty() && (p->notes == Strings{"[SimPlaylist] Drag data unarchive failed: no archive"}));
    o.own = DropReader::Payload{State::WrongShape, "", {}};
    o.fileUrls = Strings{"file:///m/f.flac"};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Urls && (p->notes == Strings{"[SimPlaylist] Ignoring drag data with unexpected shape"}));
    o.own = DropReader::Payload{};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Nothing && p->urls.empty() && (p->debugNotes == Strings{"[SimPlaylist] DROP without snapshot: paths=0"}));
}

TEST(rowsAndLocationsThatDoNotRead) {
    Offered o;
    o.tidal = Strings{};
    CHECK(!planDrop(o, false, false));
    o.tidal = Strings{"tidal://track/9", kUnreadable, "tidal://track/8"};
    auto p = planDrop(o, false, false);
    CHECK(p && (p->urls == Strings{"tidal://track/9", "tidal://track/8"}) && (p->notes == Strings{"[SimPlaylist] Tidal browser drop: 3 tracks"}));
    o.tidal = Strings{kUnreadable};
    o.native = DropReader::Locations{};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Refused);
    CHECK(p && (p->notes == Strings{"[SimPlaylist] Tidal browser drop: 1 tracks", "[SimPlaylist] Ignoring fb2k locations drop with unexpected shape"}));
}

TEST(urlsAndTexts) {
    Offered o;
    o.fileUrls = Strings{};
    o.addresses = Strings{"https://example.com/"};
    auto p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Nothing && p->notes.empty() && o.asked.back() == 'f');
    o = {};
    o.addresses = Strings{"/no/scheme"};
    p = planDrop(o, false, false);
    CHECK(p && (p->notes == Strings{"[SimPlaylist] received URL drop, scheme: unknown"}));
    o.addresses = Strings{};
    p = planDrop(o, false, false);
    CHECK(p && p->kind == Kind::Nothing && p->notes.empty());

    const auto fromText = [](std::string s) { Offered t; t.string = std::move(s); return planDrop(t, false, false).value_or(DropPlan{Kind::Refused}); };
    DropPlan t = fromText("tidal://track/1\n  tidal://track/2 \r\n\nhttps://example.com/b?sig=secret\n");
    CHECK((t.kind == Kind::Urls && t.urls == Strings{"tidal://track/1", "tidal://track/2", "https://example.com/b?sig=secret"}));
    CHECK((t.notes == Strings{"[SimPlaylist] received string URL drop, scheme: tidal"}));
    t = fromText(kUnreadable + "\nmixcloud://show/1");
    CHECK((t.urls == Strings{"mixcloud://show/1"} && t.notes == Strings{"[SimPlaylist] received string URL drop, scheme: mixcloud"}));
    for (const std::string& nothing : {std::string("a line of text"), std::string("ftp://example.com/a.flac"), kUnreadable, std::string()}) {
        t = fromText(nothing);
        CHECK(t.kind == Kind::Nothing && t.urls.empty() && t.notes.empty());
    }
}

TEST(supportedTexts) {
    for (const char* yes : {"http://example.com/a", "https://example.com/a", "tidal://track/1", "soundcloud://sounds/1", "mixcloud://show/1"}) CHECK(isSupportedUrlText(yes));
    for (const char* no : {"HTTP://example.com/a", " http://example.com/a", "ftp://example.com/a", "file:///m/a.flac", "/m/a.flac", ""}) CHECK(!isSupportedUrlText(no));
}
