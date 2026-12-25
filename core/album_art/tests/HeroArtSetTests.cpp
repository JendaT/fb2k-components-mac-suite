//
//  HeroArtSetTests.cpp
//
//  The Hero view's image set (album_art/HeroArtSet.h): the start index rule (the
//  layout's type, else Front, else the first), steps that wrap both ways, the
//  decoded images kept (current and next), which art set a decode may land
//  in, and one fetch's order (a broken type is missing and the rest go on, an
//  abort ends it, a kept image shows first while the palette stays the start
//  image's).
//

#include "album_art/HeroArtSet.h"
#include "common/tests/Check.h"

#include <functional>
#include <algorithm>
#include <optional>
#include <string>
#include <vector>

using namespace jl::album_art;

namespace {

// ArtworkType.h's values, as numbers.
enum { Front = 0, Back = 1, Disc = 2, Icon = 3, Artist = 4 };

TEST(start) {
    CHECK_EQ(heroStartIndex({Front, Back, Disc}, Back), 1);  // the layout type when present
    CHECK_EQ(heroStartIndex({Front, Back, Disc}, Artist), 0);  // else front
    CHECK_EQ(heroStartIndex({Back, Disc, Artist}, Icon), 0);  // else the first available
    CHECK_EQ(heroStartIndex({Back, Front}, Icon), 1);  // front wherever it sits
    CHECK_EQ(heroStartIndex({Disc, Artist}, Artist), 1);  // the layout type, last
    CHECK_EQ(heroStartIndex({}, Front), 0);  // empty gives 0
    CHECK_EQ(heroStartIndex({Artist}, Front), 0);  // one image
}

TEST(step) {
    CHECK_EQ(heroStep(0, 3, 1), 1);  // next
    CHECK_EQ(heroStep(2, 3, 1), 0);  // next wraps
    CHECK_EQ(heroStep(0, 3, -1), 2);  // previous wraps
    CHECK_EQ(heroStep(1, 3, -1), 0);  // previous
    CHECK_EQ(heroStep(1, 3, 4), 2);  // a long step wraps
    CHECK_EQ(heroStep(1, 3, -7), 0);  // a long step back wraps
    CHECK_EQ(heroStep(0, 1, 1), 0);  // one image stays
    CHECK_EQ(heroStep(0, 0, 1), 0);  // none gives 0
    CHECK_EQ(heroStep(5, 3, 0), 2);  // an out-of-range current is taken modulo
    // A full slideshow cycle visits every image once, in enum order.
    size_t at = 2;
    std::vector<size_t> seen;
    for (int i = 0; i < 5; ++i) {
        at = heroStep(at, 5, 1);
        seen.push_back(at);
    }
    CHECK(seen == std::vector<size_t>{3, 4, 0, 1, 2});  // slideshow order from the current one, wrapping
}

TEST(keep) {
    CHECK(heroKeepDecoded(0, 3) == std::vector<size_t>{0, 1});  // current and next
    CHECK(heroKeepDecoded(2, 3) == std::vector<size_t>{2, 0});  // next wraps
    CHECK(heroKeepDecoded(0, 1) == std::vector<size_t>{0});  // one image keeps one
    CHECK(heroKeepDecoded(0, 0).empty());  // none keeps none
    CHECK(heroKeepDecoded(1, 2) == std::vector<size_t>{1, 0});  // two images keep both
    for (size_t count = 0; count < 7; ++count) {
        for (size_t current = 0; current < count; ++current) {
            CHECK(heroKeepDecoded(current, count).size() <= 2);  // at most two decoded
        }
    }
}

// The controller's counters around a track change, as it moves them: a fetch
// or a stop bumps the generation; a start image landing, or the state being
// cleared, begins a new art set.
TEST(decodeTicket) {
    uint64_t generation = 1, artSet = 1;  // track A's art is shown
    const HeroDecodeTicket shownA{generation, artSet};
    CHECK(heroDecodeLands(shownA, generation, artSet));  // a decode of the shown set lands

    ++generation;  // track B's fetch starts; A stays on screen
    CHECK(!heroDecodeLands(shownA, generation, artSet));  // one asked before the fetch started doesn't
    const HeroDecodeTicket duringFetch{generation, artSet};  // a slideshow tick: A's bytes, B's generation
    CHECK(heroDecodeLands(duringFetch, generation, artSet));  // it may still land in A's set before B lands

    ++artSet;  // B's start image lands
    // once B lands, a decode of A's bytes never lands in B's set
    CHECK(!heroDecodeLands(duringFetch, generation, artSet));
    const HeroDecodeTicket shownB{generation, artSet};
    CHECK(heroDecodeLands(shownB, generation, artSet));  // B's own decodes land

    ++generation;  // a stop: the state is cleared too
    ++artSet;
    CHECK(!heroDecodeLands(shownB, generation, artSet));  // nothing lands after a stop
}

enum { kTypes = 5 };

// One fake track for heroFetchInOrder, a letter per type (Front .. Artist):
// 'p' present, '-' absent, 'q' present but its query gives nothing (a broken
// entry: the fetcher maps its error to nothing), 'x' its check failed (mapped
// to absent), 'a' an abort at its check, 'A' an abort at its query.
struct FakeAbort {};

using Bytes = std::optional<std::string>;

struct Emitted {
    std::vector<int> available;
    int type;
    Bytes bytes;
    bool first;
    Bytes palette;
};

struct FetchRun {
    std::vector<Emitted> calls;
    std::vector<int> queried;
    bool aborted = false;
};

Bytes imageOf(int type) { return std::string("image") + std::to_string(type); }

FetchRun runFetch(const char *track, int layoutType, int keepType = -1, bool includeOthers = true) {
    FetchRun run;
    auto has = [&](int type) -> bool {
        const char c = track[type];
        if (c == 'a') throw FakeAbort{};
        return c == 'p' || c == 'q' || c == 'A';
    };
    auto query = [&](int type) -> Bytes {
        run.queried.push_back(type);
        const char c = track[type];
        if (c == 'A') throw FakeAbort{};
        if (c == 'q') return std::nullopt;
        return imageOf(type);
    };
    auto emit = [&](const std::vector<int> &available, int type, const Bytes &bytes, bool first,
                    const Bytes &palette) { run.calls.push_back({available, type, bytes, first, palette}); };
    try {
        heroFetchInOrder<Bytes>(kTypes, layoutType, keepType, includeOthers, has, query, emit);
    } catch (const FakeAbort &) {
        run.aborted = true;
    }
    return run;
}

std::vector<int> typesOf(const FetchRun &run) {
    std::vector<int> out;
    for (const Emitted &e : run.calls) out.push_back(e.type);
    return out;
}

// Exactly one first call, and it comes first; no call lists a type reported
// missing before it.
bool wellFormed(const FetchRun &run) {
    if (run.calls.empty() || !run.calls[0].first) return false;
    std::vector<int> missing;
    for (size_t i = 0; i < run.calls.size(); ++i) {
        const Emitted &e = run.calls[i];
        if (i > 0 && e.first) return false;
        for (int gone : missing) {
            if (std::find(e.available.begin(), e.available.end(), gone) != e.available.end()) return false;
        }
        if (!e.bytes && i > 0) missing.push_back(e.type);
    }
    return true;
}

TEST(fetchOrder) {
    {
        FetchRun r = runFetch("ppp--", Front);
        CHECK(wellFormed(r));  // well formed
        CHECK(typesOf(r) == std::vector<int>{Front, Back, Disc});  // front first, then slideshow order
        CHECK(r.calls[0].bytes == imageOf(Front));  // the start image's bytes
        CHECK(!r.calls[0].palette.has_value());  // no palette bytes when the start image is shown
        CHECK(r.calls[0].available == std::vector<int>{Front, Back, Disc});  // every type listed
    }
    {
        FetchRun r = runFetch("ppp-p", Disc);
        CHECK(typesOf(r) == std::vector<int>{Disc, Artist, Front, Back});  // the layout type first, wrapping
    }
    {
        FetchRun r = runFetch("-----", Back);
        CHECK_EQ(r.calls.size(), 1);  // no art: one call
        CHECK(r.calls[0].first && !r.calls[0].bytes && r.calls[0].available.empty());  // with nothing
        CHECK_EQ(r.calls[0].type, Back);  // on the layout type
    }
    {
        FetchRun r = runFetch("pp---", Front, -1, false);
        CHECK_EQ(r.calls.size(), 1);  // without others only the first
        CHECK(r.queried == std::vector<int>{Front});  // and only its query
    }
}

// The finding: one type's error ended the whole fetch, so a working front
// cover showed as no art. Each type is now on its own.
TEST(fetchIsolatesTypes) {
    {
        FetchRun r = runFetch("pxp--", Front);
        CHECK(wellFormed(r));  // well formed
        CHECK(typesOf(r) == std::vector<int>{Front, Disc});  // a failed check is missing, the rest go on
        CHECK(r.calls[0].bytes == imageOf(Front));  // front still shows
    }
    {
        FetchRun r = runFetch("xpp--", Front);
        CHECK(typesOf(r) == std::vector<int>{Back, Disc});  // front's check failed: the first available starts
        CHECK(r.calls[0].bytes == imageOf(Back));  // with its bytes
    }
    {
        FetchRun r = runFetch("qpp--", Front);
        CHECK(wellFormed(r));  // well formed
        CHECK(typesOf(r) == std::vector<int>{Back, Disc});  // front's query failed: the next one starts
        CHECK(r.calls[0].available == std::vector<int>{Back, Disc});  // front is no longer listed
    }
    {
        FetchRun r = runFetch("pqpqp", Front);
        CHECK(wellFormed(r));  // well formed
        CHECK(typesOf(r) == std::vector<int>{Front, Back, Disc, Icon, Artist});  // every type reported
        CHECK(!r.calls[1].bytes.has_value());  // back reported missing
        CHECK(r.calls[2].bytes == imageOf(Disc));  // disc after it still fetched
        CHECK(r.calls.back().available == std::vector<int>{Front, Disc, Artist});  // the broken ones dropped
    }
    {
        FetchRun r = runFetch("qqqqq", Front);
        CHECK_EQ(r.calls.size(), 1);  // nothing gives bytes: one call
        CHECK(!r.calls[0].bytes && r.calls[0].available.empty());  // with nothing
    }
    {
        FetchRun r = runFetch("ppaq-", Front);
        CHECK(r.aborted);  // an abort at a check passes through
        CHECK(r.calls.empty() && r.queried.empty());  // before anything is emitted or queried
    }
    {
        FetchRun r = runFetch("ppAp-", Front);
        CHECK(r.aborted);  // an abort at a query passes through
        CHECK(typesOf(r) == std::vector<int>{Front, Back});  // and nothing more is emitted
    }
}

// Refresh, a save or an embed keeps the shown image; the palette and the
// backdrops still come from the start image.
TEST(fetchKeepsShownImage) {
    {
        FetchRun r = runFetch("ppp-p", Front, Disc);
        CHECK(wellFormed(r));  // well formed
        CHECK_EQ(r.calls[0].type, Disc);  // the kept image shows first
        CHECK(r.calls[0].bytes == imageOf(Disc));  // with its bytes
        CHECK(r.calls[0].palette == imageOf(Front));  // the palette from the start image
        // the start image follows as another image
        CHECK(!r.calls[1].first && r.calls[1].type == Front && r.calls[1].bytes == imageOf(Front));
        // then slideshow order from the kept one, each once
        CHECK(typesOf(r) == std::vector<int>{Disc, Front, Artist, Back});
        CHECK(r.queried == std::vector<int>{Front, Disc, Artist, Back});  // each queried once
    }
    {
        FetchRun r = runFetch("ppp--", Back, Disc);
        CHECK_EQ(r.calls[0].type, Disc);  // kept image first
        CHECK(r.calls[0].palette == imageOf(Back));  // the palette from the layout's type
    }
    {
        FetchRun r = runFetch("ppq--", Front, Disc);
        CHECK(wellFormed(r));  // well formed
        CHECK_EQ(r.calls[0].type, Front);  // a kept image that gives nothing: the start image shows
        CHECK(!r.calls[0].palette.has_value());  // no separate palette bytes
        CHECK(r.calls[0].available == std::vector<int>{Front, Back});  // the kept one dropped
        CHECK(typesOf(r) == std::vector<int>{Front, Back});  // and not reported again
    }
    {
        FetchRun r = runFetch("pp---", Front, Disc);
        CHECK_EQ(r.calls[0].type, Front);  // a kept image the track no longer has: the start image
        CHECK(r.queried == std::vector<int>{Front, Back});  // it isn't queried
    }
    {
        FetchRun r = runFetch("pp---", Front, Front);
        CHECK(typesOf(r) == std::vector<int>{Front, Back});  // kept equals start: as without
        CHECK(!r.calls[0].palette.has_value());  // no separate palette bytes
    }
    {
        FetchRun r = runFetch("pp-p-", Front, Icon, false);
        CHECK_EQ(r.calls.size(), 1);  // without others only the first
        CHECK(r.calls[0].type == Icon && r.calls[0].palette == imageOf(Front));  // kept, palette from start
    }
}

// What reached the panel: "type bytes/palette [available]", with "!" for the first.
struct Told {
    std::string text;
    void operator()(const std::vector<int>& available, int type, std::string bytes, bool first, std::string palette) {
        text += (first ? "!" : "") + std::to_string(type) + " " + bytes + "/" + palette + " [";
        for (int t : available) text += std::to_string(t);
        text += "] ";
    }
};

std::string told(const std::vector<std::pair<int, std::vector<int>>>& sent, bool includeOthers) {
    Told out;
    HeroReport<std::string, std::reference_wrapper<Told>> report(std::ref(out));
    bool first = true;
    for (const auto& [type, available] : sent) {
        report(available, type, "b", first, "");
        first = false;
    }
    report.finish(Disc, includeOthers);
    return out.text;
}

TEST(reportOfAFetchThatEndedEarly) {
    CHECK_EQ(told({}, true), "!2 / [] ");  // an error before the first image: one call with nothing
    CHECK_EQ(told({}, false), "!2 / [] ");
    // an error after two of four: the others are missing, each gone from the list
    CHECK_EQ(told({{Front, {0, 1, 2, 4}}, {Back, {0, 1, 2, 4}}}, true),
             "!0 b/ [0124] 1 b/ [0124] 2 / [014] 4 / [01] ");
    CHECK_EQ(told({{Front, {0, 1, 2, 4}}}, false), "!0 b/ [0124] ");  // nobody waits for the others
    CHECK_EQ(told({{Front, {0, 1}}, {Back, {0, 1}}}, true), "!0 b/ [01] 1 b/ [01] ");  // complete: nothing to add
    CHECK_EQ(told({{Front, {0, 1, 2}}, {Back, {0, 2}}, {Disc, {0, 2}}}, true),
             "!0 b/ [012] 1 b/ [02] 2 b/ [02] ");  // one that failed was told already
}

TEST(reportKnowsAnEmptyTrack) {
    Told out;
    HeroReport<std::string, std::reference_wrapper<Told>> report(std::ref(out));
    CHECK(report.nothingAvailable());
    report({Front}, Front, "b", true, "");
    CHECK(!report.nothingAvailable());
    report({}, Front, "", false, "");
    CHECK(report.nothingAvailable());
}

}  // namespace
