//
//  LinkPlannerTests.cpp
//  foo_plorg
//
//  Unit tests for LinkPlanner (playlist links: the merge, playlist edits, item
//  ids). The random
//  tests are seeded, so every run does the same; another seed, and how many
//  times as many rounds, can be given as arguments. A failure prints the lists
//  that reproduce it.
//

#include "plorg/LinkPlanner.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <random>
#include <set>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;

typedef std::vector<std::string> List;
typedef std::set<std::string> Ids;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

// "a b c" -> the list a, b, c.
static List L(const std::string &text) {
    std::istringstream in(text);
    List out;
    std::string id;
    while (in >> id) out.push_back(id);
    return out;
}

template <typename Container>
static std::string joined(const Container &ids) {
    std::string out;
    for (const std::string &id : ids) {
        if (!out.empty()) out += ' ';
        out += id;
    }
    return "[" + out + "]";
}

static std::string joinedNumbers(const std::vector<size_t> &numbers) {
    List out;
    for (size_t n : numbers) out.push_back(std::to_string(n));
    return joined(out);
}

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

#define CHECK_LIST(got, want, what)                                              \
    do {                                                                         \
        g_checks++;                                                              \
        List _g = (got), _w = L(want);                                           \
        if (_g != _w) {                                                          \
            g_failures++;                                                        \
            printf("FAIL [%s] %s: got %s, expected %s\n", g_context.c_str(),     \
                   what, joined(_g).c_str(), joined(_w).c_str());                \
        }                                                                        \
    } while (0)

static LinkPlanInput inputFor(const char *hub, const char *remote, const char *baseHub,
                              const char *baseRemote) {
    LinkPlanInput in;
    in.hub = L(hub);
    in.remote = L(remote);
    in.baseHub = L(baseHub);
    in.baseRemote = L(baseRemote);
    return in;
}

static bool contains(const List &list, const std::string &id) {
    return std::find(list.begin(), list.end(), id) != list.end();
}

static std::map<std::string, size_t> countsOf(const List &list) {
    std::map<std::string, size_t> counts;
    for (const std::string &id : list) counts[id]++;
    return counts;
}

static const char *modeName(LinkMode mode) {
    return mode == LinkMode::Merge ? "Merge" : mode == LinkMode::TakeHub ? "TakeHub" : "TakeRemote";
}

static std::string described(const LinkPlanInput &in) {
    const char *order = in.order == LinkOrder::Auto ? "Auto" : in.order == LinkOrder::Hub ? "Hub" : "Remote";
    return "hub=" + joined(in.hub) + " remote=" + joined(in.remote) + " baseHub=" + joined(in.baseHub) +
           " baseRemote=" + joined(in.baseRemote) + " notInHub=" + joined(in.notInHub) +
           " notInRemote=" + joined(in.notInRemote) + " mode=" + modeName(in.mode) + " order=" + order +
           " firstSync=" + (in.firstSync ? "yes" : "no") +
           " remoteDuplicates=" + (in.remoteDuplicates ? "yes" : "no");
}

static std::string described(const LinkPlan &plan) {
    return "newHub=" + joined(plan.newHub) + " newRemote=" + joined(plan.newRemote) +
           " waitingHub=" + joined(plan.waitingHub) + " waitingRemote=" + joined(plan.waitingRemote) +
           " baseHubAfterHubHalf=" + joined(plan.baseHubAfterHubHalf);
}

// --- Random numbers: the same on every system, unlike std's distributions ---

class Random {
public:
    explicit Random(uint32_t seed) : engine_(seed) {}
    size_t below(size_t n) { return engine_() % n; }
    bool chance(size_t percent) { return below(100) < percent; }

private:
    std::mt19937 engine_;
};

// --- Reference model --------------------------------------------------------
//
// The merge rules once more, as close to their wording as possible: sets of
// (id, n-th copy), and lists built one insertion at a time.

typedef std::pair<std::string, size_t> Copy;
typedef std::vector<Copy> Copies;
typedef std::set<Copy> CopySet;

static Copies numbered(const List &list) {
    std::map<std::string, size_t> seen;
    Copies out;
    for (const std::string &id : list) out.push_back(Copy(id, ++seen[id]));
    return out;
}

static CopySet copySet(const List &list, bool duplicates) {
    CopySet out;
    for (const Copy &c : numbered(list)) out.insert(duplicates ? c : Copy(c.first, 1));
    return out;
}

static CopySet minus(const CopySet &a, const CopySet &b) {
    CopySet out;
    for (const Copy &c : a) {
        if (b.count(c) == 0) out.insert(c);
    }
    return out;
}

static Copies upTo(const Copies &copies, std::map<std::string, size_t> limit) {
    Copies out;
    for (const Copy &c : copies) {
        if (c.second <= limit[c.first]) out.push_back(c);
    }
    return out;
}

static List idsOf(const Copies &copies) {
    List out;
    for (const Copy &c : copies) out.push_back(c.first);
    return out;
}

// The copies of `a` that are also in `b` and `c`, in order.
static Copies inAll(const List &a, const List &b, const List &c) {
    CopySet inB = copySet(b, true), inC = copySet(c, true);
    Copies out;
    for (const Copy &copy : numbered(a)) {
        if (inB.count(copy) && inC.count(copy)) out.push_back(copy);
    }
    return out;
}

static Copies referenceWeave(const Copies &primary, const Copies &other, const CopySet &oneSided) {
    const CopySet inPrimary(primary.begin(), primary.end());
    Copies out = primary, common, leading;
    auto place = [&](const Copy &c) { return (size_t)(std::find(out.begin(), out.end(), c) - out.begin()); };
    for (const Copy &c : other) {
        if (inPrimary.count(c)) common.push_back(c);
    }
    const Copy *before = nullptr;
    for (const Copy &c : other) {
        if (inPrimary.count(c)) {
            before = &c;
            continue;
        }
        if (!before) {
            leading.push_back(c);
            continue;
        }
        Copy anchor = *before;
        if (oneSided.count(c)) {
            for (const Copy &same : common) {
                if (same.first == c.first && place(same) > place(anchor)) anchor = same;
            }
        }
        size_t at = place(anchor) + 1;
        while (at < out.size() && inPrimary.count(out[at]) == 0) at++;
        out.insert(out.begin() + (std::ptrdiff_t)at, c);
    }
    size_t at = common.empty() ? out.size() : place(common.front());
    out.insert(out.begin() + (std::ptrdiff_t)at, leading.begin(), leading.end());
    return out;
}

struct ReferencePlan {
    List hub, remote;
    bool conflict = false;
};

static ReferencePlan referencePlan(const LinkPlanInput &in) {
    const List none;
    const List &baseHub = in.firstSync ? none : in.baseHub;
    const List &baseRemote = in.firstSync ? none : in.baseRemote;
    const bool dups = in.remoteDuplicates;

    // Rules 2 and 6: what is gone.
    const CopySet h = copySet(in.hub, dups), r = copySet(in.remote, dups);
    const CopySet bh = copySet(baseHub, dups), br = copySet(baseRemote, dups);
    CopySet gone;
    if (in.mode == LinkMode::Merge) {
        gone = minus(minus(bh, h), minus(r, br));
        const CopySet fromRemote = minus(minus(br, r), minus(h, bh));
        gone.insert(fromRemote.begin(), fromRemote.end());
    } else if (in.mode == LinkMode::TakeHub) {
        for (const Copy &c : minus(r, h)) {
            if (in.notInHub.count(c.first) == 0) gone.insert(c);
        }
    } else {
        for (const Copy &c : minus(h, r)) {
            if (in.notInRemote.count(c.first) == 0) gone.insert(c);
        }
    }

    // Rules 3 and 5: how many copies each side gets.
    const CopySet onHub = copySet(in.hub, true), onRemote = copySet(in.remote, true);
    CopySet all = onHub;
    all.insert(onRemote.begin(), onRemote.end());
    std::map<std::string, size_t> toHub, toRemote;
    for (const Copy &c : all) {
        if (gone.count(dups ? c : Copy(c.first, 1))) continue;
        bool canBeAdded = dups || c.second == 1;
        if (onHub.count(c) || (canBeAdded && in.notInHub.count(c.first) == 0)) toHub[c.first]++;
        if (onRemote.count(c) || (canBeAdded && in.notInRemote.count(c.first) == 0)) toRemote[c.first]++;
    }
    CopySet oneSided;
    for (const Copy &c : all) {
        if (c.second > std::min(toHub[c.first], toRemote[c.first])) oneSided.insert(c);
    }

    // Rule 4: whose order.
    ReferencePlan plan;
    bool hubMoved = inAll(baseHub, in.hub, in.remote) != inAll(in.hub, baseHub, in.remote);
    bool remoteMoved = inAll(baseRemote, in.remote, in.hub) != inAll(in.remote, baseRemote, in.hub);
    bool differ = inAll(in.hub, in.remote, in.remote) != inAll(in.remote, in.hub, in.hub);
    plan.conflict = in.mode == LinkMode::Merge && hubMoved && remoteMoved && differ;
    bool remoteFirst;
    if (in.mode != LinkMode::Merge) remoteFirst = in.mode == LinkMode::TakeRemote;
    else if (in.order != LinkOrder::Auto) remoteFirst = in.order == LinkOrder::Remote;
    else if (in.firstSync) remoteFirst = true;
    else remoteFirst = plan.conflict || (remoteMoved && !hubMoved);

    const Copies hub = upTo(numbered(in.hub), toHub), remote = upTo(numbered(in.remote), toRemote);
    const Copies merged = remoteFirst ? referenceWeave(remote, hub, oneSided)
                                      : referenceWeave(hub, remote, oneSided);
    plan.hub = idsOf(upTo(merged, toHub));
    plan.remote = idsOf(referenceWeave(upTo(numbered(plan.hub), toRemote), remote, oneSided));
    return plan;
}

// --- Merge: the cases of the spec review ------------------------------------

static void testReviewCases(void) {
    {
        g_context = "review 1: take foobar2000's, remote half waits";
        LinkPlanInput in = inputFor("a", "a z", "a", "a");
        in.mode = LinkMode::TakeHub;
        LinkPlan now = planLink(in);
        CHECK_LIST(now.newHub, "a", "hub kept");
        CHECK_LIST(now.newRemote, "a", "z leaves the remote");
        CHECK_LIST(now.baseHubAfterHubHalf, "a z", "z stays in the hub's base");
        CHECK_LIST(now.baseRemoteAfterHubHalf, "a z", "remote base as read");

        LinkPlanInput later = in;
        later.mode = LinkMode::Merge;
        later.hub = now.newHub;
        later.baseHub = now.baseHubAfterHubHalf;
        later.baseRemote = now.baseRemoteAfterHubHalf;
        LinkPlan end = planLink(later);
        CHECK_LIST(end.newHub, "a", "z never enters the hub");
        CHECK_LIST(end.newRemote, "a", "z leaves the remote later");

        // The user adds another track to the hub while it waits.
        later.hub = L("a b");
        end = planLink(later);
        CHECK_LIST(end.newHub, "a b", "the new track stays, z still doesn't enter");
        CHECK_LIST(end.newRemote, "a b", "the new track is added, z leaves");
    }
    {
        g_context = "review 2: take the remote's, a can't be placed in the hub";
        LinkPlanInput in = inputFor("", "a", "a", "a");
        in.mode = LinkMode::TakeRemote;
        in.notInHub.insert("a");
        LinkPlan plan = planLink(in);
        CHECK_LIST(plan.newRemote, "a", "a stays on the remote");
        CHECK_LIST(plan.newHub, "", "not in the hub yet");
        CHECK_LIST(plan.waitingHub, "a", "waits for the hub");
        CHECK(plan.nothingToDo, "nothing to write");

        // Later, as a plain merge, first still waiting and then not.
        in.mode = LinkMode::Merge;
        in.baseHub = plan.baseHubAfterHubHalf;
        in.baseRemote = plan.baseRemoteAfterHubHalf;
        plan = planLink(in);
        CHECK_LIST(plan.newRemote, "a", "waiting is not removed");
        CHECK_LIST(plan.waitingHub, "a", "still waits");
        in.notInHub.clear();
        plan = planLink(in);
        CHECK_LIST(plan.newHub, "a", "arrives in the hub");
        CHECK_LIST(plan.newRemote, "a", "and stays on the remote");
    }
    {
        g_context = "review 3: the remote skipped a track";
        LinkPlanInput in = inputFor("a t9", "a", "a t9", "a");
        in.notInRemote.insert("t9");
        LinkPlan plan = planLink(in);
        CHECK_LIST(plan.newHub, "a t9", "t9 stays in the hub");
        CHECK_LIST(plan.newRemote, "a", "not tried again");
        CHECK_LIST(plan.waitingRemote, "t9", "listed as waiting");
        CHECK(plan.nothingToDo, "nothing to write");
        in.notInRemote.clear();
        plan = planLink(in);
        CHECK_LIST(plan.newHub, "a t9", "also without the refused list");
        CHECK_LIST(plan.newRemote, "a t9", "tried again");
    }
    {
        g_context = "review 4: lookup unknown";
        LinkPlanInput in = inputFor("t1 x", "t1", "t1", "t1");
        in.remote = {"", "t1"};
        LinkPlan plan = planLink(in);
        CHECK(plan.paused && plan.nothingToDo, "paused");
        CHECK(plan.newHub == in.hub && plan.newRemote == in.remote, "both lists as they are");
        CHECK(!plan.hubChanged && !plan.remoteChanged, "nothing to write");
        CHECK(plan.baseHubAfterHubHalf == in.baseHub && plan.baseRemoteAfterHubHalf == in.baseRemote,
              "bases kept");
        // An item the base knows is not looked up at all.
        int lookups = 0;
        List ids = assignIds({"key1"}, {{"t1", "key1"}}, {}, [&](const std::string &) {
            lookups++;
            return std::string();
        });
        CHECK_LIST(ids, "t1", "id from the base");
        CHECK(lookups == 0, "no lookup");
    }
    {
        g_context = "review 5: folder rule edited";
        List ids = assignIds({"key1", "key2"}, {{"/old/one", "key1"}}, {},
                             [](const std::string &native) { return "/new/" + native; });
        CHECK_LIST(ids, "/old/one /new/key2", "known item keeps its id, a new one gets the new rule's");
    }
    {
        g_context = "review 6: copies, remote without duplicates";
        LinkPlanInput in = inputFor("9 9", "", "9 9", "9");
        in.remoteDuplicates = false;
        LinkPlan plan = planLink(in);
        CHECK_LIST(plan.newHub, "", "both copies leave");
        CHECK_LIST(plan.newRemote, "", "9 does not come back");
        LinkPlanInput next = inputFor("", "", "", "");
        next.remoteDuplicates = false;
        CHECK(planLink(next).nothingToDo, "and stays away");
    }
    {
        g_context = "review 7: stale review";
        LinkPlanInput in = inputFor("a", "a b", "a", "a");
        LinkPlan shown = planLink(in);
        in.hub = L("a c");
        LinkPlan now = planLink(in);
        CHECK(contains(now.newHub, "c") && contains(now.newRemote, "c"), "c stays");
        CHECK(now.newHub != shown.newHub, "differs from what the window shows");
        in.mode = LinkMode::TakeRemote;
        CHECK_LIST(planLink(in).removeHub, "c", "take the remote's would remove it, so the window must refresh");
    }
    {
        g_context = "review 8: pending hub reorder, then the remote reorders";
        LinkPlanInput in = inputFor("b a c", "a b c", "a b c", "a b c");
        LinkPlan plan = planLink(in);
        CHECK_LIST(plan.newRemote, "b a c", "hub order goes to the remote");
        CHECK(!plan.orderConflict, "no conflict yet");
        in.remote = L("a c b");
        CHECK(planLink(in).orderConflict, "conflict, hub half never done");

        in = inputFor("b a c", "a c b", "", "");
        in.baseHub = plan.baseHubAfterHubHalf;
        in.baseRemote = plan.baseRemoteAfterHubHalf;
        plan = planLink(in);
        CHECK(plan.orderConflict, "conflict after the hub half");
        CHECK_LIST(plan.newHub, "a c b", "the remote's by default");
        in.order = LinkOrder::Hub;
        plan = planLink(in);
        CHECK_LIST(plan.newRemote, "b a c", "the hub's when asked for");
        CHECK(plan.orderConflict, "still reported, so the choice stays visible");
    }
    {
        g_context = "review 9: lost write";
        LinkPlanInput in = inputFor("a y", "a", "a y", "a y");
        CHECK_LIST(planLink(in).removeHub, "y", "with the bases after the write y would leave");
        in.baseHub = L("a");
        in.baseRemote = L("a");
        LinkPlan plan = planLink(in);
        CHECK_LIST(plan.newHub, "a y", "with the bases before it y stays");
        CHECK_LIST(plan.newRemote, "a y", "and is written again");
    }
    // Case 10 is the "later" check of the random tests.
}

// --- Merge: the rules --------------------------------------------------------

static void testMembership(void) {
    g_context = "membership";
    LinkPlan plan = planLink(inputFor("a b c x", "a c y", "a b c", "a b c"));
    CHECK_LIST(plan.newHub, "a c y x", "additions both ways, b gone");
    CHECK_LIST(plan.newRemote, "a c y x", "the same on the remote");
    CHECK_LIST(plan.addHub, "y", "added to the hub");
    CHECK_LIST(plan.removeHub, "b", "removed from the hub");
    CHECK_LIST(plan.addRemote, "x", "added to the remote");
    CHECK_LIST(plan.removeRemote, "", "already removed there");
    CHECK(plan.hubChanged && plan.remoteChanged && !plan.nothingToDo, "both change");
    CHECK(!plan.hubReordered && !plan.remoteReordered, "no track changes its place");

    plan = planLink(inputFor("a", "a b", "a b", "a"));
    CHECK_LIST(plan.newHub, "a b", "removed here, newly added there: stays");
    plan = planLink(inputFor("a b", "a", "a", "a b"));
    CHECK_LIST(plan.newRemote, "a b", "and the other way round");

    plan = planLink(inputFor("", "", "a b", "a b"));
    CHECK(plan.nothingToDo, "removed on both sides");
    plan = planLink(inputFor("a", "a", "", ""));
    CHECK(plan.nothingToDo, "added on both sides");
    plan = planLink(inputFor("", "", "", ""));
    CHECK(plan.nothingToDo && !plan.bigRemovalHub && !plan.bigRemovalRemote, "empty lists");
}

static void testWaiting(void) {
    g_context = "waiting";
    LinkPlanInput in = inputFor("a u", "a w", "a", "a");
    in.notInRemote = {"u"};
    in.notInHub = {"w"};
    LinkPlan plan = planLink(in);
    CHECK_LIST(plan.newHub, "a u", "u stays in the hub");
    CHECK_LIST(plan.newRemote, "a w", "w stays on the remote");
    CHECK_LIST(plan.waitingRemote, "u", "u waits");
    CHECK_LIST(plan.waitingHub, "w", "w waits");
    CHECK(plan.nothingToDo, "nothing to write");

    // Through a sync, and for as long as they wait.
    in.baseHub = plan.newHub;
    in.baseRemote = plan.newRemote;
    for (LinkMode mode : {LinkMode::Merge, LinkMode::TakeHub, LinkMode::TakeRemote}) {
        in.mode = mode;
        plan = planLink(in);
        CHECK(plan.nothingToDo, modeName(mode));
    }
    in.mode = LinkMode::Merge;
    in.notInRemote.clear();
    in.notInHub.clear();
    plan = planLink(in);
    CHECK_LIST(plan.newHub, "a w u", "w arrives");
    CHECK_LIST(plan.newRemote, "a w u", "u arrives");

    // A track already there stays although it could not be placed there now.
    in = inputFor("a b", "a b", "a b", "a b");
    in.notInRemote = {"a", "b"};
    in.notInHub = {"a", "b"};
    plan = planLink(in);
    CHECK(plan.nothingToDo && plan.waitingHub.empty() && plan.waitingRemote.empty(), "already there");
    // Removing it still works.
    in.hub = L("b");
    plan = planLink(in);
    CHECK_LIST(plan.newRemote, "b", "a removal reaches the other side");
}

static void testOrder(void) {
    g_context = "order";
    LinkPlan plan = planLink(inputFor("c a b", "a b c", "a b c", "a b c"));
    CHECK_LIST(plan.newRemote, "c a b", "only the hub reordered");
    CHECK(plan.remoteReordered && !plan.hubReordered && !plan.orderConflict, "remote is reordered");
    plan = planLink(inputFor("a b c", "c a b", "a b c", "a b c"));
    CHECK_LIST(plan.newHub, "c a b", "only the remote reordered");
    CHECK(plan.hubReordered && !plan.remoteReordered && !plan.orderConflict, "hub is reordered");
    plan = planLink(inputFor("b a c", "c a b", "a b c", "a b c"));
    CHECK(plan.orderConflict, "both, differently");
    CHECK_LIST(plan.newHub, "c a b", "the remote's order by default");
    plan = planLink(inputFor("b a c", "b a c", "a b c", "a b c"));
    CHECK(plan.nothingToDo && !plan.orderConflict, "both, alike");

    plan = planLink(inputFor("a b c", "a x b y c z", "a b c", "a b c"));
    CHECK_LIST(plan.newHub, "a x b y c z", "new tracks go behind their neighbour");
    CHECK(!plan.hubReordered, "which is no reorder");
    plan = planLink(inputFor("a b", "x y a b", "a b", "a b"));
    CHECK_LIST(plan.newHub, "x y a b", "in front of the first one");
    plan = planLink(inputFor("a b", "x y", "", ""));
    CHECK_LIST(plan.newHub, "a b x y", "no neighbour: at the end");
    plan = planLink(inputFor("c n b a", "a x b c", "a b c", "a b c"));
    CHECK_LIST(plan.newRemote, "c n b a x", "new ones move along with their neighbour");

    // A reorder among tracks only one side has is no conflict.
    LinkPlanInput in = inputFor("u v a b", "b a", "v u a b", "a b");
    in.notInRemote = {"u", "v"};
    plan = planLink(in);
    CHECK(!plan.orderConflict, "waiting tracks reordered in the hub");
    CHECK_LIST(plan.newHub, "b u v a", "the remote's order");

    in = inputFor("b a", "a b", "", "");
    in.mode = LinkMode::TakeRemote;
    CHECK_LIST(planLink(in).newHub, "a b", "take the remote's: its order");
    in.mode = LinkMode::TakeHub;
    CHECK_LIST(planLink(in).newRemote, "b a", "take foobar2000's: its order");
}

static void testCopies(void) {
    g_context = "copies";
    LinkPlan plan = planLink(inputFor("a a b", "a b", "a b", "a b"));
    CHECK_LIST(plan.newRemote, "a a b", "a second copy goes over");
    CHECK_LIST(plan.addRemote, "a", "as one addition");
    plan = planLink(inputFor("a b", "a a b", "a a b", "a a b"));
    CHECK_LIST(plan.newRemote, "a b", "one copy removed");
    CHECK_LIST(plan.removeRemote, "a", "as one removal");
    plan = planLink(inputFor("a a a", "a a", "a a", "a a"));
    CHECK_LIST(plan.newRemote, "a a a", "a third copy");

    g_context = "copies, remote without duplicates";
    LinkPlanInput in = inputFor("a b a c", "a b c", "a b a c", "a b c");
    in.remoteDuplicates = false;
    plan = planLink(in);
    CHECK(plan.nothingToDo && plan.waitingRemote.empty(), "an extra hub copy is not missing");
    in.hub = L("a b c");
    CHECK(planLink(in).nothingToDo, "one copy less changes nothing");
    in.hub = L("b c");
    CHECK_LIST(planLink(in).newRemote, "b c", "the last copy gone: gone there too");
    in = inputFor("a b a c", "c b a", "a b a c", "a b c");
    in.remoteDuplicates = false;
    plan = planLink(in);
    CHECK_LIST(plan.newHub, "c b a a", "the remote's order, the extra copy behind the first");
    CHECK_LIST(plan.newRemote, "c b a", "remote as it is");
    in = inputFor("a x x b", "a b", "a b", "a b");
    in.remoteDuplicates = false;
    plan = planLink(in);
    CHECK_LIST(plan.newRemote, "a x b", "two new copies are one there");
    CHECK_LIST(plan.newHub, "a x x b", "and stay two here");
}

static void testModes(void) {
    g_context = "modes";
    LinkPlanInput in = inputFor("a h u", "a r w", "a", "a");
    in.notInRemote = {"u"};
    in.notInHub = {"w"};
    in.mode = LinkMode::TakeRemote;
    LinkPlan plan = planLink(in);
    CHECK_LIST(plan.newRemote, "a r w", "take the remote's: remote as it is");
    CHECK_LIST(plan.newHub, "a u r", "h goes, u can't be there and stays, w can't come");
    CHECK_LIST(plan.removeHub, "h", "one removed");
    in.mode = LinkMode::TakeHub;
    plan = planLink(in);
    CHECK_LIST(plan.newHub, "a h u", "take foobar2000's: hub as it is");
    CHECK_LIST(plan.newRemote, "a w h", "r goes, w can't be in foobar2000 and stays, u can't come");
    CHECK_LIST(plan.removeRemote, "r", "one removed");

    g_context = "first sync";
    in = inputFor("a b", "c a", "b", "z");
    in.firstSync = true;
    plan = planLink(in);
    CHECK_LIST(plan.newHub, "c a b", "everything, the remote's order, bases ignored");
    CHECK_LIST(plan.newRemote, "c a b", "the same there");
    in.mode = LinkMode::TakeRemote;
    plan = planLink(in);
    CHECK_LIST(plan.newHub, "c a", "the remote's tracks");
    in.mode = LinkMode::TakeHub;
    plan = planLink(in);
    CHECK_LIST(plan.newRemote, "a b", "foobar2000's tracks");
}

static void testBigRemoval(void) {
    g_context = "big removal";
    auto list = [](size_t count) {
        List out;
        for (size_t i = 0; i < count; i++) out.push_back("t" + std::to_string(i));
        return out;
    };
    auto removing = [&](size_t removed, size_t of) {
        LinkPlanInput in;
        in.baseHub = in.baseRemote = in.remote = list(of);
        in.hub = list(of - removed);
        return planLink(in).bigRemovalRemote;
    };
    CHECK(!removing(0, 5), "none");
    CHECK(!removing(2, 5), "2 of 5");
    CHECK(!removing(2, 3), "2 of 3");
    CHECK(removing(3, 14), "3 of 14 is more than a fifth");
    CHECK(!removing(3, 15), "3 of 15 is a fifth");
    CHECK(!removing(10, 100), "10 of 100");
    CHECK(removing(11, 100), "11 of 100");
    CHECK(removing(1, 1), "the only one");
    CHECK(removing(2, 2), "both");

    LinkPlanInput in;
    in.baseHub = in.baseRemote = in.hub = list(20);
    LinkPlan plan = planLink(in);
    CHECK(plan.bigRemovalHub && !plan.bigRemovalRemote, "the remote was emptied: big for the hub");
}

static void testHubBase(void) {
    g_context = "hub base";
    LinkPlan plan = planLink(inputFor("c a n b", "a b c z", "a b c z", "a b c z"));
    CHECK_LIST(plan.newRemote, "c a n b", "planned");
    CHECK_LIST(plan.baseHubAfterHubHalf, "a b n c z", "shared ones in the remote's order, z still to go");
    CHECK_LIST(hubBaseAfter(plan, L("c a n b"), L("c a n b")), "c a n b", "both halves done");

    // The hub did not take a track: it must not look removed there.
    plan = planLink(inputFor("a", "a y", "a", "a"));
    CHECK_LIST(plan.newHub, "a y", "y comes in");
    List base = hubBaseAfter(plan, L("a"), L("a y"));
    CHECK_LIST(base, "a", "base is what the hub holds");
    LinkPlanInput in = inputFor("a", "a y", "", "");
    in.baseHub = base;
    in.baseRemote = L("a y");
    CHECK_LIST(planLink(in).newRemote, "a y", "y stays on the remote");

    // The remote did not take a track off: it must not come back as new.
    plan = planLink(inputFor("a", "a z", "a z", "a z"));
    CHECK_LIST(plan.removeRemote, "z", "z goes");
    base = hubBaseAfter(plan, L("a"), L("a z"));
    CHECK_LIST(base, "a z", "z stays in the base");
    in = inputFor("a", "a z", "", "");
    in.baseHub = base;
    in.baseRemote = L("a z");
    CHECK_LIST(planLink(in).newHub, "a", "z does not come back");

    // A copy that was taken off is not in the base.
    plan = planLink(inputFor("z", "z z", "z z", "z z"));
    CHECK_LIST(hubBaseAfter(plan, L("z"), L("z")), "z", "one copy left on both");
    CHECK_LIST(hubBaseAfter(plan, L("z"), L("z z")), "z z", "the other one still there");
    // Something the remote got meanwhile is its own addition.
    CHECK_LIST(hubBaseAfter(plan, L("z"), L("z q")), "z", "q is new there");
}

// --- editList -----------------------------------------------------------------

// pfc::reorder, which is what the playlist does with an order.
static void reorderLikeSDK(List &list, const std::vector<size_t> &order) {
    std::vector<bool> done(order.size(), false);
    for (size_t n = 0; n < order.size(); n++) {
        size_t next = order[n];
        if (next == n || done[n]) continue;
        size_t prev = n;
        do {
            std::swap(list[prev], list[next]);
            done[next] = true;
            prev = next;
            next = order[next];
        } while (next != n);
    }
}

static bool isPermutation(std::vector<size_t> order, size_t count) {
    if (order.size() != count) return false;
    std::sort(order.begin(), order.end());
    for (size_t i = 0; i < count; i++) {
        if (order[i] != i) return false;
    }
    return true;
}

// The three calls: playlist_remove_items, playlist_add_items,
// playlist_reorder_items.
static bool editGives(const List &from, const List &to, const ListEdit &edit) {
    if (!std::is_sorted(edit.remove.begin(), edit.remove.end())) return false;
    if (!std::is_sorted(edit.append.begin(), edit.append.end())) return false;
    std::vector<bool> mask(from.size(), false);
    for (size_t i : edit.remove) {
        if (i >= from.size() || mask[i]) return false;
        mask[i] = true;
    }
    List list;
    for (size_t i = 0; i < from.size(); i++) {
        if (!mask[i]) list.push_back(from[i]);
    }
    for (size_t i : edit.append) {
        if (i >= to.size()) return false;
        list.push_back(to[i]);
    }
    if (!edit.order.empty()) {
        if (!isPermutation(edit.order, list.size())) return false;
        const List before = list;
        reorderLikeSDK(list, edit.order);
        for (size_t i = 0; i < list.size(); i++) {
            if (list[i] != before[edit.order[i]]) return false;
        }
    }
    return list == to;
}

static void testEditList(uint32_t seed) {
    g_context = "editList";
    struct {
        const char *from, *to;
        size_t removes, appends;
        bool reorders;
    } cases[] = {
        {"", "", 0, 0, false},
        {"a b c", "a b c", 0, 0, false},
        {"", "a b", 0, 2, false},
        {"a b", "", 2, 0, false},
        {"a b c", "a c", 1, 0, false},
        {"a b", "a b c", 0, 1, false},
        {"a b", "a c b", 0, 1, true},
        {"a b c", "b c a", 0, 0, true},
        {"a b c d e", "e x c a", 2, 1, true},
        {"a a b", "a b a", 0, 0, true},
        {"a b a b", "b", 3, 0, false},
        {"a", "a a a", 0, 2, false},
        {"a a a", "a", 2, 0, false},
        {"a b", "c d", 2, 2, false},
    };
    for (const auto &c : cases) {
        ListEdit edit = editList(L(c.from), L(c.to));
        std::string what = std::string("from [") + c.from + "] to [" + c.to + "]";
        CHECK(editGives(L(c.from), L(c.to), edit), (what + ": the calls give the list").c_str());
        CHECK(edit.remove.size() == c.removes, (what + ": removes").c_str());
        CHECK(edit.append.size() == c.appends, (what + ": appends").c_str());
        CHECK(edit.order.empty() != c.reorders, (what + ": reorder only when needed").c_str());
    }
    // A cycle, where an order and its inverse differ.
    ListEdit cycle = editList(L("a b c"), L("b c a"));
    CHECK(cycle.order == std::vector<size_t>({1, 2, 0}), "order[newPos] = old position");

    Random rnd(seed);
    const List ids = L("a b c d e f g h");
    for (int round = 0; round < 20000; round++) {
        List from, to;
        for (size_t n = rnd.below(9); n > 0; n--) from.push_back(ids[rnd.below(ids.size())]);
        for (size_t n = rnd.below(9); n > 0; n--) to.push_back(ids[rnd.below(ids.size())]);
        ListEdit edit = editList(from, to);
        g_checks++;
        if (!editGives(from, to, edit)) {
            g_failures++;
            printf("FAIL [editList] from=%s to=%s: remove=%s append=%s order=%s\n", joined(from).c_str(),
                   joined(to).c_str(), joinedNumbers(edit.remove).c_str(),
                   joinedNumbers(edit.append).c_str(), joinedNumbers(edit.order).c_str());
            if (g_failures > 10) return;
        }
    }
}

// --- assignIds ------------------------------------------------------------------

static void testAssignIds(void) {
    g_context = "assignIds";
    auto resolve = [](const std::string &native) { return "id-" + native; };
    auto offline = [](const std::string &) { return std::string(); };
    const std::vector<LinkBaseItem> base = {{"t1", "A"}, {"t2", "B"}, {"t2", "B"}, {"t3", "C"}, {"t4", "C"}};

    CHECK_LIST(assignIds({}, base, {}, resolve), "", "no items");
    CHECK_LIST(assignIds(L("B A N"), base, {}, resolve), "t2 t1 id-N", "known ones keep their id");
    CHECK_LIST(assignIds(L("C C"), base, {}, resolve), "t3 t4", "n-th copy, n-th id");
    CHECK_LIST(assignIds(L("C C C B B B"), base, {}, resolve), "t3 t4 t4 t2 t2 t2", "more copies than there were");
    List ids = assignIds(L("A N"), base, {}, offline);
    CHECK(ids.size() == 2 && ids[0] == "t1" && ids[1].empty(), "unknown stays unknown, known stays known");

    CHECK_LIST(assignIds(L("X B"), base, {{"X", "A"}}, resolve), "t1 t2", "replaced item takes the id over");
    CHECK_LIST(assignIds(L("Y"), base, {{"Y", "X"}, {"X", "A"}}, resolve), "t1", "replaced twice");
    CHECK_LIST(assignIds(L("X A"), base, {{"X", "A"}}, resolve), "id-X t1", "the old one is in the list again");
    CHECK_LIST(assignIds(L("B B A"), base, {{"B", "A"}}, resolve), "t2 t2 t1", "known comes before replaced");
    CHECK_LIST(assignIds(L("X"), base, {{"X", "Y"}, {"Y", "X"}}, resolve), "id-X", "a circle ends");
    CHECK_LIST(assignIds(L("X"), base, {{"X", "Z"}}, resolve), "id-X", "replaced something unknown");

    const std::vector<LinkBaseItem> unmatched = {{"hub:A", "A"}, {"remote:K", "K"}};
    CHECK_LIST(assignIds(L("A K"), unmatched, {}, resolve), "id-A id-K", "a waiting item finds its match");
    CHECK_LIST(assignIds(L("A K"), unmatched, {}, offline), "hub:A remote:K", "or keeps waiting");
}

// --- Random plans ---------------------------------------------------------------

static const List kIds = L("a b c d e f g");

// Removes, adds and moves a few. `copies`: an id may be there more than once.
static void shuffleABit(Random &rnd, List &list, const List &ids, bool copies, size_t most) {
    for (size_t n = rnd.below(most + 1); n > 0; n--) {
        size_t what = rnd.below(100);
        if (what < 35) {
            if (!list.empty()) list.erase(list.begin() + (std::ptrdiff_t)rnd.below(list.size()));
        } else if (what < 75) {
            const std::string &id = ids[rnd.below(ids.size())];
            if (copies || !contains(list, id)) list.insert(list.begin() + (std::ptrdiff_t)rnd.below(list.size() + 1), id);
        } else if (list.size() > 1) {
            std::string id = list[rnd.below(list.size())];
            list.erase(std::find(list.begin(), list.end(), id));
            list.insert(list.begin() + (std::ptrdiff_t)rnd.below(list.size() + 1), id);
        }
    }
}

static void dropCopies(List &list) {
    List out;
    for (const std::string &id : list) {
        if (!contains(out, id)) out.push_back(id);
    }
    list = out;
}

static LinkPlanInput randomInput(Random &rnd, const List &ids, size_t length) {
    LinkPlanInput in;
    const bool copies = rnd.chance(50);
    in.remoteDuplicates = rnd.chance(60);
    List base;
    for (size_t n = rnd.below(length); n > 0; n--) {
        const std::string &id = ids[rnd.below(ids.size())];
        if (copies || !contains(base, id)) base.push_back(id);
    }
    in.baseHub = in.baseRemote = base;
    if (rnd.chance(40)) shuffleABit(rnd, in.baseHub, ids, copies, 2);
    if (rnd.chance(40)) shuffleABit(rnd, in.baseRemote, ids, copies, 2);
    in.hub = in.baseHub;
    in.remote = in.baseRemote;
    shuffleABit(rnd, in.hub, ids, copies, 3);
    shuffleABit(rnd, in.remote, ids, copies, 3);
    if (!in.remoteDuplicates) {
        dropCopies(in.baseRemote);
        // Now and then a remote that has copies anyway.
        if (rnd.chance(95)) dropCopies(in.remote);
    }
    for (const std::string &id : ids) {
        if (rnd.chance(15)) in.notInRemote.insert(id);
        if (rnd.chance(15)) in.notInHub.insert(id);
    }
    in.firstSync = rnd.chance(10);
    size_t order = rnd.below(4);
    in.order = order == 0 ? LinkOrder::Hub : order == 1 ? LinkOrder::Remote : LinkOrder::Auto;
    return in;
}

static void checkPlan(const LinkPlanInput &in) {
    const LinkPlan plan = planLink(in);
    auto check = [&](bool ok, const std::string &what) {
        g_checks++;
        if (ok) return;
        g_failures++;
        if (g_failures > 10) return;
        printf("FAIL [%s] %s\n    %s\n    %s\n", g_context.c_str(), what.c_str(), described(in).c_str(),
               described(plan).c_str());
    };

    const ReferencePlan reference = referencePlan(in);
    check(plan.newHub == reference.hub && plan.newRemote == reference.remote,
          "reference says hub " + joined(reference.hub) + ", remote " + joined(reference.remote));
    check(plan.orderConflict == reference.conflict, "reference differs on the order conflict");

    // Planned again once both halves are done: nothing to do.
    LinkPlanInput again = in;
    again.mode = LinkMode::Merge;
    again.order = LinkOrder::Auto;
    again.firstSync = false;
    again.hub = again.baseHub = plan.newHub;
    again.remote = again.baseRemote = plan.newRemote;
    check(planLink(again).nothingToDo, "the planned result is not the end: " + described(planLink(again)));

    // Only the hub half done: the remote half, later, ends the same.
    LinkPlanInput later = again;
    later.remote = in.remote;
    later.baseHub = plan.baseHubAfterHubHalf;
    later.baseRemote = plan.baseRemoteAfterHubHalf;
    const LinkPlan end = planLink(later);
    check(end.newHub == plan.newHub && end.newRemote == plan.newRemote,
          "the remote half later ends differently: " + described(end));

    if (in.mode == LinkMode::TakeHub) check(plan.newHub == in.hub, "take foobar2000's changes the hub");
    if (in.mode == LinkMode::TakeRemote) check(plan.newRemote == in.remote, "take the remote's changes it");

    // Per id. Without remote duplicates all copies on a side count as one.
    auto hub = countsOf(in.hub), remote = countsOf(in.remote);
    auto baseHub = countsOf(in.baseHub), baseRemote = countsOf(in.baseRemote);
    auto newHub = countsOf(plan.newHub), newRemote = countsOf(plan.newRemote);
    auto as = [&](size_t copies) { return in.remoteDuplicates ? copies : std::min<size_t>(copies, 1); };
    Ids ids;
    for (const List *list : {&in.hub, &in.remote, &in.baseHub, &in.baseRemote, &plan.newHub, &plan.newRemote}) {
        ids.insert(list->begin(), list->end());
    }
    const bool merge = in.mode == LinkMode::Merge;
    for (const std::string &id : ids) {
        size_t most = std::max(hub[id], remote[id]);
        check(newHub[id] <= most && newRemote[id] <= most, id + ": more copies than any side had");

        // side: the one looked at; other: the one a change may come from.
        struct {
            const char *name;
            size_t had, has, other, baseSide, baseOther;
            bool canBeOnOther, otherWins;
        } sides[] = {
            {"hub", as(hub[id]), as(newHub[id]), as(remote[id]), as(baseHub[id]), as(baseRemote[id]),
             in.notInRemote.count(id) == 0, in.mode == LinkMode::TakeRemote},
            {"remote", as(remote[id]), as(newRemote[id]), as(hub[id]), as(baseRemote[id]), as(baseHub[id]),
             in.notInHub.count(id) == 0, in.mode == LinkMode::TakeHub},
        };
        for (const auto &s : sides) {
            if (s.has < s.had) {
                size_t lost = s.had - s.has;
                bool leftOther = merge && !in.firstSync && s.other < s.baseOther && lost <= s.baseOther - s.other;
                bool chosen = s.otherWins && s.canBeOnOther && s.other < s.had && lost <= s.had - s.other;
                check(leftOther || chosen, id + " leaves the " + s.name + " without a reason");
            }
            bool removedHere = merge && !in.firstSync && s.had < s.baseSide;
            bool addedThere = s.other > s.baseOther || s.other > s.baseSide;
            if (removedHere && !addedThere) check(s.has <= s.had, id + " was removed and comes back in the " + s.name);
        }
    }

    // Waiting: in one list, not (so often) in the other, and not placeable.
    auto waiting = [&](const List &list, const Ids &cantBe, std::map<std::string, size_t> &has,
                       std::map<std::string, size_t> &hasNot) {
        for (const std::string &id : list) {
            if (cantBe.count(id) == 0 || has[id] <= hasNot[id]) return false;
        }
        return true;
    };
    check(waiting(plan.waitingRemote, in.notInRemote, newHub, newRemote), "waitingRemote is wrong");
    check(waiting(plan.waitingHub, in.notInHub, newRemote, newHub), "waitingHub is wrong");
    if (in.notInHub.empty() && in.notInRemote.empty() && in.remoteDuplicates) {
        check(plan.newHub == plan.newRemote, "nothing waits, but the sides differ");
    }

    check(plan.hubChanged == (plan.newHub != in.hub) && plan.remoteChanged == (plan.newRemote != in.remote) &&
              plan.nothingToDo == (!plan.hubChanged && !plan.remoteChanged),
          "the flags are wrong");
    check(editGives(in.hub, plan.newHub, editList(in.hub, plan.newHub)), "the hub edit is wrong");
    for (const auto &c : {std::make_pair(&in.hub, &plan.newHub), std::make_pair(&in.remote, &plan.newRemote)}) {
        bool isHub = c.first == &in.hub;
        ListEdit edit = editList(*c.first, *c.second);
        check(edit.append.size() == (isHub ? plan.addHub : plan.addRemote).size() &&
                  edit.remove.size() == (isHub ? plan.removeHub : plan.removeRemote).size(),
              "the added and removed tracks are wrong");
    }
}

static void testRandomPlans(uint32_t seed, int times) {
    g_context = "random plans";
    Random rnd(seed);
    auto everyMode = [](LinkPlanInput in) {
        for (LinkMode mode : {LinkMode::Merge, LinkMode::TakeHub, LinkMode::TakeRemote}) {
            in.mode = mode;
            checkPlan(in);
        }
    };
    for (int round = 0; round < 30000 * times && g_failures <= 10; round++) everyMode(randomInput(rnd, kIds, 7));

    List manyIds;
    for (int i = 0; i < 80; i++) manyIds.push_back("t" + std::to_string(i));
    for (int round = 0; round < 300 * times && g_failures <= 10; round++) everyMode(randomInput(rnd, manyIds, 60));
}

// --- Random sessions --------------------------------------------------------------
//
// A link over time: edits on both sides, syncs with and without the remote
// half, lost writes, tracks that can't be placed for a while, a remote that
// refuses. Keeps its own record of what the user did since the last sync, and
// checks after each sync that nothing else left and nothing removed came back.

class Session {
public:
    explicit Session(uint32_t seed) : rnd_(seed), seed_(seed) {}

    void run() {
        remoteDuplicates_ = rnd_.chance(70);
        for (size_t steps = 1 + rnd_.below(14); steps > 0 && !failed_; steps--) step();
        // In the end everything can be placed and written.
        faults_ = false;
        notInHub_.clear();
        notInRemote_.clear();
        sync(LinkMode::Merge, rnd_.chance(50));
        sync(LinkMode::Merge, true);
        if (hub_ != remote_) fail("the sides are not the same in the end");
        LinkPlanInput in = input(LinkMode::Merge);
        if (!planLink(in).nothingToDo) fail("there is still something to do in the end");
        g_checks++;
    }

private:
    void step() {
        size_t what = rnd_.below(100);
        if (what < 30) {
            edit(hub_, removedHub_, addedHub_);
            trace("hub edited to " + joined(hub_));
        } else if (what < 55) {
            edit(remote_, removedRemote_, addedRemote_);
            trace("remote edited to " + joined(remote_));
        } else if (what < 65) {
            Ids &ids = rnd_.chance(50) ? notInHub_ : notInRemote_;
            const std::string &id = kIds[rnd_.below(kIds.size())];
            if (ids.erase(id) == 0) ids.insert(id);
            trace("can't be placed: hub " + joined(notInHub_) + ", remote " + joined(notInRemote_));
        } else if (what < 72) {
            if (writeCanBeLost_) loseWrite();
        } else if (what < 95) {
            sync(LinkMode::Merge, rnd_.chance(60));
        } else {
            // One after the other: compilers differ in which argument they work out first.
            const LinkMode mode = rnd_.chance(50) ? LinkMode::TakeHub : LinkMode::TakeRemote;
            const bool remoteToo = rnd_.chance(60);
            sync(mode, remoteToo);
        }
    }

    void edit(List &list, Ids &removed, Ids &added) {
        size_t what = rnd_.below(100);
        if (what < 35) {
            if (list.empty()) return;
            size_t at = rnd_.below(list.size());
            removed.insert(list[at]);
            list.erase(list.begin() + (std::ptrdiff_t)at);
        } else if (what < 80) {
            const std::string &id = kIds[rnd_.below(kIds.size())];
            if (contains(list, id)) return;
            list.insert(list.begin() + (std::ptrdiff_t)rnd_.below(list.size() + 1), id);
            added.insert(id);
        } else if (list.size() > 1) {
            size_t at = rnd_.below(list.size());
            std::string id = list[at];
            list.erase(list.begin() + (std::ptrdiff_t)at);
            list.insert(list.begin() + (std::ptrdiff_t)rnd_.below(list.size() + 1), id);
        }
    }

    LinkPlanInput input(LinkMode mode) const {
        LinkPlanInput in;
        in.hub = hub_;
        in.remote = remote_;
        in.baseHub = baseHub_;
        in.baseRemote = baseRemote_;
        in.notInHub = notInHub_;
        in.notInRemote = notInRemote_;
        in.mode = mode;
        in.remoteDuplicates = remoteDuplicates_;
        return in;
    }

    void sync(LinkMode mode, bool withRemoteHalf) {
        const LinkPlanInput in = input(mode);
        const LinkPlan plan = planLink(in);
        trace(std::string("sync ") + (withRemoteHalf ? "" : "(hub only) ") + described(in) + "\n        -> " +
              described(plan));
        checkSync(mode, plan);

        Ids leaving(remote_.begin(), remote_.end());  // to be removed on the remote still
        for (const std::string &id : plan.newRemote) leaving.erase(id);
        removedHub_.clear();
        removedRemote_.clear();
        addedHub_.clear();
        addedRemote_.clear();

        hub_ = plan.newHub;
        if (faults_ && !plan.addHub.empty() && rnd_.chance(10)) {
            const std::string &id = plan.addHub[rnd_.below(plan.addHub.size())];
            hub_.erase(std::find(hub_.begin(), hub_.end(), id));
            trace("the hub does not take " + id);
        }
        baseHub_ = hubBaseAfter(plan, hub_, remote_);
        baseRemote_ = remote_;
        writeCanBeLost_ = withRemoteHalf;
        if (!withRemoteHalf) {
            removedHub_ = leaving;
            return;
        }

        before_ = {remote_, baseHub_, baseRemote_, leaving};
        remote_ = plan.newRemote;
        if (faults_ && !plan.addRemote.empty() && rnd_.chance(15)) {
            const std::string &id = plan.addRemote[rnd_.below(plan.addRemote.size())];
            remote_.erase(std::find(remote_.begin(), remote_.end(), id));
            notInRemote_.insert(id);
            trace("the remote refuses " + id);
        }
        if (faults_ && !plan.removeRemote.empty() && rnd_.chance(15)) {
            const std::string &id = plan.removeRemote[rnd_.below(plan.removeRemote.size())];
            remote_.push_back(id);
            removedHub_.insert(id);
            trace("the remote keeps " + id);
        }
        baseHub_ = hubBaseAfter(plan, hub_, remote_);
        baseRemote_ = remote_;
    }

    void checkSync(LinkMode mode, const LinkPlan &plan) {
        g_checks++;
        Ids removed = removedHub_, added = addedHub_;
        removed.insert(removedRemote_.begin(), removedRemote_.end());
        added.insert(addedRemote_.begin(), addedRemote_.end());
        if (mode == LinkMode::Merge) {
            for (const std::string &id : removed) {
                if (added.count(id)) continue;
                if (contains(plan.newHub, id) || contains(plan.newRemote, id)) fail(id + " comes back");
            }
            for (const std::string &id : hub_) {
                if (!removed.count(id) && !contains(plan.newHub, id)) fail(id + " is lost in the hub");
            }
            for (const std::string &id : remote_) {
                if (!removed.count(id) && !contains(plan.newRemote, id)) fail(id + " is lost on the remote");
            }
        } else if (mode == LinkMode::TakeHub) {
            if (plan.newHub != hub_) fail("take foobar2000's changes the hub");
            for (const std::string &id : remote_) {
                bool stays = contains(hub_, id) || notInHub_.count(id) > 0;
                if (contains(plan.newRemote, id) != stays) fail("take foobar2000's: " + id);
            }
        } else {
            if (plan.newRemote != remote_) fail("take the remote's changes it");
            for (const std::string &id : hub_) {
                bool stays = contains(remote_, id) || notInRemote_.count(id) > 0;
                if (contains(plan.newHub, id) != stays) fail("take the remote's: " + id);
            }
        }
    }

    // The remote is back to what it was before the last write; the bases from
    // before it are used.
    void loseWrite() {
        remote_ = before_.remote;
        baseHub_ = before_.baseHub;
        baseRemote_ = before_.baseRemote;
        removedRemote_.clear();
        addedRemote_.clear();
        for (const std::string &id : before_.leaving) {
            if (!contains(hub_, id)) removedHub_.insert(id);
        }
        writeCanBeLost_ = false;
        trace("the write is lost, remote " + joined(remote_));
    }

    void trace(const std::string &line) { trace_ += "    " + line + "\n"; }

    void fail(const std::string &what) {
        if (failed_) return;
        failed_ = true;
        g_failures++;
        printf("FAIL [session %u] %s\n%s", seed_, what.c_str(), trace_.c_str());
    }

    Random rnd_;
    uint32_t seed_;
    bool remoteDuplicates_ = true, faults_ = true, failed_ = false;
    List hub_, remote_, baseHub_, baseRemote_;
    Ids notInHub_, notInRemote_;
    Ids removedHub_, removedRemote_, addedHub_, addedRemote_;  // by the user, since the last sync
    bool writeCanBeLost_ = false;
    struct {
        List remote, baseHub, baseRemote;
        Ids leaving;
    } before_;
    std::string trace_;
};

static void testRandomSessions(uint32_t seed, int times) {
    for (int i = 0; i < 20000 * times && g_failures <= 10; i++) Session(seed + (uint32_t)i).run();
}

// --- Long lists ---------------------------------------------------------------------

static void testLongLists(void) {
    g_context = "long lists";
    const size_t count = 40000;
    LinkPlanInput in;
    for (size_t i = 0; i < count; i++) {
        in.baseHub.push_back("/Volumes/Disk/Folder/Artist " + std::to_string(i) + "/Title.flac");
    }
    in.baseRemote = in.baseHub;
    in.hub = in.baseHub;
    in.remote.assign(in.baseRemote.rbegin(), in.baseRemote.rend());  // the remote turned it around
    for (size_t i = 0; i < count / 10; i++) {
        in.hub[i * 10] = "/Volumes/Disk/New/" + std::to_string(i) + ".flac";
        in.notInRemote.insert(in.hub[i * 10]);
    }
    std::vector<LinkBaseItem> base;
    for (const std::string &id : in.baseHub) base.push_back({id, "file://" + id});
    List natives;
    for (const std::string &id : in.hub) natives.push_back("file://" + id);

    auto start = std::chrono::steady_clock::now();
    LinkPlan plan = planLink(in);
    ListEdit edit = editList(in.hub, plan.newHub);
    List ids = assignIds(natives, base, {}, [](const std::string &native) { return native.substr(7); });
    double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();

    CHECK(plan.newHub.size() == count && plan.newRemote.size() == count - count / 10, "sizes");
    CHECK(plan.waitingRemote.size() == count / 10, "the new ones wait");
    CHECK(plan.bigRemovalRemote, "a tenth removed");
    CHECK(editGives(in.hub, plan.newHub, edit), "the edit gives the list");
    CHECK(ids == in.hub, "ids");
    // Takes a fraction of a second; quadratic work would take minutes.
    CHECK(seconds < 5, "40,000 items take too long");
    printf("LinkPlanner: %zu items planned in %.0f ms\n", count, seconds * 1000);
}

int main(int argc, char **argv) {
    uint32_t seed = argc > 1 ? (uint32_t)strtoul(argv[1], nullptr, 10) : 1;
    int times = argc > 2 ? atoi(argv[2]) : 1;

    testReviewCases();
    testMembership();
    testWaiting();
    testOrder();
    testCopies();
    testModes();
    testBigRemoval();
    testHubBase();
    testEditList(seed);
    testAssignIds();
    testRandomPlans(seed, times);
    testRandomSessions(seed, times);
    testLongLists();

    printf("LinkPlanner tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}
