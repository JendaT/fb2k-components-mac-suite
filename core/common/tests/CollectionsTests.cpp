#include "common/Collections.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <thread>

using namespace jl;
using namespace std::chrono_literals;

namespace {
using Range = IndexSet::Range;
IndexSet setOf(std::initializer_list<Range> ranges) { IndexSet s; for (const Range& r : ranges) s.add(r); return s; }
bool has(const IndexSet& s, std::initializer_list<Range> ranges) { return std::ranges::equal(s.ranges(), ranges); }
WallTime at(double seconds) { return WallTime(std::chrono::duration_cast<WallTime::duration>(std::chrono::duration<double>(seconds))); }
ByteView view(std::string_view s) { return {reinterpret_cast<const std::uint8_t*>(s.data()), s.size()}; }
}

TEST(indexSetJoinsAndSplits) {
    IndexSet s = setOf({{5, 7}, {0, 2}, {10, 12}});
    CHECK(has(s, {{0, 2}, {5, 7}, {10, 12}}));
    s.add({2, 5});                                                 // touches both sides
    CHECK(has(s, {{0, 7}, {10, 12}}));
    s.remove({3, 11});
    CHECK(has(s, {{0, 3}, {11, 12}}));
    s.remove({1, 2});
    CHECK(has(s, {{0, 1}, {2, 3}, {11, 12}}));
    s.add({4, 4});
    s.remove({9, 3});
    CHECK_EQ(s.count(), 3);
    CHECK(s == setOf({{11, 12}, {2, 3}, {0, 1}}));
    s.clear();
    CHECK(s.empty());
    CHECK(!s.first() && !s.last() && !s.after(-1) && !s.before(100));
}

TEST(indexSetShift) {
    IndexSet s = setOf({{0, 4}, {6, 8}});
    s.shift(2, 3);
    CHECK(has(s, {{0, 2}, {5, 7}, {9, 11}}));
    s.shift(5, -3);
    CHECK(has(s, {{0, 4}, {6, 8}}));
    s.shift(6, -4);                                                // over 2 to 5, which go
    CHECK(has(s, {{0, 4}}));
}

TEST(indexSetAtTheEnds) {
    const IndexSet s = setOf({{INT64_MIN, INT64_MIN + 1}, {INT64_MAX - 1, INT64_MAX}});
    CHECK(s.contains(INT64_MIN));
    CHECK(!s.after(INT64_MAX));
    CHECK(!s.before(INT64_MIN));
    CHECK_EQ(s.before(INT64_MAX).value(), INT64_MAX - 1);
    CHECK_EQ(s.after(INT64_MIN).value(), INT64_MAX - 1);
}

TEST(cacheDropsTheLeastRecentlyUsed) {
    BoundedCache<std::string, int> c(3, 0);
    c.put("a", 1);
    c.put("b", 2);
    c.put("c", 3);
    CHECK_EQ(*c.get("a"), 1);
    CHECK_EQ(*c.peek("b"), 2);                                     // no use
    c.put("d", 4);
    CHECK(!c.get("b"));
    CHECK_EQ(c.count(), 3);
    c.put("a", 5);
    CHECK_EQ(c.count(), 3);
    CHECK_EQ(*c.get("a"), 5);
    c.erase("a");
    c.erase("a");
    CHECK(!c.peek("a"));
    c.clear();
    CHECK_EQ(c.count(), 0);
}

TEST(cacheHoldsItsCost) {
    BoundedCache<int, std::shared_ptr<int>> c(0, 100);
    const auto v = std::make_shared<int>(0);
    for (int i = 0; i < 10; ++i) c.put(i, v, 30);
    CHECK_EQ(c.count(), 3);
    CHECK_EQ(c.cost(), 90);
    CHECK_EQ(v.use_count(), 4);
    c.put(9, v, 40);
    CHECK_EQ(c.cost(), 100);
    c.put(8, v, 101);                                              // the old value is out of date either way
    CHECK(!c.peek(8));
    CHECK(c.peek(7) && c.peek(9));
    CHECK_EQ(c.cost(), 70);
    c.put(1, v);
    CHECK_EQ(c.count(), 3);
}

TEST(cacheTakesAKeyOfItsOwn) {
    struct Same { std::size_t operator()(const std::string&) const { return 1; } };   // all collide
    BoundedCache<std::string, std::string, Same> c(2, 0);
    const std::string a = "a long key that lives on the heap";
    c.put(a, a);
    c.put("b", *c.get(a));
    c.put(*c.peek("b"), "new");                                    // key and value lie in the cache itself
    CHECK_EQ(*c.get(a), "new");
    CHECK_EQ(c.count(), 2);
}

// The numbers are those of the RateLimiter tests in Scrobble and Biography.
TEST(bucketFillsAndEmpties) {
    TokenBucket b(1, 3, at(100));
    CHECK_NEAR(b.tokens(at(100)), 3, 1e-9);
    for (int i = 0; i < 3; ++i) CHECK(b.tryTake(at(100)));
    CHECK(!b.tryTake(at(100)));
    CHECK(b.waitFor(at(100)) == 1s);
    CHECK_NEAR(b.tokens(at(100.5)), 0.5, 1e-9);
    CHECK(b.waitFor(at(100.5)) == 500ms);
    CHECK(!b.tryTake(at(100.5)));
    CHECK(b.waitFor(at(101)) == 0ms);
    CHECK(b.tryTake(at(101)));
    CHECK_NEAR(b.tokens(at(1000)), 3, 1e-9);
}

TEST(bucketWhenTheClockIsSetBack) {
    TokenBucket b(1, 2, at(100));
    CHECK(b.tryTake(at(100)));
    CHECK(b.tryTake(at(100)));
    CHECK(!b.tryTake(at(50)));
    CHECK(!b.tryTake(at(99)));
    CHECK(b.waitFor(at(50)) == 1s);
    CHECK(!b.tryTake(at(100.5)));
    CHECK(b.tryTake(at(101)));
}

TEST(bucketWaitIsLongEnough) {
    TokenBucket b(3, 1, at(0));
    WallTime now = at(0);
    for (int i = 0; i < 100; ++i) {
        CHECK(b.tryTake(now));
        now += b.waitFor(now);
    }
    CHECK(now == at(33.4));                                        // 334 ms each: what the bucket can't hold is lost
    CHECK(TokenBucket(0, 0, at(0)).waitFor(at(1)) > std::chrono::hours(24 * 365));
}

TEST(queueKeepsBytesInOrder) {
    ByteQueue q(4);
    const auto never = [] { return false; };
    std::uint8_t out[8];
    CHECK(q.push(view("abc"), never));
    CHECK_EQ(q.pop(std::span(out, 2), never), 2);
    CHECK(q.push(view("def"), never));                             // around the end of the ring
    CHECK_EQ(q.pop(out, never), 4);
    CHECK_EQ(std::string(out, out + 4), "cdef");
    CHECK(q.push({}, never));
    CHECK_EQ(q.pop({}, never), 0);
    CHECK(q.push(view("z"), {}));
    q.finish({ErrorKind::Timeout});
    q.finish();
    CHECK(!q.push(view("y"), never));
    CHECK_EQ(q.pop(out, never), 1);                                // what is in comes before the end
    CHECK_EQ(q.pop(out, never), 0);
    CHECK_EQ(q.error().kind, ErrorKind::Timeout);
}

TEST(queueStopsWhenAborted) {
    ByteQueue q(2);
    std::uint8_t out[1];
    int asked = 0;
    CHECK_EQ(q.pop(out, [&] { return ++asked == 3; }), 0);
    CHECK_EQ(asked, 3);
    asked = 0;
    CHECK(!q.push(view("abcdef"), [&] { return ++asked == 3; }));
    CHECK_EQ(q.pop(out, {}), 1);
    CHECK_EQ(q.error().kind, ErrorKind::None);
}

TEST(queueBetweenThreads) {
    ByteQueue q(1000);
    constexpr std::size_t kTotal = 1000000;
    std::thread writer([&] {
        Bytes part;
        for (std::size_t sent = 0; sent < kTotal;) {
            part.resize(std::min<std::size_t>(sent % 2777 + 1, kTotal - sent));
            for (std::size_t i = 0; i < part.size(); ++i) part[i] = static_cast<std::uint8_t>((sent + i) * 31 >> 3);
            CHECK(q.push(part, {}));
            sent += part.size();
        }
        q.finish();
    });
    std::size_t got = 0, wrong = 0;
    Bytes out(1777);
    while (const std::size_t n = q.pop(out, {})) {
        for (std::size_t i = 0; i < n; ++i) wrong += out[i] != static_cast<std::uint8_t>((got + i) * 31 >> 3);
        got += n;
    }
    writer.join();
    CHECK_EQ(got, kTotal);
    CHECK_EQ(wrong, 0);
}
