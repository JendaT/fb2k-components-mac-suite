//
//  LinkPolicyTests.cpp
//  foo_plorg
//
//  Unit tests for LinkPolicy (what happens with a playlist link, and the bases
//  it keeps). The last
//  test plays a link through random edits, failed and lost writes and crashes,
//  and checks that no track is lost. It is seeded; another seed can be given as
//  an argument.
//

#include "plorg/LinkPolicy.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <random>
#include <set>
#include <sstream>
#include <string>
#include <vector>

using namespace jl::plorg;

typedef std::vector<std::string> List;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

static List L(const std::string &text) {
    std::istringstream in(text);
    List out;
    std::string id;
    while (in >> id) out.push_back(id);
    return out;
}

static std::string joined(const List &ids) {
    std::string out;
    for (const std::string &id : ids) out += (out.empty() ? "" : " ") + id;
    return "[" + out + "]";
}

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), std::string(what).c_str()); \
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

// Items whose native is the id with a mark of the side in front.
static LinkItems items(const std::string &ids, const std::string &side) {
    LinkItems out;
    for (const std::string &id : L(ids)) out.push_back({id, side + id});
    return out;
}

static LinkPlan planFor(const char *hub, const char *remote, const char *baseHub, const char *baseRemote,
                        LinkMode mode = LinkMode::Merge) {
    LinkPlanInput in;
    in.hub = L(hub);
    in.remote = L(remote);
    in.baseHub = L(baseHub);
    in.baseRemote = L(baseRemote);
    in.mode = mode;
    return planLink(in);
}

// --- Decisions ----------------------------------------------------------------

static void testDecide(void) {
    g_context = "decide";
    LinkFacts none;
    CHECK(decideLink(planFor("a b", "a b", "a b", "a b"), none) == LinkAction::Settle, "nothing changed");
    CHECK(decideLink(planFor("a b c", "a b", "a b", "a b"), none) == LinkAction::Write, "added in the hub");
    CHECK(decideLink(planFor("a", "a b", "a b", "a b"), none) == LinkAction::Write, "removed in the hub");
    CHECK(decideLink(planFor("b a", "a b", "a b", "a b"), none) == LinkAction::Write, "reordered in the hub");
    CHECK(decideLink(planFor("a b", "a b c", "a b", "a b"), none) == LinkAction::Review, "added on the remote");
    CHECK(decideLink(planFor("a b", "a", "a b", "a b"), none) == LinkAction::Review, "removed on the remote");
    CHECK(decideLink(planFor("a b", "b a", "a b", "a b"), none) == LinkAction::Review, "reordered on the remote");
    CHECK(decideLink(planFor("a", "a", "a b", "a b"), none) == LinkAction::Settle, "removed on both");

    LinkPlanInput unknown;
    unknown.hub = {"a", ""};
    unknown.remote = {"a"};
    unknown.baseHub = {"a"};
    unknown.baseRemote = {"a", "b"};
    CHECK(decideLink(planLink(unknown), none) == LinkAction::Pause, "an unknown track pauses");
    LinkFacts everything;
    everything.firstSync = everything.remoteIsNew = everything.remoteChanged = everything.hubUntrusted =
        everything.lostWrite = true;
    CHECK(decideLink(planLink(unknown), everything) == LinkAction::Pause, "and nothing overrides that");

    const LinkPlan added = planFor("a b c", "a b", "a b", "a b");
    LinkFacts f;
    f.firstSync = true;
    CHECK(decideLink(added, f) == LinkAction::Review, "first sync");
    f = none;
    f.remoteChanged = true;
    CHECK(decideLink(added, f) == LinkAction::Review, "the remote changed too");
    f = none;
    f.hubUntrusted = true;
    CHECK(decideLink(added, f) == LinkAction::Review, "after a crash");
    f = none;
    f.lostWrite = true;
    CHECK(decideLink(added, f) == LinkAction::Review, "after a lost write");
    f = none;
    f.unconfirmed = {"c"};
    CHECK(decideLink(added, f) == LinkAction::Review, "an unconfirmed match");
    f.unconfirmed = {"a", "z"};
    CHECK(decideLink(added, f) == LinkAction::Write, "unconfirmed, but not to be written");

    f = none;
    f.remoteIsNew = true;
    CHECK(decideLink(planFor("", "", "", ""), f) == LinkAction::Write, "an empty playlist is made too");
    f.firstSync = true;
    CHECK(decideLink(planFor("", "", "", ""), f) == LinkAction::Review, "but first looked at");

    const char *ten = "a b c d e f g h i j";
    CHECK(decideLink(planFor("a b c d e f g h", ten, ten, ten), none) == LinkAction::Write, "two of ten removed");
    CHECK(decideLink(planFor("a b c d e f g", ten, ten, ten), none) == LinkAction::Review, "three of ten removed");
    CHECK(decideLink(planFor("", "a", "a", "a"), none) == LinkAction::Review, "emptied");
    f = none;
    f.approvedRemovals = L("j i h");
    CHECK(decideLink(planFor("a b c d e f g", ten, ten, ten), f) == LinkAction::Write, "removed with approval");
    CHECK(decideLink(planFor("a b c d e f", ten, ten, ten), f) == LinkAction::Review, "more than approved");

    g_context = "approved removals";
    CHECK(removalsApproved({}, {}), "nothing");
    CHECK(removalsApproved(L("a a"), L("a b a")), "copies");
    CHECK(!removalsApproved(L("a a"), L("a b")), "one copy only");

    g_context = "same outcome";
    CHECK(sameOutcome(added, planFor("a b c", "a b", "a b", "a b")), "the same");
    CHECK(!sameOutcome(planFor("a", "a b", "", ""), planFor("a c", "a b", "", "")), "a track was added meanwhile");
}

static void testNothingPending(void) {
    g_context = "nothing pending";
    LinkRecord link;
    link.state = "ok";
    link.baseHub = items("a b", "h:");
    link.baseRemote = items("a b", "r:");
    CHECK(nothingPending(link, L("h:a h:b")), "in sync");
    CHECK(!nothingPending(link, L("h:a h:b h:c")), "track added");
    CHECK(!nothingPending(link, L("h:b h:a")), "reordered");
    link.baseRemote = items("a", "r:");
    CHECK(!nothingPending(link, L("h:a h:b")), "a half is owed");
    link.baseRemote = items("b a", "r:");
    CHECK(!nothingPending(link, L("h:a h:b")), "an order is owed");
    link.baseRemote = items("a b", "r:");
    for (int i = 0; i < 4; i++) {
        LinkRecord other = link;
        if (i == 0) other.state = "createPending";
        if (i == 1) other.firstSync = "merge";
        if (i == 2) other.lostWrite = true;
        if (i == 3) other.preWriteDoubtful = true;
        CHECK(!nothingPending(other, L("h:a h:b")), "state " + std::to_string(i));
    }

    g_context = "fingerprint";
    CHECK(listsFingerprint(L("a b"), L("c")) == listsFingerprint(L("a b"), L("c")), "stable");
    CHECK(listsFingerprint(L("a b"), L("c")) != listsFingerprint(L("a"), L("b c")), "sides apart");
    CHECK(listsFingerprint(L("a b"), {}) != listsFingerprint(L("ab"), {}), "items apart");
}

// --- Bases ---------------------------------------------------------------------

static void testBases(void) {
    g_context = "bases after the hub half";
    // c came from the remote; b was removed in the hub and is not off the remote yet.
    LinkPlan plan = planFor("a", "a b c", "a b", "a b");
    CHECK_LIST(plan.newHub, "a c", "planned hub");
    CHECK_LIST(plan.newRemote, "a c", "planned remote");
    LinkBases bases = basesAfter(plan, items("a c", "h:"), items("a b c", "r:"), items("a b", "h:"));
    CHECK_LIST(idsOf(bases.hub), "a c b", "hub ids");
    CHECK_LIST(nativesOf(bases.hub), "h:a h:c h:b", "with the location the removed one had");
    CHECK_LIST(nativesOf(bases.remote), "r:a r:b r:c", "remote as read");
    CHECK_LIST(planFor("a c", "a b c", "a c b", "a b c").newRemote, "a c", "the rest is done later");
    CHECK_LIST(planFor("a c", "a b c", "a c b", "a b c").newHub, "a c", "and nothing comes back");

    g_context = "bases after both halves";
    bases = basesAfter(plan, items("a c", "h:"), items("a c", "r:"), bases.hub);
    CHECK_LIST(nativesOf(bases.hub), "h:a h:c", "hub");
    CHECK_LIST(nativesOf(bases.remote), "r:a r:c", "remote");

    g_context = "a remote that did not take a track";
    plan = planFor("a t", "a", "a", "a");
    bases = basesAfter(plan, items("a t", "h:"), items("a", "r:"), items("a", "h:"));
    CHECK_LIST(idsOf(bases.hub), "a t", "hub base");
    CHECK_LIST(idsOf(bases.remote), "a", "remote base");
    CHECK_LIST(planFor("a t", "a", "a t", "a").newHub, "a t", "t stays in the hub");

    g_context = "copies";
    plan = planFor("a a", "a a", "", "");
    LinkItems hub = {{"a", "h:1"}, {"a", "h:2"}};
    bases = basesAfter(plan, hub, items("a a", "r:"), {});
    CHECK_LIST(nativesOf(bases.hub), "h:1 h:2", "each copy keeps its location");

    g_context = "trimmed base";
    LinkItems base = {{"a", "h:a"}, {"b", "h:b"}, {"a", "h:a"}, {"c", "h:c"}};
    CHECK_LIST(idsOf(trimmedBase(base, L("h:a h:c h:x"))), "a c", "what is not there is dropped");
    CHECK_LIST(idsOf(trimmedBase(base, L("h:a h:a h:b h:c"))), "a b a c", "all there");
    CHECK_LIST(idsOf(trimmedBase(base, {})), "", "nothing there");
    // Nothing missing in the hub is taken off the remote.
    CHECK_LIST(planFor("", "a b", "", "a b").newRemote, "a b", "an emptied hub empties nothing");

    g_context = "replaced items";
    LinkRecord link;
    link.baseHub = {{"a", "old"}, {"b", "x"}, {"a", "old"}};
    link.preWriteBaseHub = {{"a", "old"}};
    replaceHubItems(link, {{"old", "new"}});
    CHECK_LIST(nativesOf(link.baseHub), "new x old", "one item per replacement");
    CHECK_LIST(nativesOf(link.preWriteBaseHub), "new", "in the bases from before a write too");
    replaceHubItems(link, {{"old", "new"}, {"gone", "y"}, {"x", "z"}, {"z", "w"}});
    CHECK_LIST(nativesOf(link.baseHub), "new w new", "chains, unknown ones ignored");
    CHECK_LIST(idsOf(link.baseHub), "a b a", "ids stay");

    g_context = "hub after a crash";
    link.baseHub = items("a b c", "h:");
    link.preWriteBaseHub = items("a c", "h:");
    distrustHub(link, L("h:a h:b"));
    CHECK_LIST(idsOf(link.baseHub), "a b", "base");
    CHECK_LIST(idsOf(link.preWriteBaseHub), "a", "base from before the write");
}

static void testLostWrite(void) {
    g_context = "lost write";
    LinkRecord link;
    link.baseRemote = items("a y", "r:");
    CHECK(!writeWasLost(link, L("r:a")), "no write on record");
    link.preWriteValid = true;
    link.preWriteRemote = L("r:a");
    CHECK(writeWasLost(link, L("r:a")), "as before the write");
    CHECK(!writeWasLost(link, L("r:a r:y")), "as written");
    CHECK(!writeWasLost(link, L("r:y")), "another change");
    link.preWriteDoubtful = true;
    CHECK(writeWasLost(link, L("r:a r:z")), "Traktor was running already: any change");
    CHECK(!writeWasLost(link, L("r:a r:y")), "but not if it reads as written");
    link.preWriteDoubtful = false;
    link.preWriteRemote = L("r:a r:y");
    CHECK(!writeWasLost(link, L("r:a r:y")), "a write that changed nothing");

    link = LinkRecord();
    link.baseHub = items("a y", "h:");
    link.baseRemote = items("a", "r:");
    rememberWrite(link, L("r:a"), 1234);
    link.baseRemote = items("a y", "r:");
    CHECK(link.preWriteTime == 1234 && writeWasLost(link, L("r:a")), "remembered");
    link.remoteName = "List";
    CHECK(!creationWasLost(link), "the playlist was there before");
    revertWrite(link);
    CHECK(link.lostWrite && !link.preWriteValid && link.preWriteRemote.empty(), "reverted");
    CHECK_LIST(idsOf(link.baseRemote), "a", "to the bases before");
    CHECK_LIST(idsOf(link.baseHub), "a y", "to the bases before");
    CHECK(!creationWasLost(link), "no write on record");
    link.baseRemote.clear();
    rememberWrite(link, {}, 1);
    CHECK(creationWasLost(link), "it was made by that write");

    // y must not leave the hub (case 9 of the spec review).
    LinkPlan plan = planFor("a y", "a", "a y", "a");
    CHECK_LIST(plan.newHub, "a y", "planned with the bases from before the write");
    CHECK_LIST(plan.newRemote, "a y", "y is written again");
}

static void testLooksMoved(void) {
    g_context = "moved tracks";
    LinkItems base = {{"/music/one.mp3", "Disk/:music/:One.mp3"}, {"/music/two.mp3", "Disk/:music/:Two.mp3"}};
    LinkItems moved = {{"remote:New/:x/:One.mp3", "New/:x/:One.mp3"}, {"/music/two.mp3", "Disk/:music/:Two.mp3"}};
    const List hub = L("/music/one.mp3 /music/two.mp3");
    CHECK(looksMoved(moved, base, hub), "moved to a disk without a rule");
    CHECK(!looksMoved(moved, base, L("/music/two.mp3")), "the other side has it not");
    moved[0].native = "New/:x/:Other.mp3";
    CHECK(!looksMoved(moved, base, hub), "a removed track and another new one");
    moved[0] = {"/elsewhere/one.mp3", "New/:x/:One.mp3"};
    CHECK(!looksMoved(moved, base, hub), "a place with a rule is known");
    CHECK(!looksMoved(base, base, hub), "nothing changed");
    LinkItems hubNow = {{"hub:mac-volume://U/x/One.mp3", "mac-volume://U/x/One.mp3"}};
    LinkItems hubBase = {{"/music/one.mp3", "file:///music/One.mp3"}};
    CHECK(looksMoved(hubNow, hubBase, hub), "in foobar2000");
}

static void testRows(void) {
    g_context = "rows";
    LinkPlanInput in;
    in.hub = L("b a x");
    in.remote = L("a b y z");
    in.baseHub = L("a b z");
    in.baseRemote = L("a b z");
    in.notInRemote = {"x"};
    std::string text;
    for (const LinkRow &row : reviewRows(planLink(in))) {
        static const char *const kKinds[] = {"+", "-", "~", "?"};
        text += (row.onHub ? "h" : "r") + std::string(kKinds[(int)row.kind]) + row.id + " ";
    }
    CHECK(text == "h+y r-z r~ r?x ", "got " + text);
}

// plorg_links.json keeps the fingerprint of skipped lists, so it must stay the same.
static void testFingerprint(void) {
    g_context = "fingerprint";
    const std::vector<List> lists = {
        {},
        {"file:///music/One.flac"},
        {"file:///music/One.flac", "file:///music/T\xC5\x99i.flac"},
        {"Disk/:hq/:1.flac", ""},
        {"a\x01", "b"},
    };
    static const char *const kRecorded[] = {
        "082f2307b4e88e77", "8e7301b869553400", "a5a537b38b15766a", "ffc5da5d192f1916", "ee6a50efecbee9bf",
        "dac6af1131583cd4", "e74367777539e085", "d6f32ce8a4205153", "c21491f34747f65d", "899fca984da1c242",
        "a6886e9de6f7ec4e", "cbec2af68d6c73a7", "e7dd725540230e99", "4d4f5514de65b6eb", "a3cfe5760b9f4444",
        "14cadf6f75c7cb4c", "ef7091c0ebce6b7d", "1f20a76ee376181b", "660635bb03b98965", "3b6d7f8509af51aa",
        "7710ea388daf0771", "caf5801614cb8002", "e13673cc0730bb40", "ce2332ff495977ec", "6fac473261eaf859",
    };
    size_t i = 0;
    for (const List &hub : lists) {
        for (const List &remote : lists) {
            const std::string got = listsFingerprint(hub, remote), want = kRecorded[i];
            CHECK(got == want, "lists " + std::to_string(i) + ": got " + got + ", expected " + want);
            i++;
        }
    }
}

// --- A link through a rough life --------------------------------------------------

class Random {
public:
    explicit Random(uint32_t seed) : engine_(seed) {}
    size_t below(size_t n) { return engine_() % n; }
    bool chance(size_t percent) { return below(100) < percent; }

private:
    std::mt19937 engine_;
};

// Plays what LinkService does with one link. Natives are "h:" / "r:" + id.
class Life {
public:
    explicit Life(uint32_t seed) : random(seed), seed_(seed) {}

    void run() {
        for (int step = 0; step < 60 && !failed; step++) {
            switch (random.below(8)) {
                case 0: case 1: edit(hub, true); break;
                case 2: edit(remote, false); break;
                case 3: crash(); break;
                case 4: loseWrite(); break;
                default: sync(); break;
            }
            check();
        }
        // In the end everything comes together.
        blocked.clear();
        for (int i = 0; i < 4 && !failed; i++) sync(true);
        if (!failed && hub != remote) fail("the sides differ");
    }

private:
    static bool contains(const LinkItems &items, const std::string &id) {
        return std::any_of(items.begin(), items.end(), [&](const LinkBaseItem &item) { return item.id == id; });
    }

    void edit(List &list, bool onHub) {
        size_t what = random.below(3);
        if (what == 0 || list.empty()) {
            std::string id = "t" + std::to_string(random.below(12));
            if (std::count(list.begin(), list.end(), id)) return;
            list.insert(list.begin() + (std::ptrdiff_t)random.below(list.size() + 1), id);
            // Taken out and put back between two syncs is no change.
            if (!contains(onHub ? link.baseHub : link.baseRemote, id) &&
                !contains(onHub ? link.preWriteBaseHub : link.preWriteBaseRemote, id)) {
                removed.erase(id);
            }
            if (random.chance(15)) blocked.insert(id);
            log("add " + id, onHub);
        } else if (what == 1) {
            size_t at = random.below(list.size());
            std::string id = list[at];
            removed.insert(id);
            list.erase(list.begin() + (std::ptrdiff_t)at);
            log("remove " + id, onHub);
        } else {
            size_t at = random.below(list.size());
            std::string id = list[at];
            list.erase(list.begin() + (std::ptrdiff_t)at);
            list.insert(list.begin() + (std::ptrdiff_t)random.below(list.size() + 1), id);
            log("move " + id, onHub);
        }
        if (onHub) {
            saves.push_back(hub);
            return;
        }
        canLoseWrite = false;  // it was loaded and saved again
        // Edited back to the list from before the write: it can't be told from
        // a lost write, so the review says so and the user decides.
        if (link.preWriteValid && natives(remote, "r:") == link.preWriteRemote) {
            for (const std::string &id : remote) {
                if (!std::count(hub.begin(), hub.end(), id)) removed.insert(id);
            }
        }
    }

    // foobar2000 comes back with an older state of the playlist.
    void crash() {
        if (saves.empty()) return;
        hub = saves[saves.size() - 1 - random.below(std::min<size_t>(3, saves.size()))];
        distrustHub(link, natives(hub, "h:"));
        untrusted = true;
        log("crash", true);
    }

    // The remote goes back to what it was before the last write.
    void loseWrite() {
        if (!link.preWriteValid || !canLoseWrite) return;
        remote.clear();
        for (const std::string &native : link.preWriteRemote) remote.push_back(native.substr(2));
        log("lost write", false);
        // A backup was restored, or the remote saved over the write. Then it
        // may hold more changes, but it was running before the write.
        link.preWriteDoubtful = random.chance(50);
        if (!link.preWriteDoubtful) return sync();
        if (random.chance(50)) edit(remote, false);
    }

    void sync(bool noFailures = false) {
        const List remoteNatives = natives(remote, "r:");
        if (writeWasLost(link, remoteNatives)) {
            revertWrite(link);
        }
        const bool remoteChanged = remoteNatives != nativesOf(link.baseRemote);
        if (remoteChanged) forgetWrite(link);

        auto resolve = [](const std::string &native) { return native.substr(2); };
        LinkPlanInput in;
        in.hub = assignIds(natives(hub, "h:"), link.baseHub, {}, resolve);
        in.remote = assignIds(remoteNatives, link.baseRemote, {}, resolve);
        in.baseHub = idsOf(link.baseHub);
        in.baseRemote = idsOf(link.baseRemote);
        in.notInHub = blocked;
        in.notInRemote = blocked;
        LinkFacts facts;
        facts.remoteChanged = remoteChanged;
        facts.hubUntrusted = untrusted;
        facts.lostWrite = link.lostWrite;
        facts.approvedRemovals = link.approvedRemovals;
        LinkPlan plan = planLink(in);
        const LinkAction action = decideLink(plan, facts);
        log("sync", true);
        switch (action) {
            case LinkAction::Pause: return fail("paused");
            case LinkAction::Settle: {
                LinkBases bases = basesAfter(plan, itemsNow(hub, "h:"), itemsNow(remote, "r:"), link.baseHub);
                link.baseHub = bases.hub;
                link.baseRemote = bases.remote;
                settled();
                return;
            }
            case LinkAction::Review:
                if (!noFailures && random.chance(30)) return;  // "Later"
                break;
            case LinkAction::Write:
                if (plan.hubChanged) return fail("the hub changes without a review");
                break;
        }
        if (!noFailures && plan.hubChanged && random.chance(15)) {
            // The playlist takes a part only: the old bases stay.
            hub = plan.newHub;
            if (hub.size() > 1 && !plan.addHub.empty()) {
                hub.erase(std::find(hub.begin(), hub.end(), plan.addHub.back()));
            }
            log("half an edit", true);
            return;
        }
        hub = plan.newHub;
        saves.push_back(hub);
        LinkBases bases = basesAfter(plan, itemsNow(hub, "h:"), itemsNow(remote, "r:"), link.baseHub);
        link.baseHub = bases.hub;
        link.baseRemote = bases.remote;
        link.approvedRemovals = plan.removeRemote;
        settledButFor();
        if (!plan.remoteChanged || (!noFailures && random.chance(40))) return;  // Traktor is running

        rememberWrite(link, natives(remote, "r:"), 0);
        canLoseWrite = true;
        remote = plan.newRemote;
        log("written", false);
        bases = basesAfter(plan, itemsNow(hub, "h:"), itemsNow(remote, "r:"), link.baseHub);
        link.baseHub = bases.hub;
        link.baseRemote = bases.remote;
        link.approvedRemovals.clear();
    }

    void settledButFor() {
        untrusted = false;
        link.lostWrite = false;
    }
    void settled() {
        settledButFor();
        link.approvedRemovals.clear();
    }

    // A track that was ever seen and that the user never removed is somewhere.
    void check() {
        for (const std::string &id : hub) seen.insert(id);
        for (const std::string &id : remote) seen.insert(id);
        for (const std::string &id : seen) {
            if (removed.count(id)) continue;
            if (std::count(hub.begin(), hub.end(), id) || std::count(remote.begin(), remote.end(), id)) continue;
            return fail(id + " is lost");
        }
    }

    static List natives(const List &ids, const std::string &side) {
        List out;
        for (const std::string &id : ids) out.push_back(side + id);
        return out;
    }
    static LinkItems itemsNow(const List &ids, const std::string &side) { return linkItems(ids, natives(ids, side)); }

    void log(const std::string &what, bool onHub) {
        story += "  " + std::string(onHub ? "hub " : "remote ") + what + ": " + joined(hub) + " " + joined(remote) + "\n";
        // What a crash or a lost write takes away is not the sync's fault.
        if (what == "crash" || what == "lost write") {
            std::set<std::string> now(hub.begin(), hub.end());
            now.insert(remote.begin(), remote.end());
            for (auto it = seen.begin(); it != seen.end();) it = now.count(*it) ? std::next(it) : seen.erase(it);
        }
    }
    void fail(const std::string &what) {
        failed = true;
        g_failures++;
        printf("FAIL [life %u] %s\n%s", (unsigned)seed_, what.c_str(), story.c_str());
    }

public:
    bool failed = false;

private:
    Random random;
    uint32_t seed_;
    List hub, remote;
    std::vector<List> saves;
    LinkRecord link;
    bool untrusted = false, canLoseWrite = false;
    std::set<std::string> seen, removed, blocked;
    std::string story;
};

static void testLife(uint32_t seed, int rounds) {
    g_context = "life";
    int failures = 0;
    for (int i = 0; i < rounds && failures < 3; i++) {
        Life life(seed + (uint32_t)i);
        life.run();
        g_checks++;
        if (life.failed) failures++;
    }
}

int main(int argc, char **argv) {
    uint32_t seed = argc > 1 ? (uint32_t)strtoul(argv[1], nullptr, 10) : 20261210;
    testDecide();
    testNothingPending();
    testBases();
    testLostWrite();
    testLooksMoved();
    testRows();
    testFingerprint();
    testLife(seed, argc > 2 ? atoi(argv[2]) : 3000);
    printf("LinkPolicy tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}
