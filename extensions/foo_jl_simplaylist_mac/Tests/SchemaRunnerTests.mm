//
//  SchemaRunnerTests.mm
//  foo_simplaylist_mac
//
//  The run-once steps, as tables over a fake store. A failure anywhere stops without moving the
//  number, and the next launch ends up in the same place as a run that never failed.
//

// TEST_DEPS: src/Core/ScrollAnchorCodec.mm

#include "TestHarness.h"
#include "../src/Core/SchemaRunner.h"
#include "../src/Core/ScrollAnchorCodec.h"

#include <cstring>
#include <functional>
#include <map>
#include <optional>
#include <set>

using namespace simplaylist;
using simplaylist_config::ConfigRead;

namespace {

const char kGuidA[] = "AAAAAAAA-0000-4000-8000-00000000000A";
const char kGuidB[] = "BBBBBBBB-0000-4000-8000-00000000000B";
const char kGuidC[] = "CCCCCCCC-0000-4000-8000-00000000000C";
const char kGuidGone[] = "DDDDDDDD-0000-4000-8000-00000000000D";

PlaylistRef ref(const char *guid) { return *PlaylistRef::parse(guid); }

std::string anchorRow(size_t index, double offset) { return encodeScrollAnchor({index, offset}); }

struct FakeStore {
    std::map<std::string, std::string> rows;
    int64_t schema = 0;
    std::vector<LivePlaylist> playlists;

    std::set<std::string> unreadable;
    int failWriteAt = -1;             // the n-th write of this run reports failure
    int dropWriteAt = -1;             // the n-th write says it worked and stores nothing
    bool failSchemaWrite = false;
    bool dropSchemaWrite = false;

    int writes = 0;
    int reads = 0;
    int schemaWrites = 0;

    SchemaIO io() {
        SchemaIO io;
        io.readSchema = [this] { return schema; };
        io.writeSchema = [this](int64_t value) {
            schemaWrites++;
            if (failSchemaWrite) return false;
            if (!dropSchemaWrite) schema = value;
            return true;
        };
        io.read = [this](const std::string &key, std::string &out) {
            reads++;
            out.clear();
            if (unreadable.count(key)) return ConfigRead::Unreadable;
            const auto row = rows.find(key);
            if (row == rows.end() || row->second.empty()) return ConfigRead::Missing;
            out = row->second;
            return ConfigRead::Value;
        };
        io.write = [this](const std::string &key, const std::string &value) {
            const int n = writes++;
            if (n == failWriteAt) return false;
            if (n != dropWriteAt) rows[key] = value;
            return true;
        };
        io.playlists = [this] { return playlists; };
        return io;
    }

    void healFailures() {
        unreadable.clear();
        failWriteAt = dropWriteAt = -1;
        failSchemaWrite = dropSchemaWrite = false;
        writes = 0;
    }
};

// Three playlists with anchors, and one row of a playlist that's gone.
FakeStore threePlaylists() {
    FakeStore store;
    store.playlists = {{ref(kGuidA), "Rock"}, {ref(kGuidB), "My Music!"}, {ref(kGuidC), "Empty one"}};
    store.rows["scroll_anchor.Rock"] = anchorRow(100, -20.5);
    store.rows["scroll_anchor.My_Music_"] = anchorRow(8000, 0);
    store.rows["scroll_anchor.Deleted_long_ago"] = anchorRow(5, 0);
    store.rows["columns"] = "unrelated";
    return store;
}

void checkFinishedThreePlaylists(const FakeStore &store) {
    CHECK_EQ(store.schema, kCurrentSchema, "the number moved");
    const auto a = store.rows.find(scrollAnchorKey(ref(kGuidA)));
    CHECK(a != store.rows.end() && a->second == anchorRow(100, -20.5), "A's position");
    const auto b = store.rows.find(scrollAnchorKey(ref(kGuidB)));
    CHECK(b != store.rows.end() && b->second == anchorRow(8000, 0), "B's position");
    CHECK(store.rows.count(scrollAnchorKey(ref(kGuidC))) == 0, "C had none");
    CHECK(store.rows.at("scroll_anchor.Rock") == anchorRow(100, -20.5), "A's v1 row as it was");
    CHECK(store.rows.at("scroll_anchor.My_Music_") == anchorRow(8000, 0), "B's v1 row as it was");
    CHECK(store.rows.at("scroll_anchor.Deleted_long_ago") == anchorRow(5, 0), "an orphan v1 row as it was");
    CHECK(store.rows.at("columns") == "unrelated", "nothing else");
    CHECK_EQ(store.rows.size(), 6, "two new rows and no others");
}

}  // namespace

int main() {
    {
        g_context = "migrates";
        FakeStore store = threePlaylists();
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "ran");
        checkFinishedThreePlaylists(store);
    }

    {
        g_context = "once";
        FakeStore store = threePlaylists();
        runSchemaSteps(store.io());
        const auto after = store.rows;
        store.reads = store.writes = store.schemaWrites = 0;
        store.rows["scroll_anchor.Rock"] = anchorRow(1, 0);  // 1.6.x ran in between
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::UpToDate, "nothing to run");
        CHECK_EQ(store.reads, 0, "no row read");
        CHECK_EQ(store.writes, 0, "no row written");
        CHECK_EQ(store.schemaWrites, 0, "the number left alone");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidA))] == after.at(scrollAnchorKey(ref(kGuidA))), "the new row stands");
    }

    {
        g_context = "from a later build";
        FakeStore store = threePlaylists();
        store.schema = kCurrentSchema + 3;
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::UpToDate, "nothing to run");
        CHECK_EQ(store.schema, kCurrentSchema + 3, "not moved back");
        CHECK_EQ(store.writes, 0, "nothing written");
    }

    // The plan's three shapes of v1 name.
    {
        g_context = "a plain v1 name";
        FakeStore store;
        store.playlists = {{ref(kGuidA), "Rock"}};
        store.rows["scroll_anchor.Rock"] = anchorRow(7, 1.5);
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "ran");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidA))] == anchorRow(7, 1.5), "copied");
        CHECK(store.rows["scroll_anchor.Rock"] == anchorRow(7, 1.5), "kept");
    }

    {
        g_context = "a v1 name shaped like a GUID nobody has";
        FakeStore store;
        store.playlists = {{ref(kGuidA), kGuidGone}};
        const std::string v1Key = std::string("scroll_anchor.") + kGuidGone;
        store.rows[v1Key] = anchorRow(7, 1.5);
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "ran");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidA))] == anchorRow(7, 1.5), "copied to its own ref");
        CHECK(store.rows[v1Key] == anchorRow(7, 1.5), "kept");
        CHECK(store.rows.count(scrollAnchorKey(ref(kGuidGone))) == 0, "the name isn't taken for a ref");
    }

    {
        g_context = "a v1 name shaped like a live playlist's GUID";
        FakeStore store;
        // C is named after B's GUID. Each keeps its own position.
        store.playlists = {{ref(kGuidB), "Plain"}, {ref(kGuidC), kGuidB}};
        const std::string namedLikeB = std::string("scroll_anchor.") + kGuidB;
        store.rows["scroll_anchor.Plain"] = anchorRow(1, 0);
        store.rows[namedLikeB] = anchorRow(2, 0);
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "ran");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidB))] == anchorRow(1, 0), "B's own, not the row named like it");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidC))] == anchorRow(2, 0), "C's, from its name");
        CHECK(store.rows[namedLikeB] == anchorRow(2, 0), "kept");
    }

    {
        g_context = "two names sanitize alike";
        FakeStore store;
        store.playlists = {{ref(kGuidA), "Obl\xC3\xAD" "ben\xC3\xA9"}, {ref(kGuidB), "Obl\xC3\xAD" "ben\xC3\xA1"}};
        store.rows["scroll_anchor.Obl__ben__"] = anchorRow(9, 0);
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "ran");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidA))] == anchorRow(9, 0), "one");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidB))] == anchorRow(9, 0), "and the other, once");
    }

    {
        g_context = "a new row already there";
        FakeStore store = threePlaylists();
        store.rows[scrollAnchorKey(ref(kGuidA))] = anchorRow(55, 5.5);
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "ran");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidA))] == anchorRow(55, 5.5), "not overwritten");
        CHECK_EQ(store.writes, 1, "only B's");
    }

    {
        g_context = "a malformed v1 row";
        FakeStore store;
        store.playlists = {{ref(kGuidA), "Rock"}, {ref(kGuidB), "Pop"}};
        store.rows["scroll_anchor.Rock"] = "{\"index\":";
        store.rows["scroll_anchor.Pop"] = anchorRow(3, 0);
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "not a reason to stop");
        CHECK(store.rows.count(scrollAnchorKey(ref(kGuidA))) == 0, "nothing made from it");
        CHECK(store.rows["scroll_anchor.Rock"] == "{\"index\":", "left as it is");
        CHECK(store.rows[scrollAnchorKey(ref(kGuidB))] == anchorRow(3, 0), "the next one still goes");
    }

    {
        g_context = "1.6.x's text comes through the codec";
        FakeStore store;
        store.playlists = {{ref(kGuidA), "Rock"}};
        store.rows["scroll_anchor.Rock"] = "{\"index\":2249,\"offset\":-13.0}";
        runSchemaSteps(store.io());
        CHECK(store.rows[scrollAnchorKey(ref(kGuidA))] == "{\"index\":2249,\"offset\":-13.0}", "same text");
    }

    {
        g_context = "no playlists";
        FakeStore store = threePlaylists();
        store.playlists.clear();
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::NoPlaylists, "not run");
        CHECK_EQ(store.schema, 0, "the number stays");
        CHECK_EQ(store.schemaWrites, 0, "not even tried");
        CHECK_EQ(store.writes, 0, "no rows");

        store.playlists = threePlaylists().playlists;
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "runs when there are some");
        checkFinishedThreePlaylists(store);
    }

    // Unreadable, each key in turn. Nothing is decided on it, and the next launch finishes.
    {
        g_context = "unreadable";
        const std::vector<std::string> keys = {"scroll_anchor.Rock", scrollAnchorKey(ref(kGuidA)), "scroll_anchor.My_Music_",
                                               scrollAnchorKey(ref(kGuidB)), "scroll_anchor.Empty_one"};
        for (const std::string &key : keys) {
            FakeStore store = threePlaylists();
            store.unreadable.insert(key);
            CHECK(runSchemaSteps(store.io()) == SchemaOutcome::StoppedUnreadable, key.c_str());
            CHECK_EQ(store.schema, 0, key.c_str());
            CHECK_EQ(store.schemaWrites, 0, key.c_str());
            store.healFailures();
            CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, key.c_str());
            checkFinishedThreePlaylists(store);
        }
    }

    // A restart after each write: fails at it, then a clean run.
    {
        g_context = "a failed write";
        for (int n = 0; n < 2; n++) {
            FakeStore store = threePlaylists();
            store.failWriteAt = n;
            CHECK(runSchemaSteps(store.io()) == SchemaOutcome::StoppedWrite, "stops");
            CHECK_EQ(store.schema, 0, "the number stays");
            CHECK_EQ(store.writes, n + 1, "no write after it");
            store.healFailures();
            CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "next launch");
            checkFinishedThreePlaylists(store);
            CHECK_EQ(store.writes, 2 - n, "only what was left");
        }
    }

    {
        g_context = "a write that doesn't read back";
        FakeStore store = threePlaylists();
        store.dropWriteAt = 1;
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::StoppedWrite, "stops");
        CHECK_EQ(store.schema, 0, "the number stays");
        store.healFailures();
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "next launch");
        checkFinishedThreePlaylists(store);
    }

    {
        g_context = "the number's own write";
        FakeStore store = threePlaylists();
        store.failSchemaWrite = true;
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::StoppedWrite, "reported");
        store.healFailures();
        store.dropSchemaWrite = true;
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::StoppedWrite, "not read back");
        store.healFailures();
        CHECK(runSchemaSteps(store.io()) == SchemaOutcome::Migrated, "next launch");
        CHECK_EQ(store.writes, 0, "the rows are there, so it only moves the number");
        checkFinishedThreePlaylists(store);
    }

    // The sweep. Only scroll_anchor.g.<GUID> is ever touched, and only if its playlist is gone.
    {
        g_context = "sweep";
        std::map<std::string, std::string> rows;
        const std::string goneRow = scrollAnchorKey(ref(kGuidGone));
        const std::string liveRow = scrollAnchorKey(ref(kGuidA));
        const std::string emptyRow = scrollAnchorKey(ref(kGuidB));
        const std::string unreadableRow = scrollAnchorKey(ref(kGuidC));
        rows[goneRow] = anchorRow(1, 0);
        rows[liveRow] = anchorRow(2, 0);
        rows[emptyRow] = "";
        rows[unreadableRow] = anchorRow(3, 0);
        // The plan's three shapes of v1 name, none of which may go.
        rows["scroll_anchor.Rock"] = anchorRow(4, 0);
        rows[std::string("scroll_anchor.") + kGuidGone] = anchorRow(5, 0);
        rows[std::string("scroll_anchor.") + kGuidA] = anchorRow(6, 0);
        // Under the new prefix, but not a GUID: not ours to judge.
        rows["scroll_anchor.g.not-a-guid"] = anchorRow(7, 0);
        rows["scroll_anchor.g."] = anchorRow(8, 0);
        rows["scroll_anchor.g"] = anchorRow(9, 0);
        rows["group_cache.Rock"] = "{}";

        std::vector<std::string> erased;
        AnchorSweepIO io;
        io.listKeys = [&] {
            std::vector<std::string> keys;
            for (const auto &row : rows) keys.push_back(row.first);
            return keys;
        };
        io.read = [&](const std::string &key, std::string &out) {
            out.clear();
            if (key == unreadableRow) return ConfigRead::Unreadable;
            const auto row = rows.find(key);
            if (row == rows.end() || row->second.empty()) return ConfigRead::Missing;
            out = row->second;
            return ConfigRead::Value;
        };
        io.erase = [&](const std::string &key) {
            erased.push_back(key);
            rows.erase(key);
            return true;
        };

        const std::vector<PlaylistRef> live = {ref(kGuidA), ref(kGuidB), ref(kGuidC)};
        const size_t before = rows.size();
        const AnchorSweepResult result = sweepScrollAnchors(live, io);
        CHECK(result.ran, "ran");
        CHECK_EQ(result.listed, before, "saw them all");
        CHECK_EQ(result.erased, 2, "the gone playlist's, and the empty one");
        CHECK(rows.count(goneRow) == 0, "gone");
        CHECK(rows.count(emptyRow) == 0, "a stored empty value goes");
        CHECK(rows.count(liveRow) == 1, "a live playlist's stays");
        CHECK(rows.count(unreadableRow) == 1, "a failed read decides nothing");
        CHECK(rows.count("scroll_anchor.Rock") == 1, "a v1 name");
        CHECK(rows.count(std::string("scroll_anchor.") + kGuidGone) == 1, "a v1 name shaped like a GUID nobody has");
        CHECK(rows.count(std::string("scroll_anchor.") + kGuidA) == 1, "a v1 name shaped like a live playlist's GUID");
        CHECK(rows.count("scroll_anchor.g.not-a-guid") == 1, "not a GUID");
        CHECK(rows.count("scroll_anchor.g.") == 1, "nothing after the prefix");
        CHECK(rows.count("scroll_anchor.g") == 1, "a playlist named g");
        CHECK(rows.count("group_cache.Rock") == 1, "not an anchor at all");

        erased.clear();
        const size_t remaining = rows.size();
        const AnchorSweepResult guarded = sweepScrollAnchors({}, io);
        CHECK(!guarded.ran, "no playlists listed: not run");
        CHECK_EQ(guarded.listed, 0, "not even listed");
        CHECK(erased.empty(), "nothing erased");
        CHECK_EQ(rows.size(), remaining, "nothing gone");

        // A delete that fails isn't counted. It comes round again next session.
        rows[goneRow] = anchorRow(1, 0);
        io.erase = [](const std::string &) { return false; };
        CHECK_EQ(sweepScrollAnchors(live, io).erased, 0, "not counted");
        CHECK(rows.count(goneRow) == 1, "still there");
    }

    // 1.6.x's group caches (Z8). Every group_cache.<name> goes, in one transaction; nothing else, whatever the list holds;
    // nothing at all on a list that failed or came back empty.
    {
        g_context = "v1 cache sweep";
        std::map<std::string, std::string> rows;
        // 1.6.x's own shapes: a sanitized name, one with its dashes and underscores, and the empty name's.
        const std::vector<std::string> caches = {"group_cache.Rock", "group_cache.Jazz_-_Fusion", "group_cache.",
                                                 // Not a shape 1.6.x writes, but under the prefix: it goes too.
                                                 std::string("group_cache.g.") + kGuidA};
        for (const std::string &key : caches) rows[key] = "{\"version\":1}";
        // What must stay: the presets and their copy, the bare domain name, names that only start alike, anchors of
        // both kinds, a fixed name.
        const std::vector<std::string> kept = {"group_presets", "group_presets.corrupt", "group_cache", "group_caches.Rock",
                                               "group_cache_Rock", "scroll_anchor.Rock", scrollAnchorKey(ref(kGuidA)),
                                               "columns"};
        for (const std::string &key : kept) rows[key] = "{}";

        bool listFails = false;
        bool refuseTransaction = false;
        std::set<std::string> failErase;
        int transactions = 0;
        bool inside = false;
        int erasesOutside = 0;
        std::vector<std::string> erased;
        V1CacheSweepIO io;
        // A list that holds every row, as if the domain gave more than it says: the prefix decides alone.
        io.listKeys = [&]() -> std::optional<std::vector<std::string>> {
            if (listFails) return std::nullopt;
            std::vector<std::string> keys;
            for (const auto &row : rows) keys.push_back(row.first);
            return keys;
        };
        io.inTransaction = [&](const std::function<void()> &body) {
            if (refuseTransaction) return false;
            transactions++;
            inside = true;
            body();
            inside = false;
            return true;
        };
        io.erase = [&](const std::string &key) {
            if (!inside) erasesOutside++;
            erased.push_back(key);
            if (failErase.count(key)) return false;
            rows.erase(key);
            return true;
        };
        auto reset = [&] {
            transactions = 0;
            erasesOutside = 0;
            erased.clear();
        };

        // A list that failed: nothing listed, nothing erased, no transaction opened.
        listFails = true;
        V1CacheSweepResult result = sweepV1GroupCaches(io);
        CHECK(result.listFailed, "a failed list says so");
        CHECK_EQ(result.listed, 0, "failed: nothing listed");
        CHECK_EQ(result.matched, 0, "failed: nothing matched");
        CHECK_EQ(result.erased, 0, "failed: nothing erased");
        CHECK(erased.empty(), "failed: no delete asked");
        CHECK_EQ(transactions, 0, "failed: no transaction");
        CHECK_EQ(rows.size(), caches.size() + kept.size(), "failed: every row there");
        listFails = false;

        // No transaction to be had: nothing goes this session.
        reset();
        refuseTransaction = true;
        result = sweepV1GroupCaches(io);
        CHECK(!result.listFailed, "refused: the list answered");
        CHECK_EQ(result.matched, caches.size(), "refused: the caches matched");
        CHECK_EQ(result.erased, 0, "refused: nothing erased");
        CHECK(erased.empty(), "refused: no delete asked");
        CHECK_EQ(rows.size(), caches.size() + kept.size(), "refused: every row there");
        refuseTransaction = false;

        // A delete that fails isn't counted, and its row stays for the next session.
        reset();
        failErase = {"group_cache.Rock"};
        result = sweepV1GroupCaches(io);
        CHECK(!result.listFailed, "the list answered");
        CHECK_EQ(result.listed, caches.size() + kept.size(), "saw every row");
        CHECK_EQ(result.matched, caches.size(), "matched the caches, and only them");
        CHECK_EQ(result.erased, caches.size() - 1, "the failed delete isn't counted");
        CHECK_EQ(transactions, 1, "one transaction");
        CHECK_EQ(erasesOutside, 0, "every delete inside it");
        CHECK_EQ(erased.size(), caches.size(), "a delete asked for each cache, once");
        for (const std::string &key : erased) {
            CHECK(key.compare(0, std::strlen(kV1GroupCachePrefix), kV1GroupCachePrefix) == 0, "only a cache is asked for");
        }
        CHECK(rows.count("group_cache.Rock") == 1, "the failed one stays");
        for (const std::string &key : caches) {
            if (key != "group_cache.Rock") CHECK(rows.count(key) == 0, "a cache goes");
        }
        for (const std::string &key : kept) CHECK(rows.count(key) == 1, "what isn't a cache stays");

        // The next session takes the one left.
        reset();
        failErase.clear();
        result = sweepV1GroupCaches(io);
        CHECK_EQ(result.listed, kept.size() + 1, "next session: what's left");
        CHECK_EQ(result.matched, 1, "next session: the one cache");
        CHECK_EQ(result.erased, 1, "next session: erased");
        CHECK_EQ(transactions, 1, "next session: one transaction");
        CHECK(rows.count("group_cache.Rock") == 0, "next session: gone");
        CHECK_EQ(rows.size(), kept.size(), "next session: only what isn't a cache");

        // Then nothing to do: a list with no cache in it opens no transaction and asks for no delete.
        reset();
        result = sweepV1GroupCaches(io);
        CHECK(!result.listFailed, "no cache: the list answered");
        CHECK_EQ(result.listed, kept.size(), "no cache: listed");
        CHECK_EQ(result.matched, 0, "no cache: nothing matched");
        CHECK_EQ(result.erased, 0, "no cache: nothing erased");
        CHECK_EQ(transactions, 0, "no cache: no transaction");
        CHECK(erased.empty(), "no cache: no delete asked");
        for (const std::string &key : kept) CHECK(rows.count(key) == 1, "no cache: every row stays");

        // An empty list: the same.
        rows.clear();
        reset();
        result = sweepV1GroupCaches(io);
        CHECK(!result.listFailed, "empty: not a failure");
        CHECK_EQ(result.listed, 0, "empty: nothing listed");
        CHECK_EQ(result.erased, 0, "empty: nothing erased");
        CHECK_EQ(transactions, 0, "empty: no transaction");
    }

    TEST_MAIN_END();
}
