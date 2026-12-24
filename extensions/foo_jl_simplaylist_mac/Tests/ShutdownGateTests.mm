//
//  ShutdownGateTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for ShutdownGate. The operation queue cases use a real
//  NSOperationQueue, shaped like AlbumArtCache's: the wait in on_quit only ends
//  early if a cancelled operation gives up what its block captured, which is
//  Foundation's behaviour and nothing this code controls. Run by Scripts/build.sh.
//

#include "simplaylist/ArtRequestQueue.h"
#include "../src/Core/CoreNames.h"
#include "../src/Core/ShutdownGate.h"
#include "TestHarness.h"

#import <Foundation/Foundation.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <memory>
#include <thread>
#include <vector>

using simplaylist::ShutdownGate;
using Entry = simplaylist::ShutdownGate::Entry;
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
    g_context = "entry counts while open";
    ShutdownGate gate;
    CHECK(!gate.isShuttingDown(), "a new gate is open");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "no holders at first");
    {
        Entry first = gate.enter();
        Entry second = gate.enter();
        CHECK(bool(first), "first entry granted");
        CHECK(bool(second), "second entry granted");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 2, "both counted");
    }
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "both gave up their place");
}

void testClosedGateRefuses() {
    g_context = "closed gate refuses";
    ShutdownGate gate;
    gate.beginShutdown();
    CHECK(gate.isShuttingDown(), "flag is on");
    {
        Entry refused = gate.enter();
        CHECK(!refused, "entry refused");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "a refused entry isn't counted");
    }
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "a refused entry doesn't leave");
    gate.beginShutdown();
    CHECK(gate.isShuttingDown(), "a second call changes nothing");
}

void testHolderFromBeforeShutdownStaysCounted() {
    g_context = "holder from before shutdown";
    ShutdownGate gate;
    {
        Entry held = gate.enter();
        gate.beginShutdown();
        CHECK(bool(held), "the entry stays valid");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 1, "still counted");
    }
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "left after shutdown began");
}

void testWaitWakesOnLastLeave() {
    g_context = "wait wakes on last leave";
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
    CHECK(elapsedMs(start) < kLongWait.count(), "woken, not timed out");
    leaver.join();
}

// on_quit's timeout is a limit, not a cost: this is what lets it be 1 s.
void testWaitWithNothingOutPaysNothing() {
    g_context = "wait with nothing out pays nothing";
    ShutdownGate gate;
    { Entry finished = gate.enter(); }
    gate.beginShutdown();
    const auto start = Clock::now();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "nobody to wait for");
    CHECK(elapsedMs(start) < 1000, "back at once");
    CHECK(!gate.hasTimedOut(), "and it didn't give up");
}

void testWaitIsBounded() {
    g_context = "wait is bounded";
    ShutdownGate gate;
    auto stuck = std::make_unique<Entry>(gate.enter());
    gate.beginShutdown();
    const auto start = Clock::now();
    CHECK_EQ(gate.waitForDrain(milliseconds(30)), 1, "reports the holder still in");
    const long long took = elapsedMs(start);
    CHECK(took >= 29, "waited for the timeout");
    CHECK(took < kLongWait.count(), "came back");
    CHECK(gate.hasTimedOut(), "the gate knows the wait gave up");
    // A worker that outlasts the wait still leaves later.
    stuck.reset();
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "late leave counted");
}

void testTimeoutNeedsAClosedGate() {
    g_context = "timeout needs a closed gate";
    ShutdownGate gate;
    {
        Entry held = gate.enter();
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 1, "a holder is left");
        CHECK(!gate.hasTimedOut(), "looking at an open gate isn't giving up on it");
    }
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "drained");
    CHECK(!gate.hasTimedOut(), "nobody was left");
}

// A worker's pause between host calls (N1's pacing sleep and its pause polls) wakes when the gate closes, so the wait
// at quit is the call in flight, not the rest of a sleep (FX4).
void testPauseWakesAtTheClose() {
    g_context = "a pause wakes at the close";
    ShutdownGate gate;
    std::atomic<bool> closed{false};
    std::atomic<long long> slept{-1};
    std::thread worker([&] {
        Entry place = gate.enter();
        const auto start = Clock::now();
        closed = gate.pauseUnlessClosing(kLongWait);
        slept = elapsedMs(start);
    });
    std::this_thread::sleep_for(milliseconds(20));
    const auto closing = Clock::now();
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(kLongWait), 0, "the worker left");
    CHECK(elapsedMs(closing) < kLongWait.count() / 2, "woken by the close, not its own timeout");
    worker.join();
    CHECK(closed.load(), "and it says the gate closed");
    CHECK(slept.load() >= 0 && slept.load() < kLongWait.count() / 2, "it slept only until then");
}

void testPauseRunsItsTimeOnAnOpenGate() {
    g_context = "a pause runs its time on an open gate";
    ShutdownGate gate;
    const auto start = Clock::now();
    CHECK(!gate.pauseUnlessClosing(milliseconds(30)), "an open gate");
    CHECK(elapsedMs(start) >= 29, "slept as long as it asked");
}

void testPauseOnAClosedGateIsNone() {
    g_context = "a pause on a closed gate is none";
    ShutdownGate gate;
    gate.beginShutdown();
    const auto start = Clock::now();
    CHECK(gate.pauseUnlessClosing(kLongWait), "closed already");
    CHECK(elapsedMs(start) < 1000, "back at once");
}

// The property on_quit relies on: when the wait returns 0, no worker is inside and
// none gets in afterwards, whichever way the workers and the close interleave.
void testNoWorkerInsideAfterDrain() {
    g_context = "no worker inside after drain";
    for (int round = 0; round < 50; round++) {
        ShutdownGate gate;
        std::atomic<int> inside{0};
        std::atomic<int> started{0};
        std::vector<std::thread> workers;
        for (int i = 0; i < 8; i++) {
            workers.emplace_back([&] {
                for (;;) {
                    Entry entry = gate.enter();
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

struct Ticket {
    Entry entry;
    std::atomic<int> *released;
    Ticket(ShutdownGate &gate, std::atomic<int> *counter) : entry(gate.enter()), released(counter) {}
    ~Ticket() { released->fetch_add(1); }
};

// What the operation blocks share. Blocks copy what they capture, and none of this
// can be copied, so they capture a pointer to it.
struct QueueState {
    ShutdownGate gate;
    std::atomic<int> released{0};
    std::atomic<int> running{0};
    std::atomic<int> started{0};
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
    g_context = "held value goes before the place";
    ShutdownGate gate;
    std::atomic<int> released{0};
    std::atomic<long> countAtRelease{-1};
    {
        simplaylist::GateHeld<GateProbe> held(gate, &gate, &released, &countAtRelease);
        CHECK(bool(held), "place granted");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 1, "counted while held");
    }
    CHECK_EQ(released.load(), 1, "released");
    CHECK_EQ(countAtRelease.load(), 1, "still counted during the release");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "place given up after");
}

void testHeldValueReleasedBeforeTheWaitGivesUp() {
    g_context = "held value before the wait gives up";
    ShutdownGate gate;
    std::atomic<int> released{0};
    auto held = std::make_unique<simplaylist::GateHeld<GateProbe>>(gate, nullptr, &released, nullptr);
    gate.beginShutdown();
    held.reset();
    CHECK_EQ(released.load(), 1, "released as usual");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "drained");
    CHECK(!gate.hasTimedOut(), "no timeout");
}

// A worker that outlasts the wait may be finishing during exit(), so it mustn't release
// into the host. Its place still goes, or a later wait would count it for ever.
void testHeldValueLeakedAfterTheWaitGivesUp() {
    g_context = "held value after the wait gives up";
    ShutdownGate gate;
    std::atomic<int> released{0};
    auto held = std::make_unique<simplaylist::GateHeld<GateProbe>>(gate, nullptr, &released, nullptr);
    gate.beginShutdown();
    CHECK_EQ(gate.waitForDrain(milliseconds(5)), 1, "the wait gives up");
    CHECK(gate.hasTimedOut(), "and says so");
    held.reset();
    CHECK_EQ(released.load(), 0, "not released");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "the place is given up anyway");
}

void testHeldValueRefused() {
    g_context = "held value refused";
    ShutdownGate gate;
    gate.beginShutdown();
    std::atomic<int> released{0};
    {
        simplaylist::GateHeld<GateProbe> held(gate, nullptr, &released, nullptr);
        CHECK(!held, "refused");
        CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "not counted");
    }
    CHECK_EQ(released.load(), 1, "the value still goes");
    CHECK_EQ(gate.waitForDrain(milliseconds(0)), 0, "with no place to give up");
}

// Decoration batches on their serial queue, each holding its place from when it's queued:
// those still queued at the close count too, and stop at the flag without a call.
void testQueuedBlocksHoldTheirPlace() {
    g_context = "queued blocks hold their place";
    const int kQueued = 50;
    QueueState stateStorage;
    QueueState *state = &stateStorage;
    dispatch_queue_t queue = dispatch_queue_create("shutdown-gate-tests", DISPATCH_QUEUE_SERIAL);
    for (int i = 0; i < kQueued; i++) {
        auto captures = std::make_shared<simplaylist::GateHeld<GateProbe>>(state->gate, nullptr, &state->released, nullptr);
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
    CHECK(!state->gate.hasTimedOut(), "no timeout");
    CHECK_EQ(state->started.load(), 0, "none went on past the flag");
}

// The art abort: a place from before the close, in a block queued off main, whose call can
// block. Main's wait comes back on time, and the place lasts until the call has returned.
void testPlaceFromBeforeTheCloseCoversABlockedTask() {
    g_context = "place from before the close";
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
    CHECK(elapsedMs(start) < kLongWait.count(), "came back");

    state->unstick.store(true);
    CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "drained once it returned");
    CHECK_EQ(state->started.load(), 1, "it ran");
}

// As AlbumArtCache does at quit: the operations running stop on the flag, those
// still queued are cancelled, and every block's capture goes. As wide as its load
// queue, so with every slot taken at the close.
void testOperationQueueDrains() {
    g_context = "operation queue drains";
    const int kQueued = 500;
    const int kWidth = (int)simplaylist::art::kArtLoadSlots.total;
    QueueState stateStorage;
    QueueState *state = &stateStorage;

    @autoreleasepool {
        NSOperationQueue *queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = kWidth;
        queue.qualityOfService = NSQualityOfServiceUserInitiated;
        for (int i = 0; i < kQueued; i++) {
            auto ticket = std::make_shared<Ticket>(state->gate, &state->released);
            // addOperationWithBlock: autoreleases the operation on the calling
            // thread, and that keeps the block alive past the wait unless the pool
            // ends first. AlbumArtCache has the same pool around its call.
            @autoreleasepool {
                [queue addOperationWithBlock:^{
                    (void)ticket;
                    state->started.fetch_add(1);
                    state->running.fetch_add(1);
                    while (!state->gate.isShuttingDown()) std::this_thread::yield();
                    state->running.fetch_sub(1);
                }];
            }
        }
        // Bounded, so a machine that can't run them all at once fails here instead of hanging.
        const auto filling = Clock::now();
        while (state->running.load() < kWidth && elapsedMs(filling) < kLongWait.count()) std::this_thread::yield();
        CHECK_EQ(state->running.load(), kWidth, "every slot running");
        CHECK_EQ(state->started.load(), kWidth, "and the rest queued");
        CHECK_EQ(state->gate.waitForDrain(milliseconds(0)), kQueued, "every queued load holds a place");

        const auto start = Clock::now();
        state->gate.beginShutdown();
        // cancelAllOperations autoreleases its list of operations, which has the
        // same effect. AlbumArtCache has the same pool around this call too.
        @autoreleasepool {
            [queue cancelAllOperations];
        }
        const size_t left = state->gate.waitForDrain(kLongWait);
        const long long took = elapsedMs(start);
        CHECK_EQ(left, 0, "drained");
        CHECK(took < kLongWait.count(), "woken, not timed out");
        CHECK_EQ(state->released.load(), kQueued, "every block gave up its capture");
        CHECK_EQ(state->running.load(), 0, "none running");
        printf("%d queued operations, %d running, drained in %lld ms\n", kQueued, kWidth, took);
    }
}

// An operation that won't stop keeps the rest of the queue waiting for a slot, and
// the wait gives up on time. The cancelled ones still go once it's out.
void testStuckOperationDoesNotHoldTheWait() {
    g_context = "stuck operation";
    const int kQueued = 50;
    QueueState stateStorage;
    QueueState *state = &stateStorage;

    @autoreleasepool {
        NSOperationQueue *queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 4;
        for (int i = 0; i < kQueued; i++) {
            auto ticket = std::make_shared<Ticket>(state->gate, &state->released);
            @autoreleasepool {
                [queue addOperationWithBlock:^{
                    (void)ticket;
                    state->started.fetch_add(1);
                    while (!state->unstick.load()) std::this_thread::yield();
                }];
            }
        }
        while (state->started.load() < 4) std::this_thread::yield();

        state->gate.beginShutdown();
        @autoreleasepool {
            [queue cancelAllOperations];
        }
        const auto start = Clock::now();
        const size_t left = state->gate.waitForDrain(milliseconds(30));
        const long long took = elapsedMs(start);
        CHECK(left >= 4, "the stuck ones are reported");
        CHECK(took < kLongWait.count(), "came back");

        state->unstick.store(true);
        CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "drained once they stop");
        CHECK_EQ(state->released.load(), kQueued, "every block gave up its capture");
    }
}

// AlbumArtCache's recheck queue is suspended while a load runs. A suspended queue doesn't get round to a
// cancelled operation, so its block stays, and its place with it, until the queue is let go. So a cancel
// on that queue has to resume it too.
void testSuspendedQueueNeedsResuming() {
    g_context = "suspended queue";
    const int kQueued = 20;
    QueueState stateStorage;
    QueueState *state = &stateStorage;

    @autoreleasepool {
        NSOperationQueue *queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 1;
        queue.suspended = YES;
        for (int i = 0; i < kQueued; i++) {
            auto ticket = std::make_shared<Ticket>(state->gate, &state->released);
            @autoreleasepool {
                [queue addOperationWithBlock:^{
                    (void)ticket;
                    state->started.fetch_add(1);
                }];
            }
        }
        state->gate.beginShutdown();
        @autoreleasepool {
            [queue cancelAllOperations];
        }
        CHECK_EQ(state->gate.waitForDrain(milliseconds(50)), kQueued, "cancelled, and still holding their places");
        @autoreleasepool {
            queue.suspended = NO;
        }
        CHECK_EQ(state->gate.waitForDrain(kLongWait), 0, "drained once it's resumed");
        CHECK_EQ(state->started.load(), 0, "and none of them ran");
        CHECK_EQ(state->released.load(), kQueued, "every block gave up its capture");
    }
}

}  // namespace

int main() {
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
    testOperationQueueDrains();
    testStuckOperationDoesNotHoldTheWait();
    testSuspendedQueueNeedsResuming();
    TEST_MAIN_END();
}
