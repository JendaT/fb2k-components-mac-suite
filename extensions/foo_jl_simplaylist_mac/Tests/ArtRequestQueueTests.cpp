//
//  ArtRequestQueueTests.cpp
//  foo_simplaylist_mac
//
//  Who loads next when two panels share one cache: disjoint visible ranges, scrolling one panel,
//  closing one with the other's loads pending, and what an abort leaves behind.
//

#include "TestHarness.h"
#include "../src/Core/ArtRequestQueue.h"

#include <cstdlib>

using namespace simplaylist::art;

namespace {

using Queue = ArtRequestQueue<int>;
using Names = std::vector<std::string>;

const Queue::PanelId kA = 1;
const Queue::PanelId kB = 2;

// The payload is its key's number, or 0, so a test can see it came with the key.
std::vector<Queue::Want> wants(const Names &keys) {
    std::vector<Queue::Want> list;
    for (const std::string &key : keys) list.push_back(Queue::Want{key, atoi(key.c_str() + 1)});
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

Names sorted(Names names) {
    std::sort(names.begin(), names.end());
    return names;
}

}  // namespace

int main() {
    {
        g_context = "one panel";
        Queue queue;
        CHECK(!queue.popNext(), "nothing wanted");
        CHECK(queue.setWanted(kA, wants({"v1", "v2"}), wants({"o1", "o2"})).empty(), "nothing to abort");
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
        (void)queue.setWanted(kA, wants({"a1", "a2", "a3"}), wants({"ao"}));
        (void)queue.setWanted(kB, wants({"b1", "b2"}), wants({"bo"}));
        CHECK((drain(queue) == Names{"a1", "b1", "a2", "b2", "a3", "ao", "bo"}),
              "they take turns, each in its order, everything in view before any overscan");
    }

    {
        g_context = "a long list doesn't hold another panel back";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1", "a2", "a3", "a4", "a5", "a6"}), {});
        CHECK(drain(queue, 2) == (Names{"a1", "a2"}), "panel A has started two");
        (void)queue.setWanted(kB, wants({"b1"}), {});
        CHECK(drain(queue, 1) == Names{"b1"}, "panel B's first comes before panel A's third");
        queue.finished("a1", true);
        queue.finished("a2", true);
        CHECK(drain(queue, 1) == Names{"a3"}, "and panel A's order holds after that");
    }

    {
        g_context = "a key both panels want";
        Queue queue;
        (void)queue.setWanted(kA, wants({"x1", "a1"}), {});
        (void)queue.setWanted(kB, wants({"b1", "x1"}), {});
        CHECK((drain(queue) == Names{"x1", "b1", "a1"}), "it starts once, at its best place");
        CHECK(queue.isWanted(kA, "x1") && queue.isWanted(kB, "x1"), "and both want it");
        CHECK_EQ(queue.pendingVisible(), 3, "and it counts once");
    }

    {
        g_context = "a key that's in view for one and near the view for the other";
        Queue queue;
        (void)queue.setWanted(kA, {}, wants({"x1"}));
        (void)queue.setWanted(kB, wants({"x1"}), {});
        const auto next = queue.popNext();
        CHECK(next && next->key == "x1" && next->tier == ArtTier::Visible, "in view wins");
        CHECK(!queue.popNext(), "and once is enough");
        CHECK(queue.isWantedVisible("x1"), "it's in view");
    }

    {
        g_context = "the same track twice in a panel";
        Queue queue;
        (void)queue.setWanted(kA, wants({"x1", "x1"}), wants({"x1"}));
        CHECK(drain(queue) == Names{"x1"}, "one load");
        CHECK_EQ(queue.pendingVisible(), 1, "one key");
        queue.finished("x1", true);
        CHECK(!queue.isWanted(kA, "x1"), "and an answer takes all of it");
        CHECK(!queue.popNext(), "so it doesn't start again");
    }

    {
        g_context = "scrolling one panel";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1", "a2", "a3"}), {});
        (void)queue.setWanted(kB, wants({"b1", "b2", "b3"}), {});
        CHECK((drain(queue, 3) == Names{"a1", "b1", "a2"}), "a1, a2 and b1 have started");

        const Names aborts = queue.setWanted(kA, wants({"a2", "a7"}), {});
        CHECK(aborts == Names{"a1"}, "only what's started and left panel A");
        CHECK((drain(queue) == Names{"a7", "b2", "b3"}), "a3 is gone with no trace, panel B's order holds");
        CHECK(queue.isWanted(kB, "b1"), "panel B's running load isn't touched");
        CHECK(!queue.isWanted(kA, "a3"), "a key that left isn't wanted");
    }

    {
        g_context = "scrolling past a key the other panel still shows";
        Queue queue;
        (void)queue.setWanted(kA, wants({"x1"}), {});
        (void)queue.setWanted(kB, wants({"x1"}), {});
        CHECK(drain(queue) == Names{"x1"}, "started");
        CHECK(queue.setWanted(kA, wants({"a2"}), {}).empty(), "no abort while panel B wants it");
        CHECK(queue.setWanted(kB, wants({"b2"}), {}) == Names{"x1"}, "the last panel to let go aborts it");
        CHECK(queue.setWanted(kB, wants({"b3"}), {}).empty(), "and once only");
    }

    {
        g_context = "closing a panel with the other's loads pending";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1", "x1", "a2"}), wants({"ao"}));
        (void)queue.setWanted(kB, wants({"b1", "x1", "b2"}), {});
        CHECK((drain(queue, 3) == Names{"a1", "b1", "x1"}), "three out, one shared");

        CHECK(queue.removePanel(kA) == Names{"a1"}, "only what nobody else wants");
        CHECK(!queue.isWanted(kA, "a2"), "its keys are gone");
        CHECK(queue.isWanted(kB, "x1"), "the shared one is still wanted");
        CHECK(drain(queue) == Names{"b2"}, "panel B carries on, and panel A's keys never start");
        CHECK(queue.removePanel(kA).empty(), "closing it twice does nothing");

        queue.finished("a1", false);
        queue.finished("x1", true);
        queue.finished("b1", true);
        queue.finished("b2", true);
        CHECK(!queue.popNext(), "nothing is left");
        CHECK_EQ(queue.startedCount(), 0, "nothing's out");
        CHECK_EQ(queue.pendingVisible(), 0, "and nothing's pending");
    }

    {
        g_context = "closing a panel that only just asked";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1"}), {});
        (void)queue.setWanted(kB, wants({"b1"}), {});
        CHECK(queue.removePanel(kA).empty(), "nothing had started");
        CHECK(drain(queue) == Names{"b1"}, "and panel B is first now");
    }

    {
        g_context = "an abort comes back";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1"}), {});
        CHECK(drain(queue) == Names{"a1"}, "started");
        CHECK(queue.setWanted(kA, {}, {}) == Names{"a1"}, "abort");
        CHECK_EQ(queue.startedCount(), 1, "it's still out");
        CHECK_EQ(queue.pendingVisible(), 0, "and nobody is waiting for it");
        queue.finished("a1", false);
        CHECK_EQ(queue.startedCount(), 0, "back");
        CHECK(!queue.popNext(), "and with nobody wanting it, gone");
    }

    {
        g_context = "wanted again before an abort comes back";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1"}), {});
        (void)drain(queue);
        CHECK(queue.setWanted(kA, {}, {}) == Names{"a1"}, "abort");
        CHECK(queue.setWanted(kA, wants({"a1"}), {}).empty(), "scrolled back");
        CHECK(!queue.popNext(), "not a second load alongside the first");
        CHECK_EQ(queue.pendingVisible(), 1, "it counts as pending");
        CHECK(queue.setWanted(kA, {}, {}).empty(), "away again, and its abort is on its way already");
        CHECK(queue.setWanted(kA, wants({"a1"}), {}).empty(), "and back");

        queue.finished("a1", false);
        CHECK(queue.isWanted(kA, "a1"), "aborted, and still wanted");
        CHECK(drain(queue) == Names{"a1"}, "so it starts again");
        CHECK(queue.setWanted(kA, {}, {}) == Names{"a1"}, "and this load has an abort of its own");
    }

    {
        g_context = "an answer that beat its abort";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1"}), {});
        (void)drain(queue);
        (void)queue.setWanted(kA, {}, {});
        (void)queue.setWanted(kA, wants({"a1"}), {});
        queue.finished("a1", true);
        CHECK(!queue.isWanted(kA, "a1"), "it got its answer");
        CHECK(!queue.popNext(), "so nothing starts");
    }

    {
        g_context = "an answer is for everyone, and not only for an image";
        Queue queue;
        (void)queue.setWanted(kA, wants({"x1"}), {});
        (void)queue.setWanted(kB, {}, wants({"x1"}));
        (void)drain(queue);
        queue.finished("x1", true);
        CHECK(!queue.isWanted(kA, "x1") && !queue.isWanted(kB, "x1"), "both lists let go");
        CHECK(!queue.popNext(), "and nothing starts again");
        CHECK_EQ(queue.pendingVisible(), 0, "or waits");
    }

    {
        g_context = "a key moves between the tiers while it runs";
        Queue queue;
        (void)queue.setWanted(kA, {}, wants({"o1"}));
        const auto started = queue.popNext();
        CHECK(started && started->tier == ArtTier::Overscan, "started as overscan");
        CHECK_EQ(queue.pendingVisible(), 0, "nobody's looking at it");
        CHECK(!queue.isWantedVisible("o1"), "and it isn't in view");
        CHECK(queue.setWanted(kA, wants({"o1"}), {}).empty(), "scrolled into view, and it isn't aborted");
        CHECK(!queue.popNext(), "or started twice");
        CHECK_EQ(queue.pendingVisible(), 1, "it counts now");
        CHECK(queue.isWantedVisible("o1"), "it's in view");
    }

    {
        g_context = "what the settled test reads";
        Queue queue;
        (void)queue.setWanted(kA, wants({"v1", "v2", "v3"}), wants({"o1", "o2"}));
        CHECK_EQ(queue.pendingVisible(), 3, "queued, in view");
        (void)drain(queue, 2);
        CHECK_EQ(queue.pendingVisible(), 3, "and running, in view");
        queue.finished("v1", true);
        CHECK_EQ(queue.pendingVisible(), 2, "an answer takes one off");
        (void)drain(queue);
        queue.finished("v2", true);
        queue.finished("v3", true);
        CHECK_EQ(queue.pendingVisible(), 0, "overscan isn't waited for");
        CHECK_EQ(queue.startedCount(), 2, "though it's still out");
    }

    {
        g_context = "what a plan's end waits for";
        Queue queue;
        (void)queue.setWanted(kA, wants({"v1"}), wants({"o1", "o2", "o3", "o4", "o5"}));
        (void)drain(queue, 4);
        queue.finished("v1", true);
        CHECK_EQ(queue.pendingVisible(), 0, "settled by now");
        CHECK(drain(queue, 1) == Names{"o4"}, "and overscan takes the slot");
        CHECK_EQ(queue.startedCount(), 4, "all four are overscan's");
        CHECK_EQ(queue.setWanted(kA, {}, {}).size(), 4, "the panel closes, and all four get their aborts");
        CHECK_EQ(queue.startedCount(), 4, "none is back, so none of the slots is free");
        CHECK(!queue.popNext(), "and the key that hadn't started is gone");
        for (const char *key : {"o1", "o2", "o3"}) queue.finished(key, false);
        CHECK_EQ(queue.startedCount(), 1, "one still out");
        queue.finished("o4", false);
        CHECK_EQ(queue.startedCount(), 0, "none out");
    }

    {
        g_context = "isWanted is per panel";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1"}), wants({"ao"}));
        CHECK(queue.isWanted(kA, "a1") && queue.isWanted(kA, "ao"), "both tiers");
        CHECK(!queue.isWanted(kB, "a1"), "not another's");
        CHECK(!queue.isWanted(99, "a1"), "not a panel it's never heard of");
    }

    {
        g_context = "a panel keeps its turn";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1"}), {});
        (void)queue.setWanted(kB, wants({"b1"}), {});
        (void)queue.setWanted(kA, wants({"a2"}), {});
        CHECK((drain(queue) == Names{"a2", "b1"}), "a new list doesn't send it to the back");
    }

    {
        g_context = "clear";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1", "a2"}), {});
        (void)queue.setWanted(kB, wants({"b1"}), {});
        (void)drain(queue, 1);
        queue.clear();
        CHECK(!queue.popNext(), "nothing to start");
        CHECK_EQ(queue.startedCount(), 0, "nothing out");
        CHECK_EQ(queue.pendingVisible(), 0, "nothing pending");
        CHECK(!queue.isWanted(kA, "a2"), "nothing wanted");
        queue.finished("a1", false);
        CHECK_EQ(queue.startedCount(), 0, "a load from before it comes back to nothing");
        (void)queue.setWanted(kA, wants({"a1"}), {});
        CHECK(drain(queue) == Names{"a1"}, "and the key can start again");
    }

    {
        g_context = "aborts come out sorted or not, but all of them";
        Queue queue;
        (void)queue.setWanted(kA, wants({"a1", "a2", "a3"}), wants({"a4"}));
        (void)drain(queue);
        CHECK((sorted(queue.setWanted(kA, wants({"a2"}), {})) == Names{"a1", "a3", "a4"}), "every one that left");
    }

    TEST_MAIN_END();
}
