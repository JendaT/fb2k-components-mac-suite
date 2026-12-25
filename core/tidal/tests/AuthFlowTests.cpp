// The scenarios of AuthScenarios.h on AuthFlow, and what they can't show: threads that really run at once.
#include "tidal/AuthFlow.h"
#include "AuthRig.h"
#include "common/tests/Check.h"
#include <thread>

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::signin;

TEST(scenariosAsRecorded) {
    const auto recorded = readRecorded(JL_FIXTURES "/signin_flow.txt");
    CHECK_EQ(recorded.size(), scenarios().size());
    for (const Scenario &scenario : scenarios()) {
        CoreRig rig;
        Script user{rig};
        scenario.run(rig, user);
        rig.runMain();
        const auto expected = recorded.find(scenario.name);
        CHECK(expected != recorded.end());
        if (expected == recorded.end()) continue;
        const auto lines = linesOf(rig.written);
        CHECK_EQ(std::string(scenario.name) + ": " + std::to_string(lines.size()) + " lines",
                 std::string(scenario.name) + ": " + std::to_string(expected->second.size()) + " lines");
        for (std::size_t i = 0; i < std::min(lines.size(), expected->second.size()); ++i) {
            CHECK_EQ(std::string(scenario.name) + ": " + lines[i], std::string(scenario.name) + ": " + expected->second[i]);
        }
    }
}

namespace {

/// The main thread is the one that made it; the others may run at the same time. No timers.
struct RealThreads final : Executor {
    bool onMain() const override { return std::this_thread::get_id() == thread; }
    void postMain(Task t) override {
        const std::lock_guard lock(mutex);
        tasks.push_back(std::move(t));
    }
    void post(Priority, Task t) override { postMain(std::move(t)); }
    std::shared_ptr<Lane> makeLane(std::string name, Priority p, int width) override { return lanes.makeLane(std::move(name), p, width); }
    TimerToken after(Millis, Task, WhileTracking) override { return {}; }
    TimerToken every(Millis, Millis, Task, WhileTracking) override { return {}; }
    TimerToken atWall(WallTime, Task) override { return {}; }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override { for (std::size_t i = 0; i < n; ++i) body(i); }

    void runMain() {
        for (;;) {
            Task next;
            {
                const std::lock_guard lock(mutex);
                if (tasks.empty()) return;
                next = std::move(tasks.front());
                tasks.pop_front();
            }
            next();
        }
    }

    const std::thread::id thread = std::this_thread::get_id();
    std::mutex mutex;
    std::deque<Task> tasks;
    ManualExecutor lanes;
};

struct LockedDetails final : DetailStore {
    std::optional<std::string> getString(const std::string &) override { return std::nullopt; }
    void setString(const std::string &, const std::string &) override {}
    std::optional<WallTime> getTime(const std::string &) override { return std::nullopt; }
    void setTime(const std::string &, WallTime) override {}
    void erase(const std::string &) override {}
};

}

// Requests ask for tokens and TIDAL answers on other threads while the user signs in and out on the main one.
TEST(everyoneIsAnsweredOnceWhileTheUserSignsInAndOut) {
    setLogBackend([](LogLevel, const char *) {});
    const auto executor = std::make_shared<RealThreads>();
    const auto http = std::make_shared<FakeHttp>();
    const auto clock = std::make_shared<ManualClock>();
    const auto secrets = std::make_shared<MemorySecrets>();
    http->setAnswer([](const HttpRequest &) { return FakeHttp::text(200, tokens("1", kAda)); });
    ApiClient api(ApiServices{.http = http,
                              .executor = executor,
                              .clock = clock,
                              .limiter = std::make_shared<RateLimiter>(),
                              .gates = std::make_shared<ApiGates>()});
    const auto flow = AuthFlow::make(api, executor, clock, secrets, std::make_shared<LockedDetails>(), std::make_shared<StreamCache>(),
                                     AuthHost{.openUrl = [](const std::string &) { return true; },
                                              .systemCountry = [] { return std::optional<std::string>("NZ"); },
                                              .secretPlace = "the Keychain"});
    constexpr int kThreads = 3, kRequests = 200;
    std::vector<std::atomic<int>> answers(kThreads * kRequests);
    std::atomic<int> working = kThreads;
    std::atomic<bool> isOver = false;
    std::vector<std::thread> threads;
    for (int n = 0; n < kThreads; ++n) {
        threads.emplace_back([&, n] {
            for (int i = 0; i < kRequests; ++i) {
                auto &answered = answers[static_cast<std::size_t>(n * kRequests + i)];
                if (i % 2) flow->refresh(true, [&answered](bool) { ++answered; });
                else flow->ensureValidToken([&answered](const std::optional<Failure> &) { ++answered; });
                (void)(flow->state() == AuthState::Authenticated && flow->isAuthenticated() && flow->lastRefresh().error);
            }
            --working;
        });
    }
    threads.emplace_back([&] {
        while (!isOver || http->deliver()) {
            http->deliver();
            std::this_thread::yield();
        }
    });
    for (int round = 0; working > 0 || round < 20; ++round) {
        CHECK(secrets->save("access_token", "a0"));
        CHECK(secrets->save("refresh_token", "r0"));
        flow->loadStoredSession();
        executor->runMain();
        if (flow->beginBrowser()) flow->finishBrowser(kPasted, nullptr);
        std::this_thread::yield();
        executor->runMain();
        flow->signOut();
    }
    isOver = true;
    for (std::thread &t : threads) t.join();
    executor->runMain();
    flow->signOut();
    executor->runMain();
    CHECK(!flow->session());
    CHECK(flow->state() == AuthState::Idle);
    int wrong = 0;
    for (const auto &n : answers) wrong += n != 1;
    CHECK_EQ(wrong, 0);
}

namespace {

/// A program with an expired session that it is renewing, on the test's thread.
struct Renewing {
    Renewing() {
        setLogBackend([](LogLevel, const char *) {});
        http->setAnswer([](const HttpRequest &) {
            return FakeHttp::text(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
        });
        CHECK(secrets->save("access_token", "a0"));
        CHECK(secrets->save("refresh_token", "r0"));
        flow = AuthFlow::make(api, executor, clock, secrets, std::make_shared<LockedDetails>(), std::make_shared<StreamCache>(),
                              AuthHost{.openUrl = [](const std::string &) { return true; },
                                       .systemCountry = [] { return std::optional<std::string>("NZ"); },
                                       .secretPlace = "the Keychain"});
        flow->loadStoredSession();
        CHECK_EQ(http->waiting(), std::size_t{1});
    }
    std::string storedToken() const { return readRefreshSecret(secrets->load("refresh_token").value())->token; }

    const std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    const std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    const std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    const std::shared_ptr<MemorySecrets> secrets = std::make_shared<MemorySecrets>();
    const ApiClient api{ApiServices{.http = http,
                                    .executor = executor,
                                    .clock = clock,
                                    .limiter = std::make_shared<RateLimiter>(),
                                    .gates = std::make_shared<ApiGates>()}};
    std::shared_ptr<AuthFlow> flow;
};

}

TEST(letGoOfWhileRenewingItStoresTheNewTokenAndEnds) {
    Renewing program;
    const std::weak_ptr<AuthFlow> flow = std::exchange(program.flow, nullptr);
    program.executor->runAll();
    CHECK(!flow.expired());
    program.http->deliverAll();
    program.executor->runAll();
    CHECK(flow.expired());
    CHECK_EQ(program.storedToken(), "r1");
}

TEST(afterTheClientClosedItEndsWithTheLastAnswerAndStoresNothing) {
    Renewing program;
    program.api.close();
    const std::weak_ptr<AuthFlow> flow = std::exchange(program.flow, nullptr);
    program.executor->runAll();
    CHECK(!flow.expired());
    program.http->deliverAll();
    program.executor->runAll();
    CHECK(flow.expired());
    CHECK_EQ(program.storedToken(), "r0");
}

// With nothing left to post, the answer is the last to hold it.
TEST(afterASignOutItEndsOnTheThreadOfTheAnswer) {
    Renewing program;
    program.flow->signOut();
    program.executor->runAll();
    const std::weak_ptr<AuthFlow> flow = std::exchange(program.flow, nullptr);
    CHECK(!flow.expired());
    std::thread([&] { program.http->deliverAll(); }).join();
    CHECK(flow.expired());
}
