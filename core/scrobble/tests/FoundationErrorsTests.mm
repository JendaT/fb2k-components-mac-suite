//
//  FoundationErrorsTests.mm
//  foo_jl_scrobble_mac
//
//  The core's own errors have the numbers and the words of Foundation's, which
//  the releases showed
//

#import <Foundation/Foundation.h>

#include "FakeWorld.h"

using namespace fake;

static std::string utf8(NSString *s) { return s.UTF8String ?: ""; }

TEST(a_reply_that_is_not_json) {
    @autoreleasepool {
        NSError *foundation = nil;
        [NSJSONSerialization JSONObjectWithData:[@"<html>" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&foundation];
        World w;
        const auto s = w.scrobbler();
        std::optional<ApiError> error;
        s->api.fetchRecentCount("quietfox", 0, [&](const auto &reply) { error = reply.error; });
        CHECK(w.network->finish(0, FakeHttp::text(200, "<html>")));
        w.executor->runAll();
        CHECK(foundation && error);
        if (!foundation || !error) return;
        CHECK(error->source == ApiError::Source::Reply);
        CHECK_EQ(error->code, foundation.code);
        CHECK_EQ(error->message, utf8(foundation.localizedDescription));
    }
}

TEST(no_reply) {
    const std::string address = "https://ws.audioscrobbler.com/2.0/";
    CHECK_EQ(networkError({ErrorKind::Timeout, 0, address}).code, NSURLErrorTimedOut);
    CHECK_EQ(networkError(failure({.url = address}, NSURLErrorNotConnectedToInternet, "x")).code, NSURLErrorNotConnectedToInternet);
}

TEST(a_streak_that_is_cancelled) {
    World w;
    const auto s = w.scrobbler();
    std::optional<ApiError> error;
    s->streaks.cancel(s->streaks.start("quietfox", nullptr, [&](const StreakDiscovery::Outcome &o) { error = o.error; }));
    w.executor->runAll();
    CHECK(error && error->source == ApiError::Source::Cancelled);
    if (error) CHECK_EQ(error->code, NSUserCancelledError);
}
