//
//  ArtRequestQueueTests.cpp
//  foo_simplaylist_mac
//
//  Who loads next when two panels share one cache: disjoint visible ranges, scrolling one panel,
//  closing one with the other's loads pending, and a load nobody wants any more. And the store first:
//  a key is looked for there, and only loads if it isn't there, and a load that's stuck holds no read up.
//  And one load for a cover, whatever sizes are wanted.
//

#include "TestHarness.h"
#include "../src/Core/ArtRequestQueue.h"

#include <cstdlib>

using namespace simplaylist::art;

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

    TEST_MAIN_END();
}
