//
//  OpenPathProbeCoreTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for the open-path probe's ring, interlock decision, settled tests, and the reference
//  shots' config overlay and art rects. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/LocalQuery.h"
#include "../src/Core/CoreNames.h"
#include "../src/Core/OpenPathProbeCore.h"
#include "TestHarness.h"

#include <cstdint>
#include <optional>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using spl_probe::alphaZeroPercent;
using spl_probe::ConfigOverlay;
using spl_probe::DetectionHold;
using spl_probe::EstimatedStepProgress;
using spl_probe::InflightHops;
using spl_probe::DragSampleCounts;
using spl_probe::EditStepProgress;
using spl_probe::PutBackProgress;
using spl_probe::dragSampleCut;
using spl_probe::dragSampleVolumesRead;
using spl_probe::PathFolder;
using spl_probe::ShareLink;
using spl_probe::shareLinkOnPath;
using spl_probe::interlockRefusal;
using spl_probe::isColdSettled;
using spl_probe::isEditStepSettled;
using spl_probe::isPutBackSettled;
using spl_probe::isEstimatedStepSettled;
using spl_probe::isGuidText;
using spl_probe::isFlickSettled;
using spl_probe::isSettled;
using spl_probe::isShotArtSettled;
using spl_probe::isShotLayoutSettled;
using spl_probe::isStylesStepSettled;
using spl_probe::isPanelsStepReady;
using spl_probe::isPanelsStepSettled;
using spl_probe::isRoleStepReady;
using spl_probe::RoleStepProgress;
using spl_probe::bindForm;
using spl_probe::bindGuidText;
using spl_probe::scratchDiffersOf;
using spl_probe::textOkColumns;
using spl_probe::textOkOf;
using spl_probe::kPanelsQuietNs;
using spl_probe::medianRgbWhere;
using spl_probe::mostCommonPixel;
using spl_probe::PanelsStepProgress;
using spl_probe::pixelValue;
using spl_probe::Rgb;
using spl_probe::kListopsConsoleChars;
using spl_probe::kListopsQuietLooks;
using spl_probe::ListopsSettle;
using spl_probe::MainGapTicks;
using spl_probe::SortSettle;
using spl_probe::sortMenuText;
using spl_probe::shellTrialFaultExits;
using spl_probe::shellTrialPlanFits;
using spl_probe::listopsConsoleLine;
using spl_probe::locationHash;
using spl_probe::orderHash;
using spl_probe::runsHash;
using spl_probe::runsOf;
using spl_probe::SelectionRun;
using spl_probe::censusGuidHash;
using spl_probe::fnv1a;
using spl_probe::formatted;
using spl_probe::kEstimatedQuietNs;
using spl_probe::kSettledQuietNs;
using spl_probe::nativeProfilePath;
using spl_probe::pathIsUnder;
using spl_probe::pixelsAreOneColour;
using spl_probe::planEndWaitsForLoads;
using spl_probe::PixelRect;
using spl_probe::Record;
using spl_probe::Ring;
using spl_probe::sampleCommand;
using spl_probe::ShotArtProgress;
using spl_probe::ShotLayoutProgress;
using spl_probe::shotPixelRect;
using spl_probe::stylesAnchorBack;
using spl_probe::diffRendersOutside;
using spl_probe::pixelRectText;
using spl_probe::rendersMatchOutside;
using spl_probe::RenderDiff;
using spl_probe::StylesStepProgress;
using spl_probe::TrialProgress;
using spl_probe::viewPixelsInside;

namespace {

struct UnderRow {
    const char *path;
    const char *root;
    bool expected;
    const char *what;
};

const UnderRow kUnderRows[] = {
    {"/a/run", "/a/run", true, "the root itself"},
    {"/a/run/Library", "/a/run", true, "a child"},
    {"/a/run2", "/a/run", false, "a sibling sharing the prefix"},
    {"/a/run2/Library", "/a/run", false, "under a sibling sharing the prefix"},
    {"/a", "/a/run", false, "the parent"},
    {"/b/run", "/a/run", false, "elsewhere"},
    {"", "/a/run", false, "empty path"},
    {"/a/run", "", false, "empty root"},
    {"", "", false, "both empty"},
};

struct ProfileRow {
    const char *input;
    const char *expected;
    const char *what;
};

const ProfileRow kProfileRows[] = {
    {"file:///a/run/Library/foobar2000-v2", "/a/run/Library/foobar2000-v2", "file url"},
    {"/a/run/Library/foobar2000-v2", "", "no scheme"},
    {"mac-volume://UUID/Library", "", "another scheme"},
    {"file://relative/path", "", "file url that isn't absolute"},
    {"file://", "", "scheme alone"},
    {"", "", "empty"},
};

constexpr const char *kDaily = "/home/me/Library/foobar2000-v2";

struct InterlockRow {
    const char *sandbox;
    const char *profile;
    const char *home;
    const char *daily;
    bool allowed;
    const char *what;
};

const InterlockRow kInterlockRows[] = {
    {"/p/run", "/p/run/Library/foobar2000-v2", "/p/run", kDaily, true, "redirected process"},
    {"/p/run", "/p/run/Library/foobar2000-v2", "/p/run/nested", kDaily, true, "home deeper in the sandbox"},

    {"/p/run", kDaily, "/p/run", kDaily, false, "profile is the daily one"},
    {"/p/run", "/p/run/Library/foobar2000-v2", "/home/me", kDaily, false, "home not redirected"},
    {"/p/run", kDaily, "/home/me", kDaily, false, "nothing redirected"},
    {"/p/run", "/p/run2/Library/foobar2000-v2", "/p/run", kDaily, false, "profile in a sibling of the sandbox"},
    {"/p/run", "/p/run/Library/foobar2000-v2", "/p/run2", kDaily, false, "home in a sibling of the sandbox"},

    {"", "/p/run/Library/foobar2000-v2", "/p/run", kDaily, false, "no sandbox in the plan"},
    {"/", "/p/run/Library/foobar2000-v2", "/p/run", kDaily, false, "sandbox is the root"},
    {"relative", "relative/x", "relative", kDaily, false, "sandbox isn't absolute"},
    {"/p/run", "", "/p/run", kDaily, false, "profile couldn't be resolved"},
    {"/p/run", "/p/run/Library/foobar2000-v2", "", kDaily, false, "home couldn't be resolved"},
    {"/p/run", "/p/run/Library/foobar2000-v2", "/p/run", "", false, "real home unknown"},

    {"/home/me", kDaily, "/home/me", kDaily, false, "sandbox is the real home"},
    {"/home", kDaily, "/home/me", kDaily, false, "sandbox above the real home"},
    {kDaily, kDaily, kDaily, kDaily, false, "sandbox is the daily profile"},
    {"/home/me/Library/foobar2000-v2/x", "/home/me/Library/foobar2000-v2/x/p", "/home/me/Library/foobar2000-v2/x",
     kDaily, false, "sandbox inside the daily profile"},
};

void testPaths() {
    g_context = "pathIsUnder";
    for (const UnderRow &row : kUnderRows) {
        CHECK_EQ(pathIsUnder(row.path, row.root), row.expected, row.what);
    }

    g_context = "nativeProfilePath";
    for (const ProfileRow &row : kProfileRows) {
        CHECK(nativeProfilePath(row.input) == row.expected, row.what);
    }

    g_context = "interlockRefusal";
    for (const InterlockRow &row : kInterlockRows) {
        const char *refusal = interlockRefusal(row.sandbox, row.profile, row.home, row.daily);
        CHECK_EQ(refusal == nullptr, row.allowed, row.what);
    }
}

void testRingInOrder() {
    g_context = "ring: in order";
    Ring ring;
    ring.allocate(8);

    uint64_t handed = 0;
    CHECK_EQ(ring.drain([&](const Record &) { handed++; }), 0, "an empty ring hands nothing");

    for (int i = 0; i < 5; i++) {
        ring.write(static_cast<uint16_t>(i), 1000 + i, 7, i, i * 2, i * 3);
    }

    int next = 0;
    CHECK_EQ(ring.drain([&](const Record &r) {
        CHECK_EQ(r.ev, next, "event");
        CHECK_EQ(r.t, 1000 + next, "time");
        CHECK_EQ(r.thread, 7, "thread");
        CHECK_EQ(r.a, next, "a");
        CHECK_EQ(r.b, next * 2, "b");
        CHECK_EQ(r.c, next * 3, "c");
        next++;
    }), 5, "all five handed out");
    CHECK_EQ(next, 5, "visited all five");
    CHECK_EQ(ring.drain([&](const Record &) { handed++; }), 0, "a second drain hands nothing new");
    CHECK_EQ(handed, 0, "no extra calls");
    CHECK_EQ(ring.dropped(), 0, "nothing dropped");

    // Past the end of the array, without overrunning the reader.
    for (int i = 5; i < 11; i++) {
        ring.write(static_cast<uint16_t>(i), 1000 + i, 7, i, 0, 0);
    }
    next = 5;
    CHECK_EQ(ring.drain([&](const Record &r) {
        CHECK_EQ(r.a, next, "wrapped in order");
        next++;
    }), 6, "wrapped entries handed out");
    CHECK_EQ(ring.dropped(), 0, "wrapping alone drops nothing");
}

void testRingOverrun() {
    g_context = "ring: overrun";
    Ring ring;
    ring.allocate(8);
    for (int i = 0; i < 21; i++) {
        ring.write(0, 0, 0, i, 0, 0);
    }
    std::vector<int> seen;
    CHECK_EQ(ring.drain([&](const Record &r) { seen.push_back(r.a); }), 8, "keeps the newest capacity");
    CHECK_EQ(ring.dropped(), 13, "counts the rest");
    CHECK_EQ(seen.front(), 13, "oldest kept");
    CHECK_EQ(seen.back(), 20, "newest kept");

    // Still usable afterwards, and the counter stays.
    ring.write(0, 0, 0, 99, 0, 0);
    int last = -1;
    CHECK_EQ(ring.drain([&](const Record &r) { last = r.a; }), 1, "next write handed out");
    CHECK_EQ(last, 99, "next write's value");
    CHECK_EQ(ring.dropped(), 13, "no new drops");
}

// A reader that keeps up sees no drop however far the writers go, so a slot written twice needs a
// flag of its own: dropped() says nothing about it.
void testRingWrapped() {
    g_context = "ring: wrapped";
    Ring ring;
    ring.allocate(8);
    CHECK(!ring.wrapped(), "an empty ring");
    for (int i = 0; i < 8; i++) ring.write(0, 0, 0, i, 0, 0);
    CHECK(!ring.wrapped(), "every slot written once");
    CHECK_EQ(ring.drain([](const Record &) {}), 8, "all handed out");
    ring.write(0, 0, 0, 8, 0, 0);
    CHECK(ring.wrapped(), "the first slot written twice");
    CHECK_EQ(ring.drain([](const Record &) {}), 1, "still handed out");
    CHECK_EQ(ring.dropped(), 0, "with no drop to show for it");
    CHECK(ring.wrapped(), "and it stays wrapped");
}

void testGuidText() {
    g_context = "guid text";
    CHECK(isGuidText("6B29FC40-CA47-1067-B31D-00DD010662DA"), "upper case");
    CHECK(isGuidText("6b29fc40-ca47-1067-b31d-00dd010662da"), "lower case");
    CHECK(!isGuidText(""), "empty");
    CHECK(!isGuidText("not-a-guid"), "short");
    CHECK(!isGuidText("------------------------------------"), "36 dashes, which the old check took");
    CHECK(!isGuidText("6B29FC40CA471067B31D00DD010662DA----"), "dashes in the wrong places");
    CHECK(!isGuidText("6B29FC40-CA47-1067-B31D-00DD010662DG"), "not hex");
    CHECK(!isGuidText("{6B29FC40-CA47-1067-B31D-00DD010662D}"), "braces");
    CHECK(!isGuidText("6B29FC40-CA47-1067-B31D-00DD010662DA "), "a space after");
}

// Writers on several threads while a reader drains. No entry may be torn, and
// per writer the entries must come out in the order written. The total stays under
// the capacity, so nothing can be dropped however far the reader falls behind.
void testRingConcurrent() {
    g_context = "ring: concurrent";
    constexpr int kWriters = 4;
    constexpr int kPerWriter = 10000;
    Ring ring;
    ring.allocate(65536);

    std::atomic<bool> go{false};
    std::vector<std::thread> writers;
    for (int w = 0; w < kWriters; w++) {
        writers.emplace_back([&ring, &go, w] {
            while (!go.load()) {}
            for (int i = 0; i < kPerWriter; i++) {
                ring.write(static_cast<uint16_t>(w), static_cast<uint64_t>(i), static_cast<uint32_t>(w),
                           i, i ^ w, ~i);
            }
        });
    }

    int nextFromWriter[kWriters] = {};
    uint64_t total = 0;
    int torn = 0;
    int outOfOrder = 0;
    auto check = [&](const Record &r) {
        total++;
        if (r.ev >= kWriters || r.thread != r.ev || r.t != static_cast<uint64_t>(r.a) ||
            r.b != (r.a ^ r.ev) || r.c != ~r.a) {
            torn++;
            return;
        }
        if (r.a != nextFromWriter[r.ev]) outOfOrder++;
        nextFromWriter[r.ev] = r.a + 1;
    };

    go.store(true);
    while (total < kWriters * kPerWriter) {
        ring.drain(check);
    }
    for (std::thread &t : writers) t.join();
    ring.drain(check);

    CHECK_EQ(total, kWriters * kPerWriter, "every entry handed out");
    CHECK_EQ(torn, 0, "no torn entries");
    CHECK_EQ(outOfOrder, 0, "per-writer order kept");
    CHECK_EQ(ring.dropped(), 0, "nothing dropped under capacity");
}

TrialProgress settledProgress() {
    TrialProgress p;
    p.rebuilds = 1;
    p.completions = 1;
    p.draws = 1;
    p.sinceLastDrawNs = kSettledQuietNs;
    return p;
}

// Each condition alone holds a trial back, and time alone never settles one.
void testSettled() {
    CHECK(isSettled(settledProgress()), "everything done, quiet for long enough");

    TrialProgress p = settledProgress();
    p.rebuilds = 0;
    CHECK(!isSettled(p), "no rebuild since the trial began: the switch hasn't reached the panel");

    p = settledProgress();
    p.completions = 0;
    CHECK(!isSettled(p), "no completion signal");

    p = settledProgress();
    p.detectionOpen = true;
    CHECK(!isSettled(p), "a later rebuild hasn't signalled yet, whatever an earlier one did");

    p = settledProgress();
    p.panelWorkOut = true;
    CHECK(!isSettled(p), "an edit's job out, which no rebuild began");

    p = settledProgress();
    p.artPending = 1;
    CHECK(!isSettled(p), "art still loading");

    p = settledProgress();
    p.draws = 0;
    CHECK(!isSettled(p), "never drawn");

    p = settledProgress();
    p.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isSettled(p), "drew too recently");

    TrialProgress waiting;
    waiting.sinceLastDrawNs = 3600ULL * 1000000000ULL;
    CHECK(!isSettled(waiting), "an hour of nothing is not settled");

    // The last answer of a trial comes long after its last draw, so the quiet is already over.
    p = settledProgress();
    p.artRedrawPending = true;
    p.sinceLastDrawNs = kSettledQuietNs * 100;
    CHECK(!isSettled(p), "the last answer is in, and the redraw it asked for hasn't drawn yet");

    CHECK(isFlickSettled(0, false, spl_probe::kSettledQuietNs), "a flick: all answered and drawn");
    CHECK(!isFlickSettled(1, false, spl_probe::kSettledQuietNs * 100), "a flick: a key in view has no answer");
    CHECK(!isFlickSettled(0, true, spl_probe::kSettledQuietNs * 100), "a flick: an answer not drawn yet");
    CHECK(!isFlickSettled(0, false, spl_probe::kSettledQuietNs - 1), "a flick: drew too recently");
}

// Where a return trial goes, and when it may go on.
void testReturnPlaces() {
    using spl_probe::returnPlaces;
    const struct {
        double start, screen, content;
        bool fits;
        double r, s;
        const char *what;
    } kRows[] = {
        {1000, 600, 100000, true, 4600, 7000, "down the list"},
        {0, 600, 100000, true, 3600, 6000, "from the top"},
        {100.5, 600, 100000, true, 3701, 6101, "R on a whole point, so the way back lands exactly"},
        {99000, 600, 100000, true, 95400, 93000, "no room below: up"},
        {6400, 600, 7000, true, 2800, 400, "all the room is above"},
        {3000, 600, 6000, false, 0, 0, "room neither way"},
        {0, 600, 600, false, 0, 0, "a list shorter than a screen"},
        {0, 0, 100000, false, 0, 0, "no screen: a hidden view"},
    };
    for (const auto &row : kRows) {
        const auto places = returnPlaces(row.start, row.screen, row.content);
        CHECK(places.fits == row.fits, row.what);
        if (!row.fits) continue;
        CHECK(places.r == row.r, row.what);
        CHECK(places.s == row.s, row.what);
        CHECK(std::fabs(places.r - row.start) > 2 * row.screen, "R has nothing to do with where it set off");
        CHECK(std::fabs(places.s - places.r) > 2 * row.screen, "S's plan can't want R's covers");
        CHECK(places.s >= 0 && places.s <= row.content - row.screen, "and it fits");
    }
}

void testReturnSettled() {
    using spl_probe::isReturnAwayDone;
    using spl_probe::isReturnSettled;
    using spl_probe::kReturnQuietNs;
    const uint64_t quiet = kSettledQuietNs;
    CHECK(isReturnAwayDone(1, 0, 0, false, quiet), "away: S drawn, all back, drawn and quiet");
    CHECK(!isReturnAwayDone(0, 0, 0, false, quiet), "away: S hasn't drawn, so R's plan still holds");
    CHECK(!isReturnAwayDone(1, 1, 0, false, quiet), "away: a load is out, though nothing in view waits");
    CHECK(!isReturnAwayDone(1, 0, 1, false, quiet), "away: a key in view has no answer");
    CHECK(!isReturnAwayDone(1, 0, 0, true, quiet), "away: an answer not drawn yet");
    CHECK(!isReturnAwayDone(1, 0, 0, false, quiet - 1), "away: drew too recently");

    CHECK(isReturnSettled(kReturnQuietNs, 0, false, quiet), "back: no draw came in all that time");
    CHECK(!isReturnSettled(kReturnQuietNs - 1, 0, false, quiet * 100), "back: the last draw is old, and a draw may be on its way");
    CHECK(!isReturnSettled(kReturnQuietNs * 100, 1, false, quiet * 100), "back: a key in view has no answer");
    CHECK(!isReturnSettled(kReturnQuietNs * 100, 0, true, quiet * 100), "back: an answer not drawn yet");
    CHECK(!isReturnSettled(kReturnQuietNs * 100, 0, false, quiet - 1), "back: drew too recently");
}

void testReturnRectVerdict() {
    using spl_probe::ReturnArt;
    using spl_probe::ReturnRect;
    using spl_probe::returnRectVerdict;
    const struct {
        bool painted, paintedCover;
        ReturnArt art;
        ReturnRect verdict;
        const char *what;
    } kRows[] = {
        {true, true, ReturnArt::Cover, ReturnRect::Cover, "a cover painted, and there"},
        {true, true, ReturnArt::Nothing, ReturnRect::Cover, "a cover painted and aged out since: the layer still has it"},
        {false, false, ReturnArt::Cover, ReturnRect::Stale, "the placeholder on the layer, and a cover landed: the bug"},
        {true, false, ReturnArt::Cover, ReturnRect::Stale, "drawn as having none, and a cover came since"},
        {false, false, ReturnArt::Nothing, ReturnRect::Unanswered, "the placeholder, and nothing has asked: withdrawn"},
        {false, false, ReturnArt::NoArt, ReturnRect::NoArt, "the placeholder, and it has no art: it looks the same"},
        {true, false, ReturnArt::NoArt, ReturnRect::NoArt, "drawn as having none"},
        {true, false, ReturnArt::Nothing, ReturnRect::NoArt, "drawn as having none, with that since forgotten"},
    };
    for (const auto &row : kRows) CHECK(returnRectVerdict(row.painted, row.paintedCover, row.art) == row.verdict, row.what);
}

// What a cover's rect shows, from draws that each paint part of the view.
void testArtRectShown() {
    using spl_probe::ArtRectShown;
    using spl_probe::artRectAnswered;
    using spl_probe::artRectIsShown;
    using spl_probe::artRectLoading;

    ArtRectShown shown;
    CHECK(!artRectIsShown(shown, 100, 228), "never drawn");

    artRectAnswered(shown, 100, 228, true);
    CHECK(artRectIsShown(shown, 100, 228), "a draw of the column, the whole rect");
    CHECK(shown.image, "with a cover");

    artRectLoading(shown, 100, 228);
    CHECK(!artRectIsShown(shown, 100, 228), "the placeholder over all of it takes it back");

    // A scroll brings a rect in by strips.
    shown = ArtRectShown{};
    artRectAnswered(shown, 180, 228, true);
    CHECK(!artRectIsShown(shown, 100, 228), "the first strip of it");
    CHECK(artRectIsShown(shown, 180, 228), "which is all that's in view so far");
    artRectAnswered(shown, 140, 180, true);
    artRectAnswered(shown, 100, 140, true);
    CHECK(artRectIsShown(shown, 100, 228), "strips add up");

    shown = ArtRectShown{};
    artRectAnswered(shown, 100, 228, false);
    CHECK(artRectIsShown(shown, 100, 228), "word that there's no art is an answer");
    CHECK(!shown.image, "and no cover");
    artRectAnswered(shown, 100, 228, true);
    CHECK(shown.image, "the latest answer counts");

    // The placeholder over part of it.
    shown = ArtRectShown{};
    artRectAnswered(shown, 100, 228, true);
    artRectLoading(shown, 100, 140);
    CHECK(artRectIsShown(shown, 140, 228) && !artRectIsShown(shown, 100, 228), "from the top");
    shown = ArtRectShown{};
    artRectAnswered(shown, 100, 228, true);
    artRectLoading(shown, 180, 228);
    CHECK(artRectIsShown(shown, 100, 180) && !artRectIsShown(shown, 100, 228), "from the bottom");
    shown = ArtRectShown{};
    artRectAnswered(shown, 100, 228, true);
    artRectLoading(shown, 120, 140);
    CHECK(artRectIsShown(shown, 140, 228) && !artRectIsShown(shown, 100, 228), "across the middle, the longer side stays");
    artRectLoading(shown, 0, 50);
    CHECK(artRectIsShown(shown, 140, 228), "and clear of it, nothing");

    // Parts that don't meet: only the latest is known to be whole.
    shown = ArtRectShown{};
    artRectAnswered(shown, 100, 120, true);
    artRectAnswered(shown, 200, 228, true);
    CHECK(artRectIsShown(shown, 200, 228) && !artRectIsShown(shown, 100, 228), "a gap starts again");

    // A rect's edges and a draw's are each on whole device pixels of the view, and need not be the same ones.
    shown = ArtRectShown{};
    artRectAnswered(shown, 100.5, 228.5, true);
    CHECK(artRectIsShown(shown, 100, 228), "less than a point off is the same rect");
    CHECK(!artRectIsShown(shown, 98, 228), "more isn't");

    ArtRectShown untouched;
    artRectAnswered(untouched, 228, 228, true);
    artRectLoading(untouched, 100, 100);
    CHECK(!artRectIsShown(untouched, 228, 228), "an empty part draws nothing");
}

// An edit's step: each condition alone holds it back, and time alone never settles it.
void testEditStepSettled() {
    EditStepProgress done;
    done.flushes = 1;
    done.draws = 1;
    done.sinceLastDrawNs = kSettledQuietNs;
    CHECK(isEditStepSettled(done), "flushed, drawn, quiet, nothing out");

    EditStepProgress p = done;
    p.flushes = 0;
    CHECK(!isEditStepSettled(p), "the flush hasn't come");
    p = done;
    p.detectionOpen = true;
    CHECK(!isEditStepSettled(p), "it opened the list again, and that hasn't signalled");
    p = done;
    p.panelWorkOut = true;
    CHECK(!isEditStepSettled(p), "a span off main or a lookup out");
    p = done;
    p.draws = 0;
    CHECK(!isEditStepSettled(p), "no draw since the edit");
    p = done;
    p.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isEditStepSettled(p), "drew too recently");
    p = done;
    p.artPending = 1;
    CHECK(!isEditStepSettled(p), "art to come in view");
    p = done;
    p.artRedrawPending = true;
    CHECK(!isEditStepSettled(p), "an answer not drawn yet");
    EditStepProgress waiting;
    waiting.sinceLastDrawNs = 3600ULL * 1000000000ULL;
    CHECK(!isEditStepSettled(waiting), "an hour of nothing");
}

// The full replace's put back (X1): each condition alone holds it back, a scroll that moved nothing has no draw to wait for,
// and time alone never settles one that wants a draw.
void testPutBackSettled() {
    PutBackProgress done;
    done.sinceLastDrawNs = kSettledQuietNs;
    CHECK(isPutBackSettled(done), "the view was where it should be: quiet, nothing out, no draw wanted");
    PutBackProgress p = done;
    p.drawWanted = true;
    CHECK(!isPutBackSettled(p), "the scroll moved it, and no draw since");
    p.draws = 1;
    CHECK(isPutBackSettled(p), "and then a draw that has stood");
    p = done;
    p.detectionOpen = true;
    CHECK(!isPutBackSettled(p), "a rebuild that hasn't signalled");
    p = done;
    p.panelWorkOut = true;
    CHECK(!isPutBackSettled(p), "a job or a lookup out");
    p = done;
    p.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isPutBackSettled(p), "drew too recently");
    p = done;
    p.artPending = 1;
    CHECK(!isPutBackSettled(p), "art to come in view");
    p = done;
    p.artRedrawPending = true;
    CHECK(!isPutBackSettled(p), "an answer not drawn yet");
    PutBackProgress waiting;
    waiting.drawWanted = true;
    waiting.sinceLastDrawNs = 3600ULL * 1000000000ULL;
    CHECK(!isPutBackSettled(waiting), "an hour with no draw after a scroll that moved it");
}

// A launch that waited for art quits with no load out. One that didn't quits as it always has, which
// is the only exposure to a crash at quit that anything checks.
void testPlanEndWaitsForLoads() {
    for (const char *kind : {"cold", "switch", "flick", "return", "shots", "shadow", "estimated", "edits", "builder", "knob", "listops",
                             "panels", "styles", "router", "roles", "browser", "browsing_hidden", "shell_trial", "status",
                             "decorated", "fields"}) {
        CHECK(planEndWaitsForLoads(kind), kind);
    }
    for (const char *kind : {"smoke", "probes", "fixtures", "inflight", "", "unknown"}) {
        CHECK(!planEndWaitsForLoads(kind), kind);
    }
}

// A hop with its query out quits in it. One with its query back leaves its number, and the last of those is what a try
// with no hop in time quits in, which reads as no overlap and not as a trial that couldn't run.
void testInflightHops() {
    InflightHops hops;
    CHECK(hops.lastBack == 0, "no hop yet is nothing to quit in");
    CHECK(hops.stillOut(6, 5), "only the query before it is back");
    CHECK(hops.lastBack == 0, "a hop that can quit leaves no number");

    CHECK(!hops.stillOut(6, 6), "its own query is back");
    CHECK(hops.lastBack == 6, "and it leaves its number");
    CHECK(!hops.stillOut(7, 9), "main is behind, and later queries are back too");
    CHECK(hops.lastBack == 7, "the last hop's number, whose query_returned is in the events");

    CHECK(hops.stillOut(10, 9), "a later hop can still find its query out");
    CHECK(hops.lastBack == 7, "and leaves the number as it was");
}

// The host's switch ends a cold trial, whatever detection and art are doing. Without it, a cold
// trial waits for everything a switch-in waits for.
void testColdSettled() {
    TrialProgress p = settledProgress();
    p.firstRebuildFinished = true;
    p.totalDraws = 1;
    CHECK(isColdSettled(p), "no switch, and everything done");

    TrialProgress detecting = p;
    detecting.completions = 0;
    CHECK(!isColdSettled(detecting), "no switch, and no completion signal");

    TrialProgress loading = p;
    loading.artPending = 1;
    CHECK(!isColdSettled(loading), "no switch, and art pending: a fast row's signal comes before the switch");

    TrialProgress working = p;
    working.panelWorkOut = true;
    CHECK(!isColdSettled(working), "no switch, and a job out");

    TrialProgress noisy = p;
    noisy.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isColdSettled(noisy), "no switch, and drew too recently: the switch could still come");

    TrialProgress unfinished = p;
    unfinished.firstRebuildFinished = false;
    CHECK(!isColdSettled(unfinished), "the first rebuild hasn't finished");

    TrialProgress switched;
    switched.firstRebuildFinished = true;
    switched.hostSwitched = true;
    switched.totalDraws = 1;
    switched.rebuilds = 2;
    switched.detectionOpen = true;
    switched.panelWorkOut = true;
    switched.artPending = 3;
    CHECK(isColdSettled(switched), "switched: no wait for detection, a job, art or quiet");

    TrialProgress undrawn = switched;
    undrawn.totalDraws = 0;
    CHECK(!isColdSettled(undrawn), "switched before any draw: until the next one");

    TrialProgress early = switched;
    early.firstRebuildFinished = false;
    CHECK(!isColdSettled(early), "switched, and the first rebuild hasn't finished");

    TrialProgress waiting;
    waiting.firstRebuildFinished = true;
    waiting.sinceLastDrawNs = 3600ULL * 1000000000ULL;
    CHECK(!isColdSettled(waiting), "an hour of nothing is not settled");
}

void testShotLayoutSettled() {
    g_context = "shot layout";
    ShotLayoutProgress p;
    p.rebuilds = 1;
    p.completions = 1;
    CHECK(isShotLayoutSettled(p), "a rebuild and its completion");

    ShotLayoutProgress none;
    CHECK(!isShotLayoutSettled(none), "nothing has happened yet: a switch's rebuild is a hop later");

    ShotLayoutProgress noRebuild = p;
    noRebuild.rebuilds = 0;
    CHECK(!isShotLayoutSettled(noRebuild), "a completion alone, left from before");

    ShotLayoutProgress open = p;
    open.rebuilds = 2;
    open.detectionOpen = true;
    CHECK(!isShotLayoutSettled(open), "a second rebuild, not complete");

    ShotLayoutProgress noCompletion = p;
    noCompletion.completions = 0;
    CHECK(!isShotLayoutSettled(noCompletion), "no completion yet, even with the flag down");

    ShotLayoutProgress applied;
    applied.settingsApplied = 1;
    CHECK(isShotLayoutSettled(applied), "settings applied with no rebuild: nothing to wait for");

    ShotLayoutProgress appliedDetecting;
    appliedDetecting.settingsApplied = 1;
    appliedDetecting.rebuilds = 1;
    appliedDetecting.detectionOpen = true;
    CHECK(!isShotLayoutSettled(appliedDetecting), "settings applied, and the rebuild they began is detecting");

    ShotLayoutProgress appliedNoCompletion;
    appliedNoCompletion.settingsApplied = 1;
    appliedNoCompletion.rebuilds = 1;
    CHECK(!isShotLayoutSettled(appliedNoCompletion), "settings applied, the rebuild's completion not in yet");

    ShotLayoutProgress appliedComplete = appliedNoCompletion;
    appliedComplete.completions = 1;
    CHECK(isShotLayoutSettled(appliedComplete), "settings applied, the rebuild complete");
}

void testShotArtSettled() {
    g_context = "shot art";
    ShotArtProgress p;
    p.renders = 1;
    CHECK(isShotArtSettled(p), "rendered, nothing loading and nothing pending");

    ShotArtProgress unrendered;
    CHECK(!isShotArtSettled(unrendered), "only a render asks for art, so no render says nothing");

    ShotArtProgress loading = p;
    loading.loading = 2;
    CHECK(!isShotArtSettled(loading), "groups drew the placeholder for art on the way");

    ShotArtProgress pending = p;
    pending.pending = 1;
    CHECK(!isShotArtSettled(pending), "a load is out, whoever asked");
}

struct RectRow {
    double x, y, w, h;
    int ex, ey, ew, eh;
    const char *what;
};

// Root view 800 pt high at 2x, image 2560 x 1600: a rect's y is from the bottom in, from the top out.
const RectRow kRectRows[] = {
    {10, 700, 64, 64, 20, 72, 128, 128, "whole points"},
    {10.25, 700, 64, 64, 20, 72, 129, 128, "a fraction grows outward on the left and right"},
    {10, 700.25, 64, 64, 20, 71, 128, 129, "and on the top and bottom"},
    {0, 0, 1280, 800, 0, 0, 2560, 1600, "the whole image"},
    {1270, 0, 64, 64, 2540, 1472, 20, 128, "cut at the right"},
    {-10, 0, 64, 64, 0, 1472, 108, 128, "cut at the left"},
    {0, 780, 64, 64, 0, 0, 128, 40, "cut at the top"},
    {0, -10, 64, 64, 0, 1492, 128, 108, "cut at the bottom"},
    {1300, 0, 64, 64, 0, 0, 0, 0, "wholly outside"},
    {10, 10, 0, 64, 0, 0, 0, 0, "no width"},
    {10, 10, 64, 0, 0, 0, 0, 0, "no height"},
};

void testShotPixelRect() {
    g_context = "shot rect";
    for (const RectRow &row : kRectRows) {
        const PixelRect rect = shotPixelRect(row.x, row.y, row.w, row.h, 800, 2, 2560, 1600);
        CHECK(rect.x == row.ex && rect.y == row.ey && rect.w == row.ew && rect.h == row.eh, row.what);
    }
}

// The estimated trial's hold, on real threads, as a worker uses it: on its own thread, with the trial or the gate on the
// other. A stop is what a quit is: the gate's flag, which a held worker has to see for the quit to go.
void testDetectionHold() {
    g_context = "detection hold";
    const auto never = [] { return false; };
    {
        DetectionHold hold;
        CHECK(hold.wait(never) == DetectionHold::End::NotHeld, "not armed: straight past");
        CHECK(!hold.workerIsHeld(), "and it says none is held");
    }
    const auto waitUntilHeld = [](const DetectionHold &hold) {
        for (int i = 0; i < 5000 && !hold.workerIsHeld(); i++) std::this_thread::sleep_for(std::chrono::milliseconds(1));
        return hold.workerIsHeld();
    };
    {
        DetectionHold hold;
        hold.arm();
        std::atomic<int> end{-1};
        std::thread worker([&] { end = (int)hold.wait(never); });
        CHECK(waitUntilHeld(hold), "armed: it stays");
        CHECK(end.load() == -1, "and hasn't come back");
        hold.release();
        worker.join();
        CHECK(end.load() == (int)DetectionHold::End::Released, "the trial lets go");
        CHECK(!hold.workerIsHeld(), "none held after");
        CHECK(hold.wait(never) == DetectionHold::End::NotHeld, "and the next worker goes straight past");
    }
    {
        DetectionHold hold;
        hold.arm();
        std::atomic<bool> gateClosed{false};
        std::atomic<int> end{-1};
        std::thread worker([&] { end = (int)hold.wait([&] { return gateClosed.load(); }); });
        CHECK(waitUntilHeld(hold), "armed: it stays");
        gateClosed = true;
        worker.join();
        CHECK(end.load() == (int)DetectionHold::End::Stopped, "the gate ends it with the trial still armed");
        CHECK(!hold.workerIsHeld(), "none held after");
    }
    {
        DetectionHold hold;
        hold.arm();
        CHECK(hold.wait([] { return true; }) == DetectionHold::End::Stopped, "a job already stopped goes at once");
    }
}

void testEstimatedStepSettled() {
    g_context = "estimated step";
    EstimatedStepProgress p;
    p.draws = 1;
    p.sinceLastDrawNs = kEstimatedQuietNs;
    CHECK(isEstimatedStepSettled(p), "a draw, and quiet since");
    EstimatedStepProgress undrawn = p;
    undrawn.draws = 0;
    CHECK(!isEstimatedStepSettled(undrawn), "no draw since the step");
    EstimatedStepProgress recent = p;
    recent.sinceLastDrawNs = kEstimatedQuietNs - 1;
    CHECK(!isEstimatedStepSettled(recent), "still drawing");
    EstimatedStepProgress art = p;
    art.artPending = 1;
    CHECK(!isEstimatedStepSettled(art), "a key in view with no answer");
    EstimatedStepProgress redraw = p;
    redraw.artRedrawPending = true;
    CHECK(!isEstimatedStepSettled(redraw), "an answer on its way to a draw");
    EstimatedStepProgress decorations = p;
    decorations.decorationsPending = true;
    CHECK(!isEstimatedStepSettled(decorations), "a provider's answers still to come");
}

void testViewPixelsInside() {
    g_context = "view pixels";
    PixelRect rect = viewPixelsInside(10, 100, 50, 22, 0, 100, 2, 200, 400);
    CHECK(rect.x == 20 && rect.y == 0 && rect.w == 100 && rect.h == 44, "from the view's rect, at 2x");
    rect = viewPixelsInside(0.25, 100.25, 10, 10, 0, 100, 2, 200, 400);
    CHECK(rect.x == 1 && rect.y == 1 && rect.w == 19 && rect.h == 19, "inward at a part of a pixel, on each side");
    rect = viewPixelsInside(0, 90, 10, 20, 0, 100, 1, 200, 400);
    CHECK(rect.y == 0 && rect.h == 10, "cut at the top of the image");
    rect = viewPixelsInside(190, 395, 50, 50, 0, 0, 1, 200, 400);
    CHECK(rect.w == 10 && rect.h == 5, "cut at the bottom right");
    CHECK(viewPixelsInside(0, 500, 10, 10, 0, 0, 1, 200, 400).w == 0, "nothing of it in the image");
    CHECK(viewPixelsInside(0, 0, 0, 10, 0, 0, 1, 200, 400).w == 0, "no width");
    CHECK(viewPixelsInside(0.25, 0, 0.5, 10, 0, 0, 1, 200, 400).w == 0, "under a pixel wide");
}

void testPixelsAreOneColour() {
    g_context = "one colour";
    constexpr size_t kBytes = 4;
    constexpr size_t kWide = 4;
    constexpr size_t kRowBytes = 20;  // past the width, as a real image's can be
    std::vector<unsigned char> image(kRowBytes * 3, 7);
    const PixelRect whole{0, 0, (int)kWide, 3};
    CHECK(pixelsAreOneColour(image.data(), kRowBytes, kBytes, whole), "all the same");
    image[kRowBytes * 2 + 3 * kBytes + 2] = 8;
    CHECK(!pixelsAreOneColour(image.data(), kRowBytes, kBytes, whole), "one channel of the last pixel");
    CHECK(pixelsAreOneColour(image.data(), kRowBytes, kBytes, PixelRect{0, 0, (int)kWide, 2}), "that's outside this one");
    CHECK(pixelsAreOneColour(image.data(), kRowBytes, kBytes, PixelRect{0, 2, 3, 1}), "and this one");
    image[kRowBytes * 2 + 3 * kBytes + 2] = 7;
    image[kWide * kBytes] = 9;
    CHECK(pixelsAreOneColour(image.data(), kRowBytes, kBytes, whole), "what's past the width isn't in it");
    CHECK(pixelsAreOneColour(image.data(), kRowBytes, kBytes, PixelRect{}), "nothing is one colour");
}

// A step of the panels trial: the settings in every panel, then every cover in view answered and drawn, then a quiet
// second from when both held.
void testPanelsStepSettled() {
    g_context = "panels step";
    PanelsStepProgress p;
    p.settingsStep = true;
    p.panels = 2;
    p.settingsApplied = 1;
    CHECK(!isPanelsStepReady(p), "one panel of two has applied the settings");
    p.settingsApplied = 2;
    CHECK(isPanelsStepReady(p), "both have");
    p.settingsApplied = 3;
    CHECK(isPanelsStepReady(p), "a mark more is still all of them");
    p.unanswered = 1;
    CHECK(!isPanelsStepReady(p), "a cover in view with no answer");
    p.unanswered = 0;
    p.artRedrawPending = true;
    CHECK(!isPanelsStepReady(p), "an answer not drawn yet");
    PanelsStepProgress drag;
    drag.panels = 2;
    CHECK(isPanelsStepReady(drag), "not a settings step: no mark to wait for");
    CHECK(!isPanelsStepSettled(false, kPanelsQuietNs, kPanelsQuietNs), "not ready is never settled");
    CHECK(!isPanelsStepSettled(true, kPanelsQuietNs - 1, kPanelsQuietNs), "ready, not for a second yet");
    CHECK(!isPanelsStepSettled(true, kPanelsQuietNs, kPanelsQuietNs - 1), "a draw in the last second");
    CHECK(isPanelsStepSettled(true, kPanelsQuietNs, kPanelsQuietNs), "a second of both");
    CHECK(isPanelsStepSettled(true, 60 * kPanelsQuietNs, 3600 * kPanelsQuietNs), "an hour with no draw at all");
    // W2's bound steps: nothing they set off still out.
    PanelsStepProgress bound;
    bound.panels = 2;
    bound.changesPending = true;
    CHECK(!isPanelsStepReady(bound), "a note waiting for its flush");
    bound.changesPending = false;
    bound.workPending = true;
    CHECK(!isPanelsStepReady(bound), "a panel's work out");
    bound.workPending = false;
    CHECK(isPanelsStepReady(bound), "neither");
}

// W14's role steps: the router's event first, then every role panel as the mode gives (a playlist each and our lock in
// mode 1, none and no lock in mode 0); a layout with no role panel never.
void testRoleStepReady() {
    g_context = "role step";
    RoleStepProgress on;
    on.wantOn = true;
    on.rolePanels = 2;
    on.showing = 2;
    on.lockOn = true;
    CHECK(!isRoleStepReady(on), "no event yet: the panels may still show the mode before");
    on.eventCame = true;
    CHECK(isRoleStepReady(on), "mode 1: both panels show their playlist, our lock on");
    on.showing = 1;
    CHECK(!isRoleStepReady(on), "one panel still waiting for its playlist (the ensure's hop)");
    on.showing = 2;
    on.lockOn = false;
    CHECK(!isRoleStepReady(on), "no lock yet (the router's refresh hop)");
    RoleStepProgress off;
    off.eventCame = true;
    off.rolePanels = 2;
    CHECK(isRoleStepReady(off), "mode 0: none shown, no lock");
    off.showing = 1;
    CHECK(!isRoleStepReady(off), "a panel still showing its playlist");
    off.showing = 0;
    off.lockOn = true;
    CHECK(!isRoleStepReady(off), "our lock still on");
    RoleStepProgress none;
    none.eventCame = true;
    CHECK(!isRoleStepReady(none), "no role panel: never ready, so the step times out");
    none.wantOn = true;
    CHECK(!isRoleStepReady(none), "nor in mode 1");
}

// W2: what a panel's jl_bind text looks like, and the GUID in it, with or without its braces.
void testBindForm() {
    g_context = "bind form";
    const std::string guid = "0123ABCD-0000-4000-8000-00000000000F";
    CHECK(std::string(bindForm("")) == "-", "none");
    CHECK(std::string(bindForm("guid:{" + guid + "}")) == "braces", "as the layout writes it");
    CHECK(std::string(bindForm("GUID:{" + guid + "}")) == "braces", "the key in any case");
    CHECK(std::string(bindForm("guid:" + guid)) == "bare", "the braces taken off");
    CHECK(std::string(bindForm("guid:{" + guid)) == "guid", "one brace");
    CHECK(std::string(bindForm("guid:{" + guid.substr(1) + "}")) == "guid", "a digit short");
    CHECK(std::string(bindForm("guid:")) == "guid", "nothing after the key");
    CHECK(std::string(bindForm("role:browser")) == "role", "a role");
    CHECK(std::string(bindForm("Active")) == "active", "active, in any case");
    CHECK(std::string(bindForm("actively")) == "other", "a longer word");
    CHECK(std::string(bindForm("{" + guid + "}")) == "other", "no key");
    CHECK(bindGuidText("guid:{" + guid + "}") == guid, "the GUID inside braces");
    CHECK(bindGuidText("guid:" + guid) == guid, "and bare");
    CHECK(bindGuidText("guid:{" + guid).empty(), "none from one brace");
    CHECK(bindGuidText("role:" + guid).empty(), "none from another key");
    CHECK(bindGuidText("").empty(), "none from nothing");
}

// W2's text_ok: which columns it compares, and its verdict over the cells. The default column set starts with Playing,
// whose empty pattern formats to "" for every track: compared alone, any playlist passed.
void testTextOk() {
    g_context = "text_ok";
    const std::vector<std::pair<bool, std::string>> defaults = {
        {false, ""}, {false, "%tracknumber%"}, {false, "%title%"}, {false, "%artist%"}, {false, "%length%"}};
    CHECK((textOkColumns(defaults) == std::vector<size_t>{1, 2, 3, 4}), "the default set: all but Playing");
    CHECK((textOkColumns({{true, "$queue()"}, {false, " "}, {false, "%title%"}}) == std::vector<size_t>{2}),
          "not the queue column, nor a pattern of spaces");
    CHECK(textOkColumns({{false, ""}, {true, ""}}).empty(), "none: Playing and the queue");
    CHECK(std::string(textOkOf({})) == "-", "no cell");
    CHECK(std::string(textOkOf({{false, "", ""}, {false, "", ""}})) == "-", "only empty text, as Playing gives: can't fail");
    CHECK(std::string(textOkOf({{false, "", ""}, {false, "A", "A"}})) == "1", "one cell with text, all the same");
    CHECK(std::string(textOkOf({{false, "A", "A"}, {false, "B", "C"}})) == "0", "another playlist's text");
    CHECK(std::string(textOkOf({{false, "", ""}, {false, "", "C"}})) == "0", "empty against text");
    CHECK(std::string(textOkOf({{false, "A", "A"}, {true, "", ""}})) == "0", "an index past the own playlist's end");
}

// W2's s_differs (K7): only an index both S and the panel's own playlist have is compared, and one at least must be. A view
// past S's 20 tracks made it 1 before, whatever was compared.
void testScratchDiffers() {
    g_context = "s_differs";
    using At = std::pair<std::optional<uint64_t>, std::optional<uint64_t>>;
    CHECK(std::string(scratchDiffersOf({})) == "-", "no index in view");
    CHECK(std::string(scratchDiffersOf({At{1, 1}, At{2, 2}, At{std::nullopt, 3}, At{std::nullopt, 4}})) == "0",
          "the same where both have one, S ending in view: not 1");
    CHECK(std::string(scratchDiffersOf({At{std::nullopt, 3}, At{5, std::nullopt}})) == "-", "none both have");
    CHECK(std::string(scratchDiffersOf({At{1, 1}, At{7, 2}, At{std::nullopt, 3}})) == "1", "another track at one");
    CHECK(std::string(scratchDiffersOf({At{7, 2}})) == "1", "one compared, differing");
}

// A step of the styles trial: its settings applied, a draw since, nothing it set off out, every cover in view in at the
// size it asks for, then the usual quiet.
void testStylesStepSettled() {
    g_context = "styles step";
    StylesStepProgress p;
    p.settingsApplied = 1;
    p.drawWanted = true;
    p.draws = 1;
    p.sinceLastDrawNs = kSettledQuietNs;
    CHECK(isStylesStepSettled(p), "applied, drawn, quiet");
    StylesStepProgress unapplied = p;
    unapplied.settingsApplied = 0;
    CHECK(!isStylesStepSettled(unapplied), "no settings_applied since the post");
    StylesStepProgress undrawn = p;
    undrawn.draws = 0;
    CHECK(!isStylesStepSettled(undrawn), "a change, and no draw since the post");
    StylesStepProgress unchanged = undrawn;
    unchanged.drawWanted = false;
    CHECK(isStylesStepSettled(unchanged), "settings the panel already had: no draw to wait for, quiet since the post");
    unchanged.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isStylesStepSettled(unchanged), "but the quiet still");
    StylesStepProgress recent = p;
    recent.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isStylesStepSettled(recent), "still drawing");
    StylesStepProgress detecting = p;
    detecting.detectionOpen = true;
    CHECK(!isStylesStepSettled(detecting), "a rebuild the step set off is detecting");
    StylesStepProgress job = p;
    job.panelWorkOut = true;
    CHECK(!isStylesStepSettled(job), "a job of the panel's is out");
    StylesStepProgress art = p;
    art.artPending = 1;
    CHECK(!isStylesStepSettled(art), "a key in view with no answer");
    StylesStepProgress redraw = p;
    redraw.artRedrawPending = true;
    CHECK(!isStylesStepSettled(redraw), "an answer on its way to a draw");
    StylesStepProgress holding = p;
    holding.artSizeHolding = true;
    CHECK(!isStylesStepSettled(holding), "the new size is still holding, so it hasn't asked");
    StylesStepProgress stale = p;
    stale.artPlanStale = true;
    CHECK(!isStylesStepSettled(stale), "a key owed a load at the size it draws at");
    StylesStepProgress longAgo = p;
    longAgo.sinceLastDrawNs = 3600ULL * 1000000000ULL;
    CHECK(isStylesStepSettled(longAgo), "an hour with no draw since the last one");

    // A width step (Y10): no settings, so no settings_applied to wait for; a draw if the width changed; the rest as before.
    StylesStepProgress width = unapplied;
    width.widthStep = true;
    CHECK(isStylesStepSettled(width), "a width step settles with no settings_applied");
    StylesStepProgress widthUndrawn = width;
    widthUndrawn.draws = 0;
    CHECK(!isStylesStepSettled(widthUndrawn), "a width that changed, and no draw since");
    widthUndrawn.drawWanted = false;
    CHECK(isStylesStepSettled(widthUndrawn), "a width that didn't change: no draw to wait for, quiet since the step");
    StylesStepProgress widthRecent = width;
    widthRecent.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isStylesStepSettled(widthRecent), "a width step still drawing");
    StylesStepProgress widthArt = width;
    widthArt.artPending = 1;
    CHECK(!isStylesStepSettled(widthArt), "a width step with a key in view unanswered");
    StylesStepProgress widthHolding = width;
    widthHolding.artPlanStale = true;
    CHECK(!isStylesStepSettled(widthHolding), "a width step with a key owed a load");
    StylesStepProgress widthDetecting = width;
    widthDetecting.detectionOpen = true;
    CHECK(!isStylesStepSettled(widthDetecting), "a width step with detection open");
    StylesStepProgress widthWork = width;
    widthWork.panelWorkOut = true;
    CHECK(!isStylesStepSettled(widthWork), "a width step with a job of the panel's out");

    // An open step (Y11): a tile's click inside the view, no settings either; a draw if the view took the click.
    StylesStepProgress open = unapplied;
    open.openStep = true;
    CHECK(isStylesStepSettled(open), "an open step settles with no settings_applied");
    StylesStepProgress openUndrawn = open;
    openUndrawn.draws = 0;
    CHECK(!isStylesStepSettled(openUndrawn), "a group that opened, and no draw since");
    openUndrawn.drawWanted = false;
    CHECK(isStylesStepSettled(openUndrawn), "a click the view didn't take: no draw to wait for, quiet since the step");
    StylesStepProgress openRecent = open;
    openRecent.sinceLastDrawNs = kSettledQuietNs - 1;
    CHECK(!isStylesStepSettled(openRecent), "an open step still drawing");
    StylesStepProgress openArt = open;
    openArt.artRedrawPending = true;
    CHECK(!isStylesStepSettled(openArt), "an open step with an answer on its way to a draw");
    StylesStepProgress openWork = open;
    openWork.panelWorkOut = true;
    CHECK(!isStylesStepSettled(openWork), "an open step with a job of the panel's out");
    StylesStepProgress neither = unapplied;
    CHECK(!isStylesStepSettled(neither), "and a settings step still needs its settings_applied");

    // A preview step's part (Y14): the live preview's style_preview in place of settings_applied; a draw if it said a class.
    StylesStepProgress preview = unapplied;
    preview.previewStep = true;
    CHECK(isStylesStepSettled(preview), "a preview step's part settles with no settings_applied");
    StylesStepProgress previewUndrawn = preview;
    previewUndrawn.draws = 0;
    CHECK(!isStylesStepSettled(previewUndrawn), "a choice that changed the panel, and no draw since");
    previewUndrawn.drawWanted = false;
    CHECK(isStylesStepSettled(previewUndrawn), "a choice the panel already showed: no draw to wait for");
    StylesStepProgress previewArt = preview;
    previewArt.artSizeHolding = true;
    CHECK(!isStylesStepSettled(previewArt), "a preview step with the new art size still holding");
    StylesStepProgress previewDetecting = preview;
    previewDetecting.detectionOpen = true;
    CHECK(!isStylesStepSettled(previewDetecting), "a preview step with detection open");
}

// anchor_back: the same track, at the same offset within a hundredth of a point.
void testStylesAnchorBack() {
    g_context = "styles anchor back";
    CHECK(stylesAnchorBack(40000, 0.0, 40000, 0.0), "the same track at the same offset");
    CHECK(stylesAnchorBack(40000, -12.5, 40000, -12.504), "within a hundredth of a point");
    CHECK(!stylesAnchorBack(40000, -12.5, 40000, -12.52), "two hundredths apart");
    CHECK(!stylesAnchorBack(40000, 0.0, 40001, 0.0), "another track");
    CHECK(!stylesAnchorBack(-1, 0.0, -1, 0.0), "no anchor read at either end");
    CHECK(!stylesAnchorBack(40000, 0.0, -1, 0.0), "none at the last step");
}

// round_trip_equal's comparison: two renders 6 pixels wide with rows of 8, the vertical scroller's rect the right two
// columns, a horizontal one the bottom row. What differs inside them only is the same render; a pixel of content isn't.
void testStylesRoundTripDiff() {
    g_context = "styles round trip";
    constexpr int kWidth = 6;
    constexpr int kHeight = 4;
    constexpr size_t kRowBytes = 32;
    std::vector<unsigned char> first(kRowBytes * kHeight, 0);
    for (int y = 0; y < kHeight; y++) {
        for (int x = 0; x < kWidth; x++) {
            unsigned char *pixel = first.data() + (size_t)y * kRowBytes + (size_t)x * 4;
            pixel[0] = (unsigned char)(10 * x);
            pixel[1] = (unsigned char)(20 * y);
            pixel[2] = 30;
            pixel[3] = 255;
        }
    }
    const std::vector<spl_probe::PixelRect> scrollers = {{4, 0, 2, 4}, {0, 3, 4, 1}};
    auto diff = [&](const std::vector<unsigned char> &last, const std::vector<spl_probe::PixelRect> &leftOut) {
        return diffRendersOutside(first.data(), kRowBytes, last.data(), kRowBytes, kWidth, kHeight, leftOut);
    };
    auto knob = [](std::vector<unsigned char> &image, int x, int y, int by) {
        image[(size_t)y * kRowBytes + (size_t)x * 4 + 3] = (unsigned char)(255 - by);
    };

    RenderDiff same = diff(first, scrollers);
    CHECK(rendersMatchOutside(same) && same.outside == 0 && same.inside == 0, "the same render");

    // D187's case: the knob's alpha a step or two off, in the vertical scroller's columns only.
    std::vector<unsigned char> fading = first;
    knob(fading, 4, 1, 2);
    knob(fading, 5, 1, 1);
    knob(fading, 5, 2, 2);
    RenderDiff faded = diff(fading, scrollers);
    CHECK(rendersMatchOutside(faded), "only the scroller differs: the same");
    CHECK_EQ(faded.inside, 3, "the scroller's pixels counted apart");
    CHECK_EQ(faded.outside, 0, "none outside it");
    CHECK(!rendersMatchOutside(diff(fading, {})), "control: with nothing left out the knob is a difference");

    std::vector<unsigned char> content = fading;
    content[(size_t)1 * kRowBytes + (size_t)3 * 4] ^= 1;  // the pixel left of the scroller, one channel one step
    RenderDiff moved = diff(content, scrollers);
    CHECK(!rendersMatchOutside(moved), "a content pixel differs: not the same");
    CHECK_EQ(moved.outside, 1, "that pixel");
    CHECK_EQ(moved.inside, 3, "and the scroller's still apart");

    std::vector<unsigned char> bottom = first;
    knob(bottom, 2, 3, 9);
    CHECK(rendersMatchOutside(diff(bottom, scrollers)), "the horizontal scroller's row is left out too");
    CHECK(!rendersMatchOutside(diff(bottom, {scrollers[0]})), "not when only the vertical one is");

    std::vector<unsigned char> padded = first;
    padded[(size_t)2 * kRowBytes + kWidth * 4 + 1] = 99;  // past the row's last pixel
    CHECK(rendersMatchOutside(diff(padded, {})), "bytes past the width aren't the image's");

    CHECK(!rendersMatchOutside(diffRendersOutside(first.data(), kRowBytes, nullptr, kRowBytes, kWidth, kHeight, scrollers)),
          "no last render: not the same");
    CHECK(!rendersMatchOutside(RenderDiff()), "nothing compared: not the same");

    CHECK(pixelRectText({4, 0, 2, 4}) == "4,0,2,4", "a rect on the step's line");
    CHECK(pixelRectText({}) == "-", "none");
}

// Its pixel counts, on 4-byte RGBA images with rows past their width.
void testPanelsPixels() {
    g_context = "panels pixels";
    constexpr size_t kRowBytes = 24;  // 6 pixels a row, 4 of them the image's
    std::vector<unsigned char> render(kRowBytes * 3, 0);
    auto put = [](std::vector<unsigned char> &image, int x, int y, unsigned char r, unsigned char g, unsigned char b,
                  unsigned char a) {
        unsigned char *pixel = image.data() + (size_t)y * kRowBytes + (size_t)x * 4;
        pixel[0] = r;
        pixel[1] = g;
        pixel[2] = b;
        pixel[3] = a;
    };
    const PixelRect whole{0, 0, 4, 3};
    CHECK(alphaZeroPercent(render.data(), kRowBytes, whole) == 100.0, "a cleared render is all alpha 0");
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) put(render, x, y, 30, 30, 30, 255);
    }
    CHECK(alphaZeroPercent(render.data(), kRowBytes, whole) == 25.0, "the last column of 4 left clear");
    CHECK(alphaZeroPercent(render.data(), kRowBytes, PixelRect{0, 0, 3, 3}) == 0.0, "none in a rect that leaves it out");
    CHECK(alphaZeroPercent(render.data(), kRowBytes, PixelRect{}) == 0.0, "an empty rect");
    put(render, 4, 0, 1, 1, 1, 255);
    CHECK(alphaZeroPercent(render.data(), kRowBytes, whole) == 25.0, "what's past the width isn't in it");

    uint32_t common = 0;
    CHECK(mostCommonPixel(render.data(), kRowBytes, whole, &common), "a rect has a most common pixel");
    const unsigned char grey[4] = {30, 30, 30, 255};
    CHECK(common == pixelValue(grey), "the 9 grey ones, against 3 clear");
    CHECK(!mostCommonPixel(render.data(), kRowBytes, PixelRect{}, &common), "an empty rect has none");
    std::vector<unsigned char> tie(kRowBytes, 0);
    put(tie, 0, 0, 9, 9, 9, 255);
    put(tie, 1, 0, 9, 9, 9, 255);
    const unsigned char clear[4] = {0, 0, 0, 0};
    CHECK(mostCommonPixel(tie.data(), kRowBytes, PixelRect{0, 0, 4, 1}, &common) && common == pixelValue(tie.data()),
          "a tie goes to the first seen");
    CHECK(mostCommonPixel(tie.data(), kRowBytes, PixelRect{1, 0, 3, 1}, &common) && common == pixelValue(clear),
          "from where the rect starts");

    // The window capture: 6 by 4, its pixel (x + 1, y + 1) under the render's (x, y).
    constexpr size_t kCaptureRowBytes = 6 * 4;
    std::vector<unsigned char> capture(kCaptureRowBytes * 4, 0);
    auto putCapture = [&](int x, int y, unsigned char r, unsigned char g, unsigned char b) {
        unsigned char *pixel = capture.data() + (size_t)y * kCaptureRowBytes + (size_t)x * 4;
        pixel[0] = r;
        pixel[1] = g;
        pixel[2] = b;
        pixel[3] = 255;
    };
    const unsigned char levels[9] = {10, 20, 30, 40, 50, 60, 70, 80, 200};
    for (int i = 0; i < 9; i++) putCapture(1 + i % 3, 1 + i / 3, levels[i], (unsigned char)(255 - levels[i]), 7);
    putCapture(4, 1, 255, 255, 255);  // under a clear pixel of the render: left out
    Rgb median;
    CHECK(medianRgbWhere(render.data(), kRowBytes, whole, pixelValue(grey), capture.data(), kCaptureRowBytes, 6, 4, 1, 1,
                         &median),
          "nine pixels under the grey");
    CHECK(median.r == 50 && median.g == 205 && median.b == 7, "each channel's median of the nine");
    CHECK(medianRgbWhere(render.data(), kRowBytes, PixelRect{0, 0, 2, 1}, pixelValue(grey), capture.data(), kCaptureRowBytes,
                         6, 4, 1, 1, &median) &&
              median.r == 10,
          "of two, the lower");
    CHECK(medianRgbWhere(render.data(), kRowBytes, whole, pixelValue(grey), capture.data(), kCaptureRowBytes, 6, 4, 4, 2,
                         &median),
          "moved so that some fall outside the capture");
    CHECK(median.r == 0, "the four left are where the capture is blank");
    CHECK(!medianRgbWhere(render.data(), kRowBytes, whole, pixelValue(grey), capture.data(), kCaptureRowBytes, 6, 4, 9, 9,
                          &median),
          "all of it outside");
    const unsigned char nowhere[4] = {1, 2, 3, 4};
    CHECK(!medianRgbWhere(render.data(), kRowBytes, whole, pixelValue(nowhere), capture.data(), kCaptureRowBytes, 6, 4, 1, 1,
                          &median),
          "a value the render hasn't got");
}

void testConfigOverlay() {
    g_context = "config overlay";
    ConfigOverlay overlay;
    int64_t number = 7;
    std::string text = "before";

    CHECK(!overlay.isOn(), "off to begin with");
    CHECK(!overlay.writeInt("a", 1), "off: the write goes on to the real store");
    CHECK(!overlay.writeString("b", "x"), "off: and so does a string");
    CHECK(!overlay.readInt("a", &number) && number == 7, "off: nothing to read, output untouched");
    CHECK(!overlay.readString("b", &text) && text == "before", "off: and for a string");

    overlay.setOn(true);
    CHECK(!overlay.readInt("a", &number) && number == 7, "a write while off wasn't kept");
    CHECK(overlay.writeInt("a", 3), "on: it stops here");
    CHECK(overlay.readInt("a", &number) && number == 3, "reads back");
    CHECK(overlay.writeInt("a", 4) && overlay.readInt("a", &number) && number == 4, "a second write replaces it");
    CHECK(overlay.writeString("b", "x") && overlay.readString("b", &text) && text == "x", "a string too");
    CHECK(!overlay.readInt("b", &number), "ints and strings are separate, as in the store");
    CHECK(!overlay.readString("a", &text), "both ways");

    CHECK(overlay.writeString("c", "") && overlay.readString("c", &text) && text.empty(),
          "an empty string is a value, or the delete idiom would uncover the store's");

    overlay.remove("a");
    overlay.remove("b");
    CHECK(!overlay.readInt("a", &number), "removed: reads go back to the real store");
    CHECK(!overlay.readString("b", &text), "and for a string");
    overlay.remove("never set");

    overlay.setOn(false);
    CHECK(!overlay.readString("c", &text), "off again: nothing answers");
}

// D183: the plan's pin_settings, run-wide.
void testConfigOverlayPin() {
    g_context = "config overlay pin";
    ConfigOverlay overlay;
    int64_t number = 7;
    std::string text = "before";

    overlay.pinInt("display_style", 0);
    CHECK(overlay.readInt("display_style", &number) && number == 0, "off: the pin answers");
    number = 7;
    CHECK(!overlay.readInt("grid_tile_size", &number) && number == 7, "an unpinned key: the real store's, untouched");
    CHECK(!overlay.readString("display_style", &text) && text == "before", "a pin is an int, not a string");
    CHECK(!overlay.writeInt("display_style", 2), "off: a write goes on to the real store");
    CHECK(overlay.readInt("display_style", &number) && number == 0, "which the pin hides");

    overlay.setOn(true);
    CHECK(overlay.readInt("display_style", &number) && number == 0, "on, the overlay without the key: the pin");
    CHECK(overlay.writeInt("display_style", 1), "a trial's own setting");
    CHECK(overlay.readInt("display_style", &number) && number == 1, "is what's read: the overlay holds the key");
    overlay.remove("display_style");
    CHECK(overlay.readInt("display_style", &number) && number == 0, "taken out: the pin again, not the real store");
    CHECK(overlay.writeInt("display_style", 2), "set again");
    overlay.setOn(false);
    CHECK(overlay.readInt("display_style", &number) && number == 0, "off: the pin, whatever the overlay holds");

    overlay.pinInt("display_style", 2);
    CHECK(overlay.readInt("display_style", &number) && number == 2, "a pin replaced");
    overlay.pinInt("rows_group_headers", 1);
    CHECK(overlay.readInt("rows_group_headers", &number) && number == 1, "a second key");
    CHECK(!overlay.readInt("a", &number), "and nothing else");
}

// Z5 (p8-design P8-11): the run-wide pins' table, a plan's values over the probe's defaults, null unpinning a key.
void testPinSettings() {
    using spl_probe::applyPinSetting;
    using spl_probe::PinGiven;
    using spl_probe::pinSettingsFields;
    using spl_probe::SettingPin;
    // The probe's defaults (pinStyleSettings): List's style keys, Browsing off, Normal rows, the welcome sheet answered.
    const std::vector<SettingPin> defaults = {
        {"display_style", 0}, {"rows_group_headers", 1}, {"grid_tile_size", 1},
        {"jl.browsing.enabled", 0}, {"display_size", 1}, {"welcome_seen", 1},
    };
    const std::string defaultFields =
        " display_style=0 rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=0 display_size=1 welcome_seen=1";
    const struct {
        const char *key;
        PinGiven given;
        int64_t value;
        const char *refused;  // nullptr when taken
        const char *fields;   // the line's fields after it
        const char *what;
    } kRows[] = {
        {"welcome_seen", PinGiven::Null, 0, nullptr,
         " display_style=0 rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=0 display_size=1 welcome_seen=real",
         "null unpins welcome_seen: it reads the real store"},
        {"welcome_seen", PinGiven::WholeNumber, 0, nullptr,
         " display_style=0 rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=0 display_size=1 welcome_seen=0",
         "an int pins that value"},
        {"display_style", PinGiven::Null, 0, nullptr,
         " display_style=real rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=0 display_size=1 welcome_seen=1",
         "null unpins any pinnable key"},
        {"jl.browsing.enabled", PinGiven::WholeNumber, 1, nullptr,
         " display_style=0 rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=1 display_size=1 welcome_seen=1",
         "the suite switch by its full name, as before"},
        {"jl.browsing.enabled", PinGiven::Null, 0, nullptr,
         " display_style=0 rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=real display_size=1 welcome_seen=1",
         "null unpins the switch (--browsing-hidden, P9-1): only the overlay could give a probe value"},
        {"jl.browsing.mode", PinGiven::WholeNumber, 1, "unknown_key", defaultFields.c_str(),
         "the switch's old name (N16): refused, the default kept"},
        {"new_install", PinGiven::WholeNumber, 1, "unknown_key", defaultFields.c_str(),
         "a key the table hasn't got (L1: no new_install): refused, nothing changed"},
        {"welcome_seen", PinGiven::Other, 0, "not_a_whole_number", defaultFields.c_str(),
         "a value that's neither a whole number nor null: refused, the default kept"},
        {"", PinGiven::Null, 0, "unknown_key", defaultFields.c_str(), "no key"},
    };
    g_context = "pin settings: the defaults";
    CHECK(pinSettingsFields(defaults) == defaultFields, "every key pinned to its default");
    for (const auto &row : kRows) {
        g_context = std::string("pin settings: ") + row.what;
        std::vector<SettingPin> pins = defaults;
        const char *refused = applyPinSetting(pins, row.key, row.given, row.value);
        CHECK((refused == nullptr) == (row.refused == nullptr) &&
                  (refused == nullptr || std::string(refused) == row.refused),
              "taken or refused, for that reason");
        CHECK(pinSettingsFields(pins) == row.fields, "the line's fields");
    }

    g_context = "pin settings: null, then an int, then null";
    std::vector<SettingPin> pins = defaults;
    CHECK(applyPinSetting(pins, "welcome_seen", PinGiven::Null, 0) == nullptr, "unpinned");
    CHECK(!pins[5].pinned, "not pinned");
    CHECK(applyPinSetting(pins, "welcome_seen", PinGiven::WholeNumber, 2) == nullptr, "pinned again");
    CHECK(pins[5].pinned && pins[5].value == 2, "at the later value");
    CHECK(applyPinSetting(pins, "welcome_seen", PinGiven::Null, 7) == nullptr, "and unpinned");
    CHECK(!pins[5].pinned, "whatever value came with the null");

    g_context = "pin settings: the overlay unpinned";
    ConfigOverlay overlay;
    int64_t number = 7;
    overlay.pinInt("welcome_seen", 1);
    CHECK(overlay.readInt("welcome_seen", &number) && number == 1, "pinned: the pin answers");
    overlay.unpinInt("welcome_seen");
    number = 7;
    CHECK(!overlay.readInt("welcome_seen", &number) && number == 7, "unpinned: the real store's, untouched");
    overlay.unpinInt("never pinned");
    overlay.setOn(true);
    CHECK(overlay.writeInt("welcome_seen", 3), "on: a trial's own setting");
    CHECK(overlay.readInt("welcome_seen", &number) && number == 3, "is what's read");
    overlay.remove("welcome_seen");
    CHECK(!overlay.readInt("welcome_seen", &number), "taken out with no pin: the real store's");
}

void testWelcomeTrial() {
    using spl_probe::welcomePick;
    using spl_probe::WelcomePick;
    using spl_probe::WelcomeRealValues;
    using spl_probe::welcomeTrialChoice;
    using spl_probe::WelcomeTrialChoice;
    using spl_probe::welcomeWriteName;

    g_context = "welcome trial: the picks";
    CHECK(welcomePick(nullptr) == WelcomePick::Keep, "a field left out keeps");
    CHECK(welcomePick("keep") == WelcomePick::Keep, "keep");
    CHECK(welcomePick("other") == WelcomePick::Other, "other");
    CHECK(welcomePick("") == WelcomePick::Bad, "an empty string is refused");
    CHECK(welcomePick("Other") == WelcomePick::Bad, "case matters");
    CHECK(welcomePick("1") == WelcomePick::Bad, "a number is refused");

    const WelcomePick K = WelcomePick::Keep;
    const WelcomePick O = WelcomePick::Other;
    const struct {
        WelcomePick style, size;
        WelcomeRealValues real;
        long preStyle, preRow, preTile;
        WelcomeTrialChoice want;
        const char *what;
    } kRows[] = {
        {K, K, {0, 1, 1}, 0, 1, 1, {0, 1}, "all kept: the sheet's own values"},
        {K, K, {2, 2, 0}, 0, 1, 1, {0, 1}, "kept means preselected, whatever the store holds (a pin)"},
        {K, K, {2, 1, 0}, 2, 1, 0, {2, 0}, "kept in Grid: the tile size"},
        {O, O, {0, 1, 1}, 0, 1, 1, {1, 2}, "base's values: Rows and Large (the design's style run)"},
        {O, O, {1, 2, 1}, 1, 2, 1, {0, 0}, "Rows and Large stored: List and Compact"},
        {O, O, {2, 1, 0}, 2, 1, 0, {1, 2}, "Grid stored: Rows, and the row size, not the tile size"},
        {O, O, {9, 7, 1}, 0, 1, 1, {1, 2}, "values no control holds: List and Normal, so Rows, Large"},
        {K, O, {2, 1, 2}, 2, 1, 2, {2, 0}, "Grid kept, Large tiles stored: Small tiles"},
        {K, O, {2, 1, 9}, 2, 1, 2, {2, 0}, "a tile size above 2 clamps to Large"},
        {K, O, {2, 1, -3}, 2, 1, 0, {2, 2}, "a tile size below 0 clamps to Small"},
        {O, K, {0, 2, 1}, 0, 2, 1, {1, 2}, "style changed, size kept: the row size preselected"},
    };
    for (const auto &row : kRows) {
        g_context = std::string("welcome trial: ") + row.what;
        const WelcomeTrialChoice got =
            welcomeTrialChoice(row.style, row.size, row.real, row.preStyle, row.preRow, row.preTile);
        CHECK(got == row.want, "the choice");
        if (row.style == O) CHECK(got.style != 2, "other never picks Grid");
    }

    const struct {
        const char *key;
        const char *name;
    } kNames[] = {
        {"welcome_seen", "welcome_seen"},
        {"display_style", "display_style"},
        {"display_size", "display_size"},
        {"grid_tile_size", "grid_tile_size"},
        {"jl.browsing.enabled", "jl.browsing.enabled"},
        {"jl.browsing.mode", "jl_other"},
        {"jl.browsing.owner.browser", "jl.browsing.owner.browser"},
        {"jl.browsing.owner.nowplaying", "jl.browsing.owner.nowplaying"},
        {"jl.browsing.owner.copies", "jl.browsing.owner.copies"},
        {"jl.browsing.something", "jl_other"},
        {"jl.browsing.enabled.x", "jl_other"},
        {"scroll_anchor.g.01234567-89AB-CDEF-0123-456789ABCDEF", "anchors"},
        {"scroll_anchor.My Playlist", "v1anchors"},
        {"group_cache.My Playlist", "v1cache"},
        {"columns.pre_ids", "columns.pre_ids"},
        {"group_presets.corrupt", "group_presets.corrupt"},
        {"columns.other", "other"},
        {"Columns", "other"},
        {"", "other"},
        {"a b", "other"},
        {"finder_open_target_playlist", "finder_open_target_playlist"},
    };
    for (const auto &row : kNames) {
        g_context = std::string("welcome trial: the write named for ") + row.key;
        CHECK(welcomeWriteName(row.key) == row.name, "its name or family");
    }
}

void testDragSample() {
    const struct {
        DragSampleCounts counts;
        size_t volumesRead;
        const char *cut;
        const char *what;
    } kRows[] = {
        {{20, 20, 20, 2, 0, 200}, 2, "", "all it set out to, on two volumes"},
        {{0, 0, 20, 0, 0, 200}, 0, "", "nothing on a mac-volume path: nothing cut"},
        {{1, 1, 20, 1, 0, 200}, 1, "", "one track"},
        {{6, 20, 20, 2, 0, 200}, 2, "stopped at its deadline, 14 tracks not read", "the deadline, past both volumes' first tracks"},
        {{1, 20, 20, 2, 0, 200}, 1, "stopped at its deadline, 19 tracks not read", "the deadline, before the second volume's"},
        {{0, 20, 20, 2, 0, 200}, 0, "stopped at its deadline, 20 tracks not read", "the deadline, before any"},
        {{20, 20, 20, 23, 0, 200}, 20, "3 volumes past its 20 tracks", "more volumes than the list holds"},
        {{20, 20, 20, 20, 0, 200}, 20, "", "as many as it holds"},
        {{20, 20, 20, 2, 5, 200}, 2, "5 playlists looked at only to item 200", "long playlists"},
        {{6, 20, 20, 23, 5, 200}, 6, "stopped at its deadline, 14 tracks not read; 3 volumes past its 20 tracks; 5 playlists looked at only to item 200", "all three"},
    };
    for (const auto &row : kRows) {
        CHECK(dragSampleVolumesRead(row.counts) == row.volumesRead, row.what);
        CHECK(dragSampleCut(row.counts) == row.cut, row.what);
    }
}

// P9-DS (D293): a track's link to a share, on made-up folders and mounts. What look was asked, in order, is part of each row:
// only folders on a local volume by their text, from the root down, and nothing past a link.
void testShareLinkOnPath() {
    using Kind = PathFolder::Kind;
    const std::vector<simplaylist::MountedVolume> mounts = {
        {"/", true}, {"/Volumes/share", false}, {"/Volumes/disk", true}, {"/Users/someone/mnt", false}};
    const std::map<std::string, PathFolder> folders = {
        {"/Users", {Kind::folder, ""}},
        {"/Users/someone", {Kind::folder, ""}},
        {"/Users/someone/Music", {Kind::folder, ""}},
        {"/Users/someone/Music/Link", {Kind::folder, ""}},
        {"/Users/someone/Music/Link/share", {Kind::link, "/Volumes/share"}},
        {"/Users/someone/Music/Link/slashed", {Kind::link, "/Volumes/share//"}},
        {"/Users/someone/Music/Link/inner", {Kind::link, "/Volumes/share/Music"}},
        {"/Users/someone/Music/Link/gone", {Kind::link, "/Volumes/gone"}},
        {"/Users/someone/Music/Link/disk", {Kind::link, "/Volumes/disk"}},
        {"/Users/someone/Music/Link/local", {Kind::link, "/Users/someone/Elsewhere"}},
        {"/Users/someone/Music/Link/relative", {Kind::link, "../../../../Volumes/share"}},
        {"/Users/someone/Music/Link/empty", {Kind::link, ""}},
        {"/Users/someone/Music/Local", {Kind::folder, ""}},
        {"/Users/someone/Music/Local/Album", {Kind::folder, ""}},
        {"/Users/someone/Music/Local/Album/01.flac", {Kind::link, "/Volumes/share/01.flac"}},
        {"/Users/someone/Linked", {Kind::link, "/Users/someone/Music"}},
        {"/Users/someone/mnt", {Kind::folder, ""}},
    };
    const std::vector<std::string> toShare = {"/Users", "/Users/someone", "/Users/someone/Music", "/Users/someone/Music/Link"};
    const auto with = [&toShare](const char *last) {
        std::vector<std::string> asked = toShare;
        asked.push_back(last);
        return asked;
    };
    const struct {
        const char *path;
        const char *link;    // nullptr for none
        const char *target;
        std::vector<std::string> asked;
        const char *what;
    } kRows[] = {
        {"/Users/someone/Music/Link/share/Artist/Album/01.flac", "/Users/someone/Music/Link/share", "/Volumes/share",
         with("/Users/someone/Music/Link/share"), "a link to a share's mount, and nothing past it asked"},
        {"/Users/someone/Music/Link/slashed/01.flac", "/Users/someone/Music/Link/slashed", "/Volumes/share",
         with("/Users/someone/Music/Link/slashed"), "its text with slashes at the end"},
        {"/Users/someone/Music/Link/inner/01.flac", "/Users/someone/Music/Link/inner", "/Volumes/share/Music",
         with("/Users/someone/Music/Link/inner"), "a link to a folder on a share"},
        {"/Users/someone/Music/Link/gone/01.flac", "/Users/someone/Music/Link/gone", "/Volumes/gone",
         with("/Users/someone/Music/Link/gone"), "a link to a share that isn't mounted"},
        {"/Users/someone/Music/Link/disk/01.flac", nullptr, nullptr, with("/Users/someone/Music/Link/disk"),
         "a link to a local disk is no share's"},
        {"/Users/someone/Music/Link/local/01.flac", nullptr, nullptr, with("/Users/someone/Music/Link/local"),
         "nor is a link to a local folder"},
        {"/Users/someone/Music/Link/relative/01.flac", nullptr, nullptr, with("/Users/someone/Music/Link/relative"),
         "a relative link isn't read"},
        {"/Users/someone/Music/Link/empty/01.flac", nullptr, nullptr, with("/Users/someone/Music/Link/empty"),
         "a link with no text"},
        {"/Users/someone/Music/Local/Album/01.flac", nullptr, nullptr,
         {"/Users", "/Users/someone", "/Users/someone/Music", "/Users/someone/Music/Local", "/Users/someone/Music/Local/Album"},
         "no link among the folders: every folder asked, and the file, a link itself, never"},
        {"/Users/someone/Linked/Link/share/01.flac", nullptr, nullptr, {"/Users", "/Users/someone", "/Users/someone/Linked"},
         "the first link decides, and nothing past it is asked"},
        {"/Users/someone/Music/Link/missing/01.flac", nullptr, nullptr, with("/Users/someone/Music/Link/missing"),
         "a folder lstat has no answer for ends it"},
        {"/Volumes/share/Artist/01.flac", nullptr, nullptr, {}, "a path on the share itself asks nothing"},
        {"/Users/someone/mnt/Link/01.flac", nullptr, nullptr, {"/Users", "/Users/someone"},
         "a share mounted under a local folder ends it before its mount is asked"},
        {"/Users//someone/Music/Link/share/01.flac", nullptr, nullptr, {"/Users"}, "a doubled slash isn't local by its text"},
        {"Users/someone/Music/Link/share/01.flac", nullptr, nullptr, {}, "a relative path"},
        {"", nullptr, nullptr, {}, "no path"},
    };
    for (const auto &row : kRows) {
        g_context = std::string("share link: ") + row.path;
        std::vector<std::string> asked;
        const auto look = [&folders, &asked](const std::string &folder) {
            asked.push_back(folder);
            const auto found = folders.find(folder);
            return found == folders.end() ? PathFolder{} : found->second;
        };
        const std::optional<ShareLink> link = shareLinkOnPath(row.path, mounts, look);
        if (row.link) {
            CHECK(link && link->link == row.link && link->target == row.target, row.what);
        } else {
            CHECK(!link, row.what);
        }
        CHECK(asked == row.asked, "what look was asked");
    }
}

void testSampleCommand() {
    const std::vector<std::string> command = sampleCommand(4242, "/a/out/run.a1");
    const std::vector<std::string> expected = {"sample", "4242", "2", "1", "-mayDie", "-file", "/a/out/run.a1/sample-load-view.txt"};
    CHECK(command == expected, "its own pid, 2 s at 1 ms, keeping symbols, into the launch's folder, and no -wait");
}


// The list-operations trial (BT3): a step has settled at the third quiet look in a row, and anything out starts the count
// again. No time comes into it.
void testListopsSettle() {
    ListopsSettle settle;
    CHECK(!settle.look(false, false), "one quiet look");
    CHECK(!settle.look(false, false), "two");
    CHECK(settle.look(false, false), "three in a row");
    CHECK_EQ(kListopsQuietLooks, 3, "three");

    ListopsSettle noted;
    CHECK(!noted.look(false, false), "quiet");
    CHECK(!noted.look(false, false), "quiet again");
    CHECK(!noted.look(true, false), "a note waiting for its flush starts again");
    CHECK_EQ(noted.quietInARow, 0, "from nothing");
    CHECK(!noted.look(false, false), "one after it");
    CHECK(!noted.look(false, false), "two after it");
    CHECK(noted.look(false, false), "three after it");

    ListopsSettle working;
    for (int i = 0; i < 100; i++) CHECK(!working.look(false, true), "a job out never settles, however many looks");
    CHECK(!working.look(true, true), "nor both");
}

// The record's hashes: FNV-1a 64 as published, the order of a list, and a selection's runs.
void testListopsHashes() {
    CHECK(fnv1a("", 0) == 0xcbf29ce484222325ULL, "FNV-1a of nothing is its offset basis");
    CHECK(fnv1a("a", 1) == 0xaf63dc4c8601ec8cULL, "FNV-1a of 'a'");
    CHECK(fnv1a("foobar", 6) == 0x85944171f73967e8ULL, "FNV-1a of 'foobar'");
    // The census's key (W1). probe_sandbox_selftest.sh holds probe_sandbox.sh census to the same value for this GUID, so
    // the in-process lines and the census files name a playlist alike.
    CHECK(censusGuidHash("11111111-0000-0000-0000-000000000001") == 0x88892aa2cc21bd66ULL,
          "a census key is FNV-1a over the GUID's text, as probe_sandbox.sh census hashes it");
    CHECK(censusGuidHash(nullptr) == 0xcbf29ce484222325ULL, "no text hashes as nothing");

    const uint64_t a = locationHash("x://one", 0);
    CHECK(a == locationHash("x://one", 0), "the same location, the same hash: identical tracks are equal");
    CHECK(a != locationHash("x://one", 1), "another subsong of the file is another track");
    CHECK(a != locationHash("x://two", 0), "another path");
    CHECK(locationHash(nullptr, 0) == locationHash("", 0), "no path is an empty one");

    const uint64_t b = locationHash("x://two", 0);
    CHECK(orderHash({a, b}) != orderHash({b, a}), "the order counts");
    CHECK(orderHash({a, b}) == orderHash({a, b}), "and only the order");
    CHECK(orderHash({a, a}) != orderHash({a}), "a duplicate counts");
    CHECK(orderHash({}) == 0xcbf29ce484222325ULL, "an empty list");

    const std::vector<SelectionRun> runs = runsOf({false, true, true, false, true, false, false, true, true});
    CHECK_EQ(runs.size(), 3, "three runs");
    CHECK(runs.size() == 3 && runs[0].begin == 1 && runs[0].end == 3 && runs[1].begin == 4 && runs[1].end == 5 &&
              runs[2].begin == 7 && runs[2].end == 9,
          "[1, 3), [4, 5), [7, 9): the last run ends at the end");
    CHECK(runsOf({false, false}).empty(), "none selected");
    CHECK(runsOf({}).empty(), "an empty list");
    CHECK(runsHash({}) == 0xcbf29ce484222325ULL, "no selection hashes as nothing");
    CHECK(runsHash({{1, 3}}) != runsHash({{1, 4}}), "a run's end counts");
    CHECK(runsHash({{1, 3}, {4, 5}}) != runsHash({{1, 5}}), "two runs aren't the one that covers them");
    CHECK(runsHash(runsOf({true, true, false})) == runsHash({{0, 2}}), "a mask's runs hash as the same runs given");
}

// A console line as the record keeps it: only SimPlaylist's, and never a path.
void testListopsConsoleLine() {
    const char *copied = "[SimPlaylist] source changed during the drag; tracks copied, not moved";
    CHECK(listopsConsoleLine(copied, SIZE_MAX) == copied, "a line with no path stays as it is");
    CHECK(listopsConsoleLine(copied, strlen(copied)) == copied, "with its length given");
    CHECK(listopsConsoleLine("[SimPlaylist probe] Armed, events: /a/b/events-1.tsv", SIZE_MAX).empty(), "not the probe's");
    CHECK(listopsConsoleLine("[Other] [SimPlaylist] x", SIZE_MAX).empty(), "not another component's");
    CHECK(listopsConsoleLine("[SimPlaylist]x", SIZE_MAX).empty(), "the prefix has its space");
    CHECK(listopsConsoleLine(nullptr, SIZE_MAX).empty(), "nothing");
    CHECK(listopsConsoleLine("", SIZE_MAX).empty(), "an empty line");
    CHECK(listopsConsoleLine("[SimPlaylist] Drag data archive failed: /Users/x/a b.flac\tbad\r\nline", SIZE_MAX) ==
              "[SimPlaylist] Drag data archive failed: <path> b.flac bad line",
          "a path goes, a word at a time, and control characters are spaces");
    CHECK(listopsConsoleLine("[SimPlaylist] url file:///a and C:\\x\\y.mp3", SIZE_MAX) == "[SimPlaylist] url <path> and <path>",
          "a URL and a backslash path go too");
    CHECK(listopsConsoleLine("[SimPlaylist]   two   spaces  ", SIZE_MAX) == "[SimPlaylist] two spaces", "words joined by one space");
    CHECK(listopsConsoleLine("[SimPlaylist] fb2k locations drop: 3 tracks/x", 36) == "[SimPlaylist] fb2k locations drop: 3",
          "only the length given");
    const std::string longLine = "[SimPlaylist] " + std::string(400, 'x');
    CHECK_EQ(listopsConsoleLine(longLine.c_str(), SIZE_MAX).size(), kListopsConsoleChars, "at most this long");

    // A lookup of changed tracks' hops answer the host's metadb notes, never a step (BT3f).
    struct Aside {
        const char *line;
        size_t length;
        bool kept;
        const char *what;
    };
    const Aside table[] = {
        {"[SimPlaylist] Changed tracks found failed: bad index", SIZE_MAX, false, "the answer's hop threw"},
        {"[SimPlaylist] Changed tracks found failed: unknown exception", SIZE_MAX, false, "with no message"},
        {"[SimPlaylist] Changed tracks failed failed: x", SIZE_MAX, false, "the failure's hop threw"},
        {"[SimPlaylist] Changed tracks found failed:", SIZE_MAX, false, "the words alone"},
        {"[SimPlaylist] Changed tracks found failed: x", 40, true, "cut before its colon: not those words"},
        {"[SimPlaylist] Changed tracks failed: x", SIZE_MAX, true, "the worker's guard: not one of them"},
        {"[SimPlaylist] Changed tracks found", SIZE_MAX, true, "a shorter line"},
        {"[SimPlaylist]  Changed tracks found failed: x", SIZE_MAX, true, "only right after the prefix"},
        {"[SimPlaylist] Callback handler failed: x", SIZE_MAX, true, "a flush's guard stays"},
        {"[SimPlaylist] Orphan sweep failed: x", SIZE_MAX, true, "a scope holds that one, not the text"},
        {"Changed tracks found failed: x", SIZE_MAX, false, "with no prefix: no line anyway"},
    };
    for (const Aside &row : table) {
        CHECK(listopsConsoleLine(row.line, row.length).empty() != row.kept, row.what);
    }
}

// A line's fields as formatted() builds them: whole at any length. Until Y10's fix it wrote into 64 bytes, and a styles
// step's width and open fields and its Grid art window were cut at 63 characters, their anchor lost (the P6-C sandbox).
void testFormatted() {
    g_context = "formatted";
    CHECK(formatted("%d", 7) == "7", "a short field");
    CHECK(formatted("%s", "").empty(), "an empty one");
    CHECK(formatted("index=%lu kind=%s", 3UL, "styles") == "index=3 kind=styles", "several");

    // A width step's fields and a Grid step's art window, as stylesRecordStep writes them, with numbers of the sandbox's
    // size. Each is longer than 63 characters.
    const std::string width = formatted(" width_pt=%.2f clip_w_before=%s columns_before=%ld anchor_index=%ld anchor_y_before=%s anchor_y_after=%s",
                                        -200.0, "749.50", 4L, 40000L, "28.00", "28.00");
    CHECK(width == " width_pt=-200.00 clip_w_before=749.50 columns_before=4 anchor_index=40000 anchor_y_before=28.00 anchor_y_after=28.00",
          "a width step's fields, its anchor at their end");
    CHECK(width.size() > 63, "past what a 64-byte buffer held");
    const std::string open = formatted(" open_target=%ld toggled=%d grid_open_before=%ld doc_h_before=%s anchor_index=%ld anchor_y_before=%s anchor_y_after=%s",
                                       40012L, 1, -1L, "1218344.00", 40000L, "28.00", "28.00");
    CHECK(open == " open_target=40012 toggled=1 grid_open_before=-1 doc_h_before=1218344.00 anchor_index=40000 anchor_y_before=28.00 anchor_y_after=28.00",
          "an open step's fields");
    const std::string grid = formatted("grid_tiles_wanted=%ld grid_tiles_visible=%ld grid_wanted_bytes=%llu", 36L, 20L,
                                       (unsigned long long)14745600);
    CHECK(grid == "grid_tiles_wanted=36 grid_tiles_visible=20 grid_wanted_bytes=14745600",
          "the art window's bytes whole, not their first two digits");

    // Far past any line so far.
    const std::string many(5000, 'x');
    const std::string longest = formatted("a=%s b=%d", many.c_str(), 1);
    CHECK_EQ(longest.size(), many.size() + 6, "5,006 characters");
    CHECK(longest.compare(0, 2, "a=") == 0 && longest.compare(longest.size() - 4, 4, " b=1") == 0, "its ends");
    CHECK(longest.find('\0') == std::string::npos, "no NUL inside it");
    CHECK_EQ(formatted("%s", many.c_str()).size(), 5000, "one field alone");
}

}  // namespace

// P9-4: the prefs trial's drive. Every row but the one that acts beyond config is driven; each must write exactly its
// key, Album Art's size also group_column_width when the fit changed it; the recorded keys match in any order, each once.
void testPrefsDrive() {
    g_context = "prefs drive";
    using spl_probe::prefsDriveExpectedKeys;
    using spl_probe::prefsDriveKeysMatch;
    using spl_probe::prefsDriveSkips;
    int skipped = 0;
    for (const simplaylist::PrefsControl &row : simplaylist::kPrefsControls) {
        if (prefsDriveSkips(row)) {
            skipped++;
            CHECK(std::string(row.id) == "sort_library_selection", "only the library sort is skipped");
            continue;
        }
        CHECK(prefsDriveExpectedKeys(row, false) == row.key, row.id);
        CHECK(prefsDriveKeysMatch(prefsDriveExpectedKeys(row, false), row.key), "its own key matches");
    }
    CHECK_EQ(skipped, 1, "one row skipped");
    const simplaylist::PrefsControl *art = simplaylist::prefsControlById("album_art_size");
    const simplaylist::PrefsControl *size = simplaylist::prefsControlById("display_size");
    CHECK(art && size, "the rows");
    if (!art || !size) return;
    CHECK(prefsDriveExpectedKeys(*art, false) == "album_art_size", "the art size alone without a fit change");
    CHECK(prefsDriveExpectedKeys(*art, true) == "album_art_size,group_column_width", "and the width with one");
    CHECK(prefsDriveExpectedKeys(*size, true) == "display_size", "no other row takes the width");
    CHECK(prefsDriveKeysMatch("album_art_size,group_column_width", "group_column_width,album_art_size"), "any order");
    CHECK(!prefsDriveKeysMatch("album_art_size,group_column_width", "album_art_size"), "a key missing");
    CHECK(!prefsDriveKeysMatch("album_art_size", "album_art_size,group_column_width"), "a key more");
    CHECK(!prefsDriveKeysMatch("display_size", "display_size,display_size"), "the key twice");
    CHECK(!prefsDriveKeysMatch("display_size", "-"), "nothing written");
    CHECK(!prefsDriveKeysMatch("display_size", "display_style"), "another key");
    CHECK(!prefsDriveKeysMatch("-", "-"), "nothing expected is no match");
    CHECK(prefsDriveKeysMatch("glass_background", "glass_background"), "the same key");
}

// D309 (P9-PQ): the prefs trial counts only once the launch has settled: the panel from the first draw settled, no
// panel's work out (the job whose answer saves the anchor) and no host note waiting for its flush. Each alone holds it.
void testPrefsLaunchSettle() {
    g_context = "prefs launch settle";
    using spl_probe::isPrefsLaunchSettled;
    using spl_probe::PrefsLaunchSettle;
    PrefsLaunchSettle settle;
    CHECK(!isPrefsLaunchSettled(settle), "nothing settled yet");
    settle.panelSettled = true;
    CHECK(isPrefsLaunchSettled(settle), "settled, nothing out, no note");
    PrefsLaunchSettle working = settle;
    working.workPending = true;
    CHECK(!isPrefsLaunchSettled(working), "a panel's job out: its answer saves the anchor (D309)");
    PrefsLaunchSettle noted = settle;
    noted.changesPending = true;
    CHECK(!isPrefsLaunchSettled(noted), "a note waiting for its flush can switch, which saves the anchor");
    PrefsLaunchSettle unsettled;
    unsettled.panelSettled = false;
    CHECK(!isPrefsLaunchSettled(unsettled), "the panel not settled, though nothing is out");
}

// P9-4: the rule's back step sets an item whose slot shows Group header spacing: the one the page held, or the first
// other one when it held Inline (a profile that stores Inline).
void testPrefsRuleBack() {
    g_context = "prefs rule back";
    using spl_probe::prefsRuleBackStyle;
    CHECK_EQ(prefsRuleBackStyle(0, 4), 0, "above tracks stays");
    CHECK_EQ(prefsRuleBackStyle(1, 4), 1, "album art aligned stays");
    CHECK_EQ(prefsRuleBackStyle(3, 4), 0, "under album art has no adjustable header");
    CHECK_EQ(prefsRuleBackStyle(simplaylist::kHeaderDisplayInline, 4), 0, "Inline goes to the first other item");
    CHECK_EQ(prefsRuleBackStyle(-1, 4), 0, "no item selected");
    CHECK_EQ(prefsRuleBackStyle(7, 4), 0, "an item past the list");
    CHECK_EQ(prefsRuleBackStyle(0, 0), -1, "no items");
    for (int64_t held = -1; held < 5; held++) {
        const int64_t back = prefsRuleBackStyle(held, 4);
        CHECK(back >= 0 && back < 4 && simplaylist::groupHeaderSpacingEnabled(back), "adjustable header");
    }
}

// P9-5: a plan's group_preset pins a string key for the whole launch (ConfigOverlay's pinString).
void testConfigOverlayStringPin() {
    g_context = "config overlay string pin";
    ConfigOverlay overlay;
    std::string text = "before";
    int64_t number = 7;
    overlay.pinString("group_presets", "B");
    CHECK(overlay.readString("group_presets", &text) && text == "B", "off: the pin answers");
    text = "before";
    CHECK(!overlay.readString("columns", &text) && text == "before", "an unpinned key: the real store's");
    CHECK(!overlay.readInt("group_presets", &number) && number == 7, "a string pin never answers an int read");
    CHECK(!overlay.writeString("group_presets", "x"), "off: a write goes on to the real store");
    CHECK(overlay.readString("group_presets", &text) && text == "B", "which the pin hides");
    overlay.setOn(true);
    CHECK(overlay.readString("group_presets", &text) && text == "B", "on, without the key: the pin");
    CHECK(overlay.writeString("group_presets", "trial") && overlay.readString("group_presets", &text) && text == "trial",
          "on, holding the key: the overlay's");
    overlay.remove("group_presets");
    CHECK(overlay.readString("group_presets", &text) && text == "B", "taken out: the pin again");
    overlay.setOn(false);
    overlay.pinInt("display_style", 1);
    text = "before";
    CHECK(!overlay.readString("display_style", &text) && text == "before", "an int pin never answers a string read");
}

// P9-5's group_pattern trial: the plan's group_preset, the gate on the fixture's split and next tracks, the hashes and the
// sampled groups.
void testGroupPatternTrial() {
    using spl_probe::GroupPresetPlan;
    g_context = "group_pattern trial";
    CHECK(spl_probe::groupPresetPlan("") == GroupPresetPlan::None, "none");
    CHECK(spl_probe::groupPresetPlan("invariant") == GroupPresetPlan::Invariant, "the invariant's B");
    CHECK(spl_probe::groupPresetPlan("Invariant") == GroupPresetPlan::Unknown, "exactly");
    CHECK(spl_probe::groupPresetPlan("other") == GroupPresetPlan::Unknown, "anything else");

    CHECK(spl_probe::joinStarts({}) == "-", "no starts");
    CHECK(spl_probe::joinStarts({0, 2, 4, 6, 9}) == "0,2,4,6,9", "joined");
    CHECK(spl_probe::startsBelow({0, 2, 4, 6, 9, 11}, 9) == std::vector<size_t>({0, 2, 4, 6}), "below the gate's end");

    CHECK_EQ(spl_probe::kGroupFixtureGateEnd, 9, "split's 6 and next's 3");
    CHECK(spl_probe::groupFixtureGatePasses({0, 2, 4, 6, 9}, false), "off: split three ways, next its own, tagged as one");
    CHECK(spl_probe::groupFixtureGatePasses({0, 2, 4, 6, 9, 11, 13}, false), "off: tagged per artist is logged only");
    CHECK(!spl_probe::groupFixtureGatePasses({0, 6, 9}, false), "off: split as one fails");
    CHECK(!spl_probe::groupFixtureGatePasses({0, 2, 4, 9}, false), "off: next joined to split fails");
    CHECK(spl_probe::groupFixtureGatePasses({0, 6, 9}, true), "on: split one group, next at 6");
    CHECK(spl_probe::groupFixtureGatePasses({0, 6}, true), "on: tagged joined to next is logged only");
    CHECK(!spl_probe::groupFixtureGatePasses({0, 2, 4, 6, 9}, true), "on: still split fails");
    CHECK(!spl_probe::groupFixtureGatePasses({0, 9}, true), "on: next joined to split fails");
    CHECK(!spl_probe::groupFixtureGatePasses({}, true), "no starts fail");

    CHECK(spl_probe::groupFixtureSupported(15, 3), "15 items, three artists on split");
    CHECK(!spl_probe::groupFixtureSupported(14, 3), "an item short");
    CHECK(!spl_probe::groupFixtureSupported(15, 1), "the track PERFORMER not read as the artist");
    CHECK(!spl_probe::groupFixtureSupported(0, 0), "nothing loaded");

    CHECK(spl_probe::textHash("") == 0xcbf29ce484222325ULL, "FNV-1a's offset for nothing");
    CHECK(spl_probe::textHash("a") == 0xaf63dc4c8601ec8cULL, "FNV-1a 64 of a");
    CHECK(spl_probe::textHash("Artist A - Album") != spl_probe::textHash("Artist B - Album"), "texts apart");

    CHECK(spl_probe::sampledGroups(0).empty(), "no groups, none sampled");
    CHECK(spl_probe::sampledGroups(3) == std::vector<size_t>({0, 1, 2}), "few: all of them");
    CHECK_EQ(spl_probe::sampledGroups(200).size(), 200, "200: all");
    const std::vector<size_t> many = spl_probe::sampledGroups(5000);
    CHECK_EQ(many.size(), 200, "5,000: 200");
    CHECK(many.front() == 0 && many.back() == 4999, "the first and the last");
    bool rising = true;
    for (size_t i = 1; i < many.size(); i++) rising = rising && many[i] > many[i - 1];
    CHECK(rising, "each once, in order");
    const std::vector<size_t> just = spl_probe::sampledGroups(201);
    CHECK(just.size() == 200 && just.back() == 200, "201: 200 of them, the last included");
    CHECK(spl_probe::sampledGroups(10, 1) == std::vector<size_t>({0}), "one: the first");

    CHECK(spl_probe::invariantHeaderB() == std::string(spl_probe::kInvariantHeader) + " | %title%", "B names by A's header and the title");
}

// The sort trial's settle, its main-gap ticks and its menu text (p9-design P9-7).
void testSortTrial() {
    g_context = "sort settle";
    {
        SortSettle settle;
        CHECK(!settle.look(false, false, false, true), "one quiet look isn't enough");
        CHECK(!settle.look(false, false, false, true), "nor two");
        CHECK(settle.look(false, false, false, true), "three in a row");
    }
    struct Busy {
        const char *what;
        bool running, pending, out, settled;
    };
    const Busy busy[] = {
        {"the sort out", true, false, false, true},
        {"a note waiting", false, true, false, true},
        {"the panel's work out", false, false, true, true},
        {"the panel not settled", false, false, false, false},
    };
    for (const Busy &row : busy) {
        g_context = std::string("sort settle: ") + row.what;
        SortSettle settle;
        settle.look(false, false, false, true);
        settle.look(false, false, false, true);
        CHECK(!settle.look(row.running, row.pending, row.out, row.settled), "not settled");
        CHECK_EQ(settle.quietInARow, 0, "and the run starts over");
        CHECK(!settle.look(false, false, false, true), "one quiet look after it isn't enough");
    }

    g_context = "main gap ticks";
    {
        MainGapTicks gap;
        CHECK_EQ(gap.mostNs, 0, "nothing before a tick");
        gap.tick(1000);
        CHECK_EQ(gap.mostNs, 0, "one tick is no gap");
        gap.tick(2000);
        gap.tick(9000);
        gap.tick(10000);
        CHECK_EQ(gap.mostNs, 7000, "the longest gap between two ticks");
        gap.tick(10000);
        CHECK_EQ(gap.mostNs, 7000, "a tick at the same time changes nothing");
    }

    g_context = "sort menu text";
    CHECK(sortMenuText({}) == "none", "no item");
    CHECK(sortMenuText({{'A', true, true}, {'D', true, false}, {'U', true, false}}) == "A+*_D+_U+", "a live mark here");
    CHECK(sortMenuText({{'A', false, false}, {'D', false, false}}) == "A-_D-", "disabled");
}

// The shell trial's plan (P9-9, N7): each action takes only its own faults, and only the step faults exit.
void testShellTrialPlan() {
    g_context = "shell trial plan";
    struct Row {
        const char *action, *fault;
        bool fits, exits;
    };
    const Row rows[] = {
        {"switch", "", true, false},
        {"switch", "after_saved", true, true},
        {"switch", "after_state", true, true},
        {"switch", "after_layout", true, true},
        {"switch", "corrupt_saved", false, false},
        {"switch", "back_after_restore", false, true},
        {"back", "", true, false},
        {"back", "corrupt_saved", true, false},
        {"back", "back_after_edited_copy", true, true},
        {"back", "back_after_restore", true, true},
        {"back", "skip_restore", true, false},
        {"back", "after_layout", false, true},
        {"mode", "", true, false},
        {"mode", "after_saved", false, true},
        {"mode", "skip_restore", false, false},
        {"", "", false, false},
        {"restart", "", false, false},
        {"switch", "After_Saved", false, false},
        {"back", "crash", false, false},
    };
    for (const Row &row : rows) {
        g_context = std::string("shell trial plan: ") + row.action + " " + row.fault;
        CHECK(shellTrialPlanFits(row.action, row.fault) == row.fits, "fits");
        CHECK(shellTrialFaultExits(row.fault) == row.exits, "exits");
    }
}

// P9-10's Sandbox part: the cases the prefs trial lays Try JL Shell out in. Together they show every mode of the trial
// (LayoutChanged included), every note this page's own action can leave (RecordNotRemoved included), every button and
// every kind of line; each name fits a file name; a case without jl_shell shows the install gate; no text keeps a
// placeholder, and the way back by hand names the profile given. P9-L: one case gives the way back by hand that deletes
// UI-Layout.txt (no layout file before the switch) and one InShellEdited's note with UI-Layout.txt removed (N7).
void testPrefsShellCases() {
    using simplaylist::ShellCardButton;
    using simplaylist::ShellCardLineKind;
    using simplaylist::ShellCardNotice;
    using simplaylist::ShellTrialMode;
    using spl_probe::kPrefsShellCaseCount;
    using spl_probe::kPrefsShellCases;
    using spl_probe::prefsShellButtonName;
    using spl_probe::prefsShellButtonsText;
    using spl_probe::prefsShellCaseInputs;
    using spl_probe::prefsShellNoticeName;
    g_context = "prefs shell cases";
    const std::string profile = "~/Library/foobar2000-v2";
    const std::string date = "20 Nov 2026 at 08:00";
    const ShellTrialMode modes[] = {ShellTrialMode::Ready,         ShellTrialMode::AlreadyShell,  ShellTrialMode::InShell,
                                    ShellTrialMode::InShellEdited, ShellTrialMode::LayoutChanged, ShellTrialMode::OwnLayout,
                                    ShellTrialMode::BackupDamaged, ShellTrialMode::Error};
    const ShellCardNotice notices[] = {ShellCardNotice::SwitchedRestartFailed, ShellCardNotice::RestoredRestartFailed,
                                       ShellCardNotice::RecordNotRemoved};
    const ShellCardButton buttons[] = {ShellCardButton::Switch, ShellCardButton::Back, ShellCardButton::ShowSaved,
                                       ShellCardButton::ShowFolder, ShellCardButton::Restart};
    const ShellCardLineKind kinds[] = {ShellCardLineKind::Status, ShellCardLineKind::Note, ShellCardLineKind::Warning,
                                       ShellCardLineKind::Path};
    std::vector<std::string> names;
    std::vector<ShellTrialMode> modesSeen;
    std::vector<ShellCardNotice> noticesSeen;
    std::vector<ShellCardButton> buttonsSeen;
    std::vector<ShellCardLineKind> kindsSeen;
    bool gateWithRow = false;
    bool deletesLayout = false;
    bool layoutMissingNote = false;
    for (size_t i = 0; i < kPrefsShellCaseCount; i++) {
        const spl_probe::PrefsShellCase &shellCase = kPrefsShellCases[i];
        const std::string name = shellCase.name;
        g_context = "prefs shell case " + name;
        CHECK(!name.empty() && name.find_first_not_of("abcdefghijklmnopqrstuvwxyz_") == std::string::npos,
              "lower case and underscores");
        CHECK(std::find(names.begin(), names.end(), name) == names.end(), "named once");
        CHECK(name != "open" && name != "back", "not the names of the card as it opened and went back");
        names.push_back(name);
        CHECK(shellCase.resolves || shellCase.gate, "no jl_shell: the gate shows");
        CHECK(shellCase.resolves || std::string(shellCase.version).empty(), "no version without jl_shell");
        const simplaylist::ShellCardInputs inputs = prefsShellCaseInputs(shellCase, profile, date);
        CHECK(inputs.mode == shellCase.mode && inputs.notice == shellCase.notice &&
                  inputs.shellResolves == shellCase.resolves && inputs.shellVersion == shellCase.version,
              "the case's inputs");
        CHECK(inputs.profile == profile, "the profile given");
        CHECK(inputs.hasRecord == spl_probe::prefsShellModeHasRecord(shellCase.mode) &&
                  inputs.hasRecord == !inputs.switchedAt.empty(),
              "a mode from a record has one, as the files would give it: its time, and the (?) follows it (P9-L2)");
        CHECK((shellCase.mode == ShellTrialMode::Error) == !inputs.layoutReason.empty(), "a reason only for Error");
        CHECK((shellCase.notice == ShellCardNotice::RecordNotRemoved) == !inputs.noticeReason.empty(),
              "a reason only for RecordNotRemoved");
        const simplaylist::ShellCardRow row = simplaylist::shellCardRow(inputs);
        CHECK(!row.empty() || shellCase.gate, "the card shows something: a row or the gate");
        if (shellCase.gate && !row.empty()) gateWithRow = true;
        for (const simplaylist::ShellCardLine &line : row.lines) {
            CHECK(line.text.find('{') == std::string::npos && line.text.find('}') == std::string::npos, "no placeholder");
            if (line.kind == ShellCardLineKind::Path) CHECK(line.text.find(profile) != std::string::npos, "the profile");
            if (line.kind == ShellCardLineKind::Path && line.text == simplaylist::shellManualRestoreText(profile, false)) {
                deletesLayout = true;
            }
            if (line.text == simplaylist::prefs_text::kShellLayoutMissing) layoutMissingNote = true;
            if (std::find(kindsSeen.begin(), kindsSeen.end(), line.kind) == kindsSeen.end()) kindsSeen.push_back(line.kind);
        }
        if (shellCase.mode == ShellTrialMode::InShell && shellCase.notice == ShellCardNotice::None) {
            CHECK(row.lines.front().text.find(date) != std::string::npos, "InShell shows the record's time");
        }
        for (ShellCardButton button : row.buttons) {
            if (std::find(buttonsSeen.begin(), buttonsSeen.end(), button) == buttonsSeen.end()) buttonsSeen.push_back(button);
        }
        if (std::find(modesSeen.begin(), modesSeen.end(), shellCase.mode) == modesSeen.end()) modesSeen.push_back(shellCase.mode);
        if (shellCase.notice != ShellCardNotice::None &&
            std::find(noticesSeen.begin(), noticesSeen.end(), shellCase.notice) == noticesSeen.end()) {
            noticesSeen.push_back(shellCase.notice);
        }
    }
    g_context = "prefs shell cases";
    for (ShellTrialMode mode : modes) {
        CHECK(std::find(modesSeen.begin(), modesSeen.end(), mode) != modesSeen.end(), simplaylist::shellTrialModeName(mode));
    }
    for (ShellCardNotice notice : notices) {
        CHECK(std::find(noticesSeen.begin(), noticesSeen.end(), notice) != noticesSeen.end(), prefsShellNoticeName(notice));
    }
    for (ShellCardButton button : buttons) {
        CHECK(std::find(buttonsSeen.begin(), buttonsSeen.end(), button) != buttonsSeen.end(), prefsShellButtonName(button));
    }
    CHECK_EQ(kindsSeen.size(), sizeof(kinds) / sizeof(kinds[0]), "every kind of line");
    CHECK(gateWithRow, "a gate with a row under it");
    CHECK(deletesLayout, "the way back by hand that deletes UI-Layout.txt (P9-L)");
    CHECK(layoutMissingNote, "InShellEdited with UI-Layout.txt removed (N7, P9-L)");

    // The words: one each, and the buttons joined in order.
    std::vector<std::string> words;
    for (ShellCardNotice notice : notices) words.push_back(prefsShellNoticeName(notice));
    words.push_back(prefsShellNoticeName(ShellCardNotice::None));
    for (ShellCardButton button : buttons) words.push_back(prefsShellButtonName(button));
    std::vector<std::string> sorted = words;
    std::sort(sorted.begin(), sorted.end());
    CHECK(std::adjacent_find(sorted.begin(), sorted.end()) == sorted.end(), "no word twice");
    CHECK(prefsShellButtonsText({}) == "-", "no button");
    CHECK(prefsShellButtonsText({ShellCardButton::Back, ShellCardButton::ShowSaved}) == "back,show_saved", "in order");
    CHECK(prefsShellButtonsText({ShellCardButton::Switch, ShellCardButton::Back, ShellCardButton::ShowSaved}) ==
              "switch,back,show_saved",
          "LayoutChanged's three");
}

// P9-L: prefs_dep's hashes. A value or a size that changes while the count stays changes the hash; a name, a path or a
// kind too; the order the store or the folder lists them in doesn't; an empty domain and an empty folder have one each.
void testPrefsDepHashes() {
    using spl_probe::PrefsDepEntry;
    using spl_probe::PrefsDepValue;
    using spl_probe::prefsDepEntriesHash;
    using spl_probe::prefsDepValuesHash;
    g_context = "prefs_dep hashes";
    const std::vector<PrefsDepValue> values = {{"jl.dependency.resume", "s12:foo_jl_shell;i0"}, {"jl.dependency.x", "s-;i7"}};
    const std::string hash = prefsDepValuesHash(values);
    CHECK(hash.size() == 16 && hash.find_first_not_of("0123456789abcdef") == std::string::npos, "16 hex digits");
    CHECK(prefsDepValuesHash({values[1], values[0]}) == hash, "the store's order doesn't matter");
    std::vector<PrefsDepValue> changed = values;
    changed[0].value = "s12:foo_jl_shelk;i0";
    CHECK(prefsDepValuesHash(changed) != hash, "one value changed, the count the same: another hash");
    changed = values;
    changed[1].name = "jl.dependency.y";
    CHECK(prefsDepValuesHash(changed) != hash, "a name changed: another hash");
    CHECK(prefsDepValuesHash({{"ab", "c"}}) != prefsDepValuesHash({{"a", "bc"}}), "a name and its value kept apart");
    CHECK(prefsDepValuesHash({}) == prefsDepValuesHash({}) && prefsDepValuesHash({}) != hash, "an empty domain");

    const std::vector<PrefsDepEntry> entries = {{"lock", 'f', 0}, {"stage", 'd', 0}, {"stage/a.zip", 'f', 4096}};
    const std::string folder = prefsDepEntriesHash(entries);
    CHECK(folder.size() == 16, "16 hex digits");
    CHECK(prefsDepEntriesHash({entries[2], entries[0], entries[1]}) == folder, "the folder's order doesn't matter");
    std::vector<PrefsDepEntry> grown = entries;
    grown[2].size = 8192;
    CHECK(prefsDepEntriesHash(grown) != folder, "a file's size changed, the entries the same: another hash");
    std::vector<PrefsDepEntry> renamed = entries;
    renamed[2].path = "stage/b.zip";
    CHECK(prefsDepEntriesHash(renamed) != folder, "an entry renamed: another hash");
    std::vector<PrefsDepEntry> relinked = entries;
    relinked[0].kind = 'l';
    CHECK(prefsDepEntriesHash(relinked) != folder, "a file become a link: another hash");
    CHECK(prefsDepEntriesHash({}) != folder, "an empty folder");
}

// The fields trial (P9S-F): which rows a round changes, which it watches, its values, the header that shows one, and how
// the main thread's pieces add up.
void testFieldsTrial() {
    using spl_probe::FieldsLayout;
    using spl_probe::FieldsMainTally;
    using spl_probe::FieldsRereads;
    g_context = "fields trial";
    CHECK(spl_probe::fieldsLayoutNamed("contiguous") == FieldsLayout::Contiguous, "contiguous");
    CHECK(spl_probe::fieldsLayoutNamed("scattered") == FieldsLayout::Scattered, "scattered");
    CHECK(spl_probe::fieldsLayoutNamed("all") == FieldsLayout::All, "all");
    CHECK(!spl_probe::fieldsLayoutNamed("Scattered").has_value(), "exactly");
    CHECK(std::string(spl_probe::fieldsLayoutName(FieldsLayout::Scattered)) == "scattered", "named back");

    using Rows = std::vector<size_t>;
    CHECK(spl_probe::fieldsRoundRows(10, 3, FieldsLayout::Contiguous, 4, 0) == Rows({4, 5, 6}), "contiguous from the top row");
    CHECK(spl_probe::fieldsRoundRows(10, 3, FieldsLayout::Contiguous, 9, 0) == Rows({7, 8, 9}), "near the end: the last k");
    CHECK(spl_probe::fieldsRoundRows(10, 1, FieldsLayout::Contiguous, 0, 0) == Rows({0}), "one row");
    CHECK(spl_probe::fieldsRoundRows(10, 4, FieldsLayout::Scattered, 0, 0) == Rows({0, 2, 5, 7}), "spread evenly");
    CHECK(spl_probe::fieldsRoundRows(10, 4, FieldsLayout::Scattered, 0, 1) == Rows({1, 3, 6, 8}), "moved on by the offset");
    CHECK(spl_probe::fieldsRoundRows(10, 4, FieldsLayout::Scattered, 0, 3) == Rows({1, 3, 6, 8}), "modulo the gap");
    CHECK(spl_probe::fieldsRoundRows(4, 2, FieldsLayout::All, 3, 1) == Rows({0, 1, 2, 3}), "all: every row, k aside");
    CHECK(spl_probe::fieldsRoundRows(4, 9, FieldsLayout::Scattered, 0, 0) == Rows({0, 1, 2, 3}), "k past the count: every row");
    CHECK(spl_probe::fieldsRoundRows(0, 3, FieldsLayout::Contiguous, 0, 0).empty(), "an empty list");
    CHECK(spl_probe::fieldsRoundRows(10, 0, FieldsLayout::Scattered, 0, 0).empty(), "k 0");
    for (size_t k : {1u, 50u, 100u, 256u, 257u, 2000u, 9999u}) {
        for (size_t offset : {0u, 7u, 63u, 70u}) {
            const Rows rows = spl_probe::fieldsRoundRows(10000, k, FieldsLayout::Scattered, 0, offset);
            bool ascending = rows.size() == k;
            for (size_t i = 1; i < rows.size(); i++) ascending = ascending && rows[i] > rows[i - 1];
            CHECK(ascending && rows.back() < 10000, ("10k scattered: k rows, ascending, in the list, k=" + std::to_string(k)).c_str());
        }
        const Rows rows = spl_probe::fieldsRoundRows(10000, k, FieldsLayout::Contiguous, 9990, 0);
        const size_t first = std::min<size_t>(9990, 10000 - k);
        CHECK(rows.size() == k && rows.front() == first && rows.back() == first + k - 1,
              ("10k contiguous near the end, k=" + std::to_string(k)).c_str());
    }
    const Rows spread = spl_probe::fieldsRoundRows(10000, 2000, FieldsLayout::Scattered, 0, 0);
    CHECK(spread.front() == 0 && spread[1] == 5 && spread.back() == 9995, "2000 of 10k: every fifth row");

    CHECK(spl_probe::fieldsWatchedRows({3, 4, 5}) == Rows({3, 4, 5}), "a few: all watched");
    const Rows many = spl_probe::fieldsRoundRows(10000, 2000, FieldsLayout::Scattered, 0, 0);
    const Rows watched = spl_probe::fieldsWatchedRows(many);
    CHECK_EQ(watched.size(), spl_probe::kFieldsWatchedRows, "many: kFieldsWatchedRows of them");
    CHECK(watched.front() == many.front() && watched.back() == many.back(), "the first and the last among them");
    CHECK(spl_probe::fieldsWatchedRows({}).empty(), "none");

    CHECK(spl_probe::fieldsToken("fr", 3) == "fr03", "two digits");
    CHECK(spl_probe::fieldsToken("fs", 10) == "fs10", "ten");
    CHECK(spl_probe::fieldsHeaderShows("Artist - Album fr03", "fr03"), "at the end, after a space");
    CHECK(!spl_probe::fieldsHeaderShows("Artist - Album fr02", "fr03"), "another round's");
    CHECK(!spl_probe::fieldsHeaderShows("Artist - Album", "fr03"), "none");
    CHECK(!spl_probe::fieldsHeaderShows("Artist - Albumfr03", "fr03"), "with no space before it");
    CHECK(!spl_probe::fieldsHeaderShows("Artist - Album fr03 x", "fr03"), "not at the end");
    CHECK(!spl_probe::fieldsHeaderShows("fr03", "fr03"), "the token alone has no space before it");
    CHECK(spl_probe::fieldsHeaderShows(" fr03", "fr03"), "no album text: the field alone");
    CHECK(!spl_probe::fieldsHeaderShows("x", ""), "no token");

    CHECK_EQ(spl_probe::fieldsCoveredNs({}), 0, "nothing covered");
    CHECK_EQ(spl_probe::fieldsCoveredNs({{10, 20}, {30, 35}}), 15, "apart: added");
    CHECK_EQ(spl_probe::fieldsCoveredNs({{10, 40}, {15, 20}}), 30, "nested: once");
    CHECK_EQ(spl_probe::fieldsCoveredNs({{30, 50}, {10, 40}}), 40, "overlapping, out of order: once");
    CHECK_EQ(spl_probe::fieldsCoveredNs({{10, 20}, {20, 30}}), 20, "touching");

    FieldsMainTally tally;
    tally.begin(spl_probe::fields_callback, 100);
    tally.end(spl_probe::fields_callback, 150);
    tally.begin(spl_probe::fields_find_hop, 400);
    tally.begin(spl_probe::fields_inline, 410);
    tally.end(spl_probe::fields_inline, 450);
    tally.end(spl_probe::fields_find_hop, 500);
    tally.end(spl_probe::fields_land, 900);  // an end with no begin: left out
    tally.begin(spl_probe::fields_flush, 950);  // a begin with no end: left out
    CHECK_EQ(tally.sums[spl_probe::fields_callback], 50, "the callback");
    CHECK_EQ(tally.sums[spl_probe::fields_find_hop], 100, "the lookup's answer");
    CHECK_EQ(tally.sums[spl_probe::fields_inline], 40, "the inline span inside it");
    CHECK_EQ(tally.counts[spl_probe::fields_land], 0, "an end with no begin");
    CHECK_EQ(tally.counts[spl_probe::fields_flush], 0, "a begin with no end");
    CHECK_EQ(tally.coveredNs(), 150, "covered: the callback and the answer, the span inside it once");
    tally.begin(spl_probe::fields_rebuild, 600);
    tally.end(spl_probe::fields_rebuild, 590);
    CHECK_EQ(tally.counts[spl_probe::fields_rebuild], 0, "an end before its begin");

    FieldsRereads seen;
    CHECK(spl_probe::fieldsRereadText(seen) == "none", "nothing read again");
    seen.inlineSpans = 1;
    CHECK(spl_probe::fieldsRereadText(seen) == "inline", "inline");
    seen.bgSpans = 2;
    CHECK(spl_probe::fieldsRereadText(seen) == "inline+bg", "inline and off main");
    FieldsRereads opened;
    opened.opens = 1;
    CHECK(spl_probe::fieldsRereadText(opened) == "open", "an open with no window: a hit");
    opened.windows = 1;
    opened.validations = 1;
    CHECK(spl_probe::fieldsRereadText(opened) == "window+validation", "an open's window is the window");

    CHECK(std::string(spl_probe::fieldsFreshnessName(1)) == "clean", "clean");
    CHECK(std::string(spl_probe::fieldsFreshnessName(4)) == "epoch", "put at another epoch");
    CHECK(std::string(spl_probe::fieldsFreshnessName(-1)) == "-", "none seen");
    CHECK(std::string(spl_probe::fieldsCompletionName(3)) == "validate", "validated");
    CHECK(std::string(spl_probe::fieldsCompletionName(7)) == "clean", "a clean hit");
    CHECK(std::string(spl_probe::fieldsCompletionName(0)) == "-", "none seen");
    CHECK(std::string(spl_probe::kFieldsHeader).find(std::string("%") + spl_probe::kFieldsFieldName + "%") != std::string::npos,
          "the header names the field");
}

// The search trial (U1-0): the picks, what it types, the word for the bare-word check, the hash, the narrowing rule and the
// quoting check's queries.
void testSearchTrial() {
    using spl_probe::SearchQuoteRule;
    using Picks = std::vector<size_t>;
    g_context = "search trial";
    CHECK(spl_probe::searchPicks(0, 3, 1).empty(), "an empty list: no picks");
    CHECK(spl_probe::searchPicks(10, 0, 1).empty(), "k 0: no picks");
    CHECK(spl_probe::searchPicks(3, 5, 1) == Picks({0, 1, 2}), "k past the count: every index in order");
    const Picks picks = spl_probe::searchPicks(10000, 12, spl_probe::kSearchSeed);
    CHECK_EQ(picks.size(), 12, "k picks");
    CHECK(picks == spl_probe::searchPicks(10000, 12, spl_probe::kSearchSeed), "the same seed: the same picks");
    CHECK(picks != spl_probe::searchPicks(10000, 12, spl_probe::kSearchSeed + 1), "another seed: other picks");
    bool distinct = true;
    bool below = true;
    for (size_t i = 0; i < picks.size(); i++) {
        below = below && picks[i] < 10000;
        for (size_t j = i + 1; j < picks.size(); j++) distinct = distinct && picks[i] != picks[j];
    }
    CHECK(distinct, "each index once");
    CHECK(below, "each below the count");
    CHECK_EQ(spl_probe::searchPicks(5, 4, 0).size(), 4, "a seed of 0 still picks");
    CHECK(spl_probe::searchNextRandom(1) != 0 && spl_probe::searchNextRandom(1) != 1, "xorshift moves on");

    using Prefixes = std::vector<std::string>;
    CHECK(spl_probe::searchPrefixes("Abc", 12) == Prefixes({"A", "Ab", "Abc"}), "each prefix");
    CHECK(spl_probe::searchPrefixes("  The Wall \t", 12) == Prefixes({"T", "Th", "The", "The ", "The W", "The Wa", "The Wal", "The Wall"}),
          "trimmed at both ends, a space inside typed");
    CHECK_EQ(spl_probe::searchPrefixes("abcdefghijklmnop", 12).size(), 12, "at most max");
    CHECK(spl_probe::searchPrefixes("abcdefghijklmnop", 12).back() == "abcdefghijkl", "the last is max long");
    CHECK(spl_probe::searchPrefixes("\xC3\xA9t\xC3\xA9", 12) == Prefixes({"\xC3\xA9", "\xC3\xA9t", "\xC3\xA9t\xC3\xA9"}),
          "a prefix ends where a code point does");
    CHECK(spl_probe::searchPrefixes("\xE6\x97\xA5\xE6\x9C\xAC", 1) == Prefixes({"\xE6\x97\xA5"}), "three-byte code points");
    CHECK(spl_probe::searchPrefixes("   ", 12).empty(), "white space alone: nothing to type");
    CHECK(spl_probe::searchPrefixes("", 12).empty(), "empty");
    CHECK_EQ(spl_probe::searchTextLength("\xC3\xA9t\xC3\xA9"), 3, "length in code points");
    CHECK_EQ(spl_probe::searchTextLength(""), 0, "empty: 0");

    CHECK(spl_probe::searchFirstWord("The Wall", 12) == "The", "the first word");
    CHECK(spl_probe::searchFirstWord("  \"(Live)\" set", 12) == "Live", "no quote, parenthesis or space");
    CHECK(spl_probe::searchFirstWord("Supercalifragilistic", 5) == "Super", "cut to max");
    CHECK(spl_probe::searchFirstWord("Bj\xC3\xB6rk", 12) == "Bj\xC3\xB6rk", "a word in any script stays whole");
    CHECK(spl_probe::searchFirstWord("\xC3\xA9\xC3\xA9\xC3\xA9", 2) == "\xC3\xA9\xC3\xA9", "cut where a code point ends");
    CHECK(spl_probe::searchFirstWord("100% pure", 12) == "100", "a percent sign ends it");
    CHECK(spl_probe::searchFirstWord("--- !", 12).empty(), "no word");
    CHECK(spl_probe::searchFieldsQuery("wall") == "\"%artist% %album% %title%\" HAS wall", "the fields form");

    CHECK(spl_probe::searchIsQueryKeyword("All") && spl_probe::searchIsQueryKeyword("not") &&
              spl_probe::searchIsQueryKeyword("HAS"),
          "keywords, case aside");
    CHECK(!spl_probe::searchIsQueryKeyword("Alles") && !spl_probe::searchIsQueryKeyword("Al") &&
              !spl_probe::searchIsQueryKeyword(""),
          "a word that only starts like one isn't");
    CHECK(spl_probe::searchPickUsable("Coltrane"), "a pick");
    CHECK(!spl_probe::searchPickUsable("All Things Must Pass"), "a first word that is a keyword: no pick");
    CHECK(!spl_probe::searchPickUsable("  "), "nothing to type: no pick");
    CHECK(spl_probe::searchPickUsable("Allman Brothers"), "a keyword's prefix is fine");
    CHECK(spl_probe::searchNarrowFirst("app") && !spl_probe::searchNarrowFirst("os") && !spl_probe::searchNarrowFirst("-"),
          "the app-cold launch types the narrowing pass first");
    CHECK(spl_probe::searchMedian({3.0, 1.0, 2.0}) == 2.0, "the median of three");
    CHECK(spl_probe::searchMedian({4.0, 1.0}) == 2.5, "of two");
    CHECK(spl_probe::searchMedian({}) == 0.0, "of none");

    // The sliced build's slices, and its p95 as the report reads one.
    CHECK(spl_probe::kSearchSliceChunk == 4096, "a slice is 4096 tracks");
    CHECK(spl_probe::searchSliceCount(0, 4096) == 0, "no tracks, no slice");
    CHECK(spl_probe::searchSliceCount(1, 4096) == 1, "one track, one slice");
    CHECK(spl_probe::searchSliceCount(4096, 4096) == 1, "a full slice");
    CHECK(spl_probe::searchSliceCount(4097, 4096) == 2, "one over, a short second slice");
    CHECK(spl_probe::searchSliceCount(80231, 4096) == 20, "the sandbox's union, 20 slices");
    CHECK(spl_probe::searchSliceCount(5, 0) == 0, "a slice of none takes none");
    CHECK(spl_probe::searchNearestRank({}, 0.95) == 0.0, "nearest rank of none");
    CHECK(spl_probe::searchNearestRank({7.0}, 0.95) == 7.0, "of one");
    {
        std::vector<double> twenty;
        for (int i = 20; i >= 1; i--) twenty.push_back((double)i);
        CHECK(spl_probe::searchNearestRank(twenty, 0.95) == 19.0, "p95 of 1..20 is the 19th");
        CHECK(spl_probe::searchNearestRank(twenty, 0.5) == 10.0, "p50 of 1..20 is the 10th");
        CHECK(spl_probe::searchNearestRank(twenty, 1.0) == 20.0, "p100 is the max");
        CHECK(spl_probe::searchNearestRank(twenty, 0.0) == 1.0, "p0 is the min");
    }
    CHECK(spl_probe::searchNearestRank({1.0, 2.0, 3.0, 40.0}, 0.95) == 40.0, "p95 of four is the largest");

    CHECK(spl_probe::searchNarrows("ab", "abc"), "more typed: narrows");
    CHECK(!spl_probe::searchNarrows("ab", "ab"), "the same text: no");
    CHECK(!spl_probe::searchNarrows("ab", "ac"), "another text: no");
    CHECK(!spl_probe::searchNarrows("abc", "ab"), "shorter: no");
    CHECK(!spl_probe::searchNarrows("", "a"), "nothing before: no");

    CHECK(spl_probe::searchQuoteValue(SearchQuoteRule::Doubled, "a \"b\"") == "\"a \"\"b\"\"\"", "doubled");
    CHECK(spl_probe::searchQuoteValue(SearchQuoteRule::Backslash, "a \"b\" \\") == "\"a \\\"b\\\" \\\\\"", "backslash, a backslash too");
    CHECK(spl_probe::searchQuoteValue(SearchQuoteRule::Bare, "a \"b\"") == "\"a \"b\"\"", "bare: left as it is");
    CHECK(spl_probe::searchQuoteValue(SearchQuoteRule::Doubled, "") == "\"\"", "empty");
    CHECK(spl_probe::searchAlbumQuery(SearchQuoteRule::Doubled, "x AND \"y\"", "z") ==
              "%album artist% IS \"x AND \"\"y\"\"\" AND %album% IS \"z\"",
          "the album query");
    CHECK(std::string(spl_probe::searchQuoteRuleName(SearchQuoteRule::Backslash)) == "backslash", "named");
    CHECK(std::string(spl_probe::kSearchQuoteAlbumArtist).find(" AND ") != std::string::npos &&
              std::string(spl_probe::kSearchQuoteAlbumArtist).find('"') != std::string::npos &&
              std::string(spl_probe::kSearchQuoteAlbum).find(" AND ") != std::string::npos &&
              std::string(spl_probe::kSearchQuoteAlbum).find('"') != std::string::npos,
          "the check's values hold an AND and a quote");
    CHECK(std::string(spl_probe::kSearchTagBefore) != spl_probe::kSearchTagAfter, "the edit changes the title");
    CHECK(std::string(spl_probe::kSearchQuotePlain).find_first_of("\"\\") == std::string::npos &&
              std::string(spl_probe::kSearchQuotePlain).find(" AND ") == std::string::npos,
          "the control's album needs no escaping");
    CHECK(spl_probe::searchFirstWord(spl_probe::kSearchQuotePlain, 64) == spl_probe::kSearchQuotePlain,
          "the controls' album is one word");
    CHECK(spl_probe::searchAlbumQuery(spl_probe::SearchQuoteRule::Unquoted, spl_probe::kSearchQuotePlain,
                                      spl_probe::kSearchQuotePlain) ==
              "%album artist% IS zqsplprobeplain AND %album% IS zqsplprobeplain",
          "the unquoted control's query");
    CHECK(spl_probe::searchAlbumQuery(spl_probe::SearchQuoteRule::Bare, spl_probe::kSearchQuotePlain,
                                      spl_probe::kSearchQuotePlain) ==
              "%album artist% IS \"zqsplprobeplain\" AND %album% IS \"zqsplprobeplain\"",
          "the quoted control's query");
    CHECK(std::string(spl_probe::searchQuoteRuleName(SearchQuoteRule::Unquoted)) == "unquoted", "the controls' rule named");
    CHECK_EQ(spl_probe::searchAbortDelayMs(0), 1, "the first abort after 1 ms");
    CHECK_EQ(spl_probe::searchAbortDelayMs(4), 5, "up to 5");
    CHECK_EQ(spl_probe::searchAbortDelayMs(5), 1, "and round again");
}

// The search_flow trial (U2-1): the strip's settled track count, and the Shows' candidates by hits.
void testSearchFlow() {
    g_context = "search_flow";
    const std::string dash = " \xe2\x80\x94 ";
    const std::string mark = " \xe2\x86\xb5";
    const struct {
        std::string line;
        long want;  // -1 for none
        const char *what;
    } lines[] = {
        {"Local" + dash + "1,204 tracks", 1204, "grouped digits"},
        {"Local" + dash + "1,204 tracks" + mark, 1204, "with the Return mark"},
        {"Local" + dash + "1 track", 1, "one track"},
        {"Local" + dash + "12 tracks, 3 albums", 12, "tracks first, then albums"},
        {"Local" + dash + "no matches", 0, "no matches"},
        {"Local" + dash + "no matches" + mark, 0, "no matches, marked"},
        {"Local" + dash + "searching\xe2\x80\xa6", -1, "searching"},
        {"Local" + dash + "10+ tracks", -1, "rows at the limit, no total"},
        {"Local" + dash + "3 albums", -1, "albums alone"},
        {"Local" + dash + ",12 tracks", -1, "a comma first"},
        {"TIDAL" + dash + "12 tracks", -1, "another source's line"},
        {"Local - 12 tracks", -1, "a hyphen, not the dash"},
        {"", -1, "empty"},
    };
    for (const auto &row : lines) {
        const std::optional<size_t> got = spl_probe::flowStripCount(row.line, "Local");
        CHECK(row.want < 0 ? !got.has_value() : (got.has_value() && *got == (size_t)row.want), row.what);
    }
    // U3-1 P2: every kind's count and its "+".
    const auto counts = [](const std::string &line) {
        const std::optional<spl_probe::FlowCounts> got = spl_probe::flowStripCounts(line, "Local");
        if (!got) return std::string("none");
        const auto one = [](size_t n, bool plus) { return std::to_string(n) + (plus ? "+" : ""); };
        return one(got->tracks, got->tracksPlus) + "/" + one(got->albums, got->albumsPlus) + "/" +
               one(got->artists, got->artistsPlus);
    };
    CHECK(counts("Local" + dash + "1,204 tracks, 12 albums, 7+ artists" + mark) == std::string("1204/12/7+"),
          "the plan's example");
    CHECK(counts("Local" + dash + "2,400 tracks, 10+ albums, 1+ artists") == std::string("2400/10+/1+"),
          "both past the window");
    CHECK(counts("Local" + dash + "1 track, 1 album, 1 artist") == std::string("1/1/1"), "singular");
    CHECK(counts("Local" + dash + "40 tracks") == std::string("40/0/0"), "tracks alone: no albums or artists");
    CHECK(counts("Local" + dash + "40 tracks, 2 playlists, 3 albums") == std::string("40/3/0"),
          "another kind read and skipped");
    CHECK(counts("Local" + dash + "10+ tracks") == std::string("10+/0/0"), "tracks' rows at the limit");
    CHECK(counts("Local" + dash + "no matches" + mark) == std::string("0/0/0"), "no matches");
    CHECK(counts("Local" + dash + "searching\xe2\x80\xa6") == std::string("none"), "searching");
    CHECK(counts("Local" + dash + "40 tracks, 3 widgets") == std::string("none"), "an unknown noun");
    CHECK(counts("Local" + dash + "40 tracks,3 albums") == std::string("none"), "no space after the comma");
    CHECK(counts("Local" + dash + "40tracks") == std::string("none"), "no space before the noun");
    CHECK(counts("TIDAL" + dash + "40 tracks") == std::string("none"), "another source's line");
    CHECK(counts("") == std::string("none"), "empty");
    CHECK(spl_probe::flowStripCount("Local" + dash + "1,204 tracks, 12 albums, 7+ artists", "Local") == 1204,
          "flowStripCount keeps its contract on the new line");
    CHECK_EQ(spl_probe::kFlowGroupWindow, 2000, "Local's window");
    const std::vector<size_t> hits = {0, 9000, 12000, 10500, 52000, 80000, 10500};
    CHECK(spl_probe::flowNearest(hits, 10000) == 3, "nearest 10k: the first of equals");
    CHECK(spl_probe::flowNearest(hits, 10000, {3}) == 6, "the second, skipping the first");
    CHECK(spl_probe::flowNearest(hits, 10000, {3, 6}) == 1, "then the one below");
    CHECK(spl_probe::flowNearest(hits, 50000) == 4, "nearest 50k");
    CHECK(spl_probe::flowNearest({0, 0}, 10) == SIZE_MAX, "none with hits");
    CHECK(spl_probe::flowNearest({}, 10) == SIZE_MAX, "no candidates");
    CHECK(spl_probe::flowLargest(hits) == 5, "the largest");
    CHECK(spl_probe::flowLargest({0}) == SIZE_MAX, "the largest of none");
    CHECK(spl_probe::kFlowWarmShows < spl_probe::kFlowPairShows, "warm Shows leave some to time");

    g_context = "search_flow: the Instant launch's texts";
    const spl_probe::FlowInstantPicks picks = spl_probe::flowInstantPicks({0, 9000, 28000, 10500, 52000, 80000, 3000}, 30000);
    CHECK(picks.near == 2 && picks.over == 4, "the most under the ceiling, the fewest over it");
    CHECK(picks.fill == 3 && picks.other == 1, "the two nearest 10k of the rest");
    CHECK(spl_probe::flowInstantPicks({30000, 30001}, 30000).near == 0, "at the ceiling is under it");
    const spl_probe::FlowInstantPicks few = spl_probe::flowInstantPicks({40000, 500}, 30000);
    CHECK(few.near == 1 && few.over == 0 && few.fill == SIZE_MAX && few.other == SIZE_MAX, "too few: none");
    const spl_probe::FlowInstantPicks none = spl_probe::flowInstantPicks({0, 0}, 30000);
    CHECK(none.near == SIZE_MAX && none.over == SIZE_MAX && none.fill == SIZE_MAX, "no hits: none");
}

// The stream launch's rule (U3-2 P3): Local with two rows, then A (tracks 2 slots) and C (1 slot), 22 points a line.
namespace stream_test {
using spl_probe::StreamLine;
using spl_probe::StreamRow;
using spl_probe::StreamState;

struct Lines {
    std::vector<StreamRow> rows;
    double top = 500;
    void add(StreamLine line, size_t source, int section, uint32_t slot, StreamState state, const std::string &id) {
        StreamRow row;
        row.line = line;
        row.source = source;
        row.section = section;
        row.slot = slot;
        row.state = state;
        row.id = id;
        row.top = top;
        row.height = 22;
        rows.push_back(row);
        top -= 22;
    }
    void header(size_t source) { add(StreamLine::Header, source, 0, 0, StreamState::Filled, ""); }
    void row(size_t source, uint32_t slot, StreamState state, const std::string &id = "") {
        add(StreamLine::Row, source, 1, slot, state, id);
    }
    void showAll(size_t source, StreamState state) { add(StreamLine::ShowAll, source, 0, 0, state, ""); }
};

// a0, a1: A's slots, nullopt for one not drawn; c0: C's.
std::vector<StreamRow> lines(std::optional<StreamState> a0, std::optional<StreamState> a1, StreamState c0,
                             const std::string &a0Id = "a0", double top = 500) {
    Lines out;
    out.top = top;
    out.header(0);
    out.row(0, 0, StreamState::Filled, "l0");
    out.showAll(0, StreamState::Filled);
    out.header(1);
    if (a0) out.row(1, 0, *a0, a0Id);
    if (a1) out.row(1, 1, *a1, "a1");
    out.header(2);
    out.row(2, 0, c0, "c0");
    return out.rows;
}
}  // namespace stream_test

static void testStreamFrames() {
    using namespace stream_test;
    using spl_probe::StreamCause;
    using spl_probe::StreamFrames;
    constexpr StreamState F = StreamState::Filled, P = StreamState::Placeholder, S = StreamState::Stale, B = StreamState::Blank;
    StreamFrames frames;

    frames.begin();
    frames.refreshed("ab", true, lines(P, P, P));
    frames.refreshed("ab", true, lines(F, P, P));
    frames.refreshed("ab", true, lines(F, F, F));
    frames.refreshed("ab", true, lines(F, F, F));
    CHECK(frames.counts().refreshes == 4, "every refresh shown counts");
    CHECK(frames.counts().filled == 4, "a row counts once a text: Local's, A's two, C's");
    CHECK(frames.counts().showAlls == 1, "and Show all");
    CHECK(frames.counts().moved == 0 && frames.counts().idChanged == 0 && frames.counts().gone == 0, "slots filled in place move nothing");
    CHECK(frames.counts().placeholdersMoved == 0 && frames.counts().staleMoved == 0, "nor anything soft");

    // A filled row that moved: C's, as A collapsed under it.
    frames.begin();
    frames.refreshed("ab", true, lines(F, P, F));
    frames.refreshed("ab", true, lines(F, std::nullopt, F));
    CHECK(frames.counts().moved == 1, "a filled row a collapse moves fails the promise");
    CHECK(frames.counts().first.any && frames.counts().first.source == 2 && frames.counts().first.slot == 0 &&
              frames.counts().first.from - frames.counts().first.to == -22,
          "and the first is named with where it was and is");
    CHECK(frames.counts().sourceMoved == 0, "a collapse isn't a source that turned ready");

    // The same collapse with C's row not filled yet: soft, its cause named.
    frames.begin();
    frames.refreshed("ab", true, lines(F, P, P));
    frames.refreshed("ab", true, lines(F, std::nullopt, P));
    CHECK(frames.counts().moved == 0 && frames.counts().placeholdersMoved == 1, "a placeholder that moves is reported");
    CHECK(frames.counts().softCauses[(size_t)StreamCause::Collapse] == 1 && frames.counts().collapsedBy.at(1) == 1,
          "with its cause and whose it was");
    frames.begin();
    frames.refreshed("ab", true, lines(F, P, S));
    frames.refreshed("ab", true, lines(F, std::nullopt, F));
    CHECK(frames.counts().staleMoved == 1 && frames.counts().moved == 0, "a stale row filled a line up was a stale row that moved");

    // Show all with its count: its own source's collapse moves it up, as S40's layout has it; another's may not.
    const auto withShowAll = [](bool aSlot, bool cSlot) {
        Lines out;
        out.header(1);
        out.row(1, 0, F, "a0");
        if (aSlot) out.row(1, 1, P);
        out.header(2);
        out.row(2, 0, F, "c0");
        if (cSlot) out.row(2, 1, P);
        out.showAll(2, F);
        return out.rows;
    };
    frames.begin();
    frames.refreshed("ab", true, withShowAll(true, true));
    frames.refreshed("ab", true, withShowAll(true, false));
    CHECK(frames.counts().moved == 0 && frames.counts().showAllMoved == 1, "its own source's end moves a Show all, reported");
    frames.refreshed("ab", true, withShowAll(false, false));
    CHECK(frames.counts().moved == 2 && frames.counts().showAllMoved == 1, "another source's is judged, the row's and Show all's");

    // The whole list moved: the strip grew a line, so every filled row did, though no line of the list changed.
    frames.begin();
    frames.refreshed("ab", true, lines(F, P, F));
    frames.refreshed("ab", true, lines(F, P, F, "a0", 478));
    CHECK(frames.counts().moved == 4 && frames.counts().placeholdersMoved == 1, "window coordinates: a strip that grows moves the rows");
    CHECK(frames.counts().softCauses[(size_t)StreamCause::Other] == 1, "a cause that is no source's");

    // Another row in a filled row's place, and one no longer filled.
    frames.begin();
    frames.refreshed("ab", true, lines(F, P, P));
    frames.refreshed("ab", true, lines(F, P, P, "other"));
    CHECK(frames.counts().idChanged == 1 && frames.counts().moved == 0, "another row in its place");
    frames.begin();
    frames.refreshed("ab", true, lines(F, F, P));
    frames.refreshed("ab", true, lines(F, B, P));
    CHECK(frames.counts().idChanged == 1, "a filled row blanked");
    frames.begin();
    frames.refreshed("ab", true, lines(F, F, P));
    frames.refreshed("ab", true, lines(F, std::nullopt, P));
    CHECK(frames.counts().gone == 1, "a filled row taken out");

    // A new text: nothing of the old one's is compared.
    frames.begin();
    frames.refreshed("ab", true, lines(F, F, F));
    frames.refreshed("abc", true, lines(S, std::nullopt, S, "a0", 478));
    CHECK(frames.counts().moved == 0 && frames.counts().staleMoved == 0 && frames.counts().gone == 0, "a new text starts anew");
    CHECK(frames.counts().filled == 5, "and counts its own rows");

    // Not shown: nothing to see.
    frames.begin();
    frames.refreshed("ab", true, lines(F, F, F));
    frames.refreshed("ab", false, lines(F, F, F, "a0", 400));
    CHECK(frames.counts().refreshes == 1 && frames.counts().moved == 0, "results that don't show are not judged");

    // A Return: A's rows appear over C's, which move down; reported alone, then judged again from where they are.
    frames.begin();
    frames.refreshed("ab", true, lines(std::nullopt, std::nullopt, F));
    frames.setReturn(true);
    frames.refreshed("ab", true, lines(P, P, F));
    frames.setReturn(false);
    frames.refreshed("ab", true, lines(F, P, F));
    CHECK(frames.counts().moved == 0 && frames.counts().returnMoved == 1, "what moves at a Return is reported");
    CHECK(frames.counts().returnMost == 44, "and how far");
    frames.refreshed("ab", true, lines(F, std::nullopt, F));
    CHECK(frames.counts().moved == 1, "and judged again after it");

    // The same with no Return: a source that turned ready.
    frames.begin();
    frames.refreshed("ab", true, lines(std::nullopt, std::nullopt, F));
    frames.refreshed("ab", true, lines(P, P, F));
    CHECK(frames.counts().moved == 0 && frames.counts().sourceMoved == 1, "a source turned ready is told from a collapse");

    // An earlier source whose list grows over a later one's filled row: judged as well, and named.
    frames.begin();
    frames.refreshed("ab", true, lines(F, std::nullopt, F));
    frames.refreshed("ab", true, lines(F, F, F));
    CHECK(frames.counts().sourceMoved == 1 && frames.counts().moved == 0, "a growing list pushed a filled row down");
    CHECK(frames.counts().first.any && frames.counts().first.source == 2 && frames.counts().first.from == 368 &&
              frames.counts().first.to == 346,
          "and which, from where to where");

    // A source's own end under four tracks: its album row moves up over the empty track slots.
    const auto withAlbum = [](bool slots, StreamState album, StreamState later) {
        Lines out;
        out.header(1);
        out.row(1, 0, F, "a0");
        if (slots) {
            for (uint32_t slot = 1; slot < 4; slot++) out.row(1, slot, P);
        }
        out.add(StreamLine::Title, 1, 2, 0, F, "");
        out.add(StreamLine::Row, 1, 2, 0, album, "album");
        out.header(2);
        out.row(2, 0, later, "c0");
        return out.rows;
    };
    frames.begin();
    frames.refreshed("ab", true, withAlbum(true, P, P), 100);
    frames.refreshed("ab", true, withAlbum(true, F, P), 140);
    frames.refreshed("ab", true, withAlbum(true, F, P), 150);
    frames.refreshed("ab", true, withAlbum(false, F, P), 152);
    CHECK(frames.counts().ownMoved == 1 && frames.counts().ownBy.at(1) == 1 && frames.counts().moved == 0,
          "its own end's is a count of its own, by source");
    CHECK(frames.counts().ownStoodMs == 12, "with how long the row had stood there, filled");
    CHECK(frames.counts().placeholdersMoved == 1 && !frames.counts().first.any, "the later source's placeholder is soft, as before");
    frames.begin();
    frames.refreshed("ab", true, withAlbum(true, F, F), 100);
    frames.refreshed("ab", true, withAlbum(false, F, F), 101);
    CHECK(frames.counts().ownMoved == 1 && frames.counts().moved == 1 && frames.counts().first.source == 2,
          "a later source's filled row it moves is judged");
    // Another source's end is never a row's own.
    frames.begin();
    frames.refreshed("ab", true, lines(F, P, F));
    frames.refreshed("ab", true, lines(F, std::nullopt, F));
    CHECK(frames.counts().ownMoved == 0 && frames.counts().ownBy.empty(), "none where an earlier source collapsed");
}

static void testStreamStaleWatch() {
    using namespace stream_test;
    constexpr StreamState F = StreamState::Filled, P = StreamState::Placeholder, S = StreamState::Stale;
    spl_probe::StreamStaleWatch watch;
    watch.begin(1, "ab");
    watch.refreshed("ab", true, lines(F, P, P));
    watch.refreshed("ab", true, lines(F, F, P));
    watch.refreshed("abc", true, lines(S, S, P));
    watch.refreshed("abc", true, lines(S, S, F));
    watch.refreshed("abc", true, lines(F, P, F));
    CHECK(watch.ok() && watch.drawn.size() == 2 && watch.staleRefreshes == 2, "stale in their places, then filled in them");
    watch.begin(1, "ab");
    watch.refreshed("ab", true, lines(F, F, P));
    watch.refreshed("abc", true, lines(S, P, P));
    watch.refreshed("abc", true, lines(F, P, P));
    CHECK(!watch.ok() && !watch.staleKept, "a drawn row not kept stale");
    watch.begin(1, "ab");
    watch.refreshed("ab", true, lines(F, P, P));
    watch.refreshed("abc", true, lines(S, P, P));
    watch.refreshed("abc", true, lines(F, F, P));
    CHECK(!watch.ok() && !watch.filledIn, "a first page outside the drawn places");
    watch.begin(1, "ab");
    watch.refreshed("ab", true, lines(F, P, P));
    watch.refreshed("abc", true, lines(F, P, P));
    CHECK(!watch.ok(), "never stale");
    // The prefixes typed before the old text: neither stale rows of the new one nor its first page.
    watch.begin(1, "ab");
    watch.refreshed("a", true, lines(P, P, P));
    watch.refreshed("a", true, lines(F, F, P));
    CHECK(!watch.filled && watch.staleRefreshes == 0, "nothing counts until the old text is drawn");
    watch.refreshed("ab", true, lines(S, S, P));
    watch.refreshed("ab", true, lines(F, F, P));
    watch.refreshed("abc", true, lines(S, S, P));
    watch.refreshed("abc", true, lines(F, P, P));
    CHECK(watch.ok() && watch.staleRefreshes == 1 && watch.drawn.size() == 2, "then one stale redraw, and the new text's page");
}

static void testStreamTexts() {
    const auto normalize = [](const std::string &text) {
        std::string out = text;
        while (!out.empty() && out.back() == ' ') out.pop_back();
        return out;
    };
    const auto syntax = [](const std::string &text) { return LocalQuery::localOnly(LocalQuery::parse(text)); };
    const std::vector<std::string> typed = {"a", "ab", "ab ", "ab c", "ab cd"};
    CHECK(spl_probe::streamTexts(typed, 6, normalize, syntax) == typed, "all of a short pick");
    CHECK((spl_probe::streamTexts(typed, 3, normalize, syntax) == std::vector<std::string>{"a", "ab"}),
          "cut back to a key that searches");
    CHECK(spl_probe::streamTexts({"a", "a "}, 6, normalize, syntax).empty(), "none with one search");
    // Every typed prefix by the product's test, not the last alone: "WHO IS" is syntax, "WHO IST" no more.
    const std::vector<std::string> who = {"W", "WH", "WHO", "WHO ", "WHO I", "WHO IS", "WHO IST"};
    CHECK(!syntax("WHO IST") && spl_probe::streamTexts(who, 7, normalize, syntax).empty(), "none with syntax on the way");
    CHECK(spl_probe::streamTexts(who, 5, normalize, syntax).size() == 5, "but when the syntax is past its keys");
    CHECK(spl_probe::streamTexts({"a", "al", "album:x", "album:xy"}, 4, normalize, syntax).empty(), "nor with a field's prefix");
    spl_probe::StreamRefreshCosts costs;
    costs.add(17, 1000);
    costs.add(17, 3000);
    costs.add(50, 4000);
    CHECK(costs.costs().size() == 2 && costs.costs().at(17).refreshes == 2 && costs.costs().at(17).totalNs == 4000 &&
              costs.costs().at(17).mostNs == 3000,
          "a refresh's cost by its lines");
}

int main() {
    testPaths();
    testRingInOrder();
    testRingOverrun();
    testRingWrapped();
    testRingConcurrent();
    testGuidText();
    testSettled();
    testReturnPlaces();
    testReturnSettled();
    testReturnRectVerdict();
    testArtRectShown();
    testPlanEndWaitsForLoads();
    testEditStepSettled();
    testPutBackSettled();
    testInflightHops();
    testDragSample();
    testShareLinkOnPath();
    testSampleCommand();
    testColdSettled();
    testShotLayoutSettled();
    testShotArtSettled();
    testShotPixelRect();
    testDetectionHold();
    testEstimatedStepSettled();
    testViewPixelsInside();
    testPixelsAreOneColour();
    testConfigOverlay();
    testConfigOverlayPin();
    testPinSettings();
    testWelcomeTrial();
    testPanelsStepSettled();
    testRoleStepReady();
    testBindForm();
    testTextOk();
    testScratchDiffers();
    testPanelsPixels();
    testStylesStepSettled();
    testStylesAnchorBack();
    testStylesRoundTripDiff();
    testListopsSettle();
    testListopsHashes();
    testListopsConsoleLine();
    testFormatted();
    testPrefsDrive();
    testPrefsLaunchSettle();
    testPrefsRuleBack();
    testConfigOverlayStringPin();
    testGroupPatternTrial();
    testSortTrial();
    testShellTrialPlan();
    testPrefsShellCases();
    testPrefsDepHashes();
    testFieldsTrial();
    testSearchTrial();
    testSearchFlow();
    testStreamFrames();
    testStreamStaleWatch();
    testStreamTexts();
    TEST_MAIN_END();
}
