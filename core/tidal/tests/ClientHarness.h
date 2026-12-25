#pragma once
// An ApiClient on stand-ins for the network, the clock and the threads.
#include "common/tests/Fakes.h"
#include "tidal/ApiClient.h"

JL_COMPONENT_BEGIN(tidal)

inline Session testSession(std::string token, std::optional<std::string> user, std::optional<std::string> country, WallTime expiry) {
    Session s;
    s.accessToken = std::move(token);
    s.refreshToken = "refresh";
    s.expiry = expiry;
    s.userId = std::move(user);
    s.countryCode = std::move(country);
    return s;
}

struct ClientHarness {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    std::shared_ptr<ApiGates> gates = std::make_shared<ApiGates>();
    ApiClient api{ApiServices{.http = http,
                              .executor = executor,
                              .clock = std::shared_ptr<Clock>(executor, &executor->clock()),
                              .limiter = std::make_shared<RateLimiter>(),
                              .gates = gates}};

    ClientHarness() { api.setSession(testSession("test-access", "1", "US", inSeconds(3600))); }

    WallTime inSeconds(double seconds) { return expiryAfter(seconds, executor->clock().wall()); }

    /// Everything that needs no answer and no time.
    void settle() { executor->runAll(); }
    /// The same with every answer.
    void answerAll() {
        do settle();
        while (http->deliver());
    }
    void pass(int milliseconds) {
        executor->advance(Millis(milliseconds));
        settle();
    }
    /// Until `done`, retries and their waits included.
    void runUntil(const std::function<bool()> &done) {
        for (int i = 0; i < 400; ++i) {
            answerAll();
            if (done()) return;
            executor->advance(Millis(100));
        }
    }
};

JL_COMPONENT_END
