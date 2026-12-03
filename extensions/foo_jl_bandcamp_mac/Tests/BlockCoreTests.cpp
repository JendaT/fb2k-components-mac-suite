#include "TestHarness.h"
#include "../src/Core/BlockCore.h"

#include <thread>

using namespace bcblock;

static Data D(size_t n) { return std::make_shared<const std::vector<uint8_t>>(n, uint8_t(1)); }

int main() {
    g_context = "blockRange";
    {
        Range r = blockRange(2, 600000);
        CHECK(r.first == 524288 && r.last == 599999, "last block is short");
        Range f = blockRange(0, 600000);
        CHECK(f.first == 0 && f.last == 262143, "first block");
        Range t = blockRange(kTailIndex, 600000);
        CHECK(t.first == 600000 - 65536 && t.last == 599999, "tail");
        Range small = blockRange(kTailIndex, 1000);
        CHECK(small.first == 0 && small.last == 999, "tail of a small file");
        Range gone = blockRange(5, 600000);
        CHECK(gone.first > gone.last, "out of range is empty");
    }

    g_context = "wanted";
    {
        std::vector<size_t> a = wanted(599999, 600000);
        CHECK(a == std::vector<size_t>({2}), "end of file");
        std::vector<size_t> b = wanted(0, 600000);
        CHECK(b == std::vector<size_t>({0, 1, 2}), "start of file");
        std::vector<size_t> c = wanted(0, 10000000);
        CHECK(c == std::vector<size_t>({0, 1, 2, 3, 4}), "read-ahead of 4");
        std::vector<size_t> d = wanted(262144, 10000000);
        CHECK(d == std::vector<size_t>({1, 2, 3, 4, 5}), "starts at the current block");
        CHECK(wanted(600000, 600000).empty(), "past the end");
    }

    g_context = "cache";
    {
        const size_t B = 1000;
        Cache c(3 * B);
        c.put("s", 0, D(B));
        c.put("s", kTailIndex, D(B));
        c.put("s", 1, D(B));
        CHECK_EQ(c.bytes(), 3 * B, "three blocks");
        c.put("s", 2, D(B));
        CHECK(c.get("s", 1) == nullptr, "oldest middle block dropped");
        CHECK(c.get("s", 0) != nullptr, "block 0 kept");
        CHECK(c.get("s", kTailIndex) != nullptr, "tail kept");
        CHECK(c.get("s", 2) != nullptr, "newest kept");
        CHECK_EQ(c.bytes(), 3 * B, "back at the cap");

        // get refreshes recency
        c.put("s", 3, D(B));   // evicts 2 (older than 3, 0/tail protected)
        CHECK(c.get("s", 2) == nullptr, "2 dropped");
        c.get("s", 3);
        c.put("s", 4, D(B));
        CHECK(c.get("s", 3) == nullptr, "3 dropped when only 3 and 4 are middle blocks");

        // replace does not double count
        Cache r(10 * B);
        r.put("s", 1, D(B));
        r.put("s", 1, D(2 * B));
        CHECK_EQ(r.bytes(), 2 * B, "replace counts once");
        CHECK_EQ(r.get("s", 1)->size(), 2 * B, "replaced data");
        r.put("t", 1, D(B));
        CHECK(r.get("s", 1) != nullptr, "other song is a different key");
        CHECK_EQ(r.bytes(), 3 * B, "two songs");
        r.put("s", 9, nullptr);
        CHECK_EQ(r.bytes(), 3 * B, "null ignored");

        // all protected: still bounded
        Cache p(2 * B);
        p.put("a", 0, D(B));
        p.put("b", 0, D(B));
        p.put("c", 0, D(B));
        CHECK_EQ(p.bytes(), 2 * B, "protected blocks evicted when nothing else is left");
        CHECK(p.get("a", 0) == nullptr, "oldest protected dropped");
    }
    {
        const size_t B = 1000;
        Cache r(10 * B);
        r.put("a", 0, D(B)); r.put("a", 3, D(B)); r.put("ab", 0, D(B)); r.put("b", 1, D(B));
        r.removeSong("a");
        CHECK(r.get("a", 0) == nullptr && r.get("a", 3) == nullptr, "song's blocks removed");
        CHECK(r.get("ab", 0) != nullptr && r.get("b", 1) != nullptr, "other songs stay, even with a shared prefix");
        CHECK_EQ(r.bytes(), 2 * B, "bytes follow");
        r.put("a", 5, D(B));
        CHECK(r.get("a", 5) != nullptr, "usable afterwards");
    }
    {
        // A cache full of "keep longest" blocks still holds the blocks being played.
        const size_t B = 1000;
        Cache c(20 * B);
        for (int i = 0; i < 20; i++) c.put("s" + std::to_string(i), 0, D(B));
        for (size_t i = 1; i <= 5; i++) c.put("p", i, D(B));
        bool all = true;
        for (size_t i = 1; i <= 5; i++) all = all && c.get("p", i) != nullptr;
        CHECK(all, "five consecutive middle blocks stay cached");
        CHECK(c.bytes() <= 20 * B, "still bounded");
    }
    {
        Cache c(50 * 1000);
        std::vector<std::thread> ts;
        for (int t = 0; t < 4; t++)
            ts.emplace_back([&c, t] {
                for (int i = 0; i < 2000; i++) {
                    c.put("s" + std::to_string(t), (size_t)(i % 40), D(1000));
                    c.get("s" + std::to_string((t + 1) % 4), (size_t)(i % 40));
                    c.bytes();
                }
            });
        for (auto& th : ts) th.join();
        CHECK(c.bytes() <= 50 * 1000, "bounded under concurrency");
    }

    TEST_MAIN_END();
}
