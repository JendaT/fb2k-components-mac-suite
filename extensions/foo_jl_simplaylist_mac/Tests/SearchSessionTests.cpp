//
//  SearchSessionTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SearchSession.h (unified-search design 3.2-3.5, 5.5, U1-2), on a fake clock: deadlines' defaults and caps;
//  the schedule (live, debounced, enter-only; typing cancels; the same text changes nothing; states and syntax keep a
//  source from searching; Return starts enter-only sources and ends a debounce); generations (stale and finished
//  deliveries dropped, unique across sources); expire and nextWake; fixed slots, append-only, mixes in Tracks; a flood
//  (rows past the limit dropped, a page that changes nothing says so, U1-4); the Enter target and its moves;
//  knownEmpty; every line text; groupDigits; searchOrigin. (The Show cap's tests went with the cap: W18b, D455.)
//  U3-1 P1: rows copied and capped; stale rows until the first page or end, inert, and dropped by a source that won't
//  search; the layout (sections by declared kinds, headers, placeholders filled in place, the collapse at the end);
//  slots kept when a later source showed rows; Show all's text; hasSomethingToShow; usable, firstUsable, nextUsable;
//  markSource; the syntax debounce. S43 (K2): a source's track total as the search goes, and the marked line's "↵ to show".
//  S47: the sources' order; a search that ends signed out, and the states read after it; Show all
//  counting mixes; no button without settings.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchSession.h"
#include "TestHarness.h"

#include <algorithm>
#include <string>
#include <utility>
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

// n rows of a kind, "<kind> <i>" from first on, as a provider's page delivers them.
std::vector<RowData> makeRows(EntityKind kind, uint32_t n, uint32_t first = 0) {
    std::vector<RowData> rows(n);
    for (uint32_t i = 0; i < n; i++) {
        rows[i].kind = kind;
        rows[i].id = std::string(kindNoun(kind, false)) + "-" + std::to_string(first + i);
        rows[i].title = std::string(kindNoun(kind, false)) + " " + std::to_string(first + i);
    }
    return rows;
}

bool pageOf(Session &s, size_t source, uint64_t generation, EntityKind kind, uint32_t n, uint32_t total,
            uint32_t first = 0) {
    const std::vector<RowData> rows = makeRows(kind, n, first);
    return s.page(source, generation, kind, rows.data(), rows.size(), total);
}

// The layout, one word an item: H:<name>, T:<title>, a row F (filled), S (stale), P (placeholder) or B (blank), and
// Show all as A:<text>, A:P or A:B. "!" where an item's index isn't its place.
std::string describe(const std::vector<LayoutItem> &items) {
    std::string out;
    for (size_t i = 0; i < items.size(); i++) {
        const LayoutItem &item = items[i];
        if (!out.empty()) out += ' ';
        if (item.index != i) out += '!';
        const char state = "FSPB"[(int)item.state];
        switch (item.type) {
            case ItemType::SourceHeader: out += "H:" + item.text; break;
            case ItemType::SectionTitle: out += "T:" + item.text; break;
            case ItemType::Row: out += state; break;
            case ItemType::ShowAll:
                out += item.state == RowState::Filled ? "A:" + item.text : std::string("A:") + state;
                break;
        }
    }
    return out;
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

// S47: the host reads the states again after a search that ended signed out. now steps as its poll does.
void testSignedOutSearch() {
    g_context = "a search ends signed out";
    const auto endedSignedOut = [](Session &s) {
        s.typed(0, "x", false);
        const std::vector<Start> starts = s.due(0);
        CHECK_EQ(starts.size(), 1, "one search");
        CHECK(s.done(0, starts[0].generation, Status::SignedOut), "ends signed out");
    };
    const std::vector<Source> tidal = {Source{"TIDAL", 0, false, false, 0}};

    // The source says so too: nothing starts while it does; signing in searches the text once, with no typing.
    Session s(tidal);
    endedSignedOut(s);
    for (int64_t now = 1; now < 5000; now += 1000) {
        s.setState(now, 0, SourceState::SignedOut);
        CHECK(s.due(now).empty(), "signed out: no search");
    }
    CHECK_STR(s.line(0, 5000).text, "Sign in to search TIDAL ↵", "its line");
    s.setState(5001, 0, SourceState::Ready);
    const std::vector<Start> again = s.due(5001);
    CHECK(sourcesOf(again) == std::vector<size_t>({0}), "signed in: the text searched again");
    pageOf(s, 0, again.empty() ? 0 : again[0].generation, EntityKind::Track, 2, 2);
    s.done(0, again.empty() ? 0 : again[0].generation, Status::Ok);
    CHECK_STR(s.line(0, 5001).text, "TIDAL — 2 tracks ↵", "and its counts");

    // The source reads ready all along: no search, and no timer of the session's, however often it is read.
    Session ready(tidal);
    endedSignedOut(ready);
    for (int64_t now = 1; now < 20000; now += 1000) {
        ready.setState(now, 0, SourceState::Ready);
        CHECK(ready.due(now).empty() && !ready.nextWake(now), "ready before and after: no second search");
    }
    CHECK_STR(ready.line(0, 20000).text, "Sign in to search TIDAL ↵", "the search's own end stays on its line");

    // Read as signed out while the search ran (another source was polled), then ready: one more search, then none.
    Session between(tidal);
    between.typed(0, "x", false);
    uint64_t g = between.due(0)[0].generation;
    between.setState(10, 0, SourceState::SignedOut);
    between.done(0, g, Status::SignedOut);
    size_t searches = 0;
    for (int64_t now = 11; now < 20000; now += 1000) {
        between.setState(now, 0, SourceState::Ready);
        for (const Start &start : between.due(now)) {
            searches++;
            between.done(0, start.generation, Status::SignedOut);
        }
    }
    CHECK_EQ(searches, 1, "one more search, not a loop");
}

void testGenerations() {
    g_context = "generations";
    Session s = threeSources();
    s.typed(0, "a", false);
    const std::vector<Start> first = s.due(0);
    CHECK_EQ(first.size(), 1, "Local started");
    const uint64_t g1 = first[0].generation;
    CHECK(pageOf(s, kLocal, g1, EntityKind::Track, 4, 120), "a current page is taken");
    s.typed(10, "ab", false);
    const uint64_t g2 = s.due(10)[0].generation;
    CHECK(g2 != g1, "a new generation");
    CHECK(!pageOf(s, kLocal, g1, EntityKind::Track, 4, 120), "a stale page is dropped");
    CHECK(!s.done(kLocal, g1, Status::Cancelled), "a stale completion is dropped");
    CHECK(!pageOf(s, kLocal, 0, EntityKind::Track, 1, 1), "generation 0 is never current");
    CHECK(!pageOf(s, kTidal, g2, EntityKind::Track, 1, 1), "another source's generation");
    CHECK(s.done(kLocal, g2, Status::Ok), "the current completion is taken");
    CHECK(!pageOf(s, kLocal, g2, EntityKind::Track, 1, 1), "nothing after completion");
    CHECK(!s.done(kLocal, g2, Status::Ok), "no second completion");
    CHECK(!pageOf(s, 9, g2, EntityKind::Track, 1, 1), "a source out of range");
    s.typed(20, "abc", false);
    const uint64_t g3 = s.due(20)[0].generation;
    CHECK(!pageOf(s, kLocal, g3, (EntityKind)9, 1, 1), "a kind out of range");
    const uint64_t g4 = s.due(1000)[0].generation;
    CHECK(g4 != g3, "TIDAL's generation differs from Local's");
}

// The current text's search, which S43's Show key names: kept when the search ends, gone with the text.
void testSearchGeneration() {
    g_context = "search generation";
    Session s = threeSources();
    CHECK_EQ(s.searchGeneration(kLocal), 0, "no text");
    s.typed(0, "a", false);
    CHECK_EQ(s.searchGeneration(kLocal), 0, "not started yet");
    const uint64_t g1 = s.due(0)[0].generation;
    CHECK_EQ(s.searchGeneration(kLocal), g1, "searching");
    CHECK_EQ(s.searchGeneration(kTidal), 0, "a source still in its debounce");
    CHECK(s.done(kLocal, g1, Status::Ok), "ended");
    CHECK_EQ(s.searchGeneration(kLocal), g1, "kept past its end");
    s.typed(10, "a", false);
    CHECK_EQ(s.searchGeneration(kLocal), g1, "the same text again searches nothing");
    s.typed(20, "ab", false);
    CHECK_EQ(s.searchGeneration(kLocal), 0, "a new text, before its search");
    s.typed(30, "a", false);
    const uint64_t g2 = s.due(30)[0].generation;
    CHECK(g2 != g1, "the same text typed again is a new search");
    CHECK_EQ(s.searchGeneration(kLocal), g2, "and the one named");
    CHECK(s.expire(30 + 15001) == std::vector<size_t>({kLocal}), "expired");
    CHECK_EQ(s.searchGeneration(kLocal), g2, "kept past a timeout too");
    s.setState(40000, kLocal, SourceState::Loading);
    s.setState(50000, kLocal, SourceState::Ready);
    CHECK_EQ(s.searchGeneration(kLocal), 0, "turned ready: to be searched anew");
    CHECK_EQ(s.searchGeneration(kCloud), 0, "an enter-only source, before Return");
    s.returnPressed(50001);
    const std::vector<Start> starts = s.due(50001);
    CHECK_EQ(s.searchGeneration(kCloud), starts.back().generation, "which Return starts");
    s.returnPressed(50002);
    CHECK(s.due(50002).empty(), "a second Return starts nothing");
    CHECK_EQ(s.searchGeneration(kCloud), starts.back().generation, "and keeps it");
    CHECK_EQ(s.searchGeneration(9), 0, "a source out of range");
}

void testExpireAndWake() {
    g_context = "expire and wake";
    Session s = threeSources();
    CHECK(!s.nextWake(0), "nothing waiting");
    s.typed(0, "a", false);
    CHECK(s.nextWake(0) == 0, "Local due now");
    const uint64_t local = s.due(0)[0].generation;
    CHECK(s.nextWake(0) == 400, "TIDAL's debounce next");
    const uint64_t tidal = s.due(400)[0].generation;
    CHECK(s.nextWake(400) == 15001, "Local's deadline next, the first millisecond past it");
    CHECK_STR(s.line(kLocal, 14999).text, "Local — searching… ↵", "searching");
    CHECK_STR(s.line(kLocal, 15000).text, "Local — still searching… ↵", "still searching at 15 s");
    CHECK(s.expire(14999).empty(), "nothing expired before 15 s");
    // Past the deadline, not at it: the host's clock is whole milliseconds, floored, so at 15000 the search may have
    // run 14999.x ms.
    CHECK(s.expire(15000).empty(), "nor at 15 s");
    CHECK(s.expire(15001) == std::vector<size_t>({kLocal}), "Local's default deadline is 15 s");
    CHECK_STR(s.line(kLocal, 15001).text, "Local isn't answering ↵", "timed out");
    CHECK(!pageOf(s, kLocal, local, EntityKind::Track, 1, 1), "a late page dropped");
    CHECK(s.nextWake(15001) == 15400, "TIDAL's still-searching time");
    CHECK(s.expire(30400).empty(), "TIDAL declared 30 s");
    CHECK(s.expire(30401) == std::vector<size_t>({kTidal}), "and expires then");
    CHECK(!s.done(kTidal, tidal, Status::Cancelled), "its cancelled completion dropped");
    CHECK(!s.nextWake(30401), "nothing left");
}

// The host's timer: never a time already passed (U3-1 P3 review). A past "still searching…" moment armed a 0 ms timer
// that re-armed itself on every pass from 15 s to a later deadline.
void testWakeNeverPast() {
    g_context = "wake never past";
    // A 30 s deadline: its still-searching moment, 15 s, comes before it.
    Session s({Source{"TIDAL", 0, false, false, 30000}});
    s.typed(0, "a", false);
    CHECK(s.due(0).size() == 1, "TIDAL starts at 0");
    CHECK(s.nextWake(0) == 15000, "the still-searching moment first");
    CHECK(s.nextWake(14999) == 15000, "while it is ahead");
    CHECK(s.nextWake(15000) == 30001, "at it: the deadline's first millisecond past");
    CHECK(s.nextWake(15400) == 30001, "at 15.4 s: the deadline, not a past time");
    CHECK_STR(s.line(0, 15400).text, "TIDAL — still searching… ↵", "the line reads so on its own");
    CHECK(s.nextWake(30005) == 30005, "a deadline passed before expire() ran: now, not before");
    CHECK(s.expire(30005).size() == 1, "expire() takes it then");
    CHECK(!s.nextWake(30005), "nothing after");

    // A Waiting run's due time passed before due() took it: now, never earlier; due() then takes it.
    Session w = threeSources();
    w.typed(0, "a", false);
    CHECK(w.nextWake(1000) == 1000, "Local's due 0 and TIDAL's 400, read at 1000: now");
    CHECK(w.due(1000).size() == 2, "due() takes both");
    CHECK(w.nextWake(1000) == 16000, "then TIDAL's still-searching moment, 15 s after it started");

    // The host's passes, each expire(), due() and nextWake() at the time its timer fired, late by 0 and by 400 ms: every
    // wake is after the pass that set it, and the passes are few.
    for (int64_t late : {int64_t(0), int64_t(400)}) {
        Session h = threeSources();
        h.typed(0, "a", false);
        int64_t now = 0;
        int passes = 0;
        bool ahead = true;
        for (std::optional<int64_t> wake = 0; wake && passes < 50; passes++) {
            now = std::max(now, *wake + late);
            h.expire(now);
            h.due(now);
            wake = h.nextWake(now);
            if (wake && *wake <= now) ahead = false;
        }
        CHECK(ahead, late ? "late timers: every wake ahead of its pass" : "every wake ahead of its pass");
        CHECK(passes <= 6, late ? "late timers: a handful of passes, no spin" : "a handful of passes, no spin");
        CHECK(h.line(kTidal, now).text == "TIDAL isn't answering ↵" || h.line(kTidal, now).text == "TIDAL isn't answering",
              "the passes reach TIDAL's deadline");
    }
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
    pageOf(s, kTidal, g, EntityKind::Track, 2, 50);
    pageOf(s, kTidal, g, EntityKind::Mix, 1, 1);
    pageOf(s, kTidal, g, EntityKind::Track, 3, 50);
    const std::vector<SlotRef> tracks = s.slots(kTidal, Section::Tracks);
    CHECK(tracks == std::vector<SlotRef>({{EntityKind::Track, 0}, {EntityKind::Track, 1}, {EntityKind::Mix, 0},
                                          {EntityKind::Track, 2}}),
          "delivery order, a mix between tracks, the fourth track's index 2");
    CHECK_EQ(s.placeholders(kTidal, Section::Tracks), 0, "Tracks full");
    pageOf(s, kTidal, g, EntityKind::Album, 1, 1);
    CHECK_EQ(s.slots(kTidal, Section::Albums).size(), 1, "one album");
    CHECK_EQ(s.placeholders(kTidal, Section::Albums), 2, "two albums still to come");
    pageOf(s, kTidal, g, EntityKind::Playlist, 5, 5);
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
    CHECK(pageOf(s, 0, g, EntityKind::Track, 7, kTotalUnknown), "7 rows taken");
    CHECK(pageOf(s, 0, g, EntityKind::Track, 20, kTotalUnknown), "3 more fill the limit");
    CHECK(!pageOf(s, 0, g, EntityKind::Track, 20, kTotalUnknown), "past the limit, nothing changes");
    CHECK(!pageOf(s, 0, g, EntityKind::Track, 0, kTotalUnknown), "an empty page with the same total changes nothing");
    CHECK_STR(s.line(0, 0).text, "Fake — 10+ tracks ↵", "capped at the limit");
    CHECK(pageOf(s, 0, g, EntityKind::Track, 5, 61204), "a new total is taken with no room left");
    CHECK_STR(s.line(0, 0).text, "Fake — 61,204 tracks ↵", "the total read");
    CHECK(pageOf(s, 0, g, EntityKind::Album, 1, 1), "another kind has its own limit");
    CHECK(!pageOf(s, 0, g, EntityKind::Album, 0, 1), "the same total again changes nothing");
    CHECK(pageOf(s, 0, g, EntityKind::Track, 0, 0), "a total back to 0 is a change");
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
    pageOf(s, kLocal, g, EntityKind::Track, 0, 0);
    s.done(kLocal, g, Status::Ok);
    CHECK(s.knownEmpty(kLocal), "no rows and a total of 0");
    CHECK_STR(s.noMatchesText(kLocal), "No matches in Local", "the strip's text");
    CHECK_STR(s.line(kLocal, 0).text, "Local — no matches ↵", "the line");
    s.typed(1, "zz", false);
    g = s.due(1)[0].generation;
    pageOf(s, kLocal, g, EntityKind::Track, 0, 12);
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
    CHECK_STR(emptyFieldText(), "Type to search your library and playlists. Return shows the results in the Browser.", "the empty field's text");
    s.typed(0, "coltr", false);
    const uint64_t g = s.due(0)[0].generation;
    CHECK_STR(s.line(kTidal, 0).text, "TIDAL — searching…", "waiting out the debounce reads as searching");
    CHECK_STR(s.line(kCloud, 0).text, "Press Return to search SoundCloud", "enter-only");
    pageOf(s, kLocal, g, EntityKind::Track, 10, 1204);
    CHECK_STR(s.line(kLocal, 0).text, "Local — 1,204 tracks ↵", "counts while still searching");
    s.done(kLocal, g, Status::Ok);
    CHECK_STR(s.line(kLocal, 0).text, "Local — 1,204 tracks ↵", "the design's example");

    const auto ended = [](Status status, std::string message, uint32_t rows, uint32_t total) {
        Session one({Source{"TIDAL", 0, false, false, 0}});
        one.typed(0, "x", false);
        const uint64_t gen = one.due(0)[0].generation;
        if (rows || total) pageOf(one, 0, gen, EntityKind::Track, rows, total);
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
    using SearchSession::notReadyText;
    CHECK_STR(notReadyText("TIDAL", SourceState::Ready, "left over"), "", "ready: nothing to say");
    CHECK_STR(notReadyText("TIDAL", SourceState::SignedOut, ""), "TIDAL is signed out", "a radio's, signed out (S50)");
    CHECK_STR(notReadyText("TIDAL", SourceState::SignedOut, "Sign in first"), "Sign in first", "the provider's words first");

    // S47: a source with no settings to open says the same with no button.
    for (bool settings : {true, false}) {
        Source source{"Cloud", 0, false, false, 0};
        source.hasSettings = settings;
        Session one({source});
        one.typed(0, "x", false);
        one.done(0, one.due(0)[0].generation, Status::SignedOut);
        CHECK_STR(one.line(0, 0).text, "Sign in to search Cloud ↵", "a search ended signed out");
        CHECK_STR(one.line(0, 0).action, settings ? "Sign In…" : "", "its button, with settings only");
        one.setState(0, 0, SourceState::SignedOut);
        CHECK_STR(one.line(0, 0).text, "Sign in to search Cloud ↵", "signed out");
        CHECK_STR(one.line(0, 0).action, settings ? "Sign In…" : "", "its button, with settings only");
        one.setState(0, 0, SourceState::NeedsSetup);
        CHECK_STR(one.line(0, 0).text, "Cloud needs setting up ↵", "needs setup");
        CHECK_STR(one.line(0, 0).action, settings ? "Set Up…" : "", "its button, with settings only");
    }
}

// U3-1 P1: a page's rows copied, the page's kind kept, at most the limit; room() says how many a page would take.
void testRows() {
    g_context = "rows";
    Session s({Source{"Fake", 0, false, false, 0}});
    s.typed(0, "x", false);
    const uint64_t g = s.due(0)[0].generation;
    CHECK_EQ(s.room(0, g, EntityKind::Track), 10, "room for the limit");
    CHECK_EQ(s.room(0, g + 1, EntityKind::Track), 0, "none for another generation");
    CHECK_EQ(s.room(0, g, (EntityKind)9), 0, "none for a kind out of range");
    std::vector<RowData> rows = makeRows(EntityKind::Track, 12);
    rows[0].kind = EntityKind::Album;
    rows[0].flags = 1;
    rows[0].id = "tidal:1";
    rows[0].location = "file:///M/Giant Steps.flac";
    rows[0].subsong = 2;
    rows[0].title = "Giant Steps";
    rows[0].subtitle = "John Coltrane";
    rows[0].detail = "Giant Steps";
    rows[0].duration = 287.5;
    rows[0].badge = "MAX";
    rows[0].badgeNote = "24-bit FLAC";
    CHECK(s.page(0, g, EntityKind::Track, rows.data(), rows.size(), 120), "taken");
    rows[0].title = "changed after the call";
    const RowData *first = s.row(0, SlotRef{EntityKind::Track, 0});
    CHECK(first != nullptr, "the first row held");
    if (first) {
        CHECK(first->kind == EntityKind::Track, "the page's kind, not the view's");
        CHECK_EQ(first->flags, 1, "flags");
        CHECK_STR(first->id, "tidal:1", "id");
        CHECK_STR(first->location, "file:///M/Giant Steps.flac", "location");
        CHECK_EQ(first->subsong, 2, "subsong");
        CHECK_STR(first->title, "Giant Steps", "a copy, not the caller's");
        CHECK_STR(first->subtitle, "John Coltrane", "subtitle");
        CHECK_STR(first->detail, "Giant Steps", "detail");
        CHECK(first->duration == 287.5, "duration");
        CHECK_STR(first->badge, "MAX", "badge");
        CHECK_STR(first->badgeNote, "24-bit FLAC", "badge note");
    }
    CHECK_EQ(s.heldRows(0, EntityKind::Track).size(), 10, "capped at the limit");
    CHECK_STR(s.heldRows(0, EntityKind::Track)[9].title, "track 9", "in delivery order");
    CHECK(s.row(0, SlotRef{EntityKind::Track, 10}) == nullptr, "no eleventh row");
    CHECK_EQ(s.room(0, g, EntityKind::Track), 0, "no room left");
    CHECK(s.heldRows(0, EntityKind::Album).empty(), "another kind holds none");
    CHECK(!s.page(0, g, EntityKind::Album, nullptr, 3, 0), "no rows given: nothing taken, nothing changed");
    CHECK_EQ(s.rowsGeneration(0), g, "the rows' search");
    s.done(0, g, Status::Ok);
    CHECK_EQ(s.rowsGeneration(0), g, "kept after its end");
    CHECK_EQ(s.heldRows(0, EntityKind::Track).size(), 10, "the rows too");
    s.typed(10, "xy", false);
    CHECK(s.heldRows(0, EntityKind::Track).empty(), "a new text holds none");
    CHECK_EQ(s.rowsGeneration(0), 0, "and no search's rows");
    CHECK(s.heldRows(9, EntityKind::Track).empty(), "a source out of range holds none");
    CHECK(s.row(9, SlotRef{EntityKind::Track, 0}) == nullptr, "nor any row");
}

// D21: a new text keeps the drawn rows, stale, until the source's first page or end; stale rows are inert.
void testStale() {
    g_context = "stale";
    Session s({Source{"Local", 0, false, true, 0, 0, kindBit(EntityKind::Track)}});
    s.typed(0, "col", false);
    uint64_t g = s.due(0)[0].generation;
    pageOf(s, 0, g, EntityKind::Track, 3, 3);
    s.done(0, g, Status::Ok);
    std::vector<LayoutItem> items = s.layout();
    CHECK_STR(describe(items), "T:Tracks F F F A:Show all (3)", "done: three rows");
    const LayoutItem focused = items[1];
    CHECK(usable(focused) && s.stillUsable(focused), "a filled row is usable");

    s.typed(10, "colt", false);
    items = s.layout();
    CHECK_STR(describe(items), "T:Tracks S S S P A:P", "a new text: the rows stale, the rest placeholders");
    CHECK(!s.stillUsable(focused), "the focused row turned stale is reported");
    CHECK(!firstUsable(items), "nothing usable: stale rows and placeholders are inert");
    const RowData *stale = s.rowOf(items[2]);
    CHECK(stale && stale->title == "track 1", "a stale row keeps what it draws");
    CHECK(s.rowOf(focused) == nullptr, "the focused row's data is gone with its search");
    CHECK_EQ(s.placeholders(0, Section::Tracks), 1, "one slot neither filled nor stale");
    g = s.due(10)[0].generation;
    CHECK_STR(describe(s.layout()), "T:Tracks S S S P A:P", "still stale while searching");
    CHECK(pageOf(s, 0, g, EntityKind::Track, 0, 0), "an empty first page changes what shows");
    CHECK_STR(describe(s.layout()), "T:Tracks P P P P A:P", "the first page ends the stale rows");
    s.done(0, g, Status::Ok);
    CHECK_STR(describe(s.layout()), "", "no matches: nothing");

    s.typed(20, "c", false);
    g = s.due(20)[0].generation;
    pageOf(s, 0, g, EntityKind::Track, 2, kTotalUnknown);
    s.typed(30, "co", false);
    s.due(30);
    s.typed(40, "col", false);
    CHECK_STR(describe(s.layout()), "T:Tracks S S P P A:P", "no page since: the older stale rows stay");
    g = s.due(40)[0].generation;
    s.done(0, g, Status::Failed, "boom");
    CHECK_STR(describe(s.layout()), "", "an end with no page ends them too");

    s.typed(50, "co", false);
    g = s.due(50)[0].generation;
    pageOf(s, 0, g, EntityKind::Track, 2, 2);
    s.setState(60, 0, SourceState::Loading);
    s.typed(70, "col", false);
    CHECK_STR(describe(s.layout()), "", "a source that won't search the new text drops them");

    Session t = threeSources();
    t.typed(0, "a", false);
    t.due(0);
    const uint64_t tidal = t.due(400)[0].generation;
    pageOf(t, kTidal, tidal, EntityKind::Track, 1, 1);
    t.done(kTidal, tidal, Status::Ok);
    t.typed(500, "%date% GREATER 1960", true);
    const std::string syntax = describe(t.layout());
    CHECK(syntax.find("H:TIDAL H:SoundCloud") != std::string::npos, "syntax TIDAL doesn't take: its rows go");
    t.typed(600, "b", false);
    t.setState(600, kTidal, SourceState::Offline);
    t.due(100000);
    CHECK(describe(t.layout()).find("H:TIDAL H:SoundCloud") != std::string::npos, "nor rows once it isn't ready");
    t.hide(kLocal);
    CHECK(describe(t.layout()).find("Local") == std::string::npos, "a hidden source shows nothing");
}

// Design 3.2 and U3-1 P1: sections by declared kinds, headers with more than one source, placeholders filled in place,
// the collapse at the end.
void testLayout() {
    g_context = "layout";
    Session s({Source{"Local", 0, false, true, 0, 150, kindBit(EntityKind::Track)},
               Source{"TIDAL", 400, false, false, 0}});
    CHECK(s.layout().empty(), "nothing with no text");
    s.typed(0, "a", false);
    const uint64_t local = s.due(0)[0].generation;
    const std::string tidalOpen = "H:TIDAL T:Tracks P P P P T:Albums P P P T:Artists P P P A:P";
    CHECK_STR(describe(s.layout()), "H:Local T:Tracks P P P P A:P " + tidalOpen, "every slot while waiting");
    pageOf(s, kLocal, local, EntityKind::Track, 2, 1204);
    std::vector<LayoutItem> items = s.layout();
    CHECK_STR(describe(items), "H:Local T:Tracks F F P P A:Show all (1,204) " + tidalOpen,
              "the placeholders fill in place");
    CHECK(items[2].ref == (SlotRef{EntityKind::Track, 0}) && items[3].ref == (SlotRef{EntityKind::Track, 1}),
          "each slot's row");
    CHECK_EQ(items[2].generation, local, "the row's search");
    CHECK(s.rowOf(items[3]) && s.rowOf(items[3])->title == "track 1", "a filled row's data");
    CHECK(!s.rowOf(items[4]) && !s.rowOf(items[0]), "none for a placeholder or a header");
    pageOf(s, kLocal, local, EntityKind::Track, 1, 1204, 2);
    CHECK_STR(describe(s.layout()), "H:Local T:Tracks F F F P A:Show all (1,204) " + tidalOpen, "a later page");
    s.done(kLocal, local, Status::Ok);
    CHECK_STR(describe(s.layout()), "H:Local T:Tracks F F F A:Show all (1,204) " + tidalOpen,
              "at its end with no later rows shown, the empty slot goes");
    const uint64_t tidal = s.due(400)[0].generation;
    pageOf(s, kTidal, tidal, EntityKind::Album, 1, 1);
    s.done(kTidal, tidal, Status::Ok);
    CHECK_STR(describe(s.layout()), "H:Local T:Tracks F F F A:Show all (1,204) H:TIDAL T:Albums F",
              "TIDAL's end: only its album; no Show all with no tracks");

    Session one({Source{"Local", 0, false, true, 0}});
    one.typed(0, "x", false);
    one.due(0);
    CHECK(describe(one.layout()).rfind("T:Tracks P P P P T:Albums P P P T:Artists P P P A:P", 0) == 0,
          "one source: no header, every declared kind's section");
    Session albums({Source{"Albums", 0, false, false, 0, 0, kindBit(EntityKind::Album)}});
    albums.typed(0, "x", false);
    CHECK_STR(describe(albums.layout()), "T:Albums P P P", "no tracks declared: no Show all");
    Session mixes({Source{"Mixcloud", 0, false, false, 0, 0, kindBit(EntityKind::Mix)}});
    mixes.typed(0, "x", false);
    const uint64_t m = mixes.due(0)[0].generation;
    pageOf(mixes, 0, m, EntityKind::Mix, 2, 2);
    mixes.done(0, m, Status::Ok);
    CHECK_STR(describe(mixes.layout()), "T:Tracks F F A:Show all (2)", "mixes in Tracks, and Show all counts them");
    Session cloud({Source{"SoundCloud", 0, true, false, 0}});
    cloud.typed(0, "x", false);
    CHECK_STR(describe(cloud.layout()), "", "Return awaited: nothing yet");
}

// Design 3.2: once a later source showed rows, an earlier one keeps every slot at its end, so none of them moves.
void testKeepSlots() {
    g_context = "keep slots";
    const auto two = [] {
        return Session({Source{"Library", 0, false, true, 0, 0, kindBit(EntityKind::Track) | kindBit(EntityKind::Album)},
                        Source{"Elsewhere", 0, false, true, 0, 0, kindBit(EntityKind::Track)}});
    };
    Session s = two();
    s.typed(0, "a", false);
    const std::vector<Start> starts = s.due(0);
    pageOf(s, 1, starts[1].generation, EntityKind::Track, 2, 2);
    pageOf(s, 0, starts[0].generation, EntityKind::Track, 1, 1);
    const std::vector<LayoutItem> before = s.layout();
    CHECK_STR(describe(before),
              "H:Library T:Tracks F P P P T:Albums P P P A:Show all (1) H:Elsewhere T:Tracks F F P P A:Show all (2)",
              "both searching");
    s.done(0, starts[0].generation, Status::Ok);
    const std::vector<LayoutItem> after = s.layout();
    CHECK_STR(describe(after),
              "H:Library T:Tracks F B B B T:Albums B B B A:Show all (1) H:Elsewhere T:Tracks F F P P A:Show all (2)",
              "the Library's slots stay, blank");
    const auto filledLines = [](const std::vector<LayoutItem> &items, size_t source) {
        std::vector<uint32_t> lines;
        for (const LayoutItem &item : items) {
            if (item.source == source && item.type == ItemType::Row && item.state == RowState::Filled) {
                lines.push_back(item.index);
            }
        }
        return lines;
    };
    CHECK(filledLines(after, 1) == filledLines(before, 1) && filledLines(after, 1).size() == 2,
          "Elsewhere's rows at the same lines");
    s.done(1, starts[1].generation, Status::Ok);
    CHECK_STR(describe(s.layout()), "H:Library T:Tracks F B B B T:Albums B B B A:Show all (1) H:Elsewhere T:Tracks F F "
                                    "A:Show all (2)",
              "the last source collapses: nothing after it moves");

    Session early = two();
    early.typed(0, "a", false);
    const std::vector<Start> e = early.due(0);
    pageOf(early, 0, e[0].generation, EntityKind::Track, 0, 0);
    early.done(0, e[0].generation, Status::Ok);
    CHECK_STR(describe(early.layout()), "H:Library H:Elsewhere T:Tracks P P P P A:P",
              "ended before any later row: it collapses");
    pageOf(early, 1, e[1].generation, EntityKind::Track, 1, 1);
    CHECK_STR(describe(early.layout()), "H:Library H:Elsewhere T:Tracks F P P P A:Show all (1)",
              "settled at its end: later rows don't reopen it");

    Session stale = two();
    stale.typed(0, "a", false);
    std::vector<Start> st = stale.due(0);
    pageOf(stale, 1, st[1].generation, EntityKind::Track, 1, 1);
    stale.done(1, st[1].generation, Status::Ok);
    stale.done(0, st[0].generation, Status::Ok);
    stale.typed(10, "ab", false);
    st = stale.due(10);
    stale.done(0, st[0].generation, Status::Ok);
    CHECK_STR(describe(stale.layout()), "H:Library H:Elsewhere T:Tracks S P P P A:P",
              "a later source's stale rows don't keep the slots: they are about to be replaced");
}

void testShowAll() {
    g_context = "show all";
    const auto shownOf = [](EntityKind kind, uint32_t kinds, uint32_t rows, uint32_t total) {
        Session one({Source{"Fake", 0, false, false, 0, 0, kinds}});
        one.typed(0, "x", false);
        const uint64_t g = one.due(0)[0].generation;
        pageOf(one, 0, g, kind, rows, total);
        one.done(0, g, Status::Ok);
        const std::vector<LayoutItem> items = one.layout();
        return items.empty() || items.back().type != ItemType::ShowAll ? std::string("none") : items.back().text;
    };
    const auto shown = [&shownOf](uint32_t rows, uint32_t total) {
        return shownOf(EntityKind::Track, kindBit(EntityKind::Track), rows, total);
    };
    CHECK_STR(shown(10, 1204), "Show all (1,204)", "the track total");
    CHECK_STR(shown(10, kTotalUnknown), "Show all (10+)", "unknown at the limit");
    CHECK_STR(shown(3, kTotalUnknown), "Show all (3)", "unknown under the limit");
    CHECK_STR(shown(0, 0), "none", "no tracks: none");
    CHECK_STR(shown(0, 12), "Show all (12)", "a total with no rows");

    // S47: a source of mixes and no tracks counts its mixes; one with both counts its tracks, as before.
    const uint32_t mixes = kindBit(EntityKind::Mix), both = mixes | kindBit(EntityKind::Track);
    CHECK_STR(shownOf(EntityKind::Mix, mixes, 10, 1204), "Show all (1,204)", "the mix total");
    CHECK_STR(shownOf(EntityKind::Mix, mixes, 10, kTotalUnknown), "Show all (10+)", "mixes unknown at the limit");
    CHECK_STR(shownOf(EntityKind::Mix, mixes, 3, kTotalUnknown), "Show all (3)", "mixes unknown under the limit");
    CHECK_STR(shownOf(EntityKind::Mix, mixes, 0, 0), "none", "no mixes: none");
    CHECK_STR(shownOf(EntityKind::Mix, mixes | kindBit(EntityKind::Artist), 2, 2), "Show all (2)", "mixes and artists");
    CHECK_STR(shownOf(EntityKind::Track, both, 5, 40), "Show all (40)", "tracks and mixes: the tracks");
    CHECK_STR(shownOf(EntityKind::Mix, both, 5, 40), "none", "tracks and mixes, no tracks found: none");
    Session waiting({Source{"Fake", 0, false, false, 0, 0, mixes}});
    waiting.typed(0, "x", false);
    CHECK_STR(describe(waiting.layout()), "T:Tracks P P P P A:P", "mixes on their way: a placeholder");
}

// D24: a source whose unknown total is partial (Local's albums and artists, grouped from its first hits) prints its
// rows with "+" at any count; a known total has none; a source without the flag behaves as S31.
void testUnknownIsPartial() {
    g_context = "unknown is partial";
    const auto counted = [](bool partial, uint32_t tracks, uint32_t albums, uint32_t albumTotal, uint32_t artists,
                            uint32_t artistTotal, bool end) {
        Source local{"Local", 0, false, true, 0};
        local.unknownIsPartial = partial;
        Session one({local});
        one.typed(0, "x", false);
        const uint64_t g = one.due(0)[0].generation;
        pageOf(one, 0, g, EntityKind::Track, std::min<uint32_t>(tracks, 10), tracks);
        if (albums || albumTotal != kTotalUnknown) pageOf(one, 0, g, EntityKind::Album, albums, albumTotal);
        if (artists || artistTotal != kTotalUnknown) pageOf(one, 0, g, EntityKind::Artist, artists, artistTotal);
        if (end) one.done(0, g, Status::Ok);
        return one.line(0, 0).text;
    };
    CHECK_STR(counted(true, 2400, 7, kTotalUnknown, 10, kTotalUnknown, true),
              "Local — 2,400 tracks, 7+ albums, 10+ artists ↵", "the plan's example: 7+ albums, 10+ artists");
    CHECK_STR(counted(true, 2400, 7, kTotalUnknown, 10, kTotalUnknown, false),
              "Local — 2,400 tracks, 7+ albums, 10+ artists ↵", "the same before the end");
    CHECK_STR(counted(true, 40, 3, 3, 10, 24, true), "Local — 40 tracks, 3 albums, 24 artists ↵",
              "exact totals: no \"+\"");
    CHECK_STR(counted(true, 2400, 1, kTotalUnknown, 0, kTotalUnknown, true), "Local — 2,400 tracks, 1+ albums ↵",
              "one row, more maybe: plural with the \"+\"");
    CHECK_STR(counted(true, 5, 0, 0, 0, 0, true), "Local — 5 tracks ↵", "zero albums and artists: not printed");
    CHECK_STR(counted(false, 2400, 7, kTotalUnknown, 10, kTotalUnknown, true),
              "Local — 2,400 tracks, 7 albums, 10+ artists ↵", "without the flag: S31, \"+\" only at the limit");

    const auto shown = [](bool partial, uint32_t rows) {
        Source fake{"Fake", 0, false, false, 0, 0, kindBit(EntityKind::Track)};
        fake.unknownIsPartial = partial;
        Session one({fake});
        one.typed(0, "x", false);
        const uint64_t g = one.due(0)[0].generation;
        pageOf(one, 0, g, EntityKind::Track, rows, kTotalUnknown);
        one.done(0, g, Status::Ok);
        const std::vector<LayoutItem> items = one.layout();
        return items.empty() || items.back().type != ItemType::ShowAll ? std::string("none") : items.back().text;
    };
    CHECK_STR(shown(true, 3), "Show all (3+)", "Show all under the limit with the flag");
    CHECK_STR(shown(false, 3), "Show all (3)", "and without it");
}

void testSomethingToShow() {
    g_context = "something to show";
    Session s({Source{"Local", 0, false, true, 0}});
    CHECK(!s.hasSomethingToShow(), "an empty field");
    s.typed(0, "x", false);
    CHECK(s.hasSomethingToShow(), "placeholders while waiting");
    uint64_t g = s.due(0)[0].generation;
    pageOf(s, 0, g, EntityKind::Track, 0, 0);
    s.done(0, g, Status::Ok);
    CHECK(!s.hasSomethingToShow(), "no matches: nothing covers");
    s.typed(10, "xy", false);
    g = s.due(10)[0].generation;
    pageOf(s, 0, g, EntityKind::Artist, 1, 1);
    s.done(0, g, Status::Ok);
    CHECK(s.hasSomethingToShow(), "a row");
    s.typed(20, "xyz", false);
    CHECK(s.hasSomethingToShow(), "stale rows");

    Session tidal({Source{"TIDAL", 0, false, false, 0}});
    tidal.typed(0, "%date% GREATER 1960", true);
    CHECK(!tidal.hasSomethingToShow(), "syntax it doesn't take");
    Session cloud({Source{"SoundCloud", 0, true, false, 0}});
    cloud.typed(0, "x", false);
    CHECK(!cloud.hasSomethingToShow(), "Return awaited");
}

void testUsable() {
    g_context = "usable";
    std::vector<LayoutItem> items(8);
    items[0].type = ItemType::SectionTitle;
    items[1].state = RowState::Stale;
    items[2].state = RowState::Filled;
    items[3].state = RowState::Placeholder;
    items[4].state = RowState::Filled;
    items[5].state = RowState::Blank;
    items[6].type = ItemType::ShowAll;
    items[6].state = RowState::Filled;
    items[7].type = ItemType::ShowAll;
    items[7].state = RowState::Placeholder;
    CHECK(firstUsable(items) == 2u, "the first filled row");
    CHECK(nextUsable(items, 2, +1) == 4u, "Down skips the placeholder");
    CHECK(nextUsable(items, 4, +1) == 6u, "and the blank, to Show all");
    CHECK(!nextUsable(items, 6, +1), "nothing past the end");
    CHECK(nextUsable(items, 6, -1) == 4u, "Up");
    CHECK(!nextUsable(items, 2, -1), "nothing above the first, the stale row skipped");
    CHECK(!nextUsable(items, 2, 0), "no direction");
    CHECK(nextUsable(items, 99, -1) == 6u, "from past the end, up");
    CHECK(!firstUsable(std::vector<LayoutItem>()), "an empty layout");
    LayoutItem header;
    header.type = ItemType::SourceHeader;
    CHECK(!usable(header), "a header");
}

void testMarkSource() {
    g_context = "mark source";
    Session s = threeSources();
    s.markSource(kTidal);
    s.typed(0, "a", false);
    CHECK(s.marked() == kLocal, "a mark set with no text is ignored");
    s.markSource(kCloud);
    CHECK(s.marked() == kCloud, "set directly");
    CHECK(s.line(kCloud, 0).marked, "its line marked");
    s.markSource(9);
    CHECK(s.marked() == kCloud, "a source out of range is ignored");
    s.hide(kTidal);
    s.markSource(kTidal);
    CHECK(s.marked() == kCloud, "a hidden source is ignored");
}

// S46: a new search starts at the first source again; a source the user chose stays while the text is refined.
void testMarkAfterText() {
    g_context = "the mark after a new text";
    Session s = threeSources();
    s.typed(0, "astral", false);
    s.markSource(kTidal, false);
    CHECK(s.marked() == kTidal, "a row's focus marks its source");
    s.typed(1, "astral p", false);
    CHECK(s.marked() == kLocal, "and the next text forgets it");
    CHECK(s.moveMark(+1), "a key moves it");
    s.typed(2, "astral projection", false);
    CHECK(s.marked() == kTidal, "chosen: kept as the text grows");
    s.typed(3, "astral", false);
    CHECK(s.marked() == kTidal, "and as it shrinks");
    s.typed(4, "kalya", false);
    CHECK(s.marked() == kLocal, "another text: the first source");
    s.markSource(kTidal);
    s.typed(5, "k", false);
    s.typed(5, "ko", false);
    CHECK(s.marked() == kLocal, "another text with the same first letter, typed over it: the first source");
    s.markSource(kCloud);
    s.typed(5, "", false);
    s.typed(6, "kalya", false);
    CHECK(s.marked() == kLocal, "a cleared field: the first source");
    CHECK(!s.moveMark(-1), "nothing before the first");
    CHECK(s.moveMark(+1) && s.moveMark(+1) && !s.moveMark(+1), "nothing after the last");
    s.markSource(kTidal, true);
    s.markSource(kCloud, false);
    s.typed(7, "kalya s", false);
    CHECK(s.marked() == kLocal, "a row focused after a choice: forgotten too");
}

// S43's ceiling reads these: what a source says of its tracks, pending until it does.
void testTrackTotal() {
    g_context = "the track total";
    const auto is = [](const TrackTotal &total, bool pending, std::optional<uint64_t> exact) {
        return total.pending == pending && total.exact == exact;
    };
    Session s = threeSources();
    CHECK(is(s.trackTotal(kLocal), false, std::nullopt), "no text: nothing said, nothing awaited");
    CHECK(is(s.trackTotal(9), false, std::nullopt), "no such source");
    s.typed(0, "ab", false);
    CHECK(is(s.trackTotal(kTidal), true, std::nullopt), "waiting out its debounce: pending");
    uint64_t g = s.due(0)[0].generation;
    CHECK(is(s.trackTotal(kLocal), true, std::nullopt), "searching, no page yet: pending");
    pageOf(s, kLocal, g, EntityKind::Track, 10, 1204);
    CHECK(is(s.trackTotal(kLocal), false, 1204), "a page's total, before the end");
    s.done(kLocal, g, Status::Ok);
    CHECK(is(s.trackTotal(kLocal), false, 1204), "and after it");
    s.typed(1, "abc", false);
    g = s.due(1)[0].generation;
    CHECK(is(s.trackTotal(kLocal), true, std::nullopt), "the next text: pending again, not the last one's");
    pageOf(s, kLocal, g, EntityKind::Track, 0, 0);
    CHECK(is(s.trackTotal(kLocal), true, std::nullopt), "0 while it runs: pending");
    s.done(kLocal, g, Status::Ok);
    CHECK(is(s.trackTotal(kLocal), false, 0), "no matches: exactly 0");
    s.typed(2, "abcd", false);
    g = s.due(2)[0].generation;
    pageOf(s, kLocal, g, EntityKind::Track, 10, kTotalUnknown);
    CHECK(is(s.trackTotal(kLocal), true, std::nullopt), "an unknown total while it runs: pending");
    s.done(kLocal, g, Status::Ok);
    CHECK(is(s.trackTotal(kLocal), false, std::nullopt), "an unknown one at the end: no exact total");
    s.typed(3, "abcde", false);
    g = s.due(3)[0].generation;
    s.done(kLocal, g, Status::Failed, "boom");
    CHECK(is(s.trackTotal(kLocal), false, std::nullopt), "a failure: none");
    s.setState(4, kLocal, SourceState::Loading);
    s.typed(4, "x", false);
    CHECK(is(s.trackTotal(kLocal), true, std::nullopt), "a source still loading: pending, its search comes when it's ready");
    s.hide(kTidal);
    CHECK(is(s.trackTotal(kTidal), false, std::nullopt), "a hidden source");
}

void testToShow() {
    g_context = "the line over the ceiling";
    CHECK_STR(emptyFieldText(true), "Type to search your library and playlists. The Browser fills as you type.", "the empty field's text in Instant");
    Session s = threeSources();
    s.typed(0, "e", false);
    const uint64_t g = s.due(0)[0].generation;
    pageOf(s, kLocal, g, EntityKind::Track, 10, 62104);
    s.done(kLocal, g, Status::Ok);
    CHECK_STR(s.line(kLocal, 0, true).text, "Local — 62,104 tracks · ↵ to show", "the design's example");
    CHECK_STR(s.line(kLocal, 0).text, "Local — 62,104 tracks ↵", "as ever without it");
    CHECK_STR(s.line(kTidal, 0, true).text, "TIDAL — searching…", "only the marked source's");
    s.typed(1, "zz", false);
    const uint64_t none = s.due(1)[0].generation;
    pageOf(s, kLocal, none, EntityKind::Track, 0, 0);
    s.done(kLocal, none, Status::Ok);
    CHECK_STR(s.line(kLocal, 0, true).text, "Local — no matches ↵", "nothing to show");
}

// S36: syntax under the own engine (debounce 0) waits the syntax debounce, 150 ms for Local; the larger one wins.
void testSyntaxDebounce() {
    g_context = "syntax debounce";
    Session s({Source{"Local", 0, false, true, 0, 150}, Source{"TIDAL", 400, false, false, 0}});
    s.typed(0, "%date% GREATER 1960", true);
    CHECK(s.due(149).empty(), "under own, syntax waits");
    CHECK(sourcesOf(s.due(150)) == std::vector<size_t>({kLocal}), "150 ms after the key");
    s.typed(200, "%date% GREATER 1961", true);
    s.typed(260, "%date% GREATER 1962", true);
    CHECK(s.due(409).empty(), "each key restarts it");
    CHECK(sourcesOf(s.due(410)) == std::vector<size_t>({kLocal}), "150 ms after the last key");
    s.typed(500, "coltrane", false);
    CHECK(sourcesOf(s.due(500)) == std::vector<size_t>({kLocal}), "plain text at once under own");
    s.setDebounce(kLocal, 150);
    s.typed(1000, "%date% GREATER 1963", true);
    CHECK(s.due(1149).empty(), "under core, 150 ms as before");
    CHECK(sourcesOf(s.due(1150)) == std::vector<size_t>({kLocal}), "and due then");
    s.setDebounce(kLocal, 300);
    s.typed(2000, "%date% GREATER 1964", true);
    CHECK(s.due(2299).empty(), "a longer debounce wins");
    CHECK(sourcesOf(s.due(2300)) == std::vector<size_t>({kLocal}), "due after it");
}

// S48: bpm: is for Local alone, as syntax is, and has no least debounce of its own, as Local compares it itself.
void testLocalOnly() {
    g_context = "local only";
    Session s({Source{"Local", 0, false, true, 0, 150}, Source{"TIDAL", 400, false, false, 0}});
    s.typed(0, "bpm:128", true, false);
    CHECK(sourcesOf(s.due(0)) == std::vector<size_t>({kLocal}), "Local at once under own");
    CHECK(s.due(100000).empty(), "TIDAL isn't searched");
    CHECK_STR(s.line(kTidal, 0).text, "Query syntax searches Local only", "and its line says so");
    s.typed(1000, "bpm:128 artist:x", true, true);
    CHECK(s.due(1149).empty(), "with a clause it runs on the core");
    CHECK(sourcesOf(s.due(1150)) == std::vector<size_t>({kLocal}), "150 ms after the key");
    s.setDebounce(kLocal, 150);
    s.typed(2000, "bpm:128", true, false);
    CHECK(s.due(2149).empty(), "under core Local's own debounce holds");
    CHECK(sourcesOf(s.due(2150)) == std::vector<size_t>({kLocal}), "and no more");

    // "jazz", then "jazz bpm:" on the way to a number.
    s.setDebounce(kLocal, 0);
    s.typed(3000, "jazz", false, false);
    CHECK(sourcesOf(s.due(3400)) == std::vector<size_t>({kLocal, kTidal}), "plain words are both sources'");
    CHECK(s.typed(3500, "jazz bpm:", true, false) == std::vector<size_t>({kLocal, kTidal}), "a prefix ends TIDAL's search");
    CHECK(sourcesOf(s.due(100000)) == std::vector<size_t>({kLocal}), "and starts none there");
    CHECK_STR(s.line(kTidal, 100000).text, "Query syntax searches Local only", "whose line says why");
}

// Design 3.2, S47: Local, TIDAL, Mixcloud, SoundCloud, then the others by name, however they were enumerated.
void testSourceOrder() {
    g_context = "source order";
    using Listed = std::pair<std::string, std::string>;  // GUID text, name
    const std::string local = "{F0000000-0000-0000-0000-000000000001}";
    const std::vector<Listed> want = {
        {local, "Local"},
        {"{2C702F34-34C1-4E83-8391-435BC7E8F823}", "TIDAL"},
        {"{79169E64-91CB-4CA8-8AEC-A5D4A4F38650}", "Mixcloud"},
        {"{8F6D815D-A9BD-4225-B86E-B36497FB8DB6}", "SoundCloud"},
        {"{00000000-0000-0000-0000-000000000003}", "archive"},
        {"{00000000-0000-0000-0000-000000000002}", "Bandcamp"},
        {"{00000000-0000-0000-0000-000000000001}", "Zvuk"},
    };
    const auto before = [&local](const Listed &a, const Listed &b) {
        return sourceBefore(a.first, a.second, b.first, b.second, local);
    };
    for (size_t i = 0; i < want.size(); i++) {
        for (size_t j = 0; j < want.size(); j++) {
            CHECK(before(want[i], want[j]) == (i < j), (want[i].second + " and " + want[j].second).c_str());
        }
    }
    std::vector<size_t> at = {0, 1, 2, 3, 4, 5, 6};
    bool all = true;
    do {
        std::vector<Listed> listed;
        for (size_t i : at) listed.push_back(want[i]);
        std::stable_sort(listed.begin(), listed.end(), before);
        all = all && listed == want;
    } while (std::next_permutation(at.begin(), at.end()));
    CHECK(all, "every enumeration order gives the same list");

    CHECK(before({want[1].first, "Zzz"}, {want[2].first, "Aaa"}), "a known source's name doesn't move it");
    CHECK(before(want[3], {"{00000000-0000-0000-0000-000000000009}", "Mixcloud"}),
          "nor does a known name give an unknown GUID its place");
    CHECK(!before({"{A}", "Same"}, {"{B}", "same"}) && !before({"{B}", "same"}, {"{A}", "Same"}),
          "equal names: as enumerated");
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

void testSavedRadioKind() {
    g_context = "savedRadioKind";
    const std::string tidal(kKnownSources[0]);
    CHECK(savedRadioKind(tidal + "/radio/tidal://track/1") == "radio:tidal", "TIDAL's radio");
    CHECK(savedRadioKind(tidal + "/album/tidal://track/1").empty(), "its album is none");
    CHECK(savedRadioKind(tidal).empty() && savedRadioKind("").empty(), "nor a search, nor nothing");
    CHECK(savedRadioKind(std::string(kKnownSources[1]) + "/radio/x").empty(), "another source's has no mark");
}

int main() {
    testDeadlines();
    testSchedule();
    testStatesAndSyntax();
    testSignedOutSearch();
    testGenerations();
    testSearchGeneration();
    testExpireAndWake();
    testWakeNeverPast();
    testSlots();
    testFlood();
    testEnterTarget();
    testKnownEmpty();
    testLines();
    testRows();
    testStale();
    testLayout();
    testKeepSlots();
    testShowAll();
    testUnknownIsPartial();
    testSomethingToShow();
    testUsable();
    testMarkSource();
    testMarkAfterText();
    testTrackTotal();
    testToShow();
    testSyntaxDebounce();
    testLocalOnly();
    testSourceOrder();
    testSavedRadioKind();
    testOrigin();
    TEST_MAIN_END();
}
