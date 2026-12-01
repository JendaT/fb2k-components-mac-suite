#include "TestHarness.h"
#include "../src/Core/ShownStoreCore.h"
#include "../src/Core/PresetCycleCore.h"
#include <set>
#include <string>
#include <vector>

int main() {
    g_context = "hash";
    CHECK(milk::fnv1a64("") == 0xcbf29ce484222325ull, "fnv offset basis");
    CHECK(milk::fnv1a64("a") == 0xaf63dc4c8601ec8cull, "fnv1a64 known vector");
    CHECK(milk::fnv1a64("A/x.milk") != milk::fnv1a64("A/y.milk"), "distinct");

    g_context = "relative";
    CHECK(milk::presetRelativePath("/p/f/A/x.milk", "/p/f") == "A/x.milk", "strip folder");
    CHECK(milk::presetRelativePath("/p/f/A/x.milk", "/p/f/") == "A/x.milk", "trailing slash");
    CHECK(milk::presetRelativePath("/p/fx/A.milk", "/p/f") == "/p/fx/A.milk", "prefix but not a parent");
    auto h1 = milk::presetPathHashes({"/old/A/x.milk"}, "/old");
    auto h2 = milk::presetPathHashes({"/new/A/x.milk"}, "/new");
    CHECK(h1 == h2, "hash is relative to the folder");

    g_context = "roundtrip";
    {
        std::vector<uint64_t> in = {1, 0xffffffffffffffffull, 42};
        std::string b = milk::serializeShown(7, in);
        CHECK_EQ(b.size(), 20 + 3 * 8, "size");
        std::vector<uint64_t> out;
        CHECK(milk::deserializeShown(b, 7, out) && out == in, "roundtrip");
        CHECK(milk::deserializeShown(milk::serializeShown(7, {}), 7, out) && out.empty(), "empty set");
    }

    g_context = "reject";
    {
        std::string b = milk::serializeShown(7, {1, 2});
        std::vector<uint64_t> out = {9};
        CHECK(!milk::deserializeShown(b, 8, out) && out.empty(), "folder change -> fresh");
        CHECK(!milk::deserializeShown(b.substr(0, b.size() - 1), 7, out), "short file");
        CHECK(!milk::deserializeShown(b + "x", 7, out), "trailing bytes");
        CHECK(!milk::deserializeShown("", 7, out), "empty file");
        CHECK(!milk::deserializeShown("MVSH", 7, out), "header only");
        std::string bad = b; bad[0] = 'X';
        CHECK(!milk::deserializeShown(bad, 7, out), "bad magic");
        std::string ver = b; ver[4] = 2;
        CHECK(!milk::deserializeShown(ver, 7, out), "version mismatch");
        std::string cnt = b; cnt[16] = 50;
        CHECK(!milk::deserializeShown(cnt, 7, out), "count disagrees with length");
        std::string huge = b; huge[19] = (char)0xff;
        CHECK(!milk::deserializeShown(huge, 7, out), "absurd count");
    }

    g_context = "map";
    {
        std::vector<uint64_t> paths = {10, 20, 30};
        auto flags = milk::mapShownHashes(paths, {30, 99, 10});
        CHECK(flags == std::vector<bool>({true, false, true}), "unknown hashes ignored");
        CHECK(milk::shownHashesFor(paths, {2, 0, 7, -1}) == std::vector<uint64_t>({30, 10}), "indices -> hashes");
    }

    const std::vector<std::string> pack = {
        "P/A/x/1.milk","P/A/x/2.milk","P/A/x/3.milk",
        "P/A/y/1.milk","P/A/y/2.milk",
        "P/B/z/1.milk","P/B/z/2.milk"};

    g_context = "cycle-restore-similar";
    for (uint32_t seed = 1; seed <= 20; seed++) {
        milk::PresetCycle q(pack, seed);
        q.setShuffle(true);
        q.setSimilar(true);
        CHECK(q.setShown({true, true, false, true, false, true, false}), "setShown");
        CHECK(!q.setShown({true}), "size mismatch rejected");
        q.setCurrent(0);
        std::set<int> got;
        for (int i = 0; i < 3; i++) got.insert(q.next());
        CHECK(got == std::set<int>({2, 4, 6}), "only presets not shown before the restart");
    }

    g_context = "cycle-shuffle-prefers-unshown";
    for (uint32_t seed = 1; seed <= 20; seed++) {
        milk::PresetCycle q(pack, seed);
        q.setShuffle(true);
        q.setShown({false, true, true, true, true, false, true});
        q.setCurrent(0);
        CHECK_EQ(q.next(), 5, "shuffle picks the only unshown");
        uint64_t v = q.shownVersion();
        int after = q.next();   // all shown -> new run
        CHECK(after >= 0 && after != 5, "reset continues");
        CHECK(q.shownVersion() != v, "version bumps");
        CHECK_EQ(q.shownIndices().size(), 2, "after reset: previous current + new pick");
    }

    g_context = "cycle-random-any-placeholder";
    {
        milk::PresetCycle q(pack, 3);
        int idx = q.randomAny();
        CHECK(!q.isShown(0) || idx == 0, "placeholder current not marked shown");
        CHECK(q.isShown(idx), "initial pick marked");
    }

    g_context = "cycle-sequential-unaffected";
    {
        milk::PresetCycle q(pack, 1);
        q.setShown({false, true, true, false, false, false, false});
        CHECK_EQ(q.next(), 1, "sequential ignores shown");
        CHECK_EQ(q.next(), 2, "sequential ignores shown 2");
    }

    TEST_MAIN_END();
}
