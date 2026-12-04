#import <Foundation/Foundation.h>
#include <atomic>
#include <thread>
#include <vector>
#include "TestHarness.h"
#include "../src/Core/BCPublicLinkStore.h"

static std::atomic<double> gNow{1000};
static BOOL (^kNever)(void) = ^BOOL { return NO; };

static BCPublicLinkStore *Make() {
    return [[BCPublicLinkStore alloc] initWithLifetime:600 clock:^NSTimeInterval { return gNow.load(); }];
}

int main() {
    @autoreleasepool {
        g_context = "held links";
        {
            BCPublicLinkStore *s = Make();
            CHECK([s heldLinkForSong:@"t:1"] == nil, "nothing at first");
            [s rememberLinks:@{ @"t:1": @"L1", @"t:2": @"L2" }];
            CHECK([[s heldLinkForSong:@"t:1"] isEqualToString:@"L1"] && [[s heldLinkForSong:@"t:2"] isEqualToString:@"L2"], "every song of the answer");
            gNow = 1599;
            CHECK([s heldLinkForSong:@"t:1"] != nil, "held just before the lifetime ends");
            gNow = 1600;
            CHECK([s heldLinkForSong:@"t:1"] == nil, "gone at the lifetime");
            gNow = 2000;
            [s rememberLinks:@{ @"t:1": @"L1" }];
            [s dropLinkForSong:@"t:1"];
            CHECK([s heldLinkForSong:@"t:1"] == nil, "dropped on refusal");
            [s rememberLinks:@{ @"t:3": @"" }];
            CHECK([s heldLinkForSong:@"t:3"] == nil, "an empty link is not held");
        }
        g_context = "one call per album";
        {
            BCPublicLinkStore *s = Make();
            static std::atomic<int> calls; calls = 0;
            std::atomic<int> good{0};
            BCLinkFetch fetch = ^BCResult(NSDictionary **links) {
                calls++;
                [NSThread sleepForTimeInterval:0.2];
                *links = @{ @"t:1": @"L1", @"t:2": @"L2", @"t:3": @"L3" };
                return BCResultOK;
            };
            std::vector<std::thread> ts;
            for (int i = 1; i <= 3; i++)
                ts.emplace_back([&, i] {
                    NSString *link = nil; BOOL held = NO;
                    NSString *song = [NSString stringWithFormat:@"t:%d", i];
                    BCResult r = [s linkForSong:song group:@"a:9" fetch:fetch isCancelled:kNever link:&link wasHeld:&held];
                    if (r == BCResultOK && [link isEqualToString:[NSString stringWithFormat:@"L%d", i]]) good++;
                });
            for (auto &t : ts) t.join();
            CHECK_EQ(calls.load(), 1, "the songs of one album share one call");
            CHECK_EQ(good.load(), 3, "each got its own link");
            NSString *link = nil; BOOL held = NO;
            CHECK([s linkForSong:@"t:2" group:@"a:9" fetch:fetch isCancelled:kNever link:&link wasHeld:&held] == BCResultOK && held, "later: held, no call");
            CHECK_EQ(calls.load(), 1, "still one call");
            gNow = gNow + 601;
            CHECK([s linkForSong:@"t:2" group:@"a:9" fetch:fetch isCancelled:kNever link:&link wasHeld:&held] == BCResultOK && !held, "expired: fetched again");
            CHECK_EQ(calls.load(), 2, "second call after expiry");
        }
        g_context = "failures";
        {
            BCPublicLinkStore *s = Make();
            static std::atomic<int> calls; calls = 0;
            BCLinkFetch limited = ^BCResult(NSDictionary **links) { calls++; [NSThread sleepForTimeInterval:0.1]; return BCResultRateLimited; };
            std::vector<std::thread> ts;
            std::atomic<int> limitedCount{0};
            for (int i = 1; i <= 2; i++)
                ts.emplace_back([&, i] {
                    NSString *link = nil; BOOL held = NO;
                    if ([s linkForSong:[NSString stringWithFormat:@"t:%d", i] group:@"a:1" fetch:limited isCancelled:kNever link:&link wasHeld:&held] == BCResultRateLimited) limitedCount++;
                });
            for (auto &t : ts) t.join();
            CHECK_EQ(calls.load(), 2, "a refused leader does not decide for the waiting song");
            CHECK_EQ(limitedCount.load(), 2, "all see it");
            NSString *link = nil; BOOL held = NO;
            BCLinkFetch missing = ^BCResult(NSDictionary **links) { *links = @{ @"t:5": @"L5" }; return BCResultOK; };
            CHECK([s linkForSong:@"t:6" group:@"a:2" fetch:missing isCancelled:kNever link:&link wasHeld:&held] == BCResultUnsupported && link == nil, "no link for the song: Unsupported");
            CHECK([[s heldLinkForSong:@"t:5"] isEqualToString:@"L5"], "the others are kept");
            CHECK([s linkForSong:@"t:7" group:@"a:3" fetch:missing
                     isCancelled:^BOOL { return YES; } link:&link wasHeld:&held] == BCResultServerError, "cancelled before the call");
        }
        g_context = "a cancelled leader hands over";
        {
            BCPublicLinkStore *s = Make();
            static std::atomic<bool> cancelLeader; cancelLeader = false;
            static std::atomic<int> calls; calls = 0;
            BCLinkFetch slow = ^BCResult(NSDictionary **links) {
                int n = ++calls;
                if (n == 1) { while (!cancelLeader) [NSThread sleepForTimeInterval:0.01]; return BCResultServerError; }
                *links = @{ @"t:2": @"L2" };
                return BCResultOK;
            };
            std::thread leader([&] {
                NSString *link = nil; BOOL held = NO;
                [s linkForSong:@"t:1" group:@"a:4" fetch:slow isCancelled:^BOOL { return cancelLeader.load(); } link:&link wasHeld:&held];
            });
            [NSThread sleepForTimeInterval:0.1];
            NSString *link = nil; BOOL held = NO;
            std::thread releaser([&] { [NSThread sleepForTimeInterval:0.2]; cancelLeader = true; });
            BCResult r = [s linkForSong:@"t:2" group:@"a:4" fetch:slow isCancelled:kNever link:&link wasHeld:&held];
            leader.join(); releaser.join();
            CHECK(r == BCResultOK && [link isEqualToString:@"L2"] && calls.load() == 2, "the follower fetches itself");
        }
    }
    TEST_MAIN_END();
}
