//
//  JLPlayRouterTests.cpp
//  foo_simplaylist_mac
//
//  shared/JLPlayRouterCore.h's Router against Tests/FakeRouterHost.h, held to the exact order of its host calls
//  (p7-design W11, 3.5, D211-D214, K3, K14, K15, K18):
//  - mode 0 (absent, 0, or any value but 1) refuses every verb after one read of the mode: no other read, no write;
//  - ensure never adopts by name, creates at the end and tags in the same call, writes the owner record, and won't
//    re-create a recorded role for a panel that opens;
//  - a fork is exactly [undoBackup, clear, add, setProperty(origin), setFocus, start] on Now Playing; the same Show
//    again is [setFocus, start]; a sorted Now Playing, another Show or a lock change that;
//  - play copies always and never falls back to a user or the active playlist; Single plays one track;
//  - show makes one undo point (K18): [undoBackup, clear, add, setProperty(origin)] with a fresh generation and its
//    list recorded, and after the Browser's undo the origin no longer holds;
//  - restore (S52) writes as show does, with the generation the origin has; it makes no Browser, starts nothing and
//    leaves the queue and Now Playing alone, and the echo and a Play without a copy come back with the list;
//  - a fork from a Browser that no longer holds its origin's list (after its undo, an edit, or with no list recorded)
//    gives Now Playing via and the generation but no label (K18, D238);
//  - the queue verbs go by handle; Play Next puts the new tracks first and the old back;
//  - Add to Current appends after an undo point, refused for the Browser; save never tags;
//  - roleOf is the resolved owner (K15): a tagged copy is an ordinary playlist;
//  - K3: a duplicate is a copy and never written; the owner removed and restored in mode 1 is re-linked; a duplicate
//    made in mode 0 before the owner's removal never is, and the next Show creates a fresh Browser; a playlist created
//    after the removal is re-linked only with the name the owner had at its removal (BC-F), so a user's duplicate of a
//    tagged copy made then never is.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "FakeRouterHost.h"
#include "TestHarness.h"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

using namespace jl_router;
using jl_router_test::FakeRouterHost;
using Items = FakeRouterHost::Items;

namespace {

using Calls = std::vector<std::string>;

void checkCallsImpl(const Calls &got, const Calls &want, const char *what, const char *file, int line) {
    g_checks++;
    if (got == want) return;
    std::string gotText, wantText;
    for (const std::string &call : got) gotText += (gotText.empty() ? "" : ", ") + call;
    for (const std::string &call : want) wantText += (wantText.empty() ? "" : ", ") + call;
    FAIL_AT(file, line, "%s: got [%s], expected [%s]", what, gotText.c_str(), wantText.c_str());
}
#define checkCalls(...) checkCallsImpl(__VA_ARGS__, __FILE__, __LINE__)

std::string n(size_t value) { return std::to_string(value); }

// The playlist's origin read back, or an empty one with gen 0 when it has none that reads.
Origin originOf(const FakeRouterHost &host, size_t playlist) {
    const std::optional<std::string> &bytes = host.lists.at(playlist).origin;
    if (!bytes) return Origin{};
    const std::optional<Origin> read = decodeOrigin(reinterpret_cast<const uint8_t *>(bytes->data()), bytes->size());
    return read ? *read : Origin{};
}

uint64_t orderOf(const Items &items) {
    uint64_t order = kOrderHashEmpty;
    for (uint64_t track : items) order = orderHashAdd(order, trackKey(FakeRouterHost::pathOf(track), 0));
    return order;
}

// A host as a mode-1 router would have left it: a user playlist, then Browser and Now Playing, tagged, owners recorded.
struct Rig {
    FakeRouterHost host;
    size_t user = 0, browser = 0, nowPlaying = 0;

    explicit Rig(bool modeOn = true) {
        user = host.addList("User", {1, 2, 3, 4});
        browser = host.addList("Browser", {10, 11, 12}, Role::Browser);
        nowPlaying = host.addList("Now Playing", {20}, Role::NowPlaying);
        host.guids[kOwnerBrowserKey] = host.lists[browser].id;
        host.guids[kOwnerNowPlayingKey] = host.lists[nowPlaying].id;
        if (modeOn) host.setMode(1);
    }
};

// A Browser origin: a label and a generation, and, as show writes it, the list it was written with when one is given.
Origin browserOriginWithGen(uint64_t gen, const Items &list = {}) {
    Origin origin;
    origin.source = "test";
    origin.label = "Shown";
    origin.gen = gen;
    if (!list.empty()) {
        origin.hasList = true;
        origin.count = list.size();
        origin.order = orderOf(list);
    }
    return origin;
}

void testModeZero() {
    for (const std::optional<int64_t> mode : {std::optional<int64_t>(), std::optional<int64_t>(0), std::optional<int64_t>(2),
                                              std::optional<int64_t>(-1)}) {
        g_context = "mode 0: " + (mode ? std::to_string(*mode) : std::string("absent"));
        Rig rig(false);
        if (mode) rig.host.setMode(*mode);
        Router<FakeRouterHost> router(rig.host);
        rig.host.active = rig.user;
        rig.host.queue.push_back(QueueEntry{true, SIZE_MAX, SIZE_MAX, 9});
        const auto before = rig.host.lists;
        size_t verbs = 0;

        CHECK(!router.browsingOn(), "off");
        verbs++;
        CHECK(!router.find(Role::Browser) && !router.find(Role::NowPlaying), "find: none");
        verbs += 2;
        for (CreateWhy why : {CreateWhy::PanelOpen, CreateWhy::Verb, CreateWhy::UserAsked}) {
            CHECK(!router.ensure(Role::Browser, why) && !router.ensure(Role::NowPlaying, why), "ensure: none");
            verbs += 2;
        }
        CHECK(router.roleOf(rig.browser) == Role::None && router.roleOf(rig.nowPlaying) == Role::None, "roleOf: None");
        verbs += 2;
        CHECK(!router.origin(rig.browser), "origin: none");
        verbs++;
        CHECK(router.play({1, 2}, 0, browserOriginWithGen(0), Context::List) == Result::Refused, "play refused");
        CHECK(router.forkFromBrowser({10, 11, 12}, 1, browserOriginWithGen(5)) == Result::Refused, "fork refused");
        CHECK(router.show({1, 2}, browserOriginWithGen(0)) == Result::Refused, "show refused");
        CHECK(router.addToQueue({1}) == Result::Refused, "addToQueue refused");
        CHECK(router.playNext({1}) == Result::Refused, "playNext refused");
        CHECK(router.addToCurrent({1}) == Result::Refused, "addToCurrent refused");
        CHECK(!router.save(rig.browser, "Saved"), "save refused");
        verbs += 7;
        router.noteRemoved({{rig.host.lists[rig.browser].id, "Browser"}});
        router.noteCreated(rig.host.lists[rig.user].id);
        verbs += 2;

        checkCalls(rig.host.calls, {}, "no playlist, queue or playback write");
        CHECK(rig.host.configWrites.empty(), "no config write");
        CHECK_EQ(rig.host.reads, 0, "nothing read but the mode");
        CHECK_EQ(rig.host.propertyReads, 0, "no property read (3.12)");
        CHECK_EQ(rig.host.modeReads, verbs, "one read of the mode per call");
        CHECK(rig.host.queue.size() == 1, "the queue untouched");
        bool same = rig.host.lists.size() == before.size();
        for (size_t i = 0; same && i < before.size(); i++) {
            same = rig.host.lists[i].items == before[i].items && rig.host.lists[i].role == before[i].role &&
                   rig.host.lists[i].origin == before[i].origin;
        }
        CHECK(same, "every playlist as it was");
    }
}

void testEnsure() {
    g_context = "ensure: never by name, at the end, tagged in the same call";
    {
        FakeRouterHost host;
        host.setMode(1);
        const size_t named = host.addList("Browser", {1, 2});        // a user playlist named Browser, untagged
        const size_t nowName = host.addList("Now Playing", {3});
        host.addList("Other", {4});
        Router<FakeRouterHost> router(host);
        const std::optional<size_t> browser = router.ensure(Role::Browser, CreateWhy::Verb);
        CHECK(browser == std::optional<size_t>(3), "a new playlist at the end, not the one named Browser");
        checkCalls(host.calls, {"createAtEnd(Browser)", "setProperty(3,role,browser)"}, "created and tagged");
        checkCalls(host.configWrites, {"writeGuid(" + std::string(kOwnerBrowserKey) + ")"}, "the owner record");
        CHECK(host.guids[kOwnerBrowserKey] == host.lists[3].id, "naming the new playlist");
        CHECK(!host.lists[named].role && host.lists[named].items == Items({1, 2}), "the named one untouched");
        CHECK(!host.lists[nowName].role, "and so is Now Playing's namesake");

        host.forgetLogs();
        CHECK(router.ensure(Role::Browser, CreateWhy::Verb) == browser, "found the second time");
        checkCalls(host.calls, {}, "no write");
        CHECK(host.configWrites.empty(), "no config write");

        const std::optional<size_t> nowPlaying = router.ensure(Role::NowPlaying, CreateWhy::PanelOpen);
        CHECK(nowPlaying == std::optional<size_t>(4), "a panel that opens with nothing ever recorded creates");
        checkCalls(host.calls, {"createAtEnd(Now Playing)", "setProperty(4,role,nowplaying)"}, "Now Playing tagged");
    }
    g_context = "ensure: a recorded role that is gone";
    {
        Rig rig;
        rig.host.remove(rig.browser);
        Router<FakeRouterHost> router(rig.host);
        rig.host.forgetLogs();
        CHECK(!router.ensure(Role::Browser, CreateWhy::PanelOpen), "a panel that opens doesn't re-create it");
        checkCalls(rig.host.calls, {}, "nothing created");
        CHECK(rig.host.configWrites.empty(), "nothing written");
        const std::optional<size_t> created = router.ensure(Role::Browser, CreateWhy::UserAsked);
        CHECK(created == std::optional<size_t>(rig.host.lists.size() - 1), "the user's Create does, at the end");
        checkCalls(rig.host.calls, {"createAtEnd(Browser)", "setProperty(" + n(*created) + ",role,browser)"}, "tagged");
        CHECK(rig.host.guids[kOwnerBrowserKey] == rig.host.lists[*created].id, "the owner record moves to it");
    }
    g_context = "ensure: the host can't create";
    {
        FakeRouterHost host;
        host.setMode(1);
        host.createFails = true;
        Router<FakeRouterHost> router(host);
        CHECK(!router.ensure(Role::Browser, CreateWhy::Verb), "none");
        checkCalls(host.calls, {"createAtEnd(Browser)"}, "tried once, nothing tagged");
        CHECK(host.configWrites.empty(), "no owner record");
    }
}

void testFork() {
    g_context = "fork: the exact calls";
    Rig rig;
    rig.host.lists[rig.browser].origin = *encodeOrigin(browserOriginWithGen(55, rig.host.lists[rig.browser].items));
    Router<FakeRouterHost> router(rig.host);
    const Items snapshot = rig.host.lists[rig.browser].items;
    const Origin browserOrigin = originOf(rig.host, rig.browser);
    const std::string np = n(rig.nowPlaying);
    rig.host.forgetLogs();

    CHECK(router.forkFromBrowser(snapshot, 1, browserOrigin) == Result::Done, "done");
    checkCalls(rig.host.calls,
               {"undoBackup(" + np + ")", "clear(" + np + ")", "add(" + np + ",3)", "setProperty(" + np + ",origin)",
                "setFocus(" + np + ",1)", "start(" + np + ",1)"},
               "[undoBackup, clear, add, setProperty(origin), setFocus, start]");
    CHECK(rig.host.configWrites.empty(), "no config write");
    CHECK(rig.host.lists[rig.nowPlaying].items == snapshot, "Now Playing holds the Browser's tracks");
    CHECK(rig.host.lists[rig.nowPlaying].undo.size() == 1 && rig.host.lists[rig.nowPlaying].undo[0] == Items({20}),
          "one undo point, with what the Play replaced");
    const Origin written = originOf(rig.host, rig.nowPlaying);
    CHECK(written.via == "browser" && written.gen == 55 && written.label == "Shown" && written.source == "test",
          "the Browser's origin, via browser, its generation");
    CHECK(written.hasList && written.count == 3 && written.order == orderOf(snapshot), "the list recorded");
    CHECK(rig.host.lists[rig.browser].items == snapshot && rig.host.lists[rig.browser].undo.empty(),
          "the Browser untouched");

    g_context = "fork: the same Show again starts only";
    rig.host.forgetLogs();
    CHECK(router.forkFromBrowser(snapshot, 2, browserOrigin) == Result::Done, "done");
    checkCalls(rig.host.calls, {"setFocus(" + np + ",2)", "start(" + np + ",2)"}, "[setFocus, start]");
    CHECK(rig.host.lists[rig.nowPlaying].undo.size() == 1, "no second undo point");

    g_context = "fork: a sorted Now Playing copies";
    rig.host.lists[rig.nowPlaying].items = {12, 11, 10};
    rig.host.forgetLogs();
    router.forkFromBrowser(snapshot, 0, browserOrigin);
    CHECK(rig.host.calls.size() == 6 && rig.host.calls[0] == "undoBackup(" + np + ")", "the full fork");
    CHECK(rig.host.lists[rig.nowPlaying].items == snapshot, "back in the Browser's order");

    g_context = "fork: another Show copies";
    rig.host.forgetLogs();
    router.forkFromBrowser(snapshot, 0, browserOriginWithGen(56, snapshot));
    CHECK(rig.host.calls.size() == 6, "the full fork");
    CHECK(originOf(rig.host, rig.nowPlaying).gen == 56, "the new generation");

    g_context = "fork: a Browser with no generation always copies";
    rig.host.forgetLogs();
    router.forkFromBrowser(snapshot, 0, Origin{});
    router.forkFromBrowser(snapshot, 0, Origin{});
    CHECK(rig.host.calls.size() == 12, "two full forks");

    g_context = "fork: refused and locked";
    rig.host.forgetLogs();
    CHECK(router.forkFromBrowser(snapshot, 3, browserOrigin) == Result::Refused, "an item past the end");
    CHECK(router.forkFromBrowser({}, 0, browserOrigin) == Result::Refused, "an empty snapshot");
    rig.host.lists[rig.nowPlaying].lockMask = kFilterRemove;
    CHECK(router.forkFromBrowser(snapshot, 0, browserOrigin) == Result::Locked, "Now Playing locked against removes");
    rig.host.lists[rig.nowPlaying].lockMask = kFilterAdd;
    CHECK(router.forkFromBrowser(snapshot, 0, browserOrigin) == Result::Locked, "or adds");
    rig.host.lists[rig.nowPlaying].lockMask = kFilterDefaultAction;
    checkCalls(rig.host.calls, {}, "nothing written");
    CHECK(router.forkFromBrowser(snapshot, 0, browserOrigin) == Result::Done, "a lock on the default action only is no bar");
}

void testPlay() {
    g_context = "play: a source's list into Now Playing";
    Rig rig;
    rig.host.active = rig.user;
    Router<FakeRouterHost> router(rig.host);
    const std::string np = n(rig.nowPlaying);
    Origin source;
    source.source = "test";
    source.kind = "album";
    source.label = "An Album";
    source.via = "browser";  // a caller's via is cleared: only the Browser's fork writes it
    source.gen = 9;
    rig.host.forgetLogs();
    CHECK(router.play({5, 6, 7}, 2, source, Context::List) == Result::Done, "done");
    checkCalls(rig.host.calls,
               {"undoBackup(" + np + ")", "clear(" + np + ")", "add(" + np + ",3)", "setProperty(" + np + ",origin)",
                "setFocus(" + np + ",2)", "start(" + np + ",2)"},
               "the fork's calls");
    Origin written = originOf(rig.host, rig.nowPlaying);
    CHECK(written.label == "An Album" && written.kind == "album" && written.via.empty() && written.gen == 9,
          "the origin as given, via cleared");
    CHECK(written.hasList && written.count == 3 && written.order == orderOf({5, 6, 7}), "the list recorded");

    rig.host.forgetLogs();
    router.play({5, 6, 7}, 2, source, Context::List);
    CHECK(rig.host.calls.size() == 6, "a play copies again: only the Browser's fork starts without a copy");

    g_context = "play: after a Browser fork of the same tracks and generation, still a copy";
    rig.host.forgetLogs();
    router.forkFromBrowser({5, 6, 7}, 0, browserOriginWithGen(9));
    CHECK(originOf(rig.host, rig.nowPlaying).via == "browser", "Now Playing came through the Browser");
    rig.host.forgetLogs();
    router.play({5, 6, 7}, 1, source, Context::List);
    CHECK(rig.host.calls.size() == 6 && rig.host.calls[0] == "undoBackup(" + np + ")", "the full fork");
    CHECK(originOf(rig.host, rig.nowPlaying).via.empty(), "and the play's origin");

    g_context = "play: Single plays one track";
    rig.host.forgetLogs();
    CHECK(router.play({5, 6, 7}, 1, source, Context::Single) == Result::Done, "done");
    checkCalls(rig.host.calls,
               {"undoBackup(" + np + ")", "clear(" + np + ")", "add(" + np + ",1)", "setProperty(" + np + ",origin)",
                "setFocus(" + np + ",0)", "start(" + np + ",0)"},
               "one track, started at 0");
    CHECK(rig.host.lists[rig.nowPlaying].items == Items({6}), "the item at start");

    g_context = "play: refused";
    rig.host.forgetLogs();
    CHECK(router.play({5}, 1, source, Context::List) == Result::Refused, "start past the end");
    CHECK(router.play({}, 0, source, Context::List) == Result::Refused, "an empty list");
    checkCalls(rig.host.calls, {}, "nothing written");

    g_context = "play: no Now Playing yet, created at the end";
    {
        FakeRouterHost host;
        host.setMode(1);
        host.addList("User", {1});
        host.active = 0;
        Router<FakeRouterHost> nowRouter(host);
        CHECK(nowRouter.play({5, 6}, 0, source, Context::List) == Result::Done, "done");
        checkCalls(host.calls,
                   {"createAtEnd(Now Playing)", "setProperty(1,role,nowplaying)", "undoBackup(1)", "clear(1)", "add(1,2)",
                    "setProperty(1,origin)", "setFocus(1,0)", "start(1,0)"},
                   "created and tagged, then the fork");
        CHECK(host.lists[0].items == Items({1}), "the active user playlist untouched");
    }
    g_context = "play: Now Playing can't be made";
    {
        FakeRouterHost host;
        host.setMode(1);
        host.addList("User", {1});
        host.active = 0;
        host.createFails = true;
        Router<FakeRouterHost> nowRouter(host);
        CHECK(nowRouter.play({5, 6}, 0, source, Context::List) == Result::NoRole, "NoRole");
        checkCalls(host.calls, {"createAtEnd(Now Playing)"}, "no fallback to the active or a user playlist");
        CHECK(host.lists[0].items == Items({1}), "untouched");
    }
    g_context = "play: locked";
    rig.host.lists[rig.nowPlaying].lockMask = kFilterAdd | kFilterRemove;
    rig.host.forgetLogs();
    CHECK(router.play({5}, 0, source, Context::List) == Result::Locked, "Locked");
    checkCalls(rig.host.calls, {}, "nothing written");
}

void testShow() {
    g_context = "show: one undo point (K18)";
    Rig rig;
    rig.host.randoms = {0, 4242, 7777};  // a 0 is skipped: a generation is never 0
    Router<FakeRouterHost> router(rig.host);
    const std::string b = n(rig.browser);
    const Items first = {1, 2, 3, 4}, second = {7, 8};
    Origin shown;
    shown.source = "test";
    shown.kind = "playlist";
    shown.label = "First";
    shown.via = "browser";
    rig.host.forgetLogs();

    CHECK(router.show(first, shown) == Result::Done, "done");
    checkCalls(rig.host.calls, {"undoBackup(" + b + ")", "clear(" + b + ")", "add(" + b + ",4)", "setProperty(" + b + ",origin)"},
               "[undoBackup, clear, add, setProperty(origin)]");
    CHECK(rig.host.configWrites.empty(), "no config write");
    Origin written = originOf(rig.host, rig.browser);
    CHECK(written.gen == 4242, "a fresh generation, never 0");
    CHECK(written.label == "First" && written.via.empty(), "the label, via cleared");
    CHECK(written.hasList && written.count == 4 && written.order == orderOf(first), "the list recorded");
    CHECK(rig.host.lists[rig.browser].items == first, "the Browser holds the list");
    CHECK(holdsList(written, first.size(), orderOf(first)), "and holds it");

    shown.label = "Second";
    rig.host.forgetLogs();
    router.show(second, shown);
    written = originOf(rig.host, rig.browser);
    CHECK(written.gen == 7777 && written.gen != 4242, "another Show, another generation");
    const auto &undo = rig.host.lists[rig.browser].undo;
    CHECK(undo.size() == 2, "one undo point per Show");
    CHECK(undo.size() == 2 && undo.back() == first, "the second's undo point holds the first list");

    g_context = "show: the Browser's undo, then the band (K18)";
    rig.host.undoRestore(rig.browser);
    const Items &held = rig.host.lists[rig.browser].items;
    CHECK(held == first, "Cmd+Z brings the first Show's list back, in its order");
    CHECK(orderOf(held) == orderOf(first), "the first list's order hash");
    const Origin stale = originOf(rig.host, rig.browser);
    CHECK(stale.label == "Second", "undo leaves the property as the second Show wrote it");
    CHECK(!holdsList(stale, held.size(), orderOf(held)), "which no longer holds: the band reads plain Browser");
    Origin npFromSecond = stale;  // a Now Playing forked from the second Show
    npFromSecond.via = "browser";
    CHECK(!echoIndex(&npFromSecond, &stale, 0, held.size(), true), "and no echo from the second Show, by count alone");

    g_context = "show: no Browser yet";
    {
        FakeRouterHost host;
        host.setMode(1);
        host.addList("User", {1});
        Router<FakeRouterHost> showRouter(host);
        CHECK(showRouter.show({5, 6}, shown) == Result::Done, "done");
        checkCalls(host.calls,
                   {"createAtEnd(Browser)", "setProperty(1,role,browser)", "undoBackup(1)", "clear(1)", "add(1,2)",
                    "setProperty(1,origin)"},
                   "created at the end and tagged, then the Show");
    }
    g_context = "show: refused and locked";
    rig.host.forgetLogs();
    CHECK(router.show({}, shown) == Result::Refused, "an empty list");
    rig.host.lists[rig.browser].lockMask = kFilterRemove;
    CHECK(router.show(first, shown) == Result::Locked, "a lock against removes");
    checkCalls(rig.host.calls, {}, "nothing written");
    rig.host.lists[rig.browser].lockMask = kFilterDefaultAction;
    CHECK(router.show(first, shown) == Result::Done, "the router's own lock (the default action only) is no bar");
}

void testRestore() {
    g_context = "restore: as show, with its own generation (S52)";
    Rig rig;
    rig.host.randoms = {4242, 7777, 9999};
    Router<FakeRouterHost> router(rig.host);
    const std::string b = n(rig.browser), np = n(rig.nowPlaying);
    const Calls writes = {"undoBackup(" + b + ")", "clear(" + b + ")", "add(" + b + ",3)", "setProperty(" + b + ",origin)"};
    const Items first = {1, 2, 3}, second = {7, 8};
    Origin shown;
    shown.source = "test";
    shown.label = "First";
    shown.entity = "{guid}/album/1";
    router.show(first, shown);
    const Origin firstOrigin = originOf(rig.host, rig.browser);
    CHECK(router.forkFromBrowser(first, 1, firstOrigin) == Result::Done, "played from the first");
    shown.label = "Second";
    router.show(second, shown);
    const Items playing = rig.host.lists[rig.nowPlaying].items;
    const std::vector<QueueEntry> queue = {QueueEntry{true, SIZE_MAX, SIZE_MAX, 30}};
    rig.host.queue = queue;
    rig.host.forgetLogs();

    CHECK(router.restore(first, firstOrigin) == Result::Done, "done");
    checkCalls(rig.host.calls, writes, "[undoBackup, clear, add, setProperty(origin)], and nothing started or queued");
    CHECK(rig.host.configWrites.empty(), "no config write");
    CHECK(originOf(rig.host, rig.browser) == firstOrigin, "the origin as it was, its generation included");
    CHECK(rig.host.lists[rig.browser].items == first, "the list");
    CHECK(rig.host.lists[rig.browser].undo.back() == second, "the undo point holds the list Back left");
    CHECK(rig.host.lists[rig.nowPlaying].items == playing && rig.host.queue == queue, "Now Playing and the queue untouched");

    g_context = "restore: the echo and the Play";
    const Origin nowPlaying = originOf(rig.host, rig.nowPlaying), browser = originOf(rig.host, rig.browser);
    CHECK(echoIndex(&nowPlaying, &browser, 1, first.size(), true) == std::optional<size_t>(1), "the playing row again");
    rig.host.forgetLogs();
    router.forkFromBrowser(first, 2, browser);
    checkCalls(rig.host.calls, {"setFocus(" + np + ",2)", "start(" + np + ",2)"}, "another track of it: no copy");

    g_context = "restore: a sorted list";
    const Items sorted = {3, 2, 1};
    CHECK(router.restore(sorted, firstOrigin) == Result::Done, "done");
    const Origin written = originOf(rig.host, rig.browser);
    CHECK(written.gen == firstOrigin.gen && written.label == "First", "generation and label");
    CHECK(holdsList(written, sorted.size(), orderOf(sorted)), "recorded anew, so the label holds");

    g_context = "restore: no generation";
    router.restore(first, Origin{});
    CHECK(originOf(rig.host, rig.browser).gen == 9999, "a fresh one");

    g_context = "restore: refused, locked and with no Browser";
    rig.host.forgetLogs();
    CHECK(router.restore({}, firstOrigin) == Result::Refused, "an empty list");
    rig.host.lists[rig.browser].lockMask = kFilterAdd;
    CHECK(router.restore(first, firstOrigin) == Result::Locked, "a lock against adds");
    checkCalls(rig.host.calls, {}, "nothing written");
    {
        Rig off(false);
        Router<FakeRouterHost> offRouter(off.host);
        off.host.forgetLogs();
        CHECK(offRouter.restore(first, firstOrigin) == Result::Refused, "Browsing off");
        checkCalls(off.host.calls, {}, "nothing written");
    }
    {
        FakeRouterHost host;
        host.setMode(1);
        host.addList("User", {1});
        Router<FakeRouterHost> none(host);
        CHECK(none.restore(first, firstOrigin) == Result::NoRole, "no Browser");
        checkCalls(host.calls, {}, "and none made");
    }
}

void testForkFromStaleBrowser() {
    g_context = "fork after the Browser's undo: no stale label (K18, D238)";
    Rig rig;
    rig.host.randoms = {4242, 7777};
    Router<FakeRouterHost> router(rig.host);
    const std::string np = n(rig.nowPlaying);
    const Items first = {1, 2, 3, 4}, second = {7, 8};
    Origin shown;
    shown.source = "test";
    shown.kind = "playlist";
    shown.label = "First";
    router.show(first, shown);
    shown.label = "Second";
    router.show(second, shown);
    rig.host.undoRestore(rig.browser);
    const Items snapshot = rig.host.lists[rig.browser].items;
    const Origin browserOrigin = originOf(rig.host, rig.browser);
    CHECK(snapshot == first && browserOrigin.label == "Second" && browserOrigin.gen == 7777,
          "the Browser holds the first list under the second Show's origin");
    rig.host.forgetLogs();

    CHECK(router.forkFromBrowser(snapshot, 1, browserOrigin) == Result::Done, "done");
    checkCalls(rig.host.calls,
               {"undoBackup(" + np + ")", "clear(" + np + ")", "add(" + np + ",4)", "setProperty(" + np + ",origin)",
                "setFocus(" + np + ",1)", "start(" + np + ",1)"},
               "the full fork");
    CHECK(rig.host.lists[rig.nowPlaying].items == first, "Now Playing holds the first list");
    Origin written = originOf(rig.host, rig.nowPlaying);
    CHECK(written.label.empty(), "not the second Show's label");
    CHECK(written.source.empty() && written.kind.empty() && written.query.empty() && written.entity.empty(),
          "no text field at all");
    CHECK(written.via == "browser" && written.gen == 7777, "via browser and the Browser's generation (D214)");
    CHECK(holdsList(written, first.size(), orderOf(first)), "the list it holds recorded");

    g_context = "fork after the Browser's undo: a repeat Play starts only";
    rig.host.forgetLogs();
    router.forkFromBrowser(snapshot, 2, browserOrigin);
    checkCalls(rig.host.calls, {"setFocus(" + np + ",2)", "start(" + np + ",2)"}, "[setFocus, start]");
    CHECK(originOf(rig.host, rig.nowPlaying).label.empty(), "still no label");

    g_context = "fork from a Browser that holds its origin's list again";
    rig.host.forgetLogs();
    router.forkFromBrowser(second, 0, browserOrigin);
    CHECK(rig.host.calls.size() == 6, "the full fork");
    written = originOf(rig.host, rig.nowPlaying);
    CHECK(written.label == "Second" && written.source == "test" && written.kind == "playlist" && written.gen == 7777,
          "the second Show's origin, which holds");

    g_context = "fork from an edited Browser: the same count in another order";
    rig.host.forgetLogs();
    router.forkFromBrowser({8, 7}, 0, browserOrigin);
    CHECK(rig.host.calls.size() == 6, "the full fork");
    written = originOf(rig.host, rig.nowPlaying);
    CHECK(written.label.empty() && written.source.empty() && written.gen == 7777, "no label");

    g_context = "fork from a Browser whose origin records no list";
    rig.host.forgetLogs();
    router.forkFromBrowser(second, 0, browserOriginWithGen(31));
    CHECK(rig.host.calls.size() == 6, "the full fork");
    written = originOf(rig.host, rig.nowPlaying);
    CHECK(written.label.empty() && written.source.empty() && written.via == "browser" && written.gen == 31,
          "no label, as the Browser's own band shows none");
}

void testWriteOriginFallback() {
    g_context = "an origin that doesn't encode";
    Rig rig;
    rig.host.randoms = {31};
    Router<FakeRouterHost> router(rig.host);
    Origin shown;
    shown.label = "bad \xFF";
    shown.kind = "playlist";
    router.show({1, 2}, shown);
    const Origin written = originOf(rig.host, rig.browser);
    CHECK(rig.host.lists[rig.browser].origin.has_value(), "an origin is still written");
    CHECK(written.gen == 31 && written.hasList && written.count == 2, "its generation and list");
    CHECK(written.label.empty() && written.kind.empty(), "without the text fields");

    g_context = "an origin with a NUL (BC-F)";
    Rig nulRig;
    nulRig.host.randoms = {32};
    Router<FakeRouterHost> nulRouter(nulRig.host);
    Origin withNul;
    withNul.label = std::string("a\0b", 3);
    withNul.kind = "playlist";
    nulRouter.show({3, 4, 5}, withNul);
    const std::optional<std::string> &bytes = nulRig.host.lists[nulRig.browser].origin;
    const std::optional<Origin> read =
        bytes ? decodeOrigin(reinterpret_cast<const uint8_t *>(bytes->data()), bytes->size()) : std::nullopt;
    CHECK(read.has_value(), "what's written reads back");
    CHECK(read && read->gen == 32 && read->hasList && read->count == 3, "its generation and list");
    CHECK(read && read->label.empty() && read->kind.empty(), "without the text fields");
}

// BC-F: with more tagged copies than kMaxCopies, find and roleOf write jl.browsing.owner.copies once, at the first find
// that meets them, and never again: the copies past the 16th aren't stored, so none reads as new at the next find.
void testCopiesOverflow() {
    for (const size_t count : {size_t(17), size_t(40)}) {
        g_context = "copies past 16 (BC-F): " + std::to_string(count);
        Rig rig;
        // 17 copies of the Browser; 40 of both roles, which share one list.
        for (size_t i = 0; i < count; i++) rig.host.duplicate(count == 17 || i % 2 == 0 ? rig.browser : rig.nowPlaying);
        Router<FakeRouterHost> router(rig.host);
        CHECK(router.find(Role::Browser) == std::optional<size_t>(rig.browser), "the owner found");
        checkCalls(rig.host.configWrites, {"writeString(" + std::string(kOwnerCopiesKey) + ")"}, "one write, at the first find");
        CHECK(decodeCopies(rig.host.strings[kOwnerCopiesKey]).size() == kMaxCopies, "16 stored");
        const std::string stored = rig.host.strings[kOwnerCopiesKey];
        rig.host.forgetLogs();
        for (int round = 0; round < 5; round++) {
            CHECK(router.find(Role::Browser) == std::optional<size_t>(rig.browser), "the owner still");
            CHECK(router.find(Role::NowPlaying) == std::optional<size_t>(rig.nowPlaying), "Now Playing's owner");
            CHECK(router.roleOf(rig.browser) == Role::Browser, "roleOf the owner");
            CHECK(router.roleOf(rig.host.lists.size() - 1) == Role::None, "roleOf a copy past the 16th");
            CHECK(router.roleOf(rig.user) == Role::None, "roleOf a user playlist");
        }
        checkCalls(rig.host.configWrites, {}, "no config write after the first find");
        CHECK(rig.host.strings[kOwnerCopiesKey] == stored, "the stored copies as they were");
        checkCalls(rig.host.calls, {}, "and no playlist write");
    }
}

void testQueue() {
    g_context = "addToQueue: by handle";
    Rig rig;
    Router<FakeRouterHost> router(rig.host);
    rig.host.forgetLogs();
    CHECK(router.addToQueue({7, 8, 9}) == Result::Done, "done");
    checkCalls(rig.host.calls, {"queueAddHandle(7)", "queueAddHandle(8)", "queueAddHandle(9)"}, "one by one");
    bool byHandle = rig.host.queue.size() == 3;
    for (const QueueEntry &entry : rig.host.queue) byHandle = byHandle && entry.byHandle && entry.playlist == SIZE_MAX;
    CHECK(byHandle, "every entry by handle, no playlist");
    CHECK(router.addToQueue({}) == Result::Refused, "an empty list refused");

    g_context = "playNext: new first, old back";
    rig.host.queue = {
        QueueEntry{false, rig.user, 0, 1},   // by position, still there
        QueueEntry{true, SIZE_MAX, SIZE_MAX, 8},
        QueueEntry{false, rig.user, 1, 2},   // by position; the list changes under it below
    };
    rig.host.lists[rig.user].items = {1, 99, 3, 4};
    rig.host.forgetLogs();
    CHECK(router.playNext({5, 6}) == Result::Done, "done");
    checkCalls(rig.host.calls,
               {"queueFlush", "queueAddHandle(5)", "queueAddHandle(6)", "queueAddPosition(" + n(rig.user) + ",0)",
                "queueAddHandle(8)", "queueAddHandle(2)"},
               "flush, the new by handle, then the old: by position where its track still is, else by handle");
    CHECK(rig.host.queue.size() == 5 && rig.host.queue[4].handle == 2 && rig.host.queue[4].byHandle,
          "the moved one keeps its own track");
    CHECK(router.playNext({}) == Result::Refused, "an empty list refused");
}

void testAddToCurrent() {
    g_context = "addToCurrent";
    Rig rig;
    Router<FakeRouterHost> router(rig.host);
    const std::string u = n(rig.user);
    rig.host.active = rig.user;
    rig.host.forgetLogs();
    CHECK(router.addToCurrent({5, 6}) == Result::Done, "done");
    checkCalls(rig.host.calls, {"undoBackup(" + u + ")", "add(" + u + ",2)"}, "undo point, then append");
    CHECK(rig.host.lists[rig.user].items == Items({1, 2, 3, 4, 5, 6}), "at the end");

    rig.host.forgetLogs();
    rig.host.active = rig.browser;
    CHECK(router.addToCurrent({5}) == Result::Refused, "the Browser is refused");
    rig.host.active.reset();
    CHECK(router.addToCurrent({5}) == Result::Refused, "no active playlist");
    rig.host.active = rig.user;
    rig.host.lists[rig.user].lockMask = kFilterAdd;
    CHECK(router.addToCurrent({5}) == Result::Locked, "an add lock");
    CHECK(router.addToCurrent({}) == Result::Refused, "an empty list");
    checkCalls(rig.host.calls, {}, "nothing written");

    rig.host.active = rig.nowPlaying;
    CHECK(router.addToCurrent({5}) == Result::Done, "Now Playing takes it");

    const size_t copy = rig.host.duplicate(rig.browser);
    rig.host.active = copy;
    rig.host.forgetLogs();
    CHECK(router.addToCurrent({5}) == Result::Done, "a tagged copy of the Browser is an ordinary playlist (K15)");
    checkCalls(rig.host.calls, {"undoBackup(" + n(copy) + ")", "add(" + n(copy) + ",1)"}, "appended");
}

void testSave() {
    g_context = "save: never tags";
    Rig rig;
    rig.host.active = rig.user;
    Router<FakeRouterHost> router(rig.host);
    rig.host.forgetLogs();
    const std::optional<size_t> saved = router.save(rig.browser, "Saved List");
    const size_t last = rig.host.lists.size() - 1;
    CHECK(saved == std::optional<size_t>(last), "a new playlist at the end");
    checkCalls(rig.host.calls, {"createAtEnd(Saved List)", "add(" + n(last) + ",3)"}, "created and filled, no property");
    CHECK(!rig.host.lists[last].role && !rig.host.lists[last].origin, "no tag, no origin");
    CHECK(rig.host.lists[last].items == rig.host.lists[rig.browser].items, "the Browser's tracks");
    CHECK(rig.host.active == std::optional<size_t>(rig.user), "not activated");
    CHECK(rig.host.configWrites.empty(), "no config write");
    CHECK(!router.save(rig.browser, ""), "an empty name refused");
    CHECK(!router.save(99, "x"), "no such playlist");
}

void testRoleOf() {
    g_context = "roleOf: the resolved owner (K15)";
    Rig rig;
    const size_t copy = rig.host.duplicate(rig.browser);
    Router<FakeRouterHost> router(rig.host);
    CHECK(router.roleOf(rig.browser) == Role::Browser, "the owner");
    CHECK(router.roleOf(rig.nowPlaying) == Role::NowPlaying, "Now Playing's owner");
    CHECK(router.roleOf(copy) == Role::None, "a tagged copy is no role");
    CHECK(router.roleOf(rig.user) == Role::None, "an untagged playlist");
    CHECK(router.roleOf(77) == Role::None, "no such playlist");
    CHECK(router.find(Role::Browser) == std::optional<size_t>(rig.browser), "find: the owner");
    const std::vector<Id> copies = decodeCopies(rig.host.strings[kOwnerCopiesKey]);
    CHECK(copies == std::vector<Id>({rig.host.lists[copy].id}), "the copy recorded");
    const auto writes = rig.host.configWrites.size();
    router.find(Role::Browser);
    CHECK(rig.host.configWrites.size() == writes, "a known copy isn't written again");
}

// K3, through the Router, with noteRemoved and noteCreated as the binding's playlist callback would call them.
void testK3() {
    g_context = "K3: a duplicate in mode 1 is a copy and never written";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const size_t dup = rig.host.duplicate(rig.browser);
        router.noteCreated(rig.host.lists[dup].id);  // no watch: the owner wasn't removed
        CHECK(router.find(Role::Browser) == std::optional<size_t>(rig.browser), "the owner stays");
        const auto dupBefore = rig.host.lists[dup];
        rig.host.forgetLogs();
        router.show({40, 41}, Origin{});
        bool touched = false;
        for (const std::string &call : rig.host.calls) touched = touched || call.find("(" + n(dup)) != std::string::npos;
        CHECK(!touched, "the next Show writes only the owner");
        CHECK(rig.host.lists[dup].items == dupBefore.items && rig.host.lists[dup].origin == dupBefore.origin &&
                  rig.host.lists[dup].role == dupBefore.role,
              "the duplicate as it was");
    }
    g_context = "K3: the owner removed and restored in mode 1: re-linked";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const size_t dup = rig.host.duplicate(rig.browser);
        router.find(Role::Browser);  // records the duplicate as a copy
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        rig.host.forgetLogs();
        CHECK(!router.find(Role::Browser), "gone: none, the duplicate not adopted");
        CHECK(rig.host.guids[kOwnerBrowserKey] == oldOwner, "the owner record kept");
        CHECK(rig.host.configWrites.empty(), "nothing new to write");
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        CHECK(router.find(Role::Browser) == std::optional<size_t>(restored), "the restore is re-linked");
        CHECK(rig.host.guids[kOwnerBrowserKey] == rig.host.lists[restored].id, "the owner record names it");
        checkCalls(rig.host.calls, {}, "a re-link writes no playlist");
        CHECK(router.roleOf(restored) == Role::Browser, "roleOf follows");
        CHECK(router.roleOf(dup - 1) == Role::None, "the duplicate is still a copy");
    }
    g_context = "K3: a duplicate made in mode 0, the owner removed, then mode 1: no re-link";
    {
        Rig rig;
        rig.host.setMode(0);
        Router<FakeRouterHost> router(rig.host);
        const size_t dup = rig.host.duplicate(rig.browser);
        router.noteCreated(rig.host.lists[dup].id);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        const size_t dupNow = dup - 1;
        const auto dupBefore = rig.host.lists[dupNow];
        rig.host.setMode(1);  // and the binding's browsingChanged reads it
        rig.host.forgetLogs();
        CHECK(!router.find(Role::Browser), "no re-link");
        CHECK(rig.host.guids[kOwnerBrowserKey] == oldOwner, "the owner record unchanged");
        CHECK(decodeCopies(rig.host.strings[kOwnerCopiesKey]) == std::vector<Id>({rig.host.lists[dupNow].id}),
              "the duplicate recorded as a copy");
        CHECK(router.show({50, 51, 52}, Origin{}) == Result::Done, "the next Show");
        const size_t fresh = rig.host.lists.size() - 1;
        CHECK(fresh != dupNow && rig.host.lists[fresh].name == "Browser", "goes into a new Browser at the end");
        CHECK(rig.host.calls.size() >= 2 && rig.host.calls[0] == "createAtEnd(Browser)", "created");
        CHECK(rig.host.guids[kOwnerBrowserKey] == rig.host.lists[fresh].id, "now the owner");
        CHECK(rig.host.lists[dupNow].items == dupBefore.items && rig.host.lists[dupNow].origin == dupBefore.origin &&
                  rig.host.lists[dupNow].role == dupBefore.role,
              "the duplicate's tracks and properties unchanged");
        bool touched = false;
        for (const std::string &call : rig.host.calls) touched = touched || call.find("(" + n(dupNow)) != std::string::npos;
        CHECK(!touched, "no call names it");
    }
    g_context = "K3 (BC-F): a restore keeps the name the owner had at its removal, a renamed one included: re-linked";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        rig.host.rename(rig.browser, "My Browser");  // the user's own name for it, before the removal
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, removed.name}});
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        rig.host.forgetLogs();
        CHECK(router.find(Role::Browser) == std::optional<size_t>(restored), "re-linked");
        CHECK(rig.host.guids[kOwnerBrowserKey] == rig.host.lists[restored].id, "the owner record names it");
        CHECK_EQ(rig.host.nameReads, 1, "one name read: the restore's");
        rig.host.forgetLogs();
        router.find(Role::Browser);
        CHECK_EQ(rig.host.nameReads, 0, "none once re-linked: the watch is over");
    }
    g_context = "K3 (BC-F): a duplicate of a tagged copy made after the removal: another name, never re-linked";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const size_t copy = rig.host.duplicate(rig.browser);  // "Browser (copy)", a known copy from here
        CHECK(router.find(Role::Browser) == std::optional<size_t>(rig.browser), "the owner, the copy recorded");
        const Id oldOwner = rig.host.lists[rig.browser].id;
        rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        const size_t copyNow = copy - 1;
        const size_t dup = rig.host.duplicate(copyNow);  // the user's duplicate of the copy: tagged, created after
        router.noteCreated(rig.host.lists[dup].id);
        const auto dupBefore = rig.host.lists[dup];
        rig.host.forgetLogs();
        CHECK(!router.find(Role::Browser), "not re-linked: \"Browser (copy) (copy)\" isn't the removed owner's name");
        CHECK(rig.host.guids[kOwnerBrowserKey] == oldOwner, "the owner record unchanged");
        CHECK(router.roleOf(dup) == Role::None, "an ordinary playlist (K15)");
        CHECK(router.show({60, 61}, Origin{}) == Result::Done, "the next Show");
        const size_t fresh = rig.host.lists.size() - 1;
        CHECK(fresh != dup && rig.host.lists[fresh].name == "Browser", "goes into a new Browser at the end");
        CHECK(rig.host.lists[dup].items == dupBefore.items && rig.host.lists[dup].origin == dupBefore.origin &&
                  rig.host.lists[dup].role == dupBefore.role,
              "the duplicate's tracks and properties unchanged");
        bool touched = false;
        for (const std::string &call : rig.host.calls) touched = touched || call.find("(" + n(dup)) != std::string::npos;
        CHECK(!touched, "no call names it");
    }
    g_context = "K3 (BC-F): a duplicate and a restore after the removal: the restore, by its name";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        const size_t copy = rig.host.duplicate(rig.browser);
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        const size_t dup = rig.host.duplicate(copy - 1);
        router.noteCreated(rig.host.lists[dup].id);
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        CHECK(router.find(Role::Browser) == std::optional<size_t>(restored), "the restore re-linked, the duplicate not");
        CHECK(router.roleOf(dup) == Role::None, "the duplicate an ordinary playlist");
    }
    g_context = "K3 (BC-F): a restore renamed before the router's refresh: not re-linked";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        rig.host.rename(restored, "Mine now");
        CHECK(!router.find(Role::Browser), "the name is read at find, and it's another");
    }
    g_context = "K3: two restores after the removal: none";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        const size_t first = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[first].id);
        const size_t second = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[second].id);
        CHECK(!router.find(Role::Browser), "neither re-linked");
        CHECK(decodeCopies(rig.host.strings[kOwnerCopiesKey]).size() == 2, "both copies");
    }
    g_context = "K3: no owner ever recorded, two tagged playlists: neither adopted";
    {
        FakeRouterHost host;
        host.setMode(1);
        const size_t a = host.addList("Browser", {1, 2}, Role::Browser);  // tagged by an earlier install, say
        const size_t b = host.addList("Browser copy", {3}, Role::Browser);
        Router<FakeRouterHost> router(host);
        CHECK(!router.find(Role::Browser), "none");
        CHECK(router.roleOf(a) == Role::None && router.roleOf(b) == Role::None, "both ordinary playlists");
        CHECK(decodeCopies(host.strings[kOwnerCopiesKey]) == std::vector<Id>({host.lists[a].id, host.lists[b].id}),
              "both recorded as copies");
        CHECK(router.ensure(Role::Browser, CreateWhy::PanelOpen) == std::optional<size_t>(2),
              "a panel that opens may create: no owner was ever recorded");
        CHECK(host.lists[a].items == Items({1, 2}) && host.lists[b].items == Items({3}), "neither written");
        CHECK(!host.lists[a].origin && !host.lists[b].origin, "no origin on either");
    }
    g_context = "K3: startup with the owner gone and a tagged playlist present";
    {
        Rig rig;
        const size_t dup = rig.host.duplicate(rig.browser);
        rig.host.remove(rig.browser);  // before this Router: a previous session
        Router<FakeRouterHost> router(rig.host);
        CHECK(!router.find(Role::Browser), "not adopted");
        CHECK(!router.ensure(Role::Browser, CreateWhy::PanelOpen), "a panel that opens doesn't create (recorded)");
        CHECK(router.roleOf(dup - 1) == Role::None, "it is an ordinary playlist");
    }
    g_context = "K3: mode 0 between the removal and the restore ends the watch";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        rig.host.setMode(0);
        CHECK(!router.find(Role::Browser), "mode 0: none");
        rig.host.setMode(1);
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        CHECK(!router.find(Role::Browser), "not re-linked: the chain was broken");
    }
    g_context = "K3: the owner removed and restored in mode 0, then mode 1: no re-link";
    {
        Rig rig;
        rig.host.setMode(0);
        Router<FakeRouterHost> router(rig.host);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        rig.host.setMode(1);
        CHECK(!router.find(Role::Browser), "not re-linked: neither was seen in mode 1");
        CHECK(rig.host.guids[kOwnerBrowserKey] == oldOwner, "the record kept");
    }
    g_context = "K3: forgetRemovals ends the watch";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const Id oldOwner = rig.host.lists[rig.browser].id;
        jl_router_test::FakeList removed = rig.host.remove(rig.browser);
        router.noteRemoved({{oldOwner, "Browser"}});
        router.forgetRemovals();
        const size_t restored = rig.host.restore(removed);
        router.noteCreated(rig.host.lists[restored].id);
        CHECK(!router.find(Role::Browser), "not re-linked");
    }
    g_context = "K3: another playlist's removal starts no watch";
    {
        Rig rig;
        Router<FakeRouterHost> router(rig.host);
        const size_t dup = rig.host.duplicate(rig.browser);
        const Id userId = rig.host.lists[rig.user].id;
        rig.host.remove(rig.user);
        router.noteRemoved({{userId, "User"}});
        const Id ownerId = rig.host.lists[rig.browser - 1].id;
        rig.host.remove(rig.browser - 1);  // the owner, removed with no note: a callback this Router didn't hear
        const size_t again = rig.host.duplicate(dup - 2);
        router.noteCreated(rig.host.lists[again].id);
        CHECK(!router.find(Role::Browser), "no re-link without the owner's own removal seen");
        CHECK(rig.host.guids[kOwnerBrowserKey] == ownerId, "the record kept");
    }
}

}  // namespace

int main() {
    testModeZero();
    testEnsure();
    testFork();
    testPlay();
    testShow();
    testRestore();
    testForkFromStaleBrowser();
    testWriteOriginFallback();
    testQueue();
    testAddToCurrent();
    testSave();
    testRoleOf();
    testCopiesOverflow();
    testK3();
    TEST_MAIN_END();
}
