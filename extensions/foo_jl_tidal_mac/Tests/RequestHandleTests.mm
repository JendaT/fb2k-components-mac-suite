//
//  RequestHandleTests.mm
//  foo_jl_tidal_mac
//
//  The request handle's state machine, driven by event tables: a request
//  delivers exactly once, gives its slot back exactly once, refuses attempts
//  after a cancel, and reports cancelled whenever a cancel came before the
//  ending. Then the operation handle, and a concurrency run of cancel against
//  finish.
//

#import <Foundation/Foundation.h>
#import "../src/API/TidalRequestHandle.h"
#include "TestHarness.h"
#include <atomic>
#include <vector>

@interface FakeTask : NSObject <JLTidalCancellableTask>
@property (atomic) int cancelCount;
@end
@implementation FakeTask
- (void)cancel { self.cancelCount = self.cancelCount + 1; }
@end

@interface FakeChild : NSObject <JLTidalCancellable>
@property (atomic) int cancelCount;
@end
@implementation FakeChild
- (void)cancel { self.cancelCount = self.cancelCount + 1; }
- (BOOL)isCancelled { return self.cancelCount > 0; }
@end

#pragma mark - Request handle table

namespace {

enum Event { Acquire, Begin1, Begin2, Cancel, Finish };

struct Row {
    const char *name;
    std::vector<Event> events;
    // Expected return of each Acquire / Begin, in order of appearance.
    std::vector<bool> proceeds;
    int deliveries;          // finishes that said deliver
    int slotReleases;        // finishes that said releaseSlot
    bool deliveredCancelled; // the delivering finish said asCancelled
    JLTidalRequestState finalState;
    bool cancelled;
    int task1Cancels;
    int task2Cancels;
};

const Row kRows[] = {
    {"plain success", {Acquire, Begin1, Finish},
     {true, true}, 1, 1, false, JLTidalRequestStateDone, false, 0, 0},
    {"retry registers the new task", {Acquire, Begin1, Begin2, Finish},
     {true, true, true}, 1, 1, false, JLTidalRequestStateDone, false, 0, 0},
    {"cancel while queued: slot back at once, cancelled", {Cancel, Acquire, Finish},
     {false}, 1, 1, true, JLTidalRequestStateDone, true, 0, 0},
    {"cancel between slot and first attempt", {Acquire, Cancel, Begin1, Finish},
     {true, false}, 1, 1, true, JLTidalRequestStateDone, true, 0, 0},
    {"cancel in flight aborts the task", {Acquire, Begin1, Cancel, Finish},
     {true, true}, 1, 1, true, JLTidalRequestStateDone, true, 1, 0},
    {"cancel during a retry aborts only the current task", {Acquire, Begin1, Begin2, Cancel, Finish},
     {true, true, true}, 1, 1, true, JLTidalRequestStateDone, true, 0, 1},
    {"cancel in the retry wait refuses the next attempt", {Acquire, Begin1, Cancel, Begin2, Finish},
     {true, true, false}, 1, 1, true, JLTidalRequestStateDone, true, 1, 0},
    {"cancel twice is one cancel", {Acquire, Begin1, Cancel, Cancel, Finish},
     {true, true}, 1, 1, true, JLTidalRequestStateDone, true, 1, 0},
    {"cancel after the ending is a no-op", {Acquire, Begin1, Finish, Cancel},
     {true, true}, 1, 1, false, JLTidalRequestStateDone, false, 0, 0},
    {"second finish delivers nothing, releases nothing", {Acquire, Begin1, Finish, Finish},
     {true, true}, 1, 1, false, JLTidalRequestStateDone, false, 0, 0},
    {"data that arrives after a cancel is still cancelled", {Acquire, Begin1, Cancel, Finish, Finish},
     {true, true}, 1, 1, true, JLTidalRequestStateDone, true, 1, 0},
    {"ending before any slot releases nothing", {Finish},
     {}, 1, 0, false, JLTidalRequestStateDone, false, 0, 0},
    {"late slot after the ending is still given back", {Finish, Acquire, Finish},
     {false}, 1, 1, false, JLTidalRequestStateDone, false, 0, 0},
    {"no attempt after the ending", {Acquire, Finish, Begin1},
     {true, false}, 1, 1, false, JLTidalRequestStateDone, false, 0, 0},
};

void runRow(const Row &row) {
    JLTidalRequestHandle *h = [[JLTidalRequestHandle alloc] init];
    FakeTask *t1 = [FakeTask new];
    FakeTask *t2 = [FakeTask new];
    std::vector<bool> proceeds;
    int deliveries = 0, releases = 0;
    bool deliveredCancelled = false;
    for (Event e : row.events) {
        switch (e) {
            case Acquire: proceeds.push_back([h slotAcquired]); break;
            case Begin1: proceeds.push_back([h beginAttemptWithTask:t1]); break;
            case Begin2: proceeds.push_back([h beginAttemptWithTask:t2]); break;
            case Cancel: [h cancel]; break;
            case Finish: {
                JLTidalRequestEnding end = [h finish];
                if (end.deliver) {
                    ++deliveries;
                    deliveredCancelled = end.asCancelled;
                }
                if (end.releaseSlot) ++releases;
                break;
            }
        }
    }
    CHECK(proceeds == row.proceeds, "%s: acquire/begin answers", row.name);
    CHECK_EQ(deliveries, row.deliveries, "%s: deliveries (%d)", row.name, deliveries);
    CHECK_EQ(releases, row.slotReleases, "%s: slot releases (%d)", row.name, releases);
    CHECK_EQ(deliveredCancelled, row.deliveredCancelled, "%s: delivered as cancelled", row.name);
    CHECK_EQ(h.state, row.finalState, "%s: final state (%ld)", row.name, (long)h.state);
    CHECK_EQ((bool)h.isCancelled, row.cancelled, "%s: isCancelled", row.name);
    CHECK_EQ(t1.cancelCount, row.task1Cancels, "%s: task 1 cancels (%d)", row.name, t1.cancelCount);
    CHECK_EQ(t2.cancelCount, row.task2Cancels, "%s: task 2 cancels (%d)", row.name, t2.cancelCount);
}

} // namespace

static void testRequestHandleTable(void) {
    for (const Row &row : kRows) runRow(row);
}

static void testStatesOnTheWay(void) {
    JLTidalRequestHandle *h = [[JLTidalRequestHandle alloc] init];
    CHECK_EQ(h.state, JLTidalRequestStateQueued, "new handle is queued");
    [h slotAcquired];
    CHECK_EQ(h.state, JLTidalRequestStateRunning, "slot taken: running");
    [h cancel];
    CHECK_EQ(h.state, JLTidalRequestStateCancelled, "cancelled before the ending");
    [h finish];
    CHECK_EQ(h.state, JLTidalRequestStateDone, "ended");

    JLTidalRequestHandle *q = [[JLTidalRequestHandle alloc] init];
    [q cancel];
    CHECK_EQ(q.state, JLTidalRequestStateCancelled, "cancelled while queued");
}

#pragma mark - Operation handle

static void testOperationWithoutHandler(void) {
    JLTidalOperationHandle *op = [[JLTidalOperationHandle alloc] init];
    FakeChild *a = [FakeChild new];
    FakeChild *b = [FakeChild new];
    CHECK([op addChild:a], "child added");
    CHECK([op addChild:nil], "nil child ignored");
    [op cancel];
    CHECK(op.isCancelled, "cancelled");
    CHECK(!op.isFinished, "no handler: not finished by the cancel");
    CHECK_EQ(a.cancelCount, 1, "existing child cancelled");
    CHECK(![op addChild:b], "child added after cancel is refused");
    CHECK_EQ(b.cancelCount, 1, "late child cancelled at once");
    [op cancel];
    CHECK_EQ(a.cancelCount, 1, "second cancel does nothing");

    BOOL asCancelled = NO;
    CHECK([op finishAsCancelled:&asCancelled], "first finish gets through");
    CHECK(asCancelled, "reports the cancel");
    CHECK(![op finishAsCancelled:&asCancelled], "second finish refused");
    CHECK(!asCancelled, "refused finish reports nothing");
}

static void testOperationWithHandler(void) {
    __block int handled = 0;
    JLTidalOperationHandle *op = [[JLTidalOperationHandle alloc] initWithCancelHandler:^{ ++handled; }];
    FakeChild *a = [FakeChild new];
    [op addChild:a];
    [op cancel];
    CHECK_EQ(handled, 1, "handler called once at cancel");
    CHECK(op.isFinished, "handler claims the ending");
    CHECK_EQ(a.cancelCount, 1, "child cancelled");
    [op cancel];
    CHECK_EQ(handled, 1, "second cancel: no second handler call");
    CHECK(![op finishAsCancelled:NULL], "finish after a handled cancel is refused");

    __block int late = 0;
    JLTidalOperationHandle *done = [[JLTidalOperationHandle alloc] initWithCancelHandler:^{ ++late; }];
    BOOL asCancelled = YES;
    CHECK([done finishAsCancelled:&asCancelled], "finish first");
    CHECK(!asCancelled, "not cancelled");
    [done cancel];
    CHECK_EQ(late, 0, "cancel after the ending calls no handler");
    CHECK(!done.isCancelled, "cancel after the ending is a no-op");
}

#pragma mark - Concurrency

// Cancel and finish race on many threads. Whatever wins, the completion is
// delivered once and the slot comes back once. Blocks capture the counters by
// pointer: std::atomic cannot be copied into a block.
static void testCancelFinishRace(void) {
    const int kRounds = 2000;
    std::atomic<int> badDeliveries{0}, badReleases{0};
    std::atomic<int> *pBadDeliveries = &badDeliveries, *pBadReleases = &badReleases;
    dispatch_apply(kRounds, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t) {
        JLTidalRequestHandle *h = [[JLTidalRequestHandle alloc] init];
        [h slotAcquired];
        [h beginAttemptWithTask:[FakeTask new]];
        std::atomic<int> deliveries{0}, releases{0};
        std::atomic<int> *pDeliveries = &deliveries, *pReleases = &releases;
        dispatch_group_t g = dispatch_group_create();
        for (int i = 0; i < 4; ++i) {
            dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                if (i % 2 == 0) {
                    [h cancel];
                } else {
                    JLTidalRequestEnding end = [h finish];
                    if (end.deliver) pDeliveries->fetch_add(1);
                    if (end.releaseSlot) pReleases->fetch_add(1);
                }
            });
        }
        dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
        if (pDeliveries->load() != 1) pBadDeliveries->fetch_add(1);
        if (pReleases->load() != 1) pBadReleases->fetch_add(1);
    });
    CHECK_EQ(badDeliveries.load(), 0, "every round delivered exactly once (%d bad)", badDeliveries.load());
    CHECK_EQ(badReleases.load(), 0, "every round released exactly once (%d bad)", badReleases.load());

    std::atomic<int> badEndings{0}, handlerCalls{0}, finishes{0};
    std::atomic<int> *pBadEndings = &badEndings, *pHandlerCalls = &handlerCalls, *pFinishes = &finishes;
    dispatch_apply(kRounds, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t) {
        std::atomic<int> endings{0};
        std::atomic<int> *pEndings = &endings;
        JLTidalOperationHandle *op = [[JLTidalOperationHandle alloc] initWithCancelHandler:^{
            pEndings->fetch_add(1);
            pHandlerCalls->fetch_add(1);
        }];
        dispatch_group_t g = dispatch_group_create();
        for (int i = 0; i < 4; ++i) {
            dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                if (i % 2 == 0) {
                    [op cancel];
                } else if ([op finishAsCancelled:NULL]) {
                    pEndings->fetch_add(1);
                    pFinishes->fetch_add(1);
                }
            });
        }
        dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
        if (pEndings->load() != 1) pBadEndings->fetch_add(1);
    });
    CHECK_EQ(badEndings.load(), 0, "operation ended exactly once per round (%d bad)", badEndings.load());
    CHECK_EQ(handlerCalls.load() + finishes.load(), kRounds, "handler or finish, never both");
}

int main(void) {
    @autoreleasepool {
        testRequestHandleTable();
        testStatesOnTheWay();
        testOperationWithoutHandler();
        testOperationWithHandler();
        testCancelFinishRace();
    }
    return testHarnessFinish("RequestHandle");
}
