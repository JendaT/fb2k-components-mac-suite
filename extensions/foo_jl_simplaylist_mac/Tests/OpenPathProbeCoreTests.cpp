//
//  OpenPathProbeCoreTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for the open-path probe's ring, interlock decision and settled test. Pure C++,
//  compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/OpenPathProbeCore.h"
#include "TestHarness.h"

#include <cstdint>
#include <thread>
#include <vector>

using spl_probe::interlockRefusal;
using spl_probe::isColdSettled;
using spl_probe::isSettled;
using spl_probe::kSettledQuietNs;
using spl_probe::nativeProfilePath;
using spl_probe::pathIsUnder;
using spl_probe::Record;
using spl_probe::Ring;
using spl_probe::TrialProgress;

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
    switched.artPending = 3;
    CHECK(isColdSettled(switched), "switched: no wait for detection, art or quiet");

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

}  // namespace

int main() {
    testPaths();
    testRingInOrder();
    testRingOverrun();
    testRingConcurrent();
    testSettled();
    testColdSettled();
    TEST_MAIN_END();
}
