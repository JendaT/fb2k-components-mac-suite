// The scenarios of AuthScenarios.h on AuthFlow, and what they can't show: threads that really run at once.
#include "tidal/AuthFlow.h"
#include "AuthScenarios.h"
#include "common/tests/Check.h"
#include <thread>

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::signin;

namespace {

struct Secrets final : SecretStore {
    explicit Secrets(Rig &r) : rig(r) {}
    Result<std::string> load(const std::string &name) override {
        if (rig.isLocked) return Error{ErrorKind::Denied, kRefusedCode, "locked"};
        const auto it = rig.secrets.find(name);
        if (it == rig.secrets.end()) return Error{ErrorKind::NotFound, 0, name};
        return it->second;
    }
    Status save(const std::string &name, const std::string &secret) override {
        if (const auto code = rig.save(name, secret)) return Error{ErrorKind::Denied, *code, std::to_string(*code)};
        return std::monostate{};
    }
    Status erase(const std::string &name) override {
        rig.erase(name);
        return std::monostate{};
    }
    Rig &rig;
};

struct Details final : DetailStore {
    explicit Details(Rig &r) : rig(r) {}
    template <class T> std::optional<T> get(const std::string &key) {
        const auto it = rig.details.find(key.substr(std::string(kDetailPrefix).size()));
        const T *found = it == rig.details.end() ? nullptr : std::get_if<T>(&it->second);
        return found ? std::optional(*found) : std::nullopt;
    }
    std::optional<std::string> getString(const std::string &key) override { return get<std::string>(key); }
    void setString(const std::string &key, const std::string &value) override { rig.setDetail(key, value); }
    std::optional<WallTime> getTime(const std::string &key) override { return get<WallTime>(key); }
    void setTime(const std::string &key, WallTime value) override { rig.setDetail(key, value); }
    void erase(const std::string &key) override { rig.eraseDetail(key); }
    Rig &rig;
};

/// The rig's executor; writes down the timers.
struct Timers final : Executor {
    explicit Timers(Rig &r) : rig(r) {}
    bool onMain() const override { return rig.executor->onMain(); }
    void postMain(Task t) override { rig.executor->postMain(std::move(t)); }
    void post(Priority p, Task t) override { rig.executor->post(p, std::move(t)); }
    std::shared_ptr<Lane> makeLane(std::string name, Priority p, int width) override { return rig.executor->makeLane(std::move(name), p, width); }
    TimerToken after(Millis delay, Task t, WhileTracking w) override {
        CHECK(onMain() && w == WhileTracking::Wait);
        rig.timerSet(std::chrono::duration<double>(delay).count(), false);
        return rig.executor->after(delay, std::move(t), w);
    }
    TimerToken every(Millis interval, Millis tolerance, Task t, WhileTracking w) override {
        CHECK(onMain() && w == WhileTracking::Wait);
        rig.timerSet(std::chrono::duration<double>(interval).count(), true);
        return rig.executor->every(interval, tolerance, std::move(t), w);
    }
    TimerToken atWall(WallTime when, Task t) override { return rig.executor->atWall(when, std::move(t)); }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override { rig.executor->parallelFor(n, body); }
    Rig &rig;
};

Rig *g_rig = nullptr;

class CoreRig final : public Rig {
public:
    CoreRig() {
        g_rig = this;
        setLogBackend([](LogLevel level, const char *line) { g_rig->logged(level, line); });
        debugLoggingCacheRef() = true;
    }
    ~CoreRig() override {
        flow_ = nullptr;
        setLogBackend(nullptr);
    }

    void restart() override {
        flow_ = nullptr;
        newClient();
        flow_ = AuthFlow::make(*api, std::make_shared<Timers>(*this), clock, std::make_shared<Secrets>(*this), std::make_shared<Details>(*this),
                               streams_,
                               AuthHost{.openUrl = [this](const std::string &url) { return open(url); },
                                        .systemCountry = [] { return std::optional<std::string>("NZ"); },
                                        .secretPlace = "the Keychain"});
        observer_ = flow_->changed.add([this] {
            CHECK(isOnMain());
            changed();
        });
    }
    void load() override { flow_->loadStoredSession(); }
    void signIn(Answered done) override {
        flow_->start([done](const std::optional<Failure> &failure) { done(!failure, failure); });
    }
    void cancel() override { flow_->cancel(); }
    void signOut() override { flow_->signOut(); }
    bool beginBrowser() override { return flow_->beginBrowser(); }
    void finishBrowser(const std::string &pasted, std::function<void(bool, const std::optional<std::string> &)> done) override {
        flow_->finishBrowser(pasted, std::move(done));
    }
    void cancelBrowser() override { flow_->cancelBrowser(); }
    void refresh(bool force, std::function<void(bool)> done) override { flow_->refresh(force, std::move(done)); }
    void ensure(std::function<void(const std::optional<Failure> &)> done) override { flow_->ensureValidToken(std::move(done)); }

    Shown shown() override {
        const auto session = flow_->session();
        const RefreshOutcome last = flow_->lastRefresh();
        return {.state = static_cast<int>(flow_->state()),
                .session = session ? std::optional(*session) : std::nullopt,
                .userCode = flow_->userCode(),
                .link = flow_->verificationUrl(),
                .error = flow_->errorMessage(),
                .isAuthenticated = flow_->isAuthenticated(),
                .hasSession = flow_->hasSession(),
                .isPending = flow_->isBrowserPending(),
                .isExchanging = flow_->isExchanging(),
                .message = flow_->browserMessage(),
                .lastAttempt = last.attempted,
                .lastError = last.error,
                .wasTerminal = last.wasTerminal,
                .clearedStreams = streams_->currentEpoch()};
    }

    void runMain() override { executor->runAll(); }
    void pass(int seconds) override {
        for (int i = 0; i < seconds * 10; ++i) {
            executor->advance(Millis(100));
            executor->runAll();
        }
    }
    void onWorker(const std::function<void()> &body) override { std::thread(body).join(); }
    bool isOnMain() override { return executor->onMain(); }

private:
    std::shared_ptr<AuthFlow> flow_;
    ObserverList<>::Token observer_;
    const std::shared_ptr<StreamCache> streams_ = std::make_shared<StreamCache>();
};

}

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
