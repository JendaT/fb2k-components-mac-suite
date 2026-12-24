#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include "Services.h"
#include "common/tests/ExecutorChecks.h"

std::shared_ptr<jl::Executor> newExecutor() { return jl::makeExecutor(); }
std::shared_ptr<jl::Clock> newClock() { return jl::makeClock(); }
void pumpMain(jl::Millis atMost) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, std::chrono::duration<double>(atMost).count(), true); }

@interface JLTestEnd : NSObject
@property (nonatomic) std::atomic<int>* ended;
@end
@implementation JLTestEnd
- (void)dealloc { ++*_ended; }
@end

// AppKit puts its tracking mode among the common ones, which the main queue runs in, and leaves the default mode for it.
TEST(trackingHoldsBackOnlyTheWaitingTimers) {
    const CFRunLoopMode tracking = CFSTR("JLTestTrackingMode");
    CFRunLoopAddCommonMode(CFRunLoopGetMain(), tracking);
    const CFRunLoopTimerRef idle = CFRunLoopTimerCreateWithHandler(nullptr, CFAbsoluteTimeGetCurrent() + 1e6, 0, 0, 0, ^(CFRunLoopTimerRef) {});
    CFRunLoopAddTimer(CFRunLoopGetMain(), idle, tracking);         // a mode exists only once it holds something
    const auto x = newExecutor();
    int fire = 0, wait = 0, waitOften = 0, posted = 0;
    const TimerToken a = x->after(5ms, [&] { ++fire; });
    const TimerToken b = x->after(5ms, [&] { ++wait; }, WhileTracking::Wait);
    const TimerToken c = x->every(5ms, 0ms, [&] { ++waitOften; }, WhileTracking::Wait);
    x->postMain([&] { ++posted; });
    const auto end = std::chrono::steady_clock::now() + 100ms;
    while (std::chrono::steady_clock::now() < end || (fire == 0 && std::chrono::steady_clock::now() < end + kLong)) CFRunLoopRunInMode(tracking, 0.01, true);
    CHECK_EQ(posted, 1);
    CHECK_EQ(fire, 1);
    CHECK_EQ(wait, 0);
    CHECK_EQ(waitOften, 0);
    CHECK(pumpUntil([&] { return wait == 1 && waitOften > 0; }));
    CFRunLoopTimerInvalidate(idle);
    CFRelease(idle);
}

// Objects that a task autoreleases go with it, not whenever the worker thread is next idle.
TEST(eachTaskHasAPool) {
    const auto x = newExecutor();
    const auto lane = x->makeLane("test.pool", Priority::Default);
    std::atomic<int> ended = 0;
    const Task task = [&] {
        JLTestEnd* e = [JLTestEnd new];
        e.ended = &ended;
        CFAutorelease(CFBridgingRetain(e));
    };
    int before = 0, after = 0;
    lane->post(task);
    lane->post([&] { before = ended; task(); });
    lane->post([&] { after = ended; });
    CHECK(lane->waitIdle(kLong));
    CHECK_EQ(before, 1);
    CHECK_EQ(after, 2);
    lane->runAndWait(task);
    CHECK_EQ(ended, 3);
    const TimerToken t = lane->after(1ms, task);
    CHECK(pumpUntil([&] { return ended == 4; }));
}

TEST(lanesHaveTheirPriority) {
    const auto x = newExecutor();
    const std::pair<Priority, qos_class_t> all[] = {{Priority::UserInitiated, QOS_CLASS_USER_INITIATED}, {Priority::Default, QOS_CLASS_DEFAULT},
                                                    {Priority::Utility, QOS_CLASS_UTILITY}, {Priority::Background, QOS_CLASS_BACKGROUND}};
    for (const auto& [priority, expected] : all) {
        for (const int width : {1, 2}) {
            const auto lane = x->makeLane("test.qos", priority, width);
            std::atomic<int> got = -1;
            lane->post([&] { got = static_cast<int>(qos_class_self()); });
            CHECK(lane->waitIdle(kLong));
            CHECK_EQ(got, static_cast<int>(expected));
        }
    }
}

TEST(awakeIsTheMediaClock) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    const auto media = [&] { return static_cast<std::int64_t>(static_cast<double>(mach_absolute_time()) * base.numer / base.denom); };   // CACurrentMediaTime
    const std::int64_t before = media(), now = newClock()->awake().count(), after = media();
    CHECK(before - 1000 <= now);
    CHECK(now <= after + 1000);
    CHECK_NEAR(std::chrono::duration<double>(newClock()->wall().time_since_epoch()).count(), NSDate.date.timeIntervalSince1970, 5);
}
