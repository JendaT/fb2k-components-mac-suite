#include "biography/RequestQueue.h"
#include "common/tests/Fakes.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::biography;

namespace {
HttpResponse answered(int status, const std::string& after = {}) {
    HttpResponse r{.status = status, .headers = {}, .finalUrl = {}, .body = {}};
    if (!after.empty()) r.headers = {{"retry-after", after}};
    return r;
}
const WallTime kNow = *parseIso8601("2026-12-25T10:00:00Z");

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ManualExecutor executor{clock};
    std::shared_ptr<RequestQueue> queue = std::make_shared<RequestQueue>(executor.makeLane("queue", Priority::Default), clock, RateLimit{1, 2});
    std::string went;                                              // the names of those that went, in lower case if they were cancelled

    void post(char name, CancelToken cancel = {}) { queue->post(cancel, [this, name](bool itsTurn) { went += itsTurn ? name : text::lowerAscii(name); }); }
    std::string after(int ms) {
        executor.runAll();
        for (int i = 0; i < ms; i += 10) { executor.advance(Millis(10)); executor.runAll(); }
        return std::exchange(went, {});
    }
};
}

TEST(when_to_ask_again) {
    const auto after = [](const std::string& said) { return retryAfter(answered(429, said), kNow); };
    CHECK(after("7") == Millis(7000));
    CHECK(after(" 0 ") == Millis(0));
    CHECK(after("99999999999999999999") == Millis(24 * 3600 * 1000));
    CHECK(after("Fri, 25 Dec 2026 10:00:09 GMT") == Millis(9000));
    CHECK(after("Fri, 25 Dec 2026 09:00:00 GMT") == Millis(0));
    CHECK(after("Sat, 01 Jan 2028 00:00:00 GMT") == Millis(24 * 3600 * 1000));
    for (const char* said : {"", "soon", "-5", "1.5", "Fri, 25 Foo 2026 10:00:09 GMT", "Fri, 25 Dec 2026 10:00:09 CET", "Fri, 99 Dec 2026 10:00:09 GMT"}) CHECK(!after(said));
}

TEST(what_is_worth_another_try) {
    const auto of = [](const Result<HttpResponse>& answer, int tries, RetryRule rule = {}) {
        const Retry r = retry(rule, tries, answer, kNow);
        return std::to_string(r.hold.count()) + (r.again ? " again" : "");
    };
    const Error lost{ErrorKind::Unreachable, 0, ""};
    for (const int status : {429, 503}) {
        CHECK_EQ(of(answered(status), 1), "1500 again");
        CHECK_EQ(of(answered(status), 2), "3000 again");
        CHECK_EQ(of(answered(status), 3), "6000");                 // no more, but the others wait
    }
    CHECK_EQ(of(answered(429, "4"), 2), "4000 again");
    CHECK_EQ(of(answered(429, "15"), 1), "15000 again");
    CHECK_EQ(of(answered(429, "16"), 1), "15000");                 // too long to wait for
    CHECK_EQ(of(answered(503), 6, {.tries = 9}), "15000 again");
    CHECK_EQ(of(answered(503, "1"), 9, {.triesIfTold = 10}), "1000 again");
    CHECK_EQ(of(answered(503, "1"), 10, {.triesIfTold = 10}), "1000");
    CHECK_EQ(of(answered(503, "16"), 4, {.triesIfTold = 10}), "15000");
    CHECK_EQ(of(answered(503), 3, {.triesIfTold = 10}), "6000");   // it didn't say
    CHECK_EQ(of(lost, 3, {.triesIfTold = 10}), "0");
    CHECK_EQ(of(answered(429), 1, {.leastIfBusy = Millis(5000)}), "5000 again");
    CHECK_EQ(of(answered(429, "2"), 1, {.leastIfBusy = Millis(5000)}), "2000 again");
    CHECK_EQ(of(lost, 1, {.leastIfBusy = Millis(5000)}), "1500 again");
    CHECK_EQ(of(lost, 2), "3000 again");
    CHECK_EQ(of(lost, 3), "0");
    for (const int status : {200, 301, 404, 500, 502}) CHECK_EQ(of(answered(status), 1), "0");
    for (const ErrorKind kind : {ErrorKind::Timeout, ErrorKind::Cancelled, ErrorKind::Malformed, ErrorKind::Failed}) CHECK_EQ(of(Error{kind, 0, ""}, 1), "0");
}

TEST(nobody_goes_before_its_time) {
    World w;
    for (const char name : {'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I'}) w.post(name);
    CHECK_EQ(w.after(980), "AB");
    CHECK_EQ(w.after(40), "C");
    CHECK_EQ(w.after(6000), "DEFGHI");                             // one a second, however long the last has waited
}

TEST(a_wall_clock_that_is_set) {
    World w;
    for (const char name : {'A', 'B', 'C', 'D', 'E'}) w.post(name);
    CHECK_EQ(w.after(500), "AB");
    w.clock->setWall(w.clock->wall() - std::chrono::hours(1));
    CHECK_EQ(w.after(1600), "CD");
    w.clock->setWall(w.clock->wall() + std::chrono::hours(2));
    w.post('F');
    CHECK_EQ(w.after(500), "");
}

TEST(held) {
    World w;
    w.queue->hold(Millis(3000));
    w.queue->hold(Millis(1000));                                   // the longer one counts
    const CancelToken cancel;
    w.post('A', cancel);
    w.post('B');
    w.post('C');
    w.post('D');
    CHECK_EQ(w.after(2850), "");
    cancel.cancel();
    CHECK_EQ(w.after(100), "a");                                    // hears of it meanwhile
    CHECK_EQ(w.after(100), "BC");
    w.queue->hold(Millis(5000));                                   // also those that wait already
    CHECK_EQ(w.after(4900), "");
    CHECK_EQ(w.after(120), "D");
}
