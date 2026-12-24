//
//  ArtRequestQueueTests.cpp
//  foo_simplaylist_mac
//
//  Who loads next when two panels share one cache: disjoint visible ranges, scrolling one panel,
//  closing one with the other's loads pending, and a load nobody wants any more. And the store first:
//  a key is looked for there, and only loads if it isn't there, and a load that's stuck holds no read up.
//  And one load for a cover, whatever sizes are wanted. And the slots (G1): how many loads go out, and how
//  many of those for keys no panel has in view, with a fake fetcher that replays a measured Grid view.
//

#include "TestHarness.h"
#include "simplaylist/ArtRequestQueue.h"

#include <cstdint>
#include <cstdlib>
#include <functional>
#include <queue>
#include <set>
#include <tuple>

using namespace jl::simplaylist;

using namespace jl::simplaylist::art;

namespace {

using Plain = ArtRequestQueue<int>;
using Names = std::vector<std::string>;

// For the rows about loads: whatever hasn't been looked for in the store has been, and wasn't there.
class Queue : public Plain {
public:
    std::optional<Start> popNext() {
        while (const auto read = popNextRead()) readFinished(read->key, false);
        return Plain::popNext();
    }
    std::optional<Start> popNext(const ArtLoadSlots &slots) {
        while (const auto read = popNextRead()) readFinished(read->key, false);
        return Plain::popNext(slots);
    }
};

const Queue::PanelId kA = 1;
const Queue::PanelId kB = 2;

// The payload is its key's number, or 0, so a test can see it came with the key.
std::vector<Plain::Want> wants(const Names &keys) {
    std::vector<Plain::Want> list;
    for (const std::string &key : keys) list.push_back(Plain::Want{key, atoi(key.c_str() + 1)});
    return list;
}

Names drain(Queue &queue, size_t atMost = 1000) {
    Names keys;
    while (keys.size() < atMost) {
        const auto next = queue.popNext();
        if (!next) break;
        keys.push_back(next->key);
    }
    return keys;
}

// The slots of commit 2's design (grid-art-design.md), and today's.
const ArtLoadSlots kEight{8, 4};
const ArtLoadSlots kFour{4, 4};

// What starts within these slots, as AlbumArtCache's pumpLoads starts it.
Names drainSlots(Queue &queue, const ArtLoadSlots &slots) {
    Names keys;
    while (const auto next = queue.popNext(slots)) keys.push_back(next->key);
    return keys;
}

// prefix1 .. prefixN.
Names numbered(const char *prefix, int from, int to) {
    Names keys;
    for (int i = from; i <= to; i++) keys.push_back(prefix + std::to_string(i));
    return keys;
}

// The same random numbers on every platform, so a failing seed fails everywhere.
uint64_t nextRandom(uint64_t &state) {
    uint64_t z = (state += 0x9E3779B97F4A7C15ull);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ull;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBull;
    return z ^ (z >> 31);
}

size_t below(uint64_t &state, size_t n) { return n == 0 ? 0 : (size_t)(nextRandom(state) % n); }

// A key for the fake fetcher: in view or near it, when the store's read of it answers that it's missing, and how
// long its load takes. In microseconds.
struct FakeKey {
    bool visible;
    int64_t missedAt;
    int64_t loadUs;
};

struct Replayed {
    int64_t lastVisibleUs = 0;     // the last answer for a key in view
    int64_t lastUs = 0;            // the last answer of all
    size_t starts = 0;
    size_t overscanStarts = 0;
    size_t pastTotal = 0;          // pumps that left more than total out
    size_t overscanPastBackground = 0;  // overscan starts with background already full
    size_t visibleWaitedFree = 0;  // pumps that ended with a slot free and a key in view ready to load
    size_t backgroundMiscounted = 0;  // pumps where the queue's backgroundCount wasn't the overscan loads running
};

// One panel, one plan, every key its own cover. Every read goes out at 0 and answers a miss at its missedAt; a load
// answers loadUs after it starts. Each answer is a hop to main and runs the pump, as AlbumArtCache does.
Replayed replayFetches(const std::vector<FakeKey> &keys, const ArtLoadSlots &slots) {
    Plain queue;
    std::vector<Plain::Want> visible, overscan;
    for (size_t i = 0; i < keys.size(); i++) {
        (keys[i].visible ? visible : overscan).push_back(Plain::Want{"k" + std::to_string(i), (int)i});
    }
    queue.setWanted(kA, visible, overscan);

    // (when, sequence, key, a load's answer and not a read's), earliest first, in the order they were queued.
    using Event = std::tuple<int64_t, uint64_t, size_t, bool>;
    std::priority_queue<Event, std::vector<Event>, std::greater<Event>> events;
    uint64_t sequence = 0;
    while (const auto read = queue.popNextRead()) {
        const size_t i = (size_t)read->payload;
        events.push(Event{keys[i].missedAt, sequence++, i, false});
    }

    Replayed out;
    std::set<size_t> ready;     // missed, wanted in view, not started
    size_t overscanRunning = 0;  // the plan doesn't move, so these are the background loads
    while (!events.empty()) {
        const auto [now, order, i, load] = events.top();
        (void)order;
        events.pop();
        const std::string key = "k" + std::to_string(i);
        if (load) {
            if (!keys[i].visible) overscanRunning--;
            queue.finished(key);
            out.lastUs = std::max(out.lastUs, now);
            if (keys[i].visible) out.lastVisibleUs = std::max(out.lastVisibleUs, now);
        } else {
            queue.readFinished(key, false);
            if (keys[i].visible) ready.insert(i);
        }
        while (true) {
            if (queue.backgroundCount() != overscanRunning) out.backgroundMiscounted++;
            const auto next = queue.popNext(slots);
            if (!next) break;
            const size_t started = (size_t)next->payload;
            out.starts++;
            if (next->tier == ArtTier::Overscan) {
                out.overscanStarts++;
                if (overscanRunning >= slots.background) out.overscanPastBackground++;
                overscanRunning++;
            }
            ready.erase(started);
            events.push(Event{now + keys[started].loadUs, sequence++, started, true});
        }
        if (queue.startedCount() > slots.total) out.pastTotal++;
        if (queue.startedCount() < slots.total && !ready.empty()) out.visibleWaitedFree++;
    }
    return out;
}

// p6-c-styles-2's 10k grid-m step (grid-art-design.md, section 2): the 11 covers in view the step fetched, in the order
// they started, each with how long its load took and when the store's read of it had missed (the first three at the
// step's first load, the rest at its fourth). Microseconds from the step's settings_applied.
std::vector<FakeKey> measuredGridStep() {
    const int64_t loadUs[] = {1307604, 1068683, 735840, 935453, 1806673, 1269548,
                              1138626, 1719047, 1045337, 1055755, 978590};
    std::vector<FakeKey> keys;
    for (size_t i = 0; i < sizeof(loadUs) / sizeof(loadUs[0]); i++) {
        keys.push_back(FakeKey{true, i < 3 ? 154688 : 175954, loadUs[i]});
    }
    // Its 16 overscan keys missed with the last of those. The one the step fetched took 810.9 ms.
    for (int i = 0; i < 16; i++) keys.push_back(FakeKey{false, 175954, 810900});
    return keys;
}

int64_t roundedMs(int64_t us) { return (us + 500) / 1000; }

}  // namespace

int main() {
    {
        g_context = "the store first";
        Plain queue;
        queue.setWanted(kA, wants({"v1", "v2"}), wants({"o1"}));
        CHECK(!queue.popNext(), "nothing loads before the store has been asked");
        const auto first = queue.popNextRead();
        CHECK(first && first->key == "v1" && first->tier == ArtTier::Visible && first->payload == 1, "in view first");
        CHECK(!queue.popNext(), "still nothing while it's being read");
        CHECK_EQ(queue.pendingVisible(), 2, "a read isn't an answer");
        CHECK(queue.isWanted(kA, "v1"), "and it stays wanted, so a draw doesn't ask for a new plan");

        const auto second = queue.popNextRead();
        CHECK(second && second->key == "v2", "the next read needn't wait for it");
        const auto third = queue.popNextRead();
        CHECK(third && third->key == "o1" && third->tier == ArtTier::Overscan, "overscan last");
        CHECK(!queue.popNextRead(), "nothing is read twice");

        queue.readFinished("v1", true);
        CHECK(!queue.isWanted(kA, "v1"), "found: nobody's asking");
        CHECK_EQ(queue.pendingVisible(), 1, "and it's answered");
        CHECK(!queue.popNext(), "and it won't load");

        queue.readFinished("v2", false);
        CHECK(queue.isWanted(kA, "v2"), "not found: still wanted");
        CHECK_EQ(queue.pendingVisible(), 1, "with no answer yet");
        const auto load = queue.popNext();
        CHECK(load && load->key == "v2" && load->tier == ArtTier::Visible, "so it loads");
        CHECK(!queue.popNextRead(), "and isn't read again");
        queue.finished("v2");
        CHECK_EQ(queue.pendingVisible(), 0, "answered");

        queue.readFinished("o1", false);
        const auto overscan = queue.popNext();
        CHECK(overscan && overscan->key == "o1" && overscan->tier == ArtTier::Overscan, "overscan loads too");
        queue.finished("o1");
        CHECK(!queue.popNextRead() && !queue.popNext(), "nothing's left");
    }

    {
        g_context = "a stuck load holds no read up";
        Plain queue;
        queue.setWanted(kA, wants({"s1", "s2", "s3", "s4", "s5", "s6"}), {});
        for (const std::string &key : Names{"s1", "s2", "s3", "s4"}) {
            CHECK(queue.popNextRead().has_value(), "read");
            queue.readFinished(key, false);
            CHECK(queue.popNext().has_value(), "and loading, and stuck");
        }
        CHECK_EQ(queue.startedCount(), 4, "all four slots");
        // The list moves on, with those four still out.
        queue.setWanted(kA, wants({"h1", "h2"}), {});
        const auto read = queue.popNextRead();
        CHECK(read && read->key == "h1", "the new view is read at once");
        queue.readFinished("h1", true);
        const auto next = queue.popNextRead();
        CHECK(next && next->key == "h2", "and all of it");
        queue.readFinished("h2", true);
        CHECK_EQ(queue.pendingVisible(), 0, "and it's answered with no slot free");
        CHECK_EQ(queue.startedCount(), 4, "and the four still out");
    }

    {
        g_context = "reads and a list that moves";
        Plain queue;
        queue.setWanted(kA, wants({"m1", "m2"}), {});
        CHECK(queue.popNextRead().has_value(), "m1 out");
        CHECK(queue.popNextRead().has_value(), "m2 out");
        queue.readFinished("m2", false);

        // Nobody wants either now. m1's read is still out.
        queue.setWanted(kA, wants({"m3"}), {});
        CHECK(queue.popNextRead().has_value(), "m3 out");
        queue.readFinished("m1", false);
        CHECK(!queue.popNext(), "a miss nobody wants doesn't load");

        // Wanted again: what was found about them isn't kept, and costs one more read.
        queue.setWanted(kA, wants({"m1", "m2"}), {});
        const auto again = queue.popNextRead();
        CHECK(again && again->key == "m1", "read again");
        const auto againToo = queue.popNextRead();
        CHECK(againToo && againToo->key == "m2", "both");

        // A read still out when a key comes back isn't doubled.
        queue.setWanted(kA, {}, {});
        queue.setWanted(kA, wants({"m1"}), {});
        CHECK(!queue.popNextRead(), "m1 is still out");
        queue.readFinished("m1", true);
        CHECK(!queue.isWanted(kA, "m1"), "and its answer counts");

        queue.readFinished("never-read", false);
        queue.readFinished("never-read", true);
        CHECK(!queue.popNext(), "a read nobody knows of does nothing");
    }

    {
        g_context = "a read dropped";
        Plain queue;
        queue.setWanted(kA, wants({"d1"}), {});
        CHECK(queue.popNextRead().has_value(), "out");
        queue.readDropped("d1");
        const auto again = queue.popNextRead();
        CHECK(again && again->key == "d1", "wanted, so it's read again");
        queue.clear();
        queue.readFinished("d1", false);
        CHECK(!queue.popNext(), "from before a clear, it does nothing");
        CHECK(!queue.popNextRead(), "and nothing's wanted");
    }

    {
        g_context = "a load and a read of one key";
        Plain queue;
        queue.setWanted(kA, wants({"k1"}), {});
        CHECK(queue.popNextRead().has_value(), "read");
        queue.readFinished("k1", false);
        CHECK(queue.popNext().has_value(), "loading");
        // It leaves the list and comes back while its load is out.
        queue.setWanted(kA, {}, {});
        queue.setWanted(kA, wants({"k1"}), {});
        CHECK(!queue.popNextRead(), "no read while a load's out");
        CHECK(!queue.popNext(), "and no second load");
        queue.finished("k1");
        CHECK(!queue.isWanted(kA, "k1"), "answered");
        CHECK(!queue.popNextRead() && !queue.popNext(), "and nothing starts");

        // It leaves while its load is out, and nobody wants it when that's back.
        queue.setWanted(kA, wants({"k2"}), {});
        CHECK(queue.popNextRead().has_value(), "read");
        queue.readFinished("k2", false);
        CHECK(queue.popNext().has_value(), "loading");
        queue.setWanted(kA, {}, {});
        CHECK_EQ(queue.startedCount(), 1, "it runs on");
        queue.finished("k2");
        CHECK_EQ(queue.startedCount(), 0, "and comes back");
        queue.setWanted(kA, wants({"k2"}), {});
        CHECK(queue.popNextRead().has_value(), "wanted again, it's read again, and the store has it by now");
    }

    {
        g_context = "one panel";
        Queue queue;
        CHECK(!queue.popNext(), "nothing wanted");
        queue.setWanted(kA, wants({"v1", "v2"}), wants({"o1", "o2"}));
        const auto first = queue.popNext();
        CHECK(first && first->key == "v1" && first->tier == ArtTier::Visible, "in view first, top first");
        CHECK(first && first->payload == 1, "with what the load needs");
        CHECK(drain(queue, 1) == Names{"v2"}, "in the panel's order");
        const auto overscan = queue.popNext();
        CHECK(overscan && overscan->key == "o1" && overscan->tier == ArtTier::Overscan, "overscan last");
        CHECK(drain(queue, 1) == Names{"o2"}, "in its order");
        CHECK(!queue.popNext(), "all started");
        CHECK_EQ(queue.startedCount(), 4, "four out");
    }

    {
        g_context = "disjoint panels";
        Queue queue;
        queue.setWanted(kA, wants({"a1", "a2", "a3"}), wants({"ao"}));
        queue.setWanted(kB, wants({"b1", "b2"}), wants({"bo"}));
        CHECK((drain(queue) == Names{"a1", "b1", "a2", "b2", "a3", "ao", "bo"}),
              "they take turns, each in its order, everything in view before any overscan");
    }

    {
        g_context = "a long list doesn't hold another panel back";
        Queue queue;
        queue.setWanted(kA, wants({"a1", "a2", "a3", "a4", "a5", "a6"}), {});
        CHECK(drain(queue, 2) == (Names{"a1", "a2"}), "panel A has started two");
        queue.setWanted(kB, wants({"b1"}), {});
        CHECK(drain(queue, 1) == Names{"b1"}, "panel B's first comes before panel A's third");
        queue.finished("a1");
        queue.finished("a2");
        CHECK(drain(queue, 1) == Names{"a3"}, "and panel A's order holds after that");
    }

    {
        g_context = "a key both panels want";
        Queue queue;
        queue.setWanted(kA, wants({"x1", "a1"}), {});
        queue.setWanted(kB, wants({"b1", "x1"}), {});
        CHECK((drain(queue) == Names{"x1", "b1", "a1"}), "it starts once, at its best place");
        CHECK(queue.isWanted(kA, "x1") && queue.isWanted(kB, "x1"), "and both want it");
        CHECK_EQ(queue.pendingVisible(), 3, "and it counts once");
    }

    {
        g_context = "a key that's in view for one and near the view for the other";
        Queue queue;
        queue.setWanted(kA, {}, wants({"x1"}));
        queue.setWanted(kB, wants({"x1"}), {});
        const auto next = queue.popNext();
        CHECK(next && next->key == "x1" && next->tier == ArtTier::Visible, "in view wins");
        CHECK(!queue.popNext(), "and once is enough");
        CHECK(queue.isWantedVisible("x1"), "it's in view");
    }

    {
        g_context = "the same track twice in a panel";
        Queue queue;
        queue.setWanted(kA, wants({"x1", "x1"}), wants({"x1"}));
        CHECK(drain(queue) == Names{"x1"}, "one load");
        CHECK_EQ(queue.pendingVisible(), 1, "one key");
        queue.finished("x1");
        CHECK(!queue.isWanted(kA, "x1"), "and an answer takes all of it");
        CHECK(!queue.popNext(), "so it doesn't start again");
    }

    {
        g_context = "scrolling one panel";
        Queue queue;
        queue.setWanted(kA, wants({"a1", "a2", "a3"}), {});
        queue.setWanted(kB, wants({"b1", "b2", "b3"}), {});
        CHECK((drain(queue, 3) == Names{"a1", "b1", "a2"}), "a1, a2 and b1 have started");

        queue.setWanted(kA, wants({"a2", "a7"}), {});
        CHECK_EQ(queue.startedCount(), 3, "a1 has left panel A and runs on");
        CHECK((drain(queue) == Names{"a7", "b2", "b3"}), "a3 is gone with no trace, panel B's order holds");
        CHECK(queue.isWanted(kB, "b1"), "panel B's running load isn't touched");
        CHECK(!queue.isWanted(kA, "a3"), "a key that left isn't wanted");
    }

    {
        g_context = "scrolling past a key the other panel still shows";
        Queue queue;
        queue.setWanted(kA, wants({"x1"}), {});
        queue.setWanted(kB, wants({"x1"}), {});
        CHECK(drain(queue) == Names{"x1"}, "started");
        queue.setWanted(kA, wants({"a2"}), {});
        CHECK(queue.isWanted(kB, "x1"), "panel B still wants it");
        CHECK_EQ(queue.pendingVisible(), 2, "and waits for it");
        queue.setWanted(kB, wants({"b2"}), {});
        CHECK_EQ(queue.startedCount(), 1, "with nobody wanting it, it runs on");
        queue.finished("x1");
        CHECK_EQ(queue.startedCount(), 0, "and comes back");
        CHECK(queue.isWanted(kA, "a2"), "taking nobody else's keys with it");
    }

    {
        g_context = "closing a panel with the other's loads pending";
        Queue queue;
        queue.setWanted(kA, wants({"a1", "x1", "a2"}), wants({"ao"}));
        queue.setWanted(kB, wants({"b1", "x1", "b2"}), {});
        CHECK((drain(queue, 3) == Names{"a1", "b1", "x1"}), "three out, one shared");

        queue.removePanel(kA);
        CHECK_EQ(queue.startedCount(), 3, "all three run on");
        CHECK(!queue.isWanted(kA, "a2"), "its keys are gone");
        CHECK(queue.isWanted(kB, "x1"), "the shared one is still wanted");
        CHECK(drain(queue) == Names{"b2"}, "panel B carries on, and panel A's keys never start");
        queue.removePanel(kA);
        CHECK_EQ(queue.pendingVisible(), 3, "closing it twice does nothing");

        queue.finished("a1");
        queue.finished("x1");
        queue.finished("b1");
        queue.finished("b2");
        CHECK(!queue.popNext(), "nothing is left");
        CHECK_EQ(queue.startedCount(), 0, "nothing's out");
        CHECK_EQ(queue.pendingVisible(), 0, "and nothing's pending");
    }

    {
        g_context = "closing a panel that only just asked";
        Queue queue;
        queue.setWanted(kA, wants({"a1"}), {});
        queue.setWanted(kB, wants({"b1"}), {});
        queue.removePanel(kA);
        CHECK_EQ(queue.startedCount(), 0, "nothing had started");
        CHECK(drain(queue) == Names{"b1"}, "and panel B is first now");
    }

    {
        g_context = "a load nobody wants any more runs to its end";
        Queue queue;
        queue.setWanted(kA, wants({"a1"}), {});
        CHECK(drain(queue) == Names{"a1"}, "started");
        queue.setWanted(kA, {}, {});
        CHECK_EQ(queue.startedCount(), 1, "it's still out");
        CHECK_EQ(queue.pendingVisible(), 0, "and nobody is waiting for it");
        queue.finished("a1");
        CHECK_EQ(queue.startedCount(), 0, "back");
        CHECK(!queue.popNext(), "and with nobody wanting it, gone");
    }

    {
        g_context = "wanted again while it runs";
        Queue queue;
        queue.setWanted(kA, wants({"a1"}), {});
        (void)drain(queue);
        queue.setWanted(kA, {}, {});
        queue.setWanted(kA, wants({"a1"}), {});
        CHECK(!queue.popNext(), "not a second load alongside the first");
        CHECK_EQ(queue.pendingVisible(), 1, "it counts as pending");
        queue.finished("a1");
        CHECK(!queue.isWanted(kA, "a1"), "it got its answer");
        CHECK(!queue.popNext(), "so nothing starts");
        CHECK_EQ(queue.pendingVisible(), 0, "and nothing's pending");
    }

    {
        g_context = "an answer is for everyone, and not only for an image";
        Queue queue;
        queue.setWanted(kA, wants({"x1"}), {});
        queue.setWanted(kB, {}, wants({"x1"}));
        (void)drain(queue);
        queue.finished("x1");
        CHECK(!queue.isWanted(kA, "x1") && !queue.isWanted(kB, "x1"), "both lists let go");
        CHECK(!queue.popNext(), "and nothing starts again");
        CHECK_EQ(queue.pendingVisible(), 0, "or waits");
    }

    {
        g_context = "a key moves between the tiers while it runs";
        Queue queue;
        queue.setWanted(kA, {}, wants({"o1"}));
        const auto started = queue.popNext();
        CHECK(started && started->tier == ArtTier::Overscan, "started as overscan");
        CHECK_EQ(queue.pendingVisible(), 0, "nobody's looking at it");
        CHECK(!queue.isWantedVisible("o1"), "and it isn't in view");
        queue.setWanted(kA, wants({"o1"}), {});
        CHECK(!queue.popNext(), "scrolled into view, it isn't started twice");
        CHECK_EQ(queue.pendingVisible(), 1, "it counts now");
        CHECK(queue.isWantedVisible("o1"), "it's in view");
    }

    {
        g_context = "what the settled test reads";
        Queue queue;
        queue.setWanted(kA, wants({"v1", "v2", "v3"}), wants({"o1", "o2"}));
        CHECK_EQ(queue.pendingVisible(), 3, "queued, in view");
        (void)drain(queue, 2);
        CHECK_EQ(queue.pendingVisible(), 3, "and running, in view");
        queue.finished("v1");
        CHECK_EQ(queue.pendingVisible(), 2, "an answer takes one off");
        (void)drain(queue);
        queue.finished("v2");
        queue.finished("v3");
        CHECK_EQ(queue.pendingVisible(), 0, "overscan isn't waited for");
        CHECK_EQ(queue.startedCount(), 2, "though it's still out");
    }

    {
        g_context = "what a plan's end waits for";
        Queue queue;
        queue.setWanted(kA, wants({"v1"}), wants({"o1", "o2", "o3", "o4", "o5"}));
        (void)drain(queue, 4);
        queue.finished("v1");
        CHECK_EQ(queue.pendingVisible(), 0, "settled by now");
        CHECK(drain(queue, 1) == Names{"o4"}, "and overscan takes the slot");
        CHECK_EQ(queue.startedCount(), 4, "all four are overscan's");
        queue.setWanted(kA, {}, {});
        CHECK_EQ(queue.startedCount(), 4, "none is back, so none of the slots is free");
        CHECK(!queue.popNext(), "and the key that hadn't started is gone");
        for (const char *key : {"o1", "o2", "o3"}) queue.finished(key);
        CHECK_EQ(queue.startedCount(), 1, "one still out");
        queue.finished("o4");
        CHECK_EQ(queue.startedCount(), 0, "none out");
    }

    {
        // A cover's life across sizes: c#128 goes out loading, then these are wanted, and each finds nothing
        // in the store while it's out.
        enum class Back { Image, None };
        const struct {
            const char *what;
            Names wanted;
            Names startsBeside;  // Loads that start while it's out
            Back back;           // What it comes back with
            Names wantedAfter;   // Still on the list after that
            Names readAgain;     // Goes back to the store
        } kRows[] = {
            {"a second size waits, and is read once the image is in the store",
             {"c#308"}, {}, Back::Image, {"c#308"}, {"c#308"}},
            {"three sizes, one load",
             {"c#308", "c#296"}, {}, Back::Image, {"c#308", "c#296"}, {"c#308", "c#296"}},
            {"no image means none at any size",
             {"c#308", "c#296"}, {}, Back::None, {}, {}},
            {"another cover isn't held up, by an image",
             {"c#308", "d#308"}, {"d#308"}, Back::Image, {"c#308", "d#308"}, {"c#308"}},
            {"or by no image",
             {"c#308", "d#308"}, {"d#308"}, Back::None, {"d#308"}, {}},
        };
        for (const auto &row : kRows) {
            g_context = row.what;
            Plain queue;
            queue.setWanted(kA, wants({"c#128"}), {});
            queue.readFinished(queue.popNextRead()->key, false);
            CHECK(queue.popNext().has_value(), "the first size goes out loading");

            queue.setWanted(kA, wants(row.wanted), {});
            while (const auto read = queue.popNextRead()) queue.readFinished(read->key, false);
            Names started;
            while (const auto load = queue.popNext()) started.push_back(load->key);
            CHECK(started == row.startsBeside, "what starts while it's out");

            if (row.back == Back::Image) {
                queue.finished("c#128");
            } else {
                queue.finishedWithNoImage("c#128");
            }

            for (const std::string &key : row.wanted) {
                const bool stays = std::find(row.wantedAfter.begin(), row.wantedAfter.end(), key) != row.wantedAfter.end();
                CHECK(queue.isWanted(kA, key) == stays, key.c_str());
            }
            Names readAgain;
            while (const auto read = queue.popNextRead()) {
                readAgain.push_back(read->key);
                queue.readFinished(read->key, true);
            }
            CHECK(readAgain == row.readAgain, "what goes back to the store");
            CHECK(!queue.popNext(), "and with the store answering, nothing more loads");
        }
    }

    {
        g_context = "a read of another size that's out when the load comes back";
        // The lane is serial and its hops to main keep their order, so a read that got a miss is back
        // before the load that wrote, and one out when the load comes back saw the write.
        Plain queue;
        queue.setWanted(kA, wants({"c#128"}), {});
        queue.readFinished(queue.popNextRead()->key, false);
        CHECK(queue.popNext().has_value(), "out loading");
        queue.setWanted(kA, wants({"c#308"}), {});
        const auto out = queue.popNextRead();
        CHECK(out && out->key == "c#308", "read, and not back yet");
        queue.finished("c#128");
        CHECK(!queue.popNextRead(), "it isn't read twice");
        queue.readFinished("c#308", true);
        CHECK_EQ(queue.pendingVisible(), 0, "and that answers it");

        queue.setWanted(kA, wants({"d#128"}), {});
        queue.readFinished(queue.popNextRead()->key, false);
        CHECK(queue.popNext().has_value(), "out loading");
        queue.setWanted(kA, wants({"d#308"}), {});
        CHECK(queue.popNextRead().has_value(), "the other size is out too");
        queue.finishedWithNoImage("d#128");
        CHECK_EQ(queue.pendingVisible(), 0, "no image: nobody's asking");
        queue.readFinished("d#308", false);
        CHECK(!queue.popNext(), "so what it finds starts nothing");
        CHECK(!queue.popNextRead(), "and it isn't read again");
    }

    {
        g_context = "a load nobody wants any more still answers for its cover";
        Plain queue;
        queue.setWanted(kA, wants({"c#128"}), {});
        queue.readFinished(queue.popNextRead()->key, false);
        CHECK(queue.popNext().has_value(), "out loading");
        queue.setWanted(kA, {}, {});
        queue.setWanted(kB, wants({"c#308"}), {});
        queue.readFinished(queue.popNextRead()->key, false);
        CHECK(!queue.popNext(), "another panel's size waits for it");
        CHECK(queue.isWanted(kB, "c#308"), "still wanted");
        CHECK_EQ(queue.pendingVisible(), 1, "with no answer yet");
        queue.finished("c#128");
        const auto again = queue.popNextRead();
        CHECK(again && again->key == "c#308" && again->tier == ArtTier::Visible, "then it's read");
        queue.readFinished("c#308", false);
        const auto load = queue.popNext();
        CHECK(load && load->key == "c#308", "and if the store refused the write, it loads");
        queue.finished("c#308");
        CHECK(!queue.popNextRead() && !queue.popNext(), "nothing's left");
    }

    {
        g_context = "two sizes both found missing start one load";
        Plain queue;
        queue.setWanted(kA, wants({"c#128"}), {});
        queue.setWanted(kB, wants({"c#308"}), {});
        queue.readFinished(queue.popNextRead()->key, false);
        queue.readFinished(queue.popNextRead()->key, false);
        const auto load = queue.popNext();
        CHECK(load && load->key == "c#128", "the first panel's");
        CHECK(!queue.popNext(), "and not the other's");
        queue.finishedWithNoImage("c#128");
        CHECK(!queue.isWanted(kB, "c#308"), "no image goes for the other panel too");
        CHECK(!queue.popNextRead() && !queue.popNext(), "nothing's left");
    }

    {
        g_context = "a cover with a # of its own";
        Plain queue;
        queue.setWanted(kA, wants({"a#1#128", "a#128"}), {});
        queue.readFinished(queue.popNextRead()->key, false);
        queue.readFinished(queue.popNextRead()->key, false);
        const auto first = queue.popNext();
        const auto second = queue.popNext();
        CHECK(first && second, "two covers, two loads");
    }

    {
        g_context = "isWanted is per panel";
        Queue queue;
        queue.setWanted(kA, wants({"a1"}), wants({"ao"}));
        CHECK(queue.isWanted(kA, "a1") && queue.isWanted(kA, "ao"), "both tiers");
        CHECK(!queue.isWanted(kB, "a1"), "not another's");
        CHECK(!queue.isWanted(99, "a1"), "not a panel it's never heard of");
    }

    {
        g_context = "a panel keeps its turn";
        Queue queue;
        queue.setWanted(kA, wants({"a1"}), {});
        queue.setWanted(kB, wants({"b1"}), {});
        queue.setWanted(kA, wants({"a2"}), {});
        CHECK((drain(queue) == Names{"a2", "b1"}), "a new list doesn't send it to the back");
    }

    {
        g_context = "clear";
        Queue queue;
        queue.setWanted(kA, wants({"a1", "a2"}), {});
        queue.setWanted(kB, wants({"b1"}), {});
        (void)drain(queue, 1);
        queue.clear();
        CHECK(!queue.popNext(), "nothing to start");
        CHECK_EQ(queue.startedCount(), 0, "nothing out");
        CHECK_EQ(queue.pendingVisible(), 0, "nothing pending");
        CHECK(!queue.isWanted(kA, "a2"), "nothing wanted");
        queue.finished("a1");
        CHECK_EQ(queue.startedCount(), 0, "a load from before it comes back to nothing");
        queue.setWanted(kA, wants({"a1"}), {});
        CHECK(drain(queue) == Names{"a1"}, "and the key can start again");
    }

    {
        g_context = "in view first at 8";
        Queue queue;
        queue.setWanted(kA, wants(numbered("v", 1, 12)), wants(numbered("o", 1, 6)));
        CHECK(drainSlots(queue, kEight) == numbered("v", 1, 8), "the first eight in view start, in order, and no overscan");
        CHECK_EQ(queue.startedCount(), 8, "every slot");
        CHECK_EQ(queue.backgroundCount(), 0, "none of them background");
        queue.finished("v1");
        CHECK(drainSlots(queue, kEight) == Names{"v9"}, "one back, and the next in view takes it");
    }

    {
        g_context = "overscan only while fewer than 4 are background";
        Queue queue;
        queue.setWanted(kA, {}, wants(numbered("o", 1, 10)));
        CHECK(drainSlots(queue, kEight) == numbered("o", 1, 4), "four start");
        CHECK_EQ(queue.startedCount(), 4, "with four of the eight free");
        CHECK_EQ(queue.backgroundCount(), 4, "all four background");
        CHECK(!queue.popNext(kEight), "and the fifth is refused");
        queue.finished("o1");
        CHECK(drainSlots(queue, kEight) == Names{"o5"}, "one back, one more starts");
        CHECK(!queue.popNext(kEight), "and no more");
    }

    {
        g_context = "a key that leaves the view counts as background";
        Queue queue;
        queue.setWanted(kA, wants(numbered("a", 1, 8)), {});
        CHECK(drainSlots(queue, kEight) == numbered("a", 1, 8), "eight in view start");
        queue.setWanted(kA, wants(numbered("b", 1, 8)), wants(numbered("bo", 1, 4)));
        CHECK_EQ(queue.backgroundCount(), 8, "the old view's loads are background now");
        CHECK(drainSlots(queue, kEight).empty(), "and the new view starts none");
        Names started;
        bool overscanPastFour = false;
        for (const std::string &old : numbered("a", 1, 8)) {
            queue.finished(old);
            const size_t background = queue.backgroundCount();
            for (const std::string &key : drainSlots(queue, kEight)) {
                started.push_back(key);
                if (key.rfind("bo", 0) == 0 && background >= 4) overscanPastFour = true;
            }
        }
        CHECK(started == numbered("b", 1, 8), "as the old ones finish, the new view's keys start in order");
        CHECK(!overscanPastFour, "and no overscan with four background or more");
        CHECK_EQ(queue.backgroundCount(), 0, "the old ones are all back");

        // A new view with fewer keys than the old one left, so slots come free while the old ones still run.
        Queue fewer;
        fewer.setWanted(kA, wants(numbered("a", 1, 8)), {});
        (void)drainSlots(fewer, kEight);
        fewer.setWanted(kA, wants({"b1", "b2"}), wants(numbered("bo", 1, 4)));
        Names afterEach;
        for (const std::string &old : numbered("a", 1, 6)) {
            fewer.finished(old);
            const Names keys = drainSlots(fewer, kEight);
            afterEach.push_back(keys.empty() ? "-" : keys.front());
            CHECK(keys.size() <= 1, "one slot, one start");
        }
        CHECK((afterEach == Names{"b1", "b2", "-", "-", "bo1", "bo2"}),
              "the view first, then nothing while the old view's background is four or more, then overscan");
        CHECK_EQ(fewer.backgroundCount(), 4, "two of the old view's and two overscan");
    }

    {
        g_context = "overscan alone leaves room";
        Queue queue;
        queue.setWanted(kA, {}, wants(numbered("o", 1, 6)));
        CHECK(drainSlots(queue, kEight) == numbered("o", 1, 4), "four overscan running");
        queue.setWanted(kA, wants(numbered("v", 1, 4)), wants(numbered("o", 1, 6)));
        CHECK(drainSlots(queue, kEight) == numbered("v", 1, 4), "four new keys in view start at once");
        CHECK_EQ(queue.startedCount(), 8, "eight out");
    }

    {
        g_context = "two panels share the slots by rank";
        Queue queue;
        queue.setWanted(kA, wants(numbered("a", 1, 6)), {});
        queue.setWanted(kB, wants(numbered("b", 1, 6)), {});
        CHECK((drainSlots(queue, kEight) == Names{"a1", "b1", "a2", "b2", "a3", "b3", "a4", "b4"}),
              "they take turns, eight at once");

        Queue covers;
        covers.setWanted(kA, wants({"c#128", "d#128"}), {});
        covers.setWanted(kB, wants({"c#308", "d#308", "e#308"}), {});
        CHECK((drainSlots(covers, kEight) == Names{"c#128", "d#128", "e#308"}),
              "one load per cover still holds, with slots to spare");
        covers.finished("c#128");
        const auto again = covers.popNextRead();
        CHECK(again && again->key == "c#308", "and once it's back, another size goes back to the store first");
    }

    {
        // G2's one change, pinned by the constant itself rather than a literal (BC-F): eight at once, overscan held back
        // at four background. The return trial's case: with five keys in view, all five start and the free slots take
        // three overscan keys; and once the view is left, all eight run on as background (D64), as no cap holds them.
        g_context = "the shipped slots";
        CHECK_EQ(kArtLoadSlots.total, 8, "eight loads at once (G2, D242)");
        CHECK_EQ(kArtLoadSlots.background, 4, "overscan waits once four loads are background");
        Queue queue;
        queue.setWanted(kA, wants(numbered("v", 1, 5)), wants(numbered("o", 1, 10)));
        Names expected = numbered("v", 1, 5);
        for (const std::string &key : numbered("o", 1, 3)) expected.push_back(key);
        CHECK(drainSlots(queue, kArtLoadSlots) == expected, "five in view, then three overscan in the slots left");
        CHECK_EQ(queue.backgroundCount(), 3, "three background");
        queue.setWanted(kA, {}, {});
        CHECK_EQ(queue.backgroundCount(), 8, "the view left: all eight background, each keeping its slot");
        CHECK(!queue.popNext(kArtLoadSlots), "and nothing more starts");
    }

    {
        g_context = "{4, 4} equals today";
        // Today's pumpLoads: popNext() while fewer than four are out. Two queues take the same random wants, answers and
        // closes, and start the same keys at every pump, or this counts where they part.
        size_t parted = 0, starts = 0, overscanStarts = 0, capped = 0;
        for (uint64_t seed = 1; seed <= 60; seed++) {
            uint64_t rng = seed;
            Plain today, slotted;
            Names readsOut, loadsOut;
            bool apart = false;
            const auto pump = [&]() {
                while (!apart) {
                    const auto a = today.popNextRead();
                    const auto b = slotted.popNextRead();
                    if (a.has_value() != b.has_value() || (a && (a->key != b->key || a->tier != b->tier))) apart = true;
                    if (!a || apart) break;
                    readsOut.push_back(a->key);
                }
                while (!apart) {
                    std::optional<Plain::Start> a;
                    if (today.startedCount() < 4) {
                        a = today.popNext();
                    } else {
                        capped++;
                    }
                    const auto b = slotted.popNext(kFour);
                    if (a.has_value() != b.has_value() || (a && (a->key != b->key || a->tier != b->tier))) apart = true;
                    if (!a || apart) break;
                    starts++;
                    if (a->tier == ArtTier::Overscan) overscanStarts++;
                    loadsOut.push_back(a->key);
                }
            };
            const auto randomKeys = [&]() {
                Names keys;
                const size_t count = below(rng, 9);
                for (size_t i = 0; i < count; i++) {
                    keys.push_back("c" + std::to_string(below(rng, 14)) + (below(rng, 4) == 0 ? "#256" : "#128"));
                }
                return keys;
            };
            for (int op = 0; op < 300 && !apart; op++) {
                switch (below(rng, 8)) {
                    case 0:
                    case 1: {
                        const Queue::PanelId panel = below(rng, 2) == 0 ? kA : kB;
                        const Names visible = randomKeys();
                        const Names overscan = randomKeys();
                        today.setWanted(panel, wants(visible), wants(overscan));
                        slotted.setWanted(panel, wants(visible), wants(overscan));
                        break;
                    }
                    case 2:
                    case 3:
                    case 4:
                        if (!readsOut.empty()) {
                            const size_t at = below(rng, readsOut.size());
                            const std::string key = readsOut[at];
                            readsOut.erase(readsOut.begin() + (int64_t)at);
                            const bool found = below(rng, 3) == 0;
                            today.readFinished(key, found);
                            slotted.readFinished(key, found);
                        }
                        break;
                    case 5:
                        if (!loadsOut.empty()) {
                            const size_t at = below(rng, loadsOut.size());
                            const std::string key = loadsOut[at];
                            loadsOut.erase(loadsOut.begin() + (int64_t)at);
                            if (below(rng, 4) == 0) {
                                today.finishedWithNoImage(key);
                                slotted.finishedWithNoImage(key);
                            } else {
                                today.finished(key);
                                slotted.finished(key);
                            }
                        }
                        break;
                    case 6:
                        if (below(rng, 4) == 0) {
                            const Queue::PanelId panel = below(rng, 2) == 0 ? kA : kB;
                            today.removePanel(panel);
                            slotted.removePanel(panel);
                        }
                        break;
                    default:
                        if (!readsOut.empty()) {
                            const std::string key = readsOut[below(rng, readsOut.size())];
                            today.readDropped(key);
                            slotted.readDropped(key);
                        }
                        break;
                }
                pump();
            }
            if (apart) parted++;
        }
        CHECK_EQ(parted, 0, "seeds where the two started different keys");
        CHECK(starts > 1000, "and they started plenty");
        CHECK(overscanStarts > 100, "overscan among them");
        CHECK(capped > 100, "with all four slots taken often");
    }

    {
        g_context = "fake fetcher";
        const std::vector<FakeKey> step = measuredGridStep();
        const Replayed four = replayFetches(step, kFour);
        const Replayed eight = replayFetches(step, kEight);
        CHECK_EQ(roundedMs(four.lastVisibleUs), 3676, "the measured Grid view's last cover in view, at {4, 4}");
        CHECK_EQ(roundedMs(eight.lastVisibleUs), 2202, "and at {8, 4}");
        for (const Replayed *run : {&four, &eight}) {
            CHECK_EQ(run->starts, step.size(), "every key loads");
            CHECK_EQ(run->pastTotal, 0, "never more than total out");
            CHECK_EQ(run->overscanPastBackground, 0, "every overscan start had fewer than background");
            CHECK_EQ(run->visibleWaitedFree, 0, "no key in view waited with a slot free");
            CHECK_EQ(run->backgroundMiscounted, 0, "and the queue's background is the overscan running");
        }

        // Random views at other widths: the same rules hold whatever the durations.
        size_t pastTotal = 0, overscanPast = 0, waited = 0, miscounted = 0, starts = 0, overscanStarts = 0;
        const ArtLoadSlots widths[] = {{4, 4}, {8, 4}, {6, 2}, {8, 8}, {3, 1}, {1, 1}};
        for (uint64_t seed = 1; seed <= 40; seed++) {
            uint64_t rng = seed * 7919;
            std::vector<FakeKey> keys;
            const size_t visible = 1 + below(rng, 30), overscan = below(rng, 30);
            for (size_t i = 0; i < visible + overscan; i++) {
                keys.push_back(FakeKey{i < visible, (int64_t)below(rng, 200000), 30000 + (int64_t)below(rng, 4000000)});
            }
            for (const ArtLoadSlots &slots : widths) {
                const Replayed run = replayFetches(keys, slots);
                pastTotal += run.pastTotal;
                overscanPast += run.overscanPastBackground;
                waited += run.visibleWaitedFree;
                miscounted += run.backgroundMiscounted;
                starts += run.starts;
                overscanStarts += run.overscanStarts;
                if (run.starts != keys.size()) pastTotal++;
            }
        }
        CHECK_EQ(pastTotal, 0, "random views: never more than total out, and every key loads");
        CHECK_EQ(overscanPast, 0, "random views: every overscan start had fewer than background");
        CHECK_EQ(waited, 0, "random views: no key in view waited with a slot free");
        CHECK_EQ(miscounted, 0, "random views: the queue's background is the overscan running");
        CHECK(starts > 1000 && overscanStarts > 300, "random views: plenty of starts, overscan among them");
    }

    TEST_MAIN_END();
}
