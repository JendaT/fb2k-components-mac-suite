//
//  ShutdownGateTests.mm
//  foo_jl_album_art_mac
//
//  Unit tests for ShutdownGate (common/ShutdownGate.h) and the process's gate
//  (album_art/HostGate.h). SimPlaylist's NSOperationQueue cases are left out:
//  Album Art's fetches run side by side on a global dispatch queue, and the
//  cases at the end model that shape (a ticket per fetch owned by its block,
//  each newer fetch aborting the one before it, aborts sent from a global queue
//  at quit). Compiled standalone (no SDK); gating phase of build.sh.
//

#import "TestHarness.h"
#include "../src/Core/ArtFetchQueue.h"
#include "album_art/HostGate.h"

#import <Foundation/Foundation.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <memory>
#include <thread>
#include <vector>

// Says at its end how many holders the gate had.
@interface AutoreleasedProbe : NSObject
@property (nonatomic) jl::ShutdownGate *gate;
@property (nonatomic) std::atomic<long> *countAtRelease;
@end
@implementation AutoreleasedProbe
- (void)dealloc {
    _countAtRelease->store((long)_gate->waitForDrain(std::chrono::milliseconds(0)));
}
@end

using jl::ShutdownGate;
using Entry = ShutdownGate::Entry;
using Clock = std::chrono::steady_clock;
using std::chrono::milliseconds;

namespace {

// Far longer than any wait here should take. A check against it fails on a wait
// that ran out instead of being woken, without timing anything closely.
const milliseconds kLongWait{10000};

long long elapsedMs(Clock::time_point start) {
    return std::chrono::duration_cast<milliseconds>(Clock::now() - start).count();
}

void testEntryCountsWhileOpen() {
    TEST_CONTEXT("entry counts while open");
    ShutdownGate gate;
    CHECK_FALSE(gate.isShuttingDown(), "a new gate is open");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "no holders at first");
    {
        const Entry first = gate.enter();
        const Entry second = gate.enter();
        CHECK_TRUE(bool(first), "first entry granted");
        CHECK_TRUE(bool(second), "second entry granted");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 2, "both counted");
    }
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "both gave up their place");
}

void testClosedGateRefuses() {
    TEST_CONTEXT("closed gate refuses");
    ShutdownGate gate;
    gate.beginShutdown();
    CHECK_TRUE(gate.isShuttingDown(), "flag is on");
    {
        const Entry refused = gate.enter();
        CHECK_FALSE(bool(refused), "entry refused");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "a refused entry isn't counted");
    }
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "a refused entry doesn't leave");
    gate.beginShutdown();
    CHECK_TRUE(gate.isShuttingDown(), "a second call changes nothing");
}

void testHolderFromBeforeShutdownStaysCounted() {
    TEST_CONTEXT("holder from before shutdown");
    ShutdownGate gate;
    {
        const Entry held = gate.enter();
        gate.beginShutdown();
        CHECK_TRUE(bool(held), "the entry stays valid");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 1, "still counted");
    }
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "left after shutdown began");
}

void testWaitWakesOnLastLeave() {
    TEST_CONTEXT("wait wakes on last leave");
    ShutdownGate gate;
    auto first = std::make_unique<Entry>(gate.enter());
    auto second = std::make_unique<Entry>(gate.enter());
    gate.beginShutdown();
    std::thread leaver([&] {
        std::this_thread::sleep_for(milliseconds(10));
        first.reset();
        std::this_thread::sleep_for(milliseconds(10));
        second.reset();
    });
    const auto start = Clock::now();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "drained");
    CHECK_TRUE(elapsedMs(start) < kLongWait.count(), "woken, not timed out");
    leaver.join();
}

// on_quit's timeout is a limit, not a cost: this is what lets it be 1 s.
void testWaitWithNothingOutPaysNothing() {
    TEST_CONTEXT("wait with nothing out pays nothing");
    ShutdownGate gate;
    { const Entry finished = gate.enter(); }
    gate.beginShutdown();
    const auto start = Clock::now();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "nobody to wait for");
    CHECK_TRUE(elapsedMs(start) < 1000, "back at once");
    CHECK_FALSE(gate.hasTimedOut(), "and it didn't give up");
}

void testWaitIsBounded() {
    TEST_CONTEXT("wait is bounded");
    ShutdownGate gate;
    auto stuck = std::make_unique<Entry>(gate.enter());
    gate.beginShutdown();
    const auto start = Clock::now();
    CHECK_EQ(gate.waitForDrain(milliseconds(30)), 1, "reports the holder still in");
    const long long took = elapsedMs(start);
    CHECK_TRUE(took >= 29, "waited for the timeout");
    CHECK_TRUE(took < kLongWait.count(), "came back");
    CHECK_TRUE(gate.hasTimedOut(), "the gate knows the wait gave up");
    // A worker that outlasts the wait still leaves later.
    stuck.reset();
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "late leave counted");
}

void testTimeoutNeedsAClosedGate() {
    TEST_CONTEXT("timeout needs a closed gate");
    ShutdownGate gate;
    {
        const Entry held = gate.enter();
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 1, "a holder is left");
        CHECK_FALSE(gate.hasTimedOut(), "looking at an open gate isn't giving up on it");
    }
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "drained");
    CHECK_FALSE(gate.hasTimedOut(), "nobody was left");
}

// A worker's pause between host calls wakes when the gate closes, so the wait at
// quit is the call in flight, not the rest of a sleep.
void testPauseWakesAtTheClose() {
    TEST_CONTEXT("a pause wakes at the close");
    ShutdownGate gate;
    std::atomic<bool> closed{false};
    std::atomic<long long> slept{-1};
    std::thread worker([&] {
        const Entry place = gate.enter();
        const auto start = Clock::now();
        closed = gate.pauseUnlessClosing(kLongWait);
        slept = elapsedMs(start);
    });
    std::this_thread::sleep_for(milliseconds(20));
    const auto closing = Clock::now();
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "the worker left");
    CHECK_TRUE(elapsedMs(closing) < kLongWait.count() / 2, "woken by the close, not its own timeout");
    worker.join();
    CHECK_TRUE(closed.load(), "and it says the gate closed");
    CHECK_TRUE(slept.load() >= 0 && slept.load() < kLongWait.count() / 2, "it slept only until then");
}

void testPauseRunsItsTimeOnAnOpenGate() {
    TEST_CONTEXT("a pause runs its time on an open gate");
    ShutdownGate gate;
    const auto start = Clock::now();
    CHECK_FALSE(gate.pauseUnlessClosing(milliseconds(30)), "an open gate");
    CHECK_TRUE(elapsedMs(start) >= 29, "slept as long as it asked");
}

void testPauseOnAClosedGateIsNone() {
    TEST_CONTEXT("a pause on a closed gate is none");
    ShutdownGate gate;
    gate.beginShutdown();
    const auto start = Clock::now();
    CHECK_TRUE(gate.pauseUnlessClosing(kLongWait), "closed already");
    CHECK_TRUE(elapsedMs(start) < 1000, "back at once");
}

// The property on_quit relies on: when the wait returns 0, no worker is inside and
// none gets in afterwards, whichever way the workers and the close interleave.
void testNoWorkerInsideAfterDrain() {
    TEST_CONTEXT("no worker inside after drain");
    for (int round = 0; round < 50; round++) {
        ShutdownGate gate;
        std::atomic<int> inside{0};
        std::atomic<int> started{0};
        std::vector<std::thread> workers;
        for (int i = 0; i < 8; i++) {
            workers.emplace_back([&] {
                for (;;) {
                    const Entry entry = gate.enter();
                    if (!entry) return;
                    inside.fetch_add(1);
                    started.fetch_add(1);
                    std::this_thread::yield();
                    inside.fetch_sub(1);
                }
            });
        }
        while (started.load() < round) std::this_thread::yield();
        gate.beginShutdown();
        CHECK_EQ(gate.waitForDrain(kLongWait), 0, "drained");
        CHECK_EQ(inside.load(), 0, "nobody inside at return");
        const int startedAtDrain = started.load();
        for (auto &worker : workers) worker.join();
        CHECK_EQ(started.load(), startedAtDrain, "nobody got in after the drain");
    }
}

// What the queue blocks share. Blocks copy what they capture, and none of this
// can be copied, so they capture a pointer to it.
struct QueueState {
    ShutdownGate gate;
    std::atomic<int> released{0};
    std::atomic<int> started{0};
    std::atomic<int> hostCalls{0};
    std::atomic<bool> unstick{false};
};

// Counts its release, and with a gate says how many holders it had then. Only on an open
// gate: a wait on a closed one with a holder left is a timeout.
struct GateProbe {
    ShutdownGate *openGate;
    std::atomic<int> *released;
    std::atomic<long> *countAtRelease;
    GateProbe(ShutdownGate *g, std::atomic<int> *r, std::atomic<long> *c) : openGate(g), released(r), countAtRelease(c) {}
    ~GateProbe() {
        if (openGate) countAtRelease->store((long)openGate->waitForDrain(milliseconds(0)));
        released->fetch_add(1);
    }
};

void testHeldValueGoesBeforeThePlace() {
    TEST_CONTEXT("held value goes before the place");
    ShutdownGate gate;
    std::atomic<int> released{0};
    std::atomic<long> countAtRelease{-1};
    {
        jl::GateHeld<GateProbe> held(gate, &gate, &released, &countAtRelease);
        CHECK_TRUE(bool(held), "place granted");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 1, "counted while held");
    }
    CHECK_EQ(released.load(), 1, "released");
    CHECK_EQ(countAtRelease.load(), 1, "still counted during the release");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "place given up after");
}

void testHeldValueReleasedBeforeTheWaitGivesUp() {
    TEST_CONTEXT("held value before the wait gives up");
    ShutdownGate gate;
    std::atomic<int> released{0};
    auto held = std::make_unique<jl::GateHeld<GateProbe>>(gate, nullptr, &released, nullptr);
    gate.beginShutdown();
    held.reset();
    CHECK_EQ(released.load(), 1, "released as usual");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "drained");
    CHECK_FALSE(gate.hasTimedOut(), "no timeout");
}

// A worker that outlasts the wait may be finishing during exit(), so it mustn't release
// into the host. Its place still goes, or a later wait would count it for ever.
void testHeldValueLeakedAfterTheWaitGivesUp() {
    TEST_CONTEXT("held value after the wait gives up");
    ShutdownGate gate;
    std::atomic<int> released{0};
    auto held = std::make_unique<jl::GateHeld<GateProbe>>(gate, nullptr, &released, nullptr);
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(milliseconds(5)), 1, "the wait gives up");
    CHECK_TRUE(gate.hasTimedOut(), "and says so");
    held.reset();
    CHECK_EQ(released.load(), 0, "not released");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "the place is given up anyway");
}

void testHeldValueRefused() {
    TEST_CONTEXT("held value refused");
    ShutdownGate gate;
    gate.beginShutdown();
    std::atomic<int> released{0};
    {
        jl::GateHeld<GateProbe> held(gate, nullptr, &released, nullptr);
        CHECK_FALSE(bool(held), "refused");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "not counted");
    }
    CHECK_EQ(released.load(), 1, "the value still goes");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "with no place to give up");
}

// Blocks on a serial queue, each holding its place from when it's queued: those still
// queued at the close count too, and stop at the flag without a call.
void testQueuedBlocksHoldTheirPlace() {
    TEST_CONTEXT("queued blocks hold their place");
    const int kQueued = 50;
    QueueState stateStorage;
    QueueState *state = &stateStorage;
    dispatch_queue_t queue = dispatch_queue_create("shutdown-gate-tests", DISPATCH_QUEUE_SERIAL);
    for (int i = 0; i < kQueued; i++) {
        auto captures = std::make_shared<jl::GateHeld<GateProbe>>(state->gate, nullptr, &state->released, nullptr);
        dispatch_async(queue, ^{
            (void)captures;
            while (!state->unstick.load()) std::this_thread::yield();
            if (state->gate.isShuttingDown()) return;
            state->started.fetch_add(1);
        });
    }
    CHECK_EQ(state->gate.waitForDrain(milliseconds(0)), kQueued, "every queued block is counted");
    state->gate.beginShutdown();
    state->unstick.store(true);
    CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "drained");
    CHECK_EQ(state->released.load(), kQueued, "every block gave up its captures before the wait ended");
    CHECK_FALSE(state->gate.hasTimedOut(), "no timeout");
    CHECK_EQ(state->started.load(), 0, "none went on past the flag");
}

// The abort: a place from before the close, in a block queued off main, whose call can
// block. Main's wait comes back on time, and the place lasts until the call has returned.
void testPlaceFromBeforeTheCloseCoversABlockedTask() {
    TEST_CONTEXT("place from before the close");
    QueueState stateStorage;
    QueueState *state = &stateStorage;
    {
        auto place = std::make_shared<Entry>(state->gate.enter());
        state->gate.beginShutdown();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            (void)place;
            state->started.fetch_add(1);
            while (!state->unstick.load()) std::this_thread::yield();
        });
    }

    const auto start = Clock::now();
    CHECK_EQ(state->gate.waitForDrain(milliseconds(30)), 1, "the blocked call is reported");
    CHECK_TRUE(elapsedMs(start) < kLongWait.count(), "came back");

    state->unstick.store(true);
    CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "drained once it returned");
    CHECK_EQ(state->started.load(), 1, "it ran");
}

// The process's gate is one object for the life of the process. Nothing here
// closes it: that would be a quit.
void testHostGateIsOneObject() {
    TEST_CONTEXT("host gate");
    ShutdownGate *first = &jl::album_art::hostShutdownGate();
    ShutdownGate *second = &jl::album_art::hostShutdownGate();
    CHECK_TRUE(first == second, "the same object every time");
    CHECK_FALSE(jl::album_art::hostIsShuttingDown(), "open until a quit");
    {
        const Entry place = jl::album_art::hostShutdownGate().enter();
        CHECK_TRUE(bool(place), "it grants places");
        CHECK_EQ(jl::album_art::hostShutdownGate().waitForDrain(milliseconds(0)), 1, "and counts them");
    }
    CHECK_EQ(jl::album_art::hostShutdownGate().waitForDrain(milliseconds(0)), 0, "given back");
}

// Album Art's fetch, as a model: the work a ticket holds (the track there, a
// flag for the abort here), owned by the block on the global queue.
struct FakeFetch {
    std::atomic<bool> aborting{false};
    std::atomic<int> *released;
    explicit FakeFetch(std::atomic<int> *r) : released(r) {}
    ~FakeFetch() { released->fetch_add(1); }
};
using FakeTicket = std::shared_ptr<jl::GateHeld<FakeFetch>>;

// A host call that honours its abort, as the art manager's do between reads.
void fakeHostCall(QueueState *state, FakeFetch &fetch) {
    state->hostCalls.fetch_add(1);
    // Asleep, as in a real read: the global queue runs only as many busy blocks as there are cores, and with it full of them
    // the block that aborts would never start.
    while (!fetch.aborting.load() && !state->unstick.load()) std::this_thread::sleep_for(milliseconds(1));
}

// The quit as Main.mm runs it, with the fetches on the global queue as the
// panels send them: some in host calls side by side, any others still queued.
// The gate closes, every live ticket gets its abort from a global queue, and
// the wait ends long before its timeout. A fetch that hadn't started makes no
// host call, and every ticket's work is released.
void testFetchesDrainAtQuit() {
    TEST_CONTEXT("fetches drain at quit");
    const int kFetches = 20;
    QueueState stateStorage;
    QueueState *state = &stateStorage;
    std::atomic<int> skipped{0};
    std::atomic<int> *skippedPtr = &skipped;
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);

    std::vector<std::weak_ptr<jl::GateHeld<FakeFetch>>> live;
    for (int i = 0; i < kFetches; i++) {
        FakeTicket ticket = std::make_shared<jl::GateHeld<FakeFetch>>(state->gate, &state->released);
        CHECK_TRUE(bool(*ticket), "place granted");
        live.push_back(ticket);
        dispatch_async(queue, ^{
            FakeFetch &fetch = ticket->value();
            if (fetch.aborting.load() || state->gate.isShuttingDown()) {
                skippedPtr->fetch_add(1);
                return;
            }
            state->started.fetch_add(1);
            fakeHostCall(state, fetch);
        });
    }
    const auto filling = Clock::now();
    while (state->hostCalls.load() < 2 && elapsedMs(filling) < kLongWait.count()) std::this_thread::yield();
    CHECK_TRUE(state->hostCalls.load() >= 2, "fetches are in host calls side by side");
    CHECK_EQ(state->gate.waitForDrain(milliseconds(0)), kFetches, "every fetch holds a place");

    const auto start = Clock::now();
    state->gate.beginShutdown();
    // In a scope of its own, as albumArtAbortFetchesForQuit is a function of its
    // own: a block literal's captured C++ copies last until its scope ends.
    {
        std::vector<FakeTicket> running;
        for (const auto &weak : live) {
            if (FakeTicket ticket = weak.lock()) running.push_back(ticket);
        }
        live.clear();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            for (const FakeTicket &ticket : running) ticket->value().aborting.store(true);
        });
    }

    const size_t left = state->gate.waitForDrain(kLongWait);
    const long long took = elapsedMs(start);
    CHECK_EQ(left, 0, "drained");
    CHECK_TRUE(took < kLongWait.count() / 2, "by the aborts, not the timeout");
    CHECK_FALSE(state->gate.hasTimedOut(), "no timeout");
    CHECK_EQ(state->hostCalls.load(), state->started.load(), "only fetches that had started reached the host");
    CHECK_EQ(state->started.load() + skipped.load(), kFetches, "every other fetch stopped at its check");
    CHECK_EQ(state->released.load(), kFetches, "every ticket's work was released before the wait ended");
    printf("%d fetches, %d in host calls side by side, drained in %lld ms\n", kFetches, state->hostCalls.load(),
           took);
}

// A track change sends a newer fetch while the one before is stuck in a slow
// read (music on a network mount: the abort is only seen between host calls).
// The newer one aborts it and runs beside it, finishing while the older one is
// still stuck; the older one leaves once its read returns.
void testNewerFetchRunsBesideAStuckOne() {
    TEST_CONTEXT("newer fetch runs beside a stuck one");
    QueueState stateStorage;
    QueueState *state = &stateStorage;
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    std::atomic<int> finished{0};
    std::atomic<int> *finishedPtr = &finished;

    // Each fetch in a scope of its own, as each is a method call in the panel:
    // a block literal's captured C++ copies last until its scope ends.
    std::weak_ptr<jl::GateHeld<FakeFetch>> firstWeak;
    {
        FakeTicket first = std::make_shared<jl::GateHeld<FakeFetch>>(state->gate, &state->released);
        firstWeak = first;
        dispatch_async(queue, ^{
            FakeFetch &fetch = first->value();
            if (fetch.aborting.load()) return;
            state->hostCalls.fetch_add(1);
            // A blocking read: it doesn't see the abort until it returns.
            while (!state->unstick.load()) std::this_thread::sleep_for(milliseconds(1));
            finishedPtr->fetch_add(1);
        });
    }
    const auto filling = Clock::now();
    while (state->hostCalls.load() < 1 && elapsedMs(filling) < kLongWait.count()) std::this_thread::yield();
    CHECK_EQ(state->hostCalls.load(), 1, "the older fetch is stuck in its read");

    {
        FakeTicket second = std::make_shared<jl::GateHeld<FakeFetch>>(state->gate, &state->released);
        if (FakeTicket out = firstWeak.lock()) out->value().aborting.store(true);
        dispatch_async(queue, ^{
            FakeFetch &fetch = second->value();
            if (fetch.aborting.load()) return;
            state->hostCalls.fetch_add(1);  // a local file: the read returns at once
            finishedPtr->fetch_add(1);
        });
    }
    const auto running = Clock::now();
    while (state->released.load() < 1 && elapsedMs(running) < kLongWait.count()) std::this_thread::yield();
    CHECK_EQ(finished.load(), 1, "the newer fetch finished while the older one was still stuck");
    CHECK_EQ(state->hostCalls.load(), 2, "it made its host call");
    CHECK_EQ(state->released.load(), 1, "its ticket was released; the stuck one keeps its place");
    CHECK_FALSE(firstWeak.expired(), "the stuck fetch's ticket is still alive");
    if (FakeTicket out = firstWeak.lock()) CHECK_TRUE(out->value().aborting.load(), "and it has its abort");

    state->unstick.store(true);
    state->gate.beginShutdown();
    CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "both left once the read returned");
    CHECK_EQ(finished.load(), 2, "the stuck call returned");
    CHECK_EQ(state->released.load(), 2, "both tickets released");
    CHECK_TRUE(firstWeak.expired(), "the older ticket is gone");
}

// What the host autoreleases during a fetch goes while the fetch still has its
// place: once the quit's wait has returned, nothing may be released any more.
void testAutoreleasedGoesBeforeThePlace() {
    TEST_CONTEXT("autoreleased objects go before the place");
    QueueState stateStorage;
    QueueState *state = &stateStorage;
    std::atomic<long> countAtRelease{-1};
    std::atomic<long> *countPtr = &countAtRelease;
    {
        FakeTicket ticket = std::make_shared<jl::GateHeld<FakeFetch>>(state->gate, &state->released);
        AlbumArtRunFetch(^{
            (void)ticket;
            AutoreleasedProbe *probe = [[AutoreleasedProbe alloc] init];
            probe.gate = &state->gate;
            probe.countAtRelease = countPtr;
            CFAutorelease(CFBridgingRetain(probe));
        });
    }
    CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "drained");
    CHECK_EQ(state->released.load(), 1, "the ticket's work was released");
    // A failing case releases it only later, on the worker: the probe's pointers must still be good then
    const auto start = Clock::now();
    const long atDrain = countAtRelease.load();
    while (countAtRelease.load() < 0 && elapsedMs(start) < kLongWait.count()) std::this_thread::yield();
    CHECK_EQ(atDrain, 1, "released while the place was still held");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testEntryCountsWhileOpen();
        testClosedGateRefuses();
        testHolderFromBeforeShutdownStaysCounted();
        testWaitWakesOnLastLeave();
        testWaitWithNothingOutPaysNothing();
        testWaitIsBounded();
        testTimeoutNeedsAClosedGate();
        testPauseWakesAtTheClose();
        testPauseRunsItsTimeOnAnOpenGate();
        testPauseOnAClosedGateIsNone();
        testNoWorkerInsideAfterDrain();
        testHeldValueGoesBeforeThePlace();
        testHeldValueReleasedBeforeTheWaitGivesUp();
        testHeldValueLeakedAfterTheWaitGivesUp();
        testHeldValueRefused();
        testQueuedBlocksHoldTheirPlace();
        testPlaceFromBeforeTheCloseCoversABlockedTask();
        testHostGateIsOneObject();
        testFetchesDrainAtQuit();
        testNewerFetchRunsBesideAStuckOne();
        testAutoreleasedGoesBeforeThePlace();
    }
    return test_summary("ShutdownGateTests");
}
