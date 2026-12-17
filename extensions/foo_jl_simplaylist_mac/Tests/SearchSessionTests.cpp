//
//  SearchSessionTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SearchSession.h (unified-search design 3.2-3.5, 5.5, U1-2), on a fake clock: deadlines' defaults and caps;
//  the schedule (live, debounced, enter-only; typing cancels; the same text changes nothing; states and syntax keep a
//  source from searching; Return starts enter-only sources and ends a debounce); generations (stale and finished
//  deliveries dropped, unique across sources); expire and nextWake; fixed slots, append-only, mixes in Tracks; a flood
//  (rows past the limit dropped, a page that changes nothing says so, U1-4); the Enter target and its moves;
//  knownEmpty; every line text; groupDigits; the Show cap; searchOrigin.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchSession.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace SearchSession;

namespace {

#define CHECK_STR(actual, expected, what)                                                                         \
    do {                                                                                                          \
        const std::string chk_a = (actual), chk_e = (expected);                                                   \
        g_checks++;                                                                                               \
        if (chk_a != chk_e) {                                                                                     \
            g_failures++;                                                                                         \
            printf("FAIL %s:%d [%s] %s: got \"%s\", expected \"%s\"\n", __FILE__, __LINE__, g_context.c_str(),   \
                   what, chk_a.c_str(), chk_e.c_str());                                                           \
        }                                                                                                         \
    } while (0)

constexpr size_t kLocal = 0, kTidal = 1, kCloud = 2;

// Local (live, takes syntax), TIDAL (400 ms debounce, 30 s deadline), SoundCloud (enter-only).
Session threeSources() {
    return Session({Source{"Local", 0, false, true, 0}, Source{"TIDAL", 400, false, false, 30000},
                    Source{"SoundCloud", 0, true, false, 0}});
}

std::vector<size_t> sourcesOf(const std::vector<Start> &starts) {
    std::vector<size_t> out;
    for (const Start &start : starts) out.push_back(start.source);
    return out;
}

void testDeadlines() {
    g_context = "deadlines";
    CHECK_EQ(searchDeadlineMs(0), 15000, "search default");
    CHECK_EQ(searchDeadlineMs(20000), 20000, "search as declared");
    CHECK_EQ(searchDeadlineMs(90000), 60000, "search capped");
    CHECK_EQ(resolveDeadlineMs(0), 60000, "resolve default");
    CHECK_EQ(resolveDeadlineMs(120000), 120000, "resolve as declared");
    CHECK_EQ(resolveDeadlineMs(900000), 300000, "resolve capped");
}

void testSchedule() {
    g_context = "schedule";
    Session s = threeSources();
    CHECK(s.typed(0, "c", false).empty(), "nothing running to cancel");
    CHECK(sourcesOf(s.due(0)) == std::vector<size_t>({kLocal}), "Local live at once");
    CHECK(s.due(399).empty(), "TIDAL waits out its debounce");
    CHECK(s.typed(100, "co", false) == std::vector<size_t>({kLocal}), "typing cancels Local's running search");
    CHECK(sourcesOf(s.due(100)) == std::vector<size_t>({kLocal}), "Local again at once");
    CHECK(s.due(499).empty(), "TIDAL's debounce restarted by the keystroke");
    CHECK(sourcesOf(s.due(500)) == std::vector<size_t>({kTidal}), "TIDAL after 400 ms of quiet");
    CHECK(s.due(10000).empty(), "SoundCloud never starts without Return");
    CHECK(s.typed(600, "co", false).empty(), "the same text changes nothing");
    CHECK(s.typed(700, "", false) == std::vector<size_t>({kLocal, kTidal}), "an empty field cancels both");
    CHECK(s.due(100000).empty(), "an empty field starts nothing");
    CHECK(!s.returnPressed(100000), "Return in an empty field targets nothing");

    s.typed(1000, "col", false);
    CHECK(s.returnPressed(1100) == kLocal, "Return targets Local");
    CHECK(sourcesOf(s.due(1100)) == std::vector<size_t>({kLocal, kTidal, kCloud}), "Return ends the debounce too");
    s.returnPressed(1200);
    CHECK(s.due(1200).empty(), "a second Return starts nothing new");

    Session d = threeSources();
    d.setDebounce(kLocal, 150);
    d.typed(0, "x", false);
    CHECK(d.due(149).empty(), "Local's debounce as set");
    CHECK(sourcesOf(d.due(150)) == std::vector<size_t>({kLocal}), "and due after it");
    d.setDebounce(kLocal, 0);
    d.typed(200, "xy", false);
    CHECK(sourcesOf(d.due(200)) == std::vector<size_t>({kLocal}), "set back to 0 at the next keystroke");
    d.setDebounce(9, 10);
    CHECK_EQ(d.sourceCount(), 3, "a source out of range is ignored");
}

void testStatesAndSyntax() {
    g_context = "states and syntax";
    Session s = threeSources();
    s.setState(0, kTidal, SourceState::SignedOut);
    s.setState(0, kLocal, SourceState::Loading, "Library is loading…");
    s.typed(0, "x", false);
    CHECK(s.due(100000).empty(), "neither a loading nor a signed-out source searches");
    CHECK_STR(s.line(kLocal, 0).text, "Library is loading… ↵", "the provider's reason");
    CHECK_STR(s.line(kTidal, 0).text, "Sign in to search TIDAL", "signed out");
    CHECK_STR(s.line(kTidal, 0).action, "Sign In…", "with its button");
    s.setState(50, kLocal, SourceState::Ready);
    CHECK(sourcesOf(s.due(50)) == std::vector<size_t>({kLocal}), "Local turned ready searches the text typed");
    s.setState(60, kTidal, SourceState::Ready);
    CHECK(s.due(459).empty(), "TIDAL turned ready waits out its debounce");
    CHECK(sourcesOf(s.due(460)) == std::vector<size_t>({kTidal}), "then searches");
    s.setState(470, kTidal, SourceState::Ready);
    CHECK(s.due(100000).empty(), "ready again while ready changes nothing");
    s.typed(500, "y", false);
    s.setState(500, kLocal, SourceState::Offline);
    CHECK(sourcesOf(s.due(100000)) == std::vector<size_t>({kTidal}), "a source no longer ready isn't started");
    CHECK_STR(s.line(kLocal, 0).text, "Local is offline ↵", "and says why");
    s.setState(600, kLocal, SourceState::Ready);
    s.due(600);

    s.typed(700, "%date% GREATER 1960", true);
    CHECK(sourcesOf(s.due(100000)) == std::vector<size_t>({kLocal}), "syntax searches Local only");
    CHECK_STR(s.line(kTidal, 0).text, "Query syntax searches Local only", "TIDAL's line under syntax");
    CHECK_STR(s.line(kCloud, 0).text, "Query syntax searches Local only", "SoundCloud's line under syntax");
    s.returnPressed(100000);
    CHECK(s.due(100000).empty(), "Return doesn't start SoundCloud under syntax");
}

void testGenerations() {
    g_context = "generations";
    Session s = threeSources();
    s.typed(0, "a", false);
    const std::vector<Start> first = s.due(0);
    CHECK_EQ(first.size(), 1, "Local started");
    const uint64_t g1 = first[0].generation;
    CHECK(s.page(kLocal, g1, EntityKind::Track, 4, 120), "a current page is taken");
    s.typed(10, "ab", false);
    const uint64_t g2 = s.due(10)[0].generation;
    CHECK(g2 != g1, "a new generation");
    CHECK(!s.page(kLocal, g1, EntityKind::Track, 4, 120), "a stale page is dropped");
    CHECK(!s.done(kLocal, g1, Status::Cancelled), "a stale completion is dropped");
    CHECK(!s.page(kLocal, 0, EntityKind::Track, 1, 1), "generation 0 is never current");
    CHECK(!s.page(kTidal, g2, EntityKind::Track, 1, 1), "another source's generation");
    CHECK(s.done(kLocal, g2, Status::Ok), "the current completion is taken");
    CHECK(!s.page(kLocal, g2, EntityKind::Track, 1, 1), "nothing after completion");
    CHECK(!s.done(kLocal, g2, Status::Ok), "no second completion");
    CHECK(!s.page(9, g2, EntityKind::Track, 1, 1), "a source out of range");
    s.typed(20, "abc", false);
    const uint64_t g3 = s.due(20)[0].generation;
    CHECK(!s.page(kLocal, g3, (EntityKind)9, 1, 1), "a kind out of range");
    const uint64_t g4 = s.due(1000)[0].generation;
    CHECK(g4 != g3, "TIDAL's generation differs from Local's");
}

void testExpireAndWake() {
    g_context = "expire and wake";
    Session s = threeSources();
    CHECK(!s.nextWake(), "nothing waiting");
    s.typed(0, "a", false);
    CHECK(s.nextWake() == 0, "Local due now");
    const uint64_t local = s.due(0)[0].generation;
    CHECK(s.nextWake() == 400, "TIDAL's debounce next");
    const uint64_t tidal = s.due(400)[0].generation;
    CHECK(s.nextWake() == 15000, "Local's line changes at 15 s");
    CHECK_STR(s.line(kLocal, 14999).text, "Local — searching… ↵", "searching");
    CHECK_STR(s.line(kLocal, 15000).text, "Local — still searching… ↵", "still searching at 15 s");
    CHECK(s.expire(14999).empty(), "nothing expired before 15 s");
    CHECK(s.expire(15000) == std::vector<size_t>({kLocal}), "Local's default deadline is 15 s");
    CHECK_STR(s.line(kLocal, 15000).text, "Local isn't answering ↵", "timed out");
    CHECK(!s.page(kLocal, local, EntityKind::Track, 1, 1), "a late page dropped");
    CHECK(s.nextWake() == 15400, "TIDAL's still-searching time");
    CHECK(s.expire(30399).empty(), "TIDAL declared 30 s");
    CHECK(s.expire(30400) == std::vector<size_t>({kTidal}), "and expires then");
    CHECK(!s.done(kTidal, tidal, Status::Cancelled), "its cancelled completion dropped");
    CHECK(!s.nextWake(), "nothing left");
}

void testSlots() {
    g_context = "slots";
    CHECK(sectionFor(EntityKind::Mix) == Section::Tracks, "mixes in Tracks");
    CHECK(sectionFor(EntityKind::Playlist) == Section::None, "playlists in no section");
    CHECK_EQ(slotCount(Section::Tracks), 4, "Tracks 4");
    CHECK_EQ(slotCount(Section::Albums), 3, "Albums 3");
    CHECK_EQ(slotCount(Section::Artists), 3, "Artists 3");

    Session s = threeSources();
    s.typed(0, "a", false);
    s.due(0);
    const uint64_t g = s.due(400)[0].generation;
    CHECK_EQ(s.placeholders(kTidal, Section::Tracks), 4, "four placeholders while waiting");
    s.page(kTidal, g, EntityKind::Track, 2, 50);
    s.page(kTidal, g, EntityKind::Mix, 1, 1);
    s.page(kTidal, g, EntityKind::Track, 3, 50);
    const std::vector<SlotRef> tracks = s.slots(kTidal, Section::Tracks);
    CHECK(tracks == std::vector<SlotRef>({{EntityKind::Track, 0}, {EntityKind::Track, 1}, {EntityKind::Mix, 0},
                                          {EntityKind::Track, 2}}),
          "delivery order, a mix between tracks, the fourth track's index 2");
    CHECK_EQ(s.placeholders(kTidal, Section::Tracks), 0, "Tracks full");
    s.page(kTidal, g, EntityKind::Album, 1, 1);
    CHECK_EQ(s.slots(kTidal, Section::Albums).size(), 1, "one album");
    CHECK_EQ(s.placeholders(kTidal, Section::Albums), 2, "two albums still to come");
    s.page(kTidal, g, EntityKind::Playlist, 5, 5);
    CHECK(s.slots(kTidal, Section::None).empty(), "playlists take no slot");
    s.done(kTidal, g, Status::Ok);
    CHECK_EQ(s.placeholders(kTidal, Section::Albums), 0, "no placeholders once done");
    CHECK_STR(s.line(kTidal, 0).text, "TIDAL — 50 tracks, 1 album, 5 playlists, 1 mix", "the counts, in kind order");
    s.typed(10, "ab", false);
    CHECK(s.slots(kTidal, Section::Tracks).empty(), "a new text empties the slots");
}

// U1-4: a provider's rows past the limit are dropped, and a page that changes nothing says so.
void testFlood() {
    g_context = "flood";
    Session s({Source{"Fake", 0, false, false, 0}});
    s.typed(0, "x", false);
    const uint64_t g = s.due(0)[0].generation;
    CHECK(s.page(0, g, EntityKind::Track, 7, kTotalUnknown), "7 rows taken");
    CHECK(s.page(0, g, EntityKind::Track, 20, kTotalUnknown), "3 more fill the limit");
    CHECK(!s.page(0, g, EntityKind::Track, 20, kTotalUnknown), "past the limit, nothing changes");
    CHECK(!s.page(0, g, EntityKind::Track, 0, kTotalUnknown), "an empty page with the same total changes nothing");
    CHECK_STR(s.line(0, 0).text, "Fake — 10+ tracks ↵", "capped at the limit");
    CHECK(s.page(0, g, EntityKind::Track, 5, 61204), "a new total is taken with no room left");
    CHECK_STR(s.line(0, 0).text, "Fake — 61,204 tracks ↵", "the total read");
    CHECK(s.page(0, g, EntityKind::Album, 1, 1), "another kind has its own limit");
    CHECK(!s.page(0, g, EntityKind::Album, 0, 1), "the same total again changes nothing");
    CHECK(s.page(0, g, EntityKind::Track, 0, 0), "a total back to 0 is a change");
    CHECK_EQ(s.slots(0, Section::Tracks).size(), 4, "slots from the first rows only");
    CHECK(s.slots(0, Section::Tracks)[3] == (SlotRef{EntityKind::Track, 3}), "the fourth slot is the fourth row");
}

void testEnterTarget() {
    g_context = "enter target";
    Session s = threeSources();
    CHECK(!s.marked(), "no target with no text");
    s.typed(0, "a", false);
    CHECK(s.marked() == kLocal, "the first source");
    s.moveMark(-1);
    CHECK(s.marked() == kLocal, "stays at the top");
    s.moveMark(+1);
    CHECK(s.marked() == kTidal, "down to TIDAL");
    CHECK(s.line(kTidal, 0).marked && !s.line(kLocal, 0).marked, "only TIDAL's line is marked");
    s.hide(kTidal);
    CHECK(s.marked() == kLocal, "a hidden mark falls to the first visible source");
    CHECK(!s.line(kTidal, 0).visible, "a hidden line");
    s.moveMark(+1);
    CHECK(s.marked() == kCloud, "down skips the hidden source");
    s.moveMark(+1);
    CHECK(s.marked() == kCloud, "stays at the bottom");
    s.typed(10, "ab", false);
    CHECK(s.due(100000).size() == 1, "a hidden source never searches");
    CHECK(s.marked() == kCloud, "the mark survives typing");
}

void testKnownEmpty() {
    g_context = "known empty";
    Session s = threeSources();
    s.typed(0, "zzz", false);
    uint64_t g = s.due(0)[0].generation;
    CHECK(!s.knownEmpty(kLocal), "not while searching");
    s.page(kLocal, g, EntityKind::Track, 0, 0);
    s.done(kLocal, g, Status::Ok);
    CHECK(s.knownEmpty(kLocal), "no rows and a total of 0");
    CHECK_STR(s.noMatchesText(kLocal), "No matches in Local", "the strip's text");
    CHECK_STR(s.line(kLocal, 0).text, "Local — no matches ↵", "the line");
    s.typed(1, "zz", false);
    g = s.due(1)[0].generation;
    s.page(kLocal, g, EntityKind::Track, 0, 12);
    s.done(kLocal, g, Status::Ok);
    CHECK(!s.knownEmpty(kLocal), "a total with no rows (limit 0) isn't empty");
    s.typed(2, "z", false);
    g = s.due(2)[0].generation;
    s.done(kLocal, g, Status::Failed, "boom");
    CHECK(!s.knownEmpty(kLocal), "a failure isn't known empty");
}

void testLines() {
    g_context = "lines";
    CHECK_STR(groupDigits(0), "0", "0");
    CHECK_STR(groupDigits(999), "999", "three digits");
    CHECK_STR(groupDigits(1204), "1,204", "four digits");
    CHECK_STR(groupDigits(1234567), "1,234,567", "seven digits");

    Session s = threeSources();
    CHECK(!s.line(kLocal, 0).visible, "no line with an empty field");
    CHECK_STR(emptyFieldText(), "Type to search. Return shows the results in the Browser.", "the empty field's text");
    s.typed(0, "coltr", false);
    const uint64_t g = s.due(0)[0].generation;
    CHECK_STR(s.line(kTidal, 0).text, "TIDAL — searching…", "waiting out the debounce reads as searching");
    CHECK_STR(s.line(kCloud, 0).text, "Press Return to search SoundCloud", "enter-only");
    s.page(kLocal, g, EntityKind::Track, 10, 1204);
    CHECK_STR(s.line(kLocal, 0).text, "Local — 1,204 tracks ↵", "counts while still searching");
    s.done(kLocal, g, Status::Ok);
    CHECK_STR(s.line(kLocal, 0).text, "Local — 1,204 tracks ↵", "the design's example");

    const auto ended = [](Status status, std::string message, uint32_t rows, uint32_t total) {
        Session one({Source{"TIDAL", 0, false, false, 0}});
        one.typed(0, "x", false);
        const uint64_t gen = one.due(0)[0].generation;
        if (rows || total) one.page(0, gen, EntityKind::Track, rows, total);
        one.done(0, gen, status, std::move(message));
        return one.line(0, 0);
    };
    CHECK_STR(ended(Status::Ok, "", 1, 1).text, "TIDAL — 1 track ↵", "one track");
    CHECK_STR(ended(Status::Ok, "", 10, kTotalUnknown).text, "TIDAL — 10+ tracks ↵", "unknown total at the limit");
    CHECK_STR(ended(Status::Ok, "", 3, kTotalUnknown).text, "TIDAL — 3 tracks ↵", "unknown total under the limit");
    CHECK_STR(ended(Status::QueryError, "Syntax error at AND", 0, 0).text, "TIDAL — Syntax error at AND ↵",
              "the exception text");
    CHECK_STR(ended(Status::Failed, "", 0, 0).text, "TIDAL — couldn't search ↵", "a failure with no message");
    CHECK_STR(ended(Status::SignedOut, "", 0, 0).text, "Sign in to search TIDAL ↵", "signed out");
    CHECK_STR(ended(Status::SignedOut, "", 0, 0).action, "Sign In…", "its button");
    CHECK_STR(ended(Status::Offline, "", 0, 0).text, "TIDAL is offline ↵", "offline");
    CHECK_STR(ended(Status::RateLimited, "", 0, 0).text, "TIDAL is busy ↵", "rate limited");
    CHECK_STR(ended(Status::Timeout, "", 0, 0).text, "TIDAL isn't answering ↵", "timed out");
    CHECK_STR(ended(Status::Cancelled, "", 0, 0).text, "TIDAL — stopped ↵", "cancelled");

    Session states({Source{"Local", 0, false, true, 0}, Source{"TIDAL", 0, false, false, 0}});
    states.typed(0, "x", false);
    states.setState(0, kLocal, SourceState::NeedsSetup, "No Media Library folders");
    CHECK_STR(states.line(kLocal, 0).text, "No Media Library folders ↵", "needs setup, the reason");
    CHECK_STR(states.line(kLocal, 0).action, "Set Up…", "its button");
    states.setState(0, kTidal, SourceState::Offline);
    CHECK_STR(states.line(kTidal, 0).text, "TIDAL is offline", "offline state");
    states.setState(0, kTidal, SourceState::Loading);
    CHECK_STR(states.line(kTidal, 0).text, "TIDAL is loading…", "loading with no reason");
    states.setState(0, kTidal, SourceState::NeedsSetup);
    CHECK_STR(states.line(kTidal, 0).text, "TIDAL needs setting up", "needs setup with no reason");
}

void testShowCap() {
    g_context = "show cap";
    CHECK_EQ(showCount(0), 0, "none");
    CHECK_EQ(showCount(49999), 49999, "under the cap");
    CHECK_EQ(showCount(50000), 50000, "at the cap");
    CHECK_EQ(showCount(200000), 50000, "over the cap");
    CHECK_STR(showCapText(50000), "", "nothing cut at the cap");
    CHECK_STR(showCapText(61204), "Showing the first 50,000 of 61,204", "the strip's text");
}

void testOrigin() {
    g_context = "origin";
    const jl_router::Origin o =
        searchOrigin("foo_jl_simplaylist", "coltrane", "coltrane", "{B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A}");
    CHECK_STR(o.source, "foo_jl_simplaylist", "the component file");
    CHECK_STR(o.kind, "search", "kind");
    CHECK_STR(o.label, "coltrane", "label");
    CHECK_STR(o.query, "coltrane", "query");
    CHECK_STR(o.entity, "{B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A}", "the provider's GUID");
    CHECK(jl_router::encodeOrigin(o).has_value(), "it encodes");

    const jl_router::Origin album =
        searchOrigin("foo_jl_simplaylist", "giant", "giant", "{G}", "album", "x|Giant Steps");
    CHECK_STR(album.entity, "{G}/album/x|Giant Steps", "a container's entity");

    const std::string huge(5000, 'q');
    const jl_router::Origin big = searchOrigin("foo_jl_simplaylist", "q", huge, "{G}");
    CHECK(big.query.empty(), "a query that would pass 4 KiB is left out");
    CHECK_STR(big.label, "q", "the rest kept");
    CHECK(jl_router::encodeOrigin(big).has_value(), "and it encodes");
}

}  // namespace

int main() {
    testDeadlines();
    testSchedule();
    testStatesAndSyntax();
    testGenerations();
    testExpireAndWake();
    testSlots();
    testFlood();
    testEnterTarget();
    testKnownEmpty();
    testLines();
    testShowCap();
    testOrigin();
    TEST_MAIN_END();
}
