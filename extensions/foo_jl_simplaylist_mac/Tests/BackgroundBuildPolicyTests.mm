//
//  BackgroundBuildPolicyTests.mm
//  foo_simplaylist_mac
//
//  N1's background builder without the host: which playlists it skips and why, which spec it builds for, when a
//  turn starts and when a running build reads on, how it paces itself, and one pass's order. Times are given, so each
//  row says exactly what happens at that moment.
//

// TEST_DEPS: src/Core/GroupLayout.mm

#import <Foundation/Foundation.h>
#include "../src/Core/BackgroundBuildPolicy.h"
#import "TestHarness.h"

#include <thread>
#include <vector>

using namespace simplaylist;

namespace {

PlaylistRef refNumbered(int n) {
    PlaylistRef ref;
    ref.bytes[0] = (uint8_t)(n + 1);
    ref.bytes[15] = (uint8_t)(n + 1);
    return ref;
}

GroupSpec specOf(const std::string &header, const std::string &subgroup = "") {
    GroupSpec spec;
    spec.headerPattern = header;
    spec.subgroupPattern = subgroup;
    return spec;
}

const char *waitName(BuildWait wait) {
    switch (wait) {
        case BuildWait::Go: return "go";
        case BuildWait::NoPanel: return "no panel";
        case BuildWait::NoSpec: return "no spec";
        case BuildWait::StartDelay: return "start delay";
        case BuildWait::FirstList: return "first list";
        case BuildWait::Art: return "art";
        case BuildWait::Jobs: return "jobs";
        case BuildWait::Quiet: return "quiet";
        case BuildWait::TurnGap: return "turn gap";
    }
    return "?";
}

#define CHECK_WAIT(state, expected, what)                                                                        \
    do {                                                                                                         \
        const BuildWait chk_w = buildWaitFor((state), limits);                                                   \
        g_checks++;                                                                                              \
        if (chk_w != (expected)) {                                                                               \
            g_failures++;                                                                                        \
            printf("FAIL %s:%d [%s] %s: got %s, expected %s\n", __FILE__, __LINE__, g_context.c_str(), what,     \
                   waitName(chk_w), waitName(expected));                                                         \
        }                                                                                                        \
    } while (0)

}  // namespace

int main() {
    @autoreleasepool {
        const BackgroundBuildLimits limits;

        {
            g_context = "the limits say what the docs say";
            CHECK_EQ(limits.minTracks, 512, "a list this short is read whole within a frame or two");
            CHECK_EQ(limits.maxTracks, 100000, "longer waits for its first open");
            CHECK_EQ(limits.chunkTracks, 64, "a chunk's query is about 6 ms on a first read, 1 ms warm (D115)");
            CHECK_EQ(limits.directoryBudgetBytes, 64u << 20, "half of the store's dirCap");
            CHECK(limits.quietSeconds > 0 && limits.startDelaySeconds > limits.quietSeconds, "the delay is the longer wait");
        }

        {
            g_context = "what's skipped, and in what order the reasons are asked";
            BuildCandidate c;
            c.count = 5000;
            CHECK(buildSkipFor(c, limits) == BuildSkip::None, "a long list nobody opened, with no file");

            BuildCandidate gone = c;
            gone.exists = false;
            gone.shown = true;
            CHECK(buildSkipFor(gone, limits) == BuildSkip::Gone, "gone comes first");

            BuildCandidate shown = c;
            shown.shown = true;
            shown.held = true;
            CHECK(buildSkipFor(shown, limits) == BuildSkip::Shown, "the active one: the panels' own detection saves it");

            BuildCandidate held = c;
            held.held = true;
            held.hasFile = true;
            CHECK(buildSkipFor(held, limits) == BuildSkip::Held, "opened this session: the store's rules save it, clean or not");

            BuildCandidate file = c;
            file.hasFile = true;
            file.count = 3;
            CHECK(buildSkipFor(file, limits) == BuildSkip::HasFile, "a file there, whatever spec it's for");

            BuildCandidate empty = c;
            empty.count = 0;
            CHECK(buildSkipFor(empty, limits) == BuildSkip::Short, "empty");
            BuildCandidate atMin = c;
            atMin.count = limits.minTracks;
            CHECK(buildSkipFor(atMin, limits) == BuildSkip::Short, "at the bound, short");
            atMin.count = limits.minTracks + 1;
            CHECK(buildSkipFor(atMin, limits) == BuildSkip::None, "one past it, built");

            BuildCandidate atMax = c;
            atMax.count = limits.maxTracks;
            CHECK(buildSkipFor(atMax, limits) == BuildSkip::None, "at the upper bound, built");
            atMax.count = limits.maxTracks + 1;
            CHECK(buildSkipFor(atMax, limits) == BuildSkip::Long, "one past it, long");

            BuildCandidate tried = c;
            tried.tries = limits.triesPerPlaylist;
            CHECK(buildSkipFor(tried, limits) == BuildSkip::Tried, "its tries used up");
            tried.tries = limits.triesPerPlaylist - 1;
            CHECK(buildSkipFor(tried, limits) == BuildSkip::None, "one left");
        }

        {
            g_context = "which spec";
            const GroupSpec album = specOf("%album%", "%discnumber%");
            CHECK(!buildSpecFor({}).has_value(), "no panel, nothing to build for");
            const auto one = buildSpecFor({album});
            CHECK(one && one->key() == album.key(), "one panel's");
            const auto two = buildSpecFor({album, album});
            CHECK(two && two->key() == album.key(), "two that agree");
            CHECK(!buildSpecFor({album, specOf("%album%")}).has_value(), "another subgroup: they differ, so none");
            CHECK(!buildSpecFor({album, specOf("%artist%", "%discnumber%")}).has_value(), "another header: none");
            CHECK(!buildSpecFor({specOf("")}).has_value(), "ungrouped: no file is any use");
            CHECK(!buildSpecFor({album, specOf("")}).has_value(), "one grouped, one not: none");
            GroupSpec hidden = album;
            hidden.showFirstSubgroup = false;
            CHECK(!buildSpecFor({album, hidden}).has_value(), "showFirst is in the key, so that differs too");
            // P9-5: the full key, group pattern and all.
            GroupSpec keyed = album;
            keyed.groupPattern = "['['%date%']' ][%album%]";
            CHECK(!buildSpecFor({album, keyed}).has_value(), "only the group pattern differs: none");
            const auto bothKeyed = buildSpecFor({keyed, keyed});
            CHECK(bothKeyed && bothKeyed->key() == keyed.key() && bothKeyed->groupPattern == keyed.groupPattern,
                  "two with the same group pattern: theirs, pattern and all");
            GroupSpec otherKeyed = keyed;
            otherKeyed.groupPattern = "[%album%]";
            CHECK(!buildSpecFor({keyed, otherKeyed}).has_value(), "two group patterns: none");
        }

        {
            g_context = "a launch, look by look";
            BuildState s;
            s.now = 0.5;
            CHECK_WAIT(s, BuildWait::NoPanel, "before any open");
            CHECK(!nextLookFor(BuildWait::NoPanel, s, limits).has_value(), "nothing scheduled: an open looks again");

            s.firstOpen = 1.0;
            s.lastActivity = 1.0;
            s.now = 1.0;
            CHECK_WAIT(s, BuildWait::NoSpec, "the panels' spec doesn't group");
            CHECK(!nextLookFor(BuildWait::NoSpec, s, limits).has_value(), "nothing scheduled: a settings change opens again");

            s.hasSpec = true;
            s.jobsOut = 1;  // the first list's continuation
            CHECK_WAIT(s, BuildWait::StartDelay, "too soon");
            const auto delay = nextLookFor(BuildWait::StartDelay, s, limits);
            CHECK(delay && *delay == limits.startDelaySeconds, "looks again when it's over");

            s.now = 11.0;
            CHECK_WAIT(s, BuildWait::FirstList, "the first list isn't settled: the panels say so");
            s.panelsIdle = true;
            s.artInView = true;
            CHECK_WAIT(s, BuildWait::Art, "its art in view is still coming");
            s.artInView = false;
            CHECK_WAIT(s, BuildWait::Jobs, "a job out, any panel's");
            s.jobsOut = 0;
            s.lastActivity = 10.0;  // the job ended, and that counts
            CHECK_WAIT(s, BuildWait::Quiet, "quiet after it");
            const auto quiet = nextLookFor(BuildWait::Quiet, s, limits);
            CHECK(quiet && *quiet == 2.0, "looks again when the quiet is over");
            s.now = 13.0;
            CHECK_WAIT(s, BuildWait::Go, "a turn starts");
            s.started = true;

            s.lastTurnEnd = 14.0;
            s.now = 14.1;
            CHECK_WAIT(s, BuildWait::TurnGap, "between turns");
            s.now = 14.0 + limits.turnGapSeconds;
            CHECK_WAIT(s, BuildWait::Go, "the next");

            s.panelsIdle = false;
            s.artInView = true;
            CHECK_WAIT(s, BuildWait::Go, "after the first turn, a panel's state isn't asked: its job is");
            s.jobsOut = 2;
            CHECK_WAIT(s, BuildWait::Jobs, "a job is");
            s.jobsOut = 0;
            s.lastActivity = s.now - 0.1;  // a scroll
            CHECK_WAIT(s, BuildWait::Quiet, "and a scroll");
        }

        {
            g_context = "art that never comes";
            BuildState s;
            s.firstOpen = 0;
            s.hasSpec = true;
            s.panelsIdle = true;
            s.artInView = true;
            s.now = limits.artWaitSeconds - 0.01;
            CHECK_WAIT(s, BuildWait::Art, "waited for");
            const auto again = nextLookFor(BuildWait::Art, s, limits);
            CHECK(again && *again == limits.lookSeconds, "looked at again");
            s.now = limits.artWaitSeconds;
            CHECK_WAIT(s, BuildWait::Go, "for so long: what's read isn't on the share");
        }

        {
            g_context = "nothing waits less than a poll";
            BuildState s;
            s.firstOpen = 0;
            s.hasSpec = true;
            s.now = limits.startDelaySeconds - 0.0001;
            const auto soon = nextLookFor(BuildWait::StartDelay, s, limits);
            CHECK(soon && *soon == limits.pausePollSeconds, "at least a poll");
        }

        {
            g_context = "a running build reads on";
            CHECK(mayReadOn(5, std::nullopt, 0, limits), "nothing has happened");
            CHECK(!mayReadOn(5, std::nullopt, 1, limits), "a job out pauses it");
            CHECK(!mayReadOn(5, 4.0, 0, limits), "an open or a scroll a second ago");
            CHECK(mayReadOn(5, 5.0 - limits.quietSeconds, 0, limits), "quiet for quietSeconds");
            CHECK(!mayReadOn(5, 5.0 - limits.quietSeconds, 1, limits), "but not with a job out");
        }

        {
            g_context = "pacing";
            CHECK_DOUBLE_EQ(paceFor(0.012, limits), 0.012, "as long as the chunk took");
            CHECK_DOUBLE_EQ(paceFor(0, limits), limits.paceMinSeconds, "at least this");
            CHECK_DOUBLE_EQ(paceFor(5, limits), limits.paceMaxSeconds, "at most this");
        }

        {
            g_context = "one pass";
            const PlaylistRef a = refNumbered(1), b = refNumbered(2), c = refNumbered(3);
            BuildPass pass({a, b, c});
            CHECK_EQ(pass.left(), 3, "three");
            CHECK(pass.next() == a, "in the host's order");
            pass.noteTry(a);
            pass.requeue(a, limits);  // cancelled by an edit
            CHECK(pass.next() == b, "the next");
            CHECK(pass.next() == c, "and the next");
            CHECK(pass.next() == a, "then the cancelled one again, at the end");
            pass.noteTry(a);
            CHECK_EQ(pass.triesOf(a), 2, "its second try");
            pass.requeue(a, limits);
            CHECK(!pass.next().has_value(), "no third: the pass is over");
            CHECK_EQ(pass.triesOf(b), 0, "untried");

            BuildPass first({a, b, c});
            first.moveToFront(c);
            CHECK(first.next() == c, "the probe's first");
            CHECK(first.next() == a, "then the rest in order");
            first.moveToFront(refNumbered(9));
            CHECK(first.next() == b, "one not in the pass changes nothing");
        }

        {
            g_context = "activity across threads";
            BuildActivity activity;
            CHECK(!activity.last().has_value(), "none yet");
            CHECK_EQ(activity.jobs(), 0, "no jobs");
            activity.note(5);
            activity.note(3);
            CHECK(activity.last() && *activity.last() == 5, "the latest wins, whatever order they come in");
            activity.jobBegan();
            CHECK_EQ(activity.jobs(), 1, "one out");
            activity.jobEnded(7);
            CHECK_EQ(activity.jobs(), 0, "back");
            CHECK(activity.last() && *activity.last() == 7, "and its end counts as activity");

            std::vector<std::thread> threads;
            for (int t = 0; t < 8; t++) {
                threads.emplace_back([&activity, t] {
                    for (int i = 0; i < 1000; i++) {
                        activity.jobBegan();
                        activity.note(100 + t * 1000 + i);
                        activity.jobEnded(100 + t * 1000 + i);
                    }
                });
            }
            for (std::thread &thread : threads) thread.join();
            CHECK_EQ(activity.jobs(), 0, "every job ended");
            CHECK(activity.last() && *activity.last() == 100 + 7 * 1000 + 999, "the latest of all");
        }

        {
            g_context = "a detection job counts while its block lives";
            const int before = backgroundBuildActivity().jobs();
            {
                DetectionJobCount job;
                CHECK_EQ(backgroundBuildActivity().jobs(), before + 1, "queued or running");
            }
            CHECK_EQ(backgroundBuildActivity().jobs(), before, "gone with it");
            CHECK(backgroundBuildActivity().last().has_value(), "and its end noted");
        }
    }
    TEST_MAIN_END();
}
