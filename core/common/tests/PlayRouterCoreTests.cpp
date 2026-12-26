#include "common/PlayRouterCore.h"
#include "common/tests/Check.h"
#include <map>

// The origin's text, the tags and ids it stores, and the calls a Router makes, in order. SimPlaylist's
// JLPlayRouterCoreTests.cpp and JLPlayRouterTests.cpp hold the same code to every rule, through shared/.
using namespace jl::router;

namespace {
std::optional<Origin> decode(std::string_view s) { return decodeOrigin(reinterpret_cast<const std::uint8_t*>(s.data()), s.size()); }
Role tagRole(std::string_view s) { return parseRoleTag(reinterpret_cast<const std::uint8_t*>(s.data()), s.size()); }

// Tracks are numbers; every write is logged as text.
struct Host {
    using Items = std::vector<std::uint64_t>;
    struct List { Id id{}; std::string name; Items items; std::optional<std::string> role, origin; std::uint32_t lock = 0; };
    std::vector<List> lists;
    std::map<std::string, std::int64_t> ints;
    std::map<std::string, Id> guids;
    std::map<std::string, std::string> strings;
    std::vector<QueueEntry> queue;
    std::optional<std::size_t> active;
    std::vector<std::string> calls;
    std::uint8_t lastId = 0;
    std::uint64_t lastRandom = 99;

    std::size_t add(std::string name, Items items) {
        List list;
        list.id[15] = ++lastId;
        list.name = std::move(name);
        list.items = std::move(items);
        lists.push_back(std::move(list));
        return lists.size() - 1;
    }
    void log(std::string call, std::size_t a) { calls.push_back(std::move(call) + " " + std::to_string(a)); }

    std::size_t playlistCount() { return lists.size(); }
    Id guidAt(std::size_t p) { return lists[p].id; }
    std::string nameAt(std::size_t p) { return lists[p].name; }
    std::optional<std::string> getProperty(std::size_t p, Prop which) { return which == Prop::Role ? lists[p].role : lists[p].origin; }
    void setProperty(std::size_t p, Prop which, std::string_view bytes) {
        log(which == Prop::Role ? "role" : "origin", p);
        (which == Prop::Role ? lists[p].role : lists[p].origin) = std::string(bytes);
    }
    std::optional<std::size_t> createAtEnd(std::string_view name) { calls.push_back("create " + std::string(name)); return add(std::string(name), {}); }
    Items snapshot(std::size_t p) { return lists[p].items; }
    std::size_t size(const Items& items) { return items.size(); }
    Items single(const Items& items, std::size_t item) { return {items[item]}; }
    bool sameItems(std::size_t p, const Items& items) { return lists[p].items == items; }
    std::uint64_t trackKey(const Items& items, std::size_t item) { return jl::router::trackKey("/t/" + std::to_string(items[item]), 0); }
    void undoBackup(std::size_t p) { log("undo", p); }
    void clear(std::size_t p) { log("clear", p); lists[p].items.clear(); }
    void add(std::size_t p, const Items& items) { log("add", p); lists[p].items.insert(lists[p].items.end(), items.begin(), items.end()); }
    void setFocus(std::size_t, std::size_t item) { log("focus", item); }
    std::uint32_t lockMask(std::size_t p) { return lists[p].lock; }
    std::optional<std::size_t> activePlaylist() { return active; }
    std::vector<QueueEntry> queueContents(Items& handles) {
        for (const QueueEntry& entry : queue) handles.push_back(entry.handle);
        return queue;
    }
    std::optional<std::uint64_t> itemIdentity(std::size_t p, std::size_t item) {
        return p < lists.size() && item < lists[p].items.size() ? std::optional(lists[p].items[item]) : std::nullopt;
    }
    void queueFlush() { calls.push_back("flush"); }
    void queueAddHandle(const Items& items, std::size_t item) { log("queue", static_cast<std::size_t>(items[item])); }
    void queueAddPosition(std::size_t, std::size_t item) { log("queue position", item); }
    void start(std::size_t p, std::size_t item) { log("start " + std::to_string(p), item); }
    std::int64_t readInt(const char* key, std::int64_t fallback) { return ints.count(key) ? ints[key] : fallback; }
    std::optional<Id> readGuid(const char* key) { return guids.count(key) ? std::optional(guids[key]) : std::nullopt; }
    void writeGuid(const char* key, const Id& id) { guids[key] = id; }
    std::string readString(const char* key) { return strings[key]; }
    void writeString(const char* key, std::string_view value) { strings[key] = std::string(value); }
    std::uint64_t random64() { return ++lastRandom; }
};
using Calls = std::vector<std::string>;
Calls taken(Host& host) { return std::exchange(host.calls, {}); }
}

TEST(storedNames) {
    CHECK_EQ(lockName(1), "JL Browser: plays in Now Playing (router 1)");
    CHECK_EQ(std::string(kModeKey), "jl.browsing.enabled");
    CHECK_EQ(roleTag(Role::Browser), "browser");
    CHECK(tagRole("nowplaying") == Role::NowPlaying && tagRole("Browser") == Role::None && tagRole("") == Role::None);
    Id id{};
    for (std::size_t i = 0; i < id.size(); i++) id[i] = static_cast<std::uint8_t>(0x11 * i);
    CHECK_EQ(idText(id), "00112233-4455-6677-8899-AABBCCDDEEFF");
    CHECK(parseId(idText(id)) == id && !parseId("{" + idText(id) + "}") && !parseId("00112233"));
    CHECK_EQ(trackKey("", 0) == kOrderHashEmpty, false);
    CHECK(trackKey("a", 0) != trackKey("a", 1));
}

TEST(origins) {
    Origin origin;
    origin.source = "s";
    origin.label = "Caf\xC3\xA9 \"x\"\n";
    origin.via = "browser";
    origin.gen = UINT64_MAX;
    origin.hasList = true;
    origin.count = 3;
    origin.order = 42;
    const std::string text = encodeOrigin(origin).value_or("");
    CHECK_EQ(text, "{\"v\":1,\"source\":\"s\",\"label\":\"Caf\xC3\xA9 \\\"x\\\"\\n\",\"via\":\"browser\","
                   "\"gen\":\"18446744073709551615\",\"count\":\"3\",\"order\":\"42\"}");
    CHECK(decode(text) == origin);
    for (std::size_t cut = 0; cut < text.size(); cut++) CHECK(!decode(std::string_view(text).substr(0, cut)));
    for (const char* bad : {"{\"v\":2,\"gen\":\"1\"}", "{\"v\":1,\"gen\":1}", "{\"v\":1,\"gen\":\"01\"}", "{\"v\":1,\"gen\":\"1\",}",
                            "{\"v\":1,\"gen\":\"1\",\"label\":\"\\uD800\"}", "{\"v\":1,\"gen\":\"1\",\"label\":\"\\u0000\"}"}) {
        CHECK(!decode(bad));
    }
    origin.label = std::string(255, 'x') + "\xC3\xA9";
    CHECK_EQ(decode(encodeOrigin(origin).value_or(""))->label, std::string(255, 'x'));
    origin.query = std::string(kMaxOriginBytes, 'q');
    CHECK(!encodeOrigin(origin));
    origin.query = "\xFF";
    CHECK(!encodeOrigin(origin));
}

TEST(offDoesNothing) {
    Host host;
    host.add("User", {1, 2});
    Router<Host> router(host);
    CHECK(router.play({5}, 0, {}, Context::List) == Result::Refused);
    CHECK(router.show({5}, {}) == Result::Refused);
    CHECK(!router.ensure(Role::Browser, CreateWhy::UserAsked));
    CHECK(host.calls.empty() && host.guids.empty() && host.lists.size() == 1);
}

TEST(showThenPlay) {
    Host host;
    host.ints[kModeKey] = 1;
    host.add("User", {1, 2});
    Router<Host> router(host);
    Origin origin;
    origin.label = "Album";
    CHECK(router.show({5, 6, 7}, origin) == Result::Done);
    CHECK(taken(host) == Calls({"create Browser", "role 1", "undo 1", "clear 1", "add 1", "origin 1"}));
    const std::optional<Origin> shown = router.origin(1);
    CHECK(shown && shown->label == "Album" && shown->gen == 100 && shown->hasList && shown->count == 3);

    CHECK(router.forkFromBrowser({5, 6, 7}, 1, *shown) == Result::Done);
    CHECK(taken(host) == Calls({"create Now Playing", "role 2", "undo 2", "clear 2", "add 2", "origin 2", "focus 1", "start 2 1"}));
    CHECK(router.origin(2)->via == kViaBrowser && router.origin(2)->gen == 100);
    CHECK(router.forkFromBrowser({5, 6, 7}, 2, *shown) == Result::Done);      // the same list again: no new copy
    CHECK(taken(host) == Calls({"focus 2", "start 2 2"}));

    CHECK(router.play({8, 9}, 1, origin, Context::Single) == Result::Done);
    CHECK(host.lists[2].items == Host::Items({9}));
    host.lists[2].lock = kFilterRemove;
    CHECK(router.play({8}, 0, origin, Context::List) == Result::Locked);
    CHECK(router.roleOf(1) == Role::Browser && router.roleOf(2) == Role::NowPlaying && router.roleOf(0) == Role::None);
}

TEST(restoreWritesAsShowWithItsOwnGeneration) {
    Host host;
    host.ints[kModeKey] = 1;
    host.add("User", {1, 2});
    Router<Host> router(host);
    Origin origin;
    origin.label = "Album";
    CHECK(router.restore({5, 6}, origin) == Result::NoRole);                  // no Browser, and none made
    CHECK(taken(host).empty() && host.lists.size() == 1);
    CHECK(router.show({5, 6, 7}, origin) == Result::Done);
    const Origin first = *router.origin(1);
    CHECK(router.show({8, 9}, {}) == Result::Done);
    taken(host);
    CHECK(router.restore({7, 6, 5}, first) == Result::Done);                  // sorted meanwhile
    CHECK(taken(host) == Calls({"undo 1", "clear 1", "add 1", "origin 1"}));
    CHECK(host.lists[1].items == Host::Items({7, 6, 5}));
    const Origin back = *router.origin(1);
    CHECK(back.gen == first.gen && back.label == "Album" && back.count == 3 && back.order != first.order);
    CHECK(router.restore({}, first) == Result::Refused);
    host.lists[1].lock = kFilterAdd;
    CHECK(router.restore({5}, first) == Result::Locked);
    CHECK(taken(host).empty());
}

TEST(aCopyIsNoRole) {
    Host host;
    host.ints[kModeKey] = 1;
    Router<Host> router(host);
    CHECK_EQ(router.ensure(Role::Browser, CreateWhy::Verb).value_or(9), 0);
    Host::List copy = host.lists[0];
    copy.id[15] = 77;
    copy.name += " (copy)";
    host.lists.push_back(copy);
    CHECK_EQ(router.find(Role::Browser).value_or(9), 0);
    CHECK(router.roleOf(1) == Role::None);

    // Its owner removed and put back, with another id but its name
    Host::List owner = host.lists[0];
    router.noteRemoved({{owner.id, owner.name}});
    host.lists.erase(host.lists.begin());
    CHECK(!router.find(Role::Browser));
    owner.id[15] = 78;
    host.lists.push_back(owner);
    router.noteCreated(owner.id);
    CHECK_EQ(router.find(Role::Browser).value_or(9), 1);
}

TEST(playNextKeepsTheQueue) {
    Host host;
    host.ints[kModeKey] = 1;
    host.add("User", {1, 2, 3});
    host.queue = {QueueEntry{false, 0, 1, 2}, QueueEntry{false, 0, 1, 9}, QueueEntry{true, SIZE_MAX, SIZE_MAX, 4}};
    Router<Host> router(host);
    CHECK(router.playNext({7}) == Result::Done);
    CHECK(taken(host) == Calls({"flush", "queue 7", "queue position 1", "queue 9", "queue 4"}));   // 9 has moved: by handle
}
