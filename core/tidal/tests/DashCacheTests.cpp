//
//  DashCacheTests.cpp
//
//  Who shares a download, who can stop it, and which tracks stay.
//

#include "tidal/tests/DashHarness.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

using Lines = std::vector<std::string>;

namespace {

DashTrack track(const std::string &id, std::int64_t segments = 1, Quality quality = Quality::Lossless) {
    return {id, quality, "https://cdn.example/" + id + "/$Number$?token=secret", segments};
}

/// Calls whenWaitEnds, once, as soon as a delayed task of a lane is called off.
struct InterruptedExecutor final : Executor {
    explicit InterruptedExecutor(std::shared_ptr<Executor> e) : inner(std::move(e)) {}
    const std::shared_ptr<Executor> inner;
    Task whenWaitEnds;

    struct InterruptedLane final : Lane {
        InterruptedLane(std::shared_ptr<Lane> l, InterruptedExecutor &o) : lane(std::move(l)), owner(o) {}
        const std::shared_ptr<Lane> lane;
        InterruptedExecutor &owner;
        void post(Task t) override { lane->post(std::move(t)); }
        void runAndWait(Task t) override { lane->runAndWait(std::move(t)); }
        TimerToken after(Millis delay, Task t) override {
            return TimerToken([this, wait = std::make_shared<TimerToken>(lane->after(delay, std::move(t)))] {
                wait->reset();
                if (const Task then = std::exchange(owner.whenWaitEnds, nullptr)) then();
            });
        }
        void dropPending() override { lane->dropPending(); }
        void suspend() override { lane->suspend(); }
        void resume() override { lane->resume(); }
        bool waitIdle(Millis limit) override { return lane->waitIdle(limit); }
    };
    bool onMain() const override { return inner->onMain(); }
    void postMain(Task t) override { inner->postMain(std::move(t)); }
    void post(Priority p, Task t) override { inner->post(p, std::move(t)); }
    std::shared_ptr<Lane> makeLane(std::string name, Priority p, int width) override {
        return std::make_shared<InterruptedLane>(inner->makeLane(std::move(name), p, width), *this);
    }
    TimerToken after(Millis delay, Task t, WhileTracking w) override { return inner->after(delay, std::move(t), w); }
    TimerToken every(Millis i, Millis tolerance, Task t, WhileTracking w) override { return inner->every(i, tolerance, std::move(t), w); }
    TimerToken atWall(WallTime when, Task t) override { return inner->atWall(when, std::move(t)); }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override { inner->parallelFor(n, body); }
};

struct Harness : DashHarness {
    DashCache cache;
    explicit Harness(DashLimits limits = {}) : cache(services, limits) {}

    std::string cached(const std::string &id, Quality quality = Quality::Lossless) { return textOf(cache.cached(id, quality)); }
    /// Waits for the whole track, answering each request with `body`.
    std::string fetch(const DashTrack &t, std::string_view body) {
        return textOf(cache.blob(t, [&] { answerAll(body); return false; }));
    }
    /// Answers all that waits and gives how many of those were not cancelled.
    int alive() {
        int count = 0;
        http->setAnswer([&](const HttpRequest &) { ++count; return FakeHttp::text(404, ""); });
        for (std::size_t n = http->waiting(); n > 0; --n) http->deliver();
        settle();
        return count;
    }
};

}

TEST(oneDownload) {
    Harness h;
    h.cache.prefetch(track("1", 2));
    const auto stream = h.cache.open(track("1", 2));
    CHECK(stream != nullptr);
    if (!stream) return;
    h.cache.prefetch(track("1", 2));
    h.settle();
    CHECK(h.asked() == (Lines{"1/0", "1/1"}));
    CHECK_EQ(h.cached("1"), "(none)");
    CHECK_EQ(h.fetch(track("1", 2), "x"), "xx");
    CHECK_EQ(textOf(stream->waitForBlob(nullptr)), "xx");
    CHECK(look(*stream) == (Seen{"xx", true, false}));
    CHECK_EQ(h.http->requests().size(), 2);

    // All there: no request, no stream, and the same bytes for everybody.
    CHECK_EQ(textOf(h.cache.blob(track("1", 2), nullptr)), "xx");
    CHECK(h.cache.cached("1", Quality::Lossless) == stream->waitForBlob(nullptr));
    CHECK(!h.cache.open(track("1", 2)));
    h.cache.prefetch(track("1", 2));
    h.settle();
    CHECK_EQ(h.http->requests().size(), 2);
}

TEST(qualityIsPartOfTheKey) {
    Harness h;
    CHECK_EQ(h.fetch(track("1", 1, Quality::Lossless), "l"), "l");
    CHECK_EQ(h.cached("1", Quality::HiRes), "(none)");
    CHECK_EQ(h.fetch(track("1", 1, Quality::HiRes), "h"), "h");
    CHECK_EQ(h.cached("1", Quality::Lossless), "l");
    CHECK_EQ(h.cached("1", Quality::HiRes), "h");
}

TEST(failureIsNotKept) {
    Harness h;
    const auto stream = h.cache.open(track("1"));
    h.settle();
    h.answer(0, HttpResponse{.status = 403});
    CHECK(look(*stream).failed);
    CHECK_EQ(h.cached("1"), "(none)");
    CHECK_EQ(h.fetch(track("1"), "again"), "again");
    CHECK(look(*stream) == (Seen{"", false, true}));
}

TEST(lastOneOutStopsIt) {
    Harness h;
    auto first = h.cache.open(track("1")), second = h.cache.open(track("1"));
    h.settle();
    first->close();
    first->close();
    first = nullptr;
    CHECK(!look(*second).failed);
    second->close();
    CHECK(look(*second).failed);

    // Back on the track while the old request is still on the wire.
    const auto again = h.cache.open(track("1"));
    h.settle();
    CHECK_EQ(h.http->waiting(), 2);
    h.answer(0, "old");
    CHECK(look(*again) == Seen{});
    h.answer(0, "new");
    CHECK_EQ(look(*again).bytes, "new");
    CHECK_EQ(h.cached("1"), "new");
    CHECK_EQ(h.log().size(), 1);  // only that it was assembled

    // A handle that goes away is closed.
    Harness other;
    other.cache.open(track("2"));
    other.settle();
    CHECK_EQ(other.http->requests().size(), 0);
}

TEST(givenUpWait) {
    Harness h;
    CHECK(!h.cache.blob(track("1"), [&] { h.settle(); return true; }));
    CHECK_EQ(h.http->requests().size(), 1);
    CHECK_EQ(h.alive(), 0);

    h.cache.prefetch(track("2"));
    CHECK(!h.cache.blob(track("2"), [&] { h.settle(); return true; }));
    h.answerAll("kept");
    CHECK_EQ(h.cached("2"), "kept");

    // Somebody who waits for the whole track keeps it as a reader does.
    h.cache.prefetch(track("4"));
    const auto beside = h.cache.open(track("4"));
    CHECK_EQ(textOf(h.cache.blob(track("4"), [&] {
        beside->close();
        h.cache.abandonPrefetchesExcept("5", Quality::Lossless);
        h.answerAll("waited for");
        return false;
    })), "waited for");

    // A prefetch that comes after the reader keeps it, too.
    auto reader = h.cache.open(track("3"));
    h.cache.prefetch(track("3"));
    reader->close();
    h.answerAll("kept");
    CHECK_EQ(h.cached("3"), "kept");
}

TEST(stalePrefetches) {
    Harness h;
    h.cache.prefetch(track("1"));
    h.cache.prefetch(track("2"));
    h.cache.prefetch(track("3"));
    const auto playing = h.cache.open(track("3"));
    h.settle();

    h.cache.abandonPrefetchesExcept("3", Quality::Lossless);  // opened a second time: what follows it stays
    CHECK(h.log().empty());
    h.cache.abandonPrefetchesExcept("3", Quality::HiRes);
    CHECK(h.log() == Lines{"D [Tidal] Cancelled 2 stale prefetch(es) for a cold track open"});
    h.cache.abandonPrefetchesExcept("4", Quality::Lossless);
    CHECK_EQ(h.log().size(), 1);
    CHECK(!look(*playing).failed);
    CHECK_EQ(h.alive(), 1);

    // Its own prefetch, already stopped, is no reason to spare the others.
    Harness i;
    auto reader = i.cache.open(track("1"));
    reader->close();
    i.cache.prefetch(track("2"));
    i.settle();
    i.cache.abandonPrefetchesExcept("1", Quality::Lossless);
    CHECK_EQ(i.alive(), 0);
}

TEST(backWhileItIsBeingStopped) {
    DashHarness h;
    const auto executor = std::make_shared<InterruptedExecutor>(h.executor);
    h.services.executor = executor;
    DashCache cache(h.services);
    cache.prefetch(track("1"));
    cache.prefetch(track("2"));
    h.settle();
    h.answer(0, HttpResponse{.status = 500});

    // 1 ends first, and with it its wait for a second attempt. By then 2 is given up but hasn't ended.
    std::shared_ptr<DashStream> back;
    executor->whenWaitEnds = [&] {
        cache.prefetch(track("5"));
        cache.abandonPrefetchesExcept("2", Quality::Lossless);  // 2 as it was is no reason to spare 5
        back = cache.open(track("2"));
    };
    cache.abandonPrefetchesExcept("4", Quality::Lossless);
    CHECK(h.log() == (Lines{"D [Tidal] Cancelled 1 stale prefetch(es) for a cold track open",
                            "D [Tidal] Cancelled 2 stale prefetch(es) for a cold track open"}));
    CHECK(back != nullptr);
    if (!back) return;
    CHECK(look(*back) == Seen{});
    h.settle();
    CHECK(h.asked() == (Lines{"1/0", "2/0", "2/0"}));

    // The end of the old one leaves the new one in its place.
    const auto beside = cache.open(track("2"));
    h.settle();
    CHECK_EQ(h.http->requests().size(), 3);
    h.answerAll("new");
    CHECK_EQ(look(*back).bytes, "new");
    CHECK_EQ(look(*beside).bytes, "new");
    CHECK_EQ(textOf(cache.cached("2", Quality::Lossless)), "new");
}

TEST(oldestGoesFirst) {
    Harness h(DashLimits{.cacheBytes = 10});
    CHECK_EQ(h.fetch(track("1"), "1234"), "1234");
    CHECK_EQ(h.fetch(track("2"), "1234"), "1234");
    CHECK_EQ(h.cached("1"), "1234");  // makes 2 the oldest
    CHECK_EQ(h.fetch(track("3"), "1234"), "1234");
    CHECK_EQ(h.cached("2"), "(none)");
    CHECK_EQ(h.log().back(), "D [Tidal] DASH cache evicted 1 blob(s)");
    CHECK_EQ(h.fetch(track("1"), "not asked for"), "1234");  // makes 3 the oldest
    const SharedBytes held = h.cache.cached("1", Quality::Lossless);
    CHECK_EQ(h.fetch(track("4"), "larger than all"), "larger than all");
    CHECK_EQ(h.log().back(), "D [Tidal] DASH cache evicted 2 blob(s)");
    CHECK_EQ(h.cached("1"), "(none)");
    CHECK_EQ(h.cached("3"), "(none)");
    CHECK_EQ(h.cached("4"), "larger than all");
    CHECK_EQ(textOf(held), "1234");  // whoever plays it keeps it
    CHECK_EQ(DashLimits().cacheBytes, 335544320);
}

TEST(shutdown) {
    Harness h;
    CHECK_EQ(h.fetch(track("1"), "old"), "old");
    const auto stream = h.cache.open(track("2"));
    CHECK(!h.cache.blob(track("2"), [&] { h.settle(); h.cache.shutdown(); return false; }));
    CHECK(look(*stream).failed);
    CHECK(!stream->waitForBlob(nullptr));
    CHECK_EQ(h.cached("1"), "(none)");
    CHECK_EQ(h.alive(), 0);

    const std::size_t before = h.http->requests().size();
    h.cache.prefetch(track("3"));
    CHECK(!h.cache.open(track("3")));
    CHECK(!h.cache.blob(track("3"), nullptr));
    h.settle();
    CHECK_EQ(h.http->requests().size(), before);
    h.cache.shutdown();
}

TEST(shutdownAsTheTrackArrives) {
    static DashCache *cache;
    Harness h;
    cache = &h.cache;
    const auto stream = h.cache.open(track("1"));
    setLogBackend([](LogLevel, const char *) { cache->shutdown(); });  // all there, but not in the cache yet
    h.answerAll("late");
    CHECK(look(*stream) == (Seen{"late", true, false}));
    CHECK_EQ(h.cached("1"), "(none)");
}

TEST(cacheGoesBeforeItsReader) {
    DashHarness h;
    std::shared_ptr<DashStream> stream;
    {
        DashCache cache(h.services);
        stream = cache.open(track("1"));
        h.settle();
    }
    CHECK(look(*stream).failed);
    stream->close();
    h.answer(0, "late");
    CHECK_EQ(look(*stream).bytes, "");
}

TEST(nothingToFetch) {
    Harness h;
    for (const DashTrack &t : {track(""), track("1", 0), track("1", -1)}) {
        h.cache.prefetch(t);
        CHECK(!h.cache.open(t));
        CHECK(!h.cache.blob(t, nullptr));
        CHECK(!h.cache.cached(t.id, t.quality));
    }
    h.settle();
    CHECK_EQ(h.http->requests().size(), 0);
}

TEST(trackOfPlaybackInfo) {
    PlaybackInfo info;
    info.trackId = "9";
    info.quality = Quality::HiResLossless;
    info.dashMediaTemplate = "https://cdn.example/$Number$";
    info.dashSegmentCount = 12;
    const DashTrack t = dashTrack("8", info);
    CHECK_EQ(t.id, "8");
    CHECK(t.quality == Quality::HiResLossless);
    CHECK_EQ(t.mediaTemplate, "https://cdn.example/$Number$");
    CHECK_EQ(t.segmentCount, 12);
    CHECK_EQ(dashTrack("8", PlaybackInfo{}).mediaTemplate, "");
}
