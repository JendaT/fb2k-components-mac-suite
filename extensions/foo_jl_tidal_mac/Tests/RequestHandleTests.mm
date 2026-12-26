//
//  RequestHandleTests.mm
//  foo_jl_tidal_mac
//
//  The Objective-C handles over those of core/tidal, whose own tests hold the
//  state machine: a request's, an operation's with children and a cancel
//  handler, and a concurrency run of cancel against finish.
//

#import <Foundation/Foundation.h>
#import "../src/API/TidalRequestHandle.h"
#include "TestHarness.h"
#include <atomic>

@interface FakeChild : NSObject <JLTidalCancellable>
@property (atomic) int cancelCount;
@end
@implementation FakeChild
- (void)cancel { self.cancelCount = self.cancelCount + 1; }
- (BOOL)isCancelled { return self.cancelCount > 0; }
@end

#pragma mark - Request handle

static void testRequestHandle(void) {
    const auto core = std::make_shared<jl::tidal::RequestHandle>();
    JLTidalRequestHandle *h = [[JLTidalRequestHandle alloc] initWithCore:core];
    CHECK_EQ(h.state, JLTidalRequestStateQueued, "new handle is queued");
    core->slotAcquired();
    CHECK_EQ(h.state, JLTidalRequestStateRunning, "slot taken: running");
    CHECK(!h.isCancelled, "not cancelled");
    [h cancel];
    CHECK(core->isCancelled() && h.isCancelled, "cancels the request it stands for");
    CHECK_EQ(h.state, JLTidalRequestStateCancelled, "cancelled before the ending");
    CHECK(core->finish().asCancelled, "the request ends as cancelled");
    CHECK_EQ(h.state, JLTidalRequestStateDone, "ended");
}

static void testOperationOfTheCore(void) {
    const auto core = std::make_shared<jl::tidal::OperationHandle>();
    JLTidalOperationHandle *op = [[JLTidalOperationHandle alloc] initWithCore:core];
    FakeChild *child = [FakeChild new];
    CHECK([op addChild:child], "child added");
    [op cancel];
    CHECK(core->isCancelled() && op.isCancelled, "cancels the operation it stands for");
    CHECK_EQ(child.cancelCount, 1, "and its child");
    CHECK(core->finish().asCancelled && op.isFinished, "its ending shows");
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

// Cancel and finish race on many threads: one of them ends the operation.
// Blocks capture the counters by pointer: std::atomic cannot be copied into a
// block.
static void testCancelFinishRace(void) {
    const int kRounds = 2000;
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
        testRequestHandle();
        testOperationOfTheCore();
        testOperationWithoutHandler();
        testOperationWithHandler();
        testCancelFinishRace();
    }
    return testHarnessFinish("RequestHandle");
}
