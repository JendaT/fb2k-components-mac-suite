#pragma once
// AuthScenarios.h on AuthFlow, with what is kept in the rig.
#include "AuthScenarios.h"
#include "tidal/AuthFlow.h"
#include <thread>

JL_COMPONENT_BEGIN(tidal)
namespace signin {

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
        if (!onMain() || w != WhileTracking::Wait) rig.note("!! another kind of timer");
        rig.timerSet(std::chrono::duration<double>(delay).count(), false);
        return rig.executor->after(delay, std::move(t), w);
    }
    TimerToken every(Millis interval, Millis tolerance, Task t, WhileTracking w) override {
        if (!onMain() || w != WhileTracking::Wait) rig.note("!! another kind of timer");
        rig.timerSet(std::chrono::duration<double>(interval).count(), true);
        return rig.executor->every(interval, tolerance, std::move(t), w);
    }
    TimerToken atWall(WallTime when, Task t) override { return rig.executor->atWall(when, std::move(t)); }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override { rig.executor->parallelFor(n, body); }
    Rig &rig;
};

inline Rig *&currentRig() {
    static Rig *r = nullptr;
    return r;
}

class CoreRig final : public Rig {
public:
    CoreRig() {
        currentRig() = this;
        setLogBackend([](LogLevel level, const char *line) { currentRig()->logged(level, line); });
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
            if (!isOnMain()) note("!! told off the main thread");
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

    const std::shared_ptr<AuthFlow> &flow() const { return flow_; }

private:
    std::shared_ptr<AuthFlow> flow_;
    ObserverList<>::Token observer_;
    const std::shared_ptr<StreamCache> streams_ = std::make_shared<StreamCache>();
};

}
JL_COMPONENT_END
