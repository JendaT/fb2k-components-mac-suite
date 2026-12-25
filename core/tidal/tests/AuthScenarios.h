#pragma once
// What the sign-in does as a whole: from the user, TIDAL's answers and the clock on one side to the browser, the log,
// the observers and what is kept on the other. Each scenario writes down what it sees; fixtures/signin_flow.txt holds what
// each did when it was recorded, once, on the Mac, and is never changed to make a test pass.
//
// The Mac component's Tests/AuthServiceTests.mm runs the same scenarios on its own service.
#include "ClientHarness.h"
#include "common/Numbers.h"
#include "tidal/TidalLog.h"
#include <fstream>
#include <set>

JL_COMPONENT_BEGIN(tidal)
namespace signin {

inline constexpr const char *kAccess = "access_token";
inline constexpr const char *kRefresh = "refresh_token";
inline constexpr const char *kDetailPrefix = "com.foobar2000.tidal.";
inline constexpr int kRefusedCode = -25308;

/// In the order of the states' numbers.
inline constexpr const char *kStates[] = {"idle", "requesting", "waiting", "exchanging", "signed in", "cancelled", "error"};

struct Shown {
    int state = 0;
    std::optional<Session> session;
    std::optional<std::string> userCode, link, error;
    bool isAuthenticated = false, hasSession = false;
    bool isPending = false, isExchanging = false;
    std::optional<std::string> message;
    std::optional<WallTime> lastAttempt;
    std::optional<std::string> lastError;
    bool wasTerminal = false;
    std::uint64_t clearedStreams = 0;  // since the program started
};

/// The service with all around it. What is kept outlives restart().
class Rig {
public:
    using Answered = std::function<void(bool succeeded, const std::optional<Failure> &failure)>;

    virtual ~Rig() = default;

    // MARK: The service
    /// Ends the program, unless there was none, and starts it; loads nothing.
    virtual void restart() = 0;
    virtual void load() = 0;
    virtual void signIn(Answered done) = 0;
    virtual void cancel() = 0;
    virtual void signOut() = 0;
    virtual bool beginBrowser() = 0;
    virtual void finishBrowser(const std::string &pasted, std::function<void(bool, const std::optional<std::string> &)> done) = 0;
    virtual void cancelBrowser() = 0;
    virtual void refresh(bool force, std::function<void(bool)> done) = 0;
    virtual void ensure(std::function<void(const std::optional<Failure> &)> done) = 0;
    virtual Shown shown() = 0;

    // MARK: Threads and time
    /// What waits for the main thread, and what that posts there. Also runs what the client has put on its executor.
    virtual void runMain() = 0;
    virtual void pass(int seconds) = 0;
    virtual void onWorker(const std::function<void()> &body) = 0;
    virtual bool isOnMain() = 0;

    // MARK: What is kept. The platform's stand-ins come here.
    std::map<std::string, std::string> secrets;
    std::map<std::string, std::variant<std::string, WallTime>> details;  // without the prefix
    std::set<std::string> refused;    // secrets that can't be saved
    bool isLocked = false;            // secrets can't be read
    std::map<std::string, std::function<void()>> beforeSaving;  // each once
    bool canOpen = true;

    void runBeforeSaving(const std::string &name) {
        if (auto hook = beforeSaving.extract(name)) hook.mapped()();
    }
    std::optional<int> save(const std::string &name, const std::string &secret) {
        runBeforeSaving(name);
        if (refused.contains(name)) return kRefusedCode;
        secrets[name] = secret;
        note("keep " + name + " = " + secret);
        return std::nullopt;
    }
    void erase(const std::string &name) {
        secrets.erase(name);
        note("drop " + name);
    }
    void setDetail(const std::string &key, std::variant<std::string, WallTime> value) {
        note("detail " + shortKey(key) + " = " + shownDetail(value));
        details[shortKey(key)] = std::move(value);
    }
    void eraseDetail(const std::string &key) {
        details.erase(shortKey(key));
        note("drop detail " + shortKey(key));
    }
    bool open(const std::string &url) {
        // The challenge and the unique key are random.
        note("open " + (url.starts_with("https://login.tidal.com/") ? url.substr(0, url.find('?')) : url) + (canOpen ? "" : ": failed"));
        return canOpen;
    }
    void timerSet(double seconds, bool repeats) { note(std::string("timer ") + (repeats ? "every " : "in ") + num::fixed(seconds, 3) + " s"); }
    void changed() { note(std::string("changed: ") + kStates[shown().state]); }

    void logged(LogLevel level, std::string line) {
        line = line.substr(std::string("[Tidal] ").size());
        // How a secret that can't be saved is worded is the platform's.
        if (line.starts_with("AuthService: ") && line.find(" not stored (") != std::string::npos) {
            const std::string name = line.find(kRefresh) != std::string::npos ? kRefresh : kAccess;
            const bool hasCode = line.find(std::to_string(kRefusedCode)) != std::string::npos;
            line = "Keychain: " + name + " not saved" + (hasCode ? "" : ", for an unknown reason");
        }
        note(std::string(level == LogLevel::Error ? "log E " : level == LogLevel::Info ? "log I " : "log D ") + line);
    }

    // MARK: Writing down
    std::string written;
    void note(const std::string &line) { written += "  " + line + "\n"; }
    void step(const std::string &what) { written += "> " + what + "\n"; }
    std::string time(WallTime t) const {
        const double seconds = unixSeconds(t) - unixSeconds(start_);
        return seconds < -1e9 ? "long ago" : (seconds < 0 ? "" : "+") + num::fixed(seconds, 3);
    }
    /// What is there to see, but only what differs from the last look.
    void look() {
        const Shown s = shown();
        const auto one = [](const std::optional<std::string> &v) { return v ? "\"" + *v + "\"" : std::string("-"); };
        const auto held = [&](const Session &v) {
            return v.accessToken + " " + v.refreshToken + " " + (v.clientKind == ClientKind::Pkce ? "pkce" : "device") + " until " + time(v.expiry) +
                   " user " + one(v.userId) + " " + one(v.username) + " " + one(v.email) + " " + one(v.countryCode);
        };
        const auto client = api->session();
        std::string kept;
        for (const auto &[name, secret] : secrets) kept += " " + name + "=" + secret;
        for (const auto &[key, value] : details) kept += " " + key + "=" + shownDetail(value);

        step(std::string("look: ") + kStates[s.state]);
        std::vector<std::string> lines = {
            "session " + (s.session ? held(*s.session) : "-"),
            "client's session " + std::string(!client ? "-" : s.session && held(*client) == held(*s.session) ? "the same" : held(*client)),
            std::string("authenticated ") + (s.isAuthenticated ? "yes" : "no") + ", has session " + (s.hasSession ? "yes" : "no"),
            "code " + one(s.userCode) + ", link " + one(s.link) + ", error " + one(s.error),
            std::string("browser ") + (s.isPending ? "pending" : "-") + (s.isExchanging ? ", exchanging" : "") + ", message " + one(s.message),
            "last refresh " + (s.lastAttempt ? time(*s.lastAttempt) : "-") + ", error " + one(s.lastError) + (s.wasTerminal ? ", for good" : ""),
            "streams cleared " + std::to_string(s.clearedStreams),
            "open requests " + std::to_string(http->waiting()),
            "kept" + (kept.empty() ? " -" : kept)};
        for (std::size_t i = 0; i < lines.size(); ++i) if (lines[i] != looked_[i]) note(lines[i]);
        looked_ = std::move(lines);
    }

    // MARK: TIDAL
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<FakeHttp> http;
    std::optional<ApiClient> api;

    /// Answers the request that waits longest, or the nth, on a worker thread.
    void answer(int status, const std::string &body, std::size_t n = 0) {
        onWorker([&] { deliver(status, body, n); });
        runMain();
    }
    /// The same without the main thread getting its turn after it.
    void answerOnly(int status, const std::string &body) {
        onWorker([&] { deliver(status, body, 0); });
    }
    void deliver(int status, const std::string &body, std::size_t n = 0) {
        respond(FakeHttp::text(status, body), "answer " + std::to_string(status) + " " + body, n);
    }
    void breakOff() {
        onWorker([&] { respond(Error{ErrorKind::Unreachable, -1009, "https://auth.tidal.com/: offline"}, "no connection", 0); });
        runMain();
    }

protected:
    void newClient() {
        http = std::make_shared<FakeHttp>();
        answered_.clear();
        api.emplace(ApiServices{.http = http,
                                .executor = executor,
                                .clock = clock,
                                .limiter = std::make_shared<RateLimiter>(),
                                .gates = std::make_shared<ApiGates>()});
    }

private:
    static std::string shortKey(const std::string &key) {
        const std::string prefix = kDetailPrefix;
        return key.starts_with(prefix) ? key.substr(prefix.size()) : "?" + key;
    }
    std::string shownDetail(const std::variant<std::string, WallTime> &value) const {
        const auto *t = std::get_if<WallTime>(&value);
        return t ? time(*t) : std::get<std::string>(value);
    }
    void respond(Result<HttpResponse> response, const std::string &what, std::size_t n) {
        const auto requests = http->requests();
        // The places in requests() of those that wait.
        std::vector<std::size_t> open;
        for (std::size_t i = 0; i < requests.size(); ++i) if (!answered_.contains(i)) open.push_back(i);
        if (n >= open.size()) return step(what + ": nothing was asked");
        answered_.insert(open[n]);
        step(what);
        note("to " + shownRequest(requests[open[n]]));
        http->setAnswer([response = std::move(response)](const HttpRequest &) { return response; });
        http->deliver(n);
    }
    static std::string shownRequest(const HttpRequest &r) {
        std::string out = r.method + " " + r.url;
        for (const auto &[name, value] : r.headers) if (name == "Authorization") out += " " + value;
        const std::string form(r.body.begin(), r.body.end());
        for (std::size_t at = 0; at < form.size();) {
            const std::size_t end = std::min(form.find('&', at), form.size());
            const std::string field = form.substr(at, end - at), name = field.substr(0, field.find('='));
            // Random, or told apart by the client.
            const bool isOurs = name == "client_secret" || name == "code_verifier" || name == "client_unique_key" || name == "scope";
            if (name == "client_id") out += field.substr(name.size() + 1) == kPkceClientId ? " client=pkce" : " client=device";
            else out += " " + (isOurs ? name : field);
            at = end + 1;
        }
        return out;
    }

    const WallTime start_ = clock->wall();
    std::set<std::size_t> answered_;
    std::vector<std::string> looked_ = {"session -", "client's session -", "authenticated no, has session no", "code -, link -, error -",
                                        "browser -, message -", "last refresh -, error -", "streams cleared 0", "open requests 0", "kept -"};
};

// MARK: - TIDAL's answers

inline std::string codeAnswer(const std::string &n, int interval = 2, int expiresIn = 300) {
    return R"({"deviceCode":"device-)" + n + R"(","userCode":"CODE)" + n + R"(","verificationUri":"link.tidal.com","verificationUriComplete":"link.tidal.com/CODE)" +
           n + R"(","expiresIn":)" + std::to_string(expiresIn) + R"(,"interval":)" + std::to_string(interval) + "}";
}
/// Tokens a<n> and r<n>.
inline std::string tokens(const std::string &n, const std::string &user, int expiresIn = 3600) {
    return R"({"access_token":"a)" + n + R"(","refresh_token":"r)" + n + R"(","expires_in":)" + std::to_string(expiresIn) + (user.empty() ? "" : R"(,"user":)" + user) + "}";
}
inline const std::string kAda = R"({"userId":1,"username":"ada","email":"ada@example.com","countryCode":"CZ"})";
inline const std::string kBob = R"({"userId":2,"countryCode":"SK"})";
inline const std::string kPending = R"({"error":"authorization_pending"})";
inline const std::string kRejected = R"({"error":"invalid_grant","error_description":"revoked"})";
inline const std::string kPasted = "https://tidal.com/android/login/auth?code=browser-code&state=na";

// MARK: - What a user does

struct Script {
    Rig &rig;

    void signIn() {
        rig.step("sign in with a code");
        rig.signIn([this](bool succeeded, const std::optional<Failure> &failure) {
            rig.note(std::string("sign-in ended: ") + (succeeded ? "yes" : "no") + said(failure) + thread());
        });
        rig.runMain();
    }
    void cancel() { rig.step("cancel"); rig.cancel(); rig.runMain(); }
    void signOut() { rig.step("sign out"); rig.signOut(); rig.runMain(); }
    void begin() {
        rig.step("sign in with the browser");
        rig.note(rig.beginBrowser() ? "begun" : "not begun");
        rig.runMain();
    }
    void finish(const std::string &pasted = kPasted) {
        rig.step("finish with " + pasted);
        rig.finishBrowser(pasted, finished());
        rig.runMain();
    }
    void cancelBrowser() { rig.step("cancel the browser sign-in"); rig.cancelBrowser(); rig.runMain(); }
    void refresh(const std::string &who, bool force = true) {
        rig.step(std::string("refresh") + (force ? "" : " if needed") + ", for " + who);
        rig.refresh(force, refreshed(who));
        rig.runMain();
    }
    void ensure() {
        rig.step("a request needs a token");
        rig.ensure([this](const std::optional<Failure> &failure) {
            rig.note(std::string("token: ") + (failure ? "no" : "yes") + said(failure) + thread());
        });
        rig.runMain();
    }
    void pass(int seconds) { rig.step(std::to_string(seconds) + " s pass"); rig.pass(seconds); }
    void start() {
        rig.step("start");
        rig.restart();
        rig.load();
        rig.runMain();
    }
    /// A start with a session of the browser's kind that was kept, for an hour from now.
    void startSignedIn(const char *kind = "pkce", int seconds = 3600) {
        keep(kind, seconds);
        start();
    }
    void keep(const char *kind, int seconds) {
        rig.secrets = {{kAccess, "a0"}, {kRefresh, std::string(R"({"kind":")") + kind + R"(","rt":"r0"})"}};
        rig.details = {{"token_expiry", rig.clock->wall() + std::chrono::seconds(seconds)}, {"user_id", "1"}, {"username", "ada"},
                       {"email", "ada@example.com"}, {"country_code", "CZ"}};
    }
    std::function<void(bool)> refreshed(const std::string &who) {
        return [this, who](bool succeeded) { rig.note("refreshed for " + who + ": " + (succeeded ? "yes" : "no") + thread()); };
    }
    std::function<void(bool, const std::optional<std::string> &)> finished() {
        return [this](bool succeeded, const std::optional<std::string> &message) {
            rig.note(std::string("browser sign-in ended: ") + (succeeded ? "yes" : "no") + (message ? ", " + *message : "") + thread());
        };
    }
    std::string thread() { return rig.isOnMain() ? " [main]" : " [worker]"; }
    static std::string said(const std::optional<Failure> &failure) {
        if (!failure) return "";
        return ", " + std::to_string(failure->code ? static_cast<int>(*failure->code) : -1) + " " + failure->message;
    }
};

struct Scenario { const char *name; void (*run)(Rig &rig, Script &user); };

inline const std::vector<Scenario> &scenarios() {
    static const std::vector<Scenario> all = {
        {"device code: approved, renewed in time",
         [](Rig &rig, Script &user) {
             user.start();
             rig.look();
             user.signIn();
             rig.look();
             rig.answer(200, codeAnswer("A"));
             rig.look();
             user.pass(4);
             user.pass(1);
             rig.answer(400, kPending);
             user.pass(5);
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.pass(3299);
             user.pass(1);
             rig.answer(200, R"({"access_token":"a2","refresh_token":"r2","expires_in":3600})");
             rig.look();
             user.pass(3300);
             rig.answer(200, R"({"access_token":"a3","expires_in":3600})");
             rig.look();
             user.start();
             rig.look();
         }},
        {"device code: answers while waiting",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, R"({"deviceCode":"device-A","userCode":"CODEA","verificationUri":"https://link.tidal.com","expiresIn":300,"interval":10})");
             rig.look();
             user.pass(10);
             user.pass(10);
             rig.answer(500, "");
             user.pass(10);
             rig.breakOff();
             user.pass(10);
             rig.answer(200, "no tokens");
             rig.look();
             user.pass(10);
             rig.answer(400, R"({"error":"access_denied"})");
             rig.look();
             user.pass(400);
         }},
        {"device code: expired at TIDAL",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             rig.answer(400, R"({"error":"expired_token"})");
             rig.look();
         }},
        {"device code: time runs out",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A", 5, 12));
             user.pass(5);
             user.pass(7);
             rig.look();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.pass(60);
         }},
        {"device code: no code",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(500, "");
             rig.look();
             user.signIn();
             rig.breakOff();
             user.signIn();
             rig.answer(200, "[]");
             user.signIn();
             rig.answer(200, R"({"deviceCode":"device-A"})");
             rig.look();
         }},
        {"device code: cancelled while waiting",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             user.cancel();
             rig.look();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.pass(400);
             user.cancel();
         }},
        {"device code: cancelled before the code came",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             user.cancel();
             rig.answer(200, codeAnswer("A"));
             rig.look();
             user.pass(5);
             rig.answer(200, tokens("1", kAda));
             rig.look();
         }},
        {"device code: cancelled before a failure came",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             user.cancel();
             rig.answer(500, "");
             rig.look();
         }},
        {"device code: cancelled between the tokens and the main thread",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             rig.answerOnly(200, tokens("1", kAda));
             user.cancel();
             rig.look();
         }},
        {"device code: started twice",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             rig.look();
             user.pass(3);
             rig.answer(200, codeAnswer("B"));
             rig.look();
             user.pass(2);
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.pass(20);
             user.pass(275);
             rig.look();
             user.ensure();
             user.pass(5);
             rig.look();
         }},
        {"device code: started twice, no code for the first",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             user.signIn();
             rig.answer(500, "");
             rig.look();
             rig.answer(200, codeAnswer("B"));
             rig.look();
             user.pass(5);
             rig.answer(200, tokens("1", kAda));
             rig.look();
         }},
        {"device code: the refresh at the start ends while the code waits",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", -100);
             user.signIn();
             rig.answer(200, codeAnswer("A", 5, 12), 1);
             rig.look();
             user.pass(5);
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             rig.answer(200, tokens("9", kBob));
             rig.look();
             user.pass(7);
             rig.look();
             user.ensure();
         }},
        {"device code: the refresh at the start is rejected while the code waits",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", -100);
             user.signIn();
             rig.answer(200, codeAnswer("A"), 1);
             user.pass(5);
             rig.answer(400, kRejected);
             rig.look();
             rig.answer(200, tokens("9", kBob));
             rig.look();
             user.start();
             rig.look();
         }},
        {"device code: started while signed in",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.signIn();
             rig.look();
             user.cancel();
             rig.look();
             user.ensure();
             // The cancelled attempt's request is still open.
             user.signIn();
             rig.answer(200, codeAnswer("B"), 1);
             user.pass(5);
             rig.answer(200, tokens("B", kBob), 1);
             rig.look();
         }},
        {"device code: the refresh token can't be saved",
         [](Rig &rig, Script &user) {
             user.start();
             rig.refused = {kRefresh};
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.pass(400);
         }},
        {"device code: an empty refresh token",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             rig.answer(200, R"({"access_token":"a1","refresh_token":"","expires_in":3600})");
             rig.look();
         }},
        {"device code: the access token can't be saved",
         [](Rig &rig, Script &user) {
             user.start();
             rig.refused = {kAccess};
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             rig.answer(200, tokens("1", kAda));
             rig.look();
             rig.refused.clear();
             user.start();
             rig.look();
         }},
        {"start: a good session",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             rig.look();
             user.refresh("nobody", false);
             user.ensure();
         }},
        {"start: a plain token from before the browser sign-in",
         [](Rig &rig, Script &user) {
             user.keep("device", 3600);
             rig.secrets[kRefresh] = "plain.old-token";
             user.start();
             rig.look();
             user.refresh("one");
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             rig.look();
         }},
        {"start: expires in a moment",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", 299);
             rig.look();
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":100})");
             rig.look();
             user.pass(60);
             rig.look();
         }},
        {"start: expired, no network, then a retry",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", -100);
             rig.look();
             rig.breakOff();
             rig.look();
             user.pass(299);
             user.pass(1);
             rig.answer(503, "");
             rig.look();
             user.pass(300);
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             rig.look();
         }},
        {"start: expired and rejected",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", -100);
             rig.answer(400, kRejected);
             rig.look();
             user.pass(1000);
             user.start();
             rig.look();
         }},
        {"start: no expiry kept",
         [](Rig &rig, Script &user) {
             user.keep("pkce", 3600);
             rig.details.erase("token_expiry");
             user.start();
             rig.look();
         }},
        {"start: no country kept",
         [](Rig &rig, Script &user) {
             user.keep("pkce", 3600);
             rig.details.erase("country_code");
             rig.details.erase("email");
             user.start();
             rig.look();
         }},
        {"start: one token of the two",
         [](Rig &rig, Script &user) {
             user.keep("pkce", 3600);
             rig.secrets.erase(kAccess);
             user.start();
             rig.look();
             user.keep("pkce", 3600);
             rig.secrets.erase(kRefresh);
             user.start();
             rig.look();
             user.keep("pkce", 3600);
             rig.secrets[kRefresh] = R"({"kind":"pkce"})";
             user.start();
             rig.look();
         }},
        {"start: the secrets can't be read",
         [](Rig &rig, Script &user) {
             rig.isLocked = true;
             user.startSignedIn();
             rig.look();
             user.ensure();
             rig.isLocked = false;
             user.start();
             rig.look();
         }},
        {"refresh: many ask, one is sent",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             user.refresh("two");
             user.refresh("three", false);
             rig.look();
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             user.refresh("four", false);
         }},
        {"refresh: asked for on a worker, answered without the main thread",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             rig.step("refresh, for a worker");
             rig.onWorker([&] { rig.refresh(true, user.refreshed("the worker")); });
             rig.answerOnly(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             rig.runMain();
             rig.look();
         }},
        {"refresh: fails, then is rejected",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             rig.answer(429, "");
             rig.look();
             user.refresh("two");
             rig.breakOff();
             user.refresh("three");
             rig.answer(200, "{}");
             user.refresh("four");
             rig.answer(400, R"({"error":"something_new"})");
             user.refresh("five");
             rig.answer(401, kRejected);
             rig.look();
             user.ensure();
             user.refresh("six");
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             rig.look();
         }},
        {"refresh: the other client",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.refresh("one");
             rig.answer(401, R"({"error":"invalid_client"})");
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             rig.look();
             user.refresh("two");
             rig.answer(400, R"({"error":"unauthorized_client"})");
             rig.answer(400, R"({"error":"invalid_client"})");
             rig.look();
         }},
        {"refresh: rejected by the timer",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.pass(3300);
             rig.answer(400, kRejected);
             rig.look();
             user.pass(1000);
         }},
        {"refresh: new tokens that can't be saved",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             rig.refused = {kRefresh};
             user.refresh("one");
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             rig.refused = {kAccess};
             user.refresh("two");
             rig.answer(200, R"({"access_token":"a2","refresh_token":"r2","expires_in":3600})");
             rig.look();
             rig.refused.clear();
             user.start();
             rig.look();
         }},
        {"refresh: nobody is signed in",
         [](Rig &, Script &user) {
             user.start();
             user.refresh("one");
             user.refresh("two", false);
             user.ensure();
         }},
        {"token: expired, renewed for a request",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", 3600);
             rig.step("asleep for 4000 s");
             rig.clock->sleep(std::chrono::seconds(4000));
             rig.look();
             user.ensure();
             user.ensure();
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             rig.look();
             user.ensure();
         }},
        {"token: expired, not renewed",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", 3600);
             rig.clock->sleep(std::chrono::seconds(4000));
             user.ensure();
             rig.answer(503, "");
             rig.look();
         }},
        {"client: a refused request asks for new tokens",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             rig.step("a request");
             (void)rig.api->trackMetadata("7", [&rig](const Json *json, const std::optional<Failure> &failure) {
                 rig.note(std::string("request ended: ") + (json ? "yes" : "no") + Script::said(failure));
             });
             rig.runMain();
             rig.answer(401, "{}");
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             rig.answer(200, R"({"id":7})");
             rig.look();
         }},
        {"sign out: everything goes",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.signOut();
             rig.look();
             user.pass(4000);
             user.signOut();
             user.start();
             rig.look();
         }},
        {"sign out: during a refresh",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             user.refresh("two");
             user.signOut();
             rig.look();
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             user.start();
             rig.look();
         }},
        {"sign out: between the refresh's answer and the main thread",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             rig.answerOnly(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             user.signOut();
             rig.look();
             user.pass(3300);
             rig.look();
         }},
        {"sign out: while the refreshed tokens are being saved",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             rig.beforeSaving[kRefresh] = [&rig] { rig.note("-- signs out"); rig.signOut(); rig.note("-- goes on saving"); };
             rig.step("on the main thread");
             rig.deliver(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.runMain();
             rig.look();
             user.start();
             rig.look();
         }},
        {"sign out: between the two tokens being saved",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             rig.beforeSaving[kAccess] = [&rig] { rig.note("-- signs out"); rig.signOut(); rig.note("-- goes on saving"); };
             rig.step("on the main thread");
             rig.deliver(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.runMain();
             rig.look();
             user.start();
             rig.look();
         }},
        {"sign out: during the timer's refresh",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.pass(3300);
             user.signOut();
             rig.look();
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             user.pass(300);
             user.pass(300);
             rig.look();
         }},
        {"sign out: during the refresh at the start",
         [](Rig &rig, Script &user) {
             user.startSignedIn("pkce", -100);
             user.signOut();
             rig.look();
             rig.answer(200, R"({"access_token":"a1","expires_in":3600})");
             user.pass(300);
             rig.look();
         }},
        {"sign out: with sign-ins on the way",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             user.signOut();
             rig.look();
             rig.answer(200, tokens("1", kAda));
             user.begin();
             user.finish();
             user.signOut();
             rig.look();
             rig.answer(200, tokens("2", kAda));
             rig.look();
             user.pass(400);
         }},
        {"browser: signed in",
         [](Rig &rig, Script &user) {
             user.start();
             user.begin();
             rig.look();
             user.finish();
             rig.look();
             user.finish();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.finish();
         }},
        {"browser: the account from a second request",
         [](Rig &rig, Script &user) {
             user.start();
             user.begin();
             user.finish();
             rig.answer(200, tokens("1", ""));
             rig.answer(200, R"({"userId":1,"countryCode":"CZ"})");
             rig.look();
             user.signOut();
             user.begin();
             user.finish();
             rig.answer(200, tokens("1", ""));
             rig.answer(500, "");
             rig.look();
         }},
        {"browser: doesn't open",
         [](Rig &rig, Script &user) {
             user.start();
             rig.canOpen = false;
             user.begin();
             rig.look();
             user.cancelBrowser();
             user.cancelBrowser();
             rig.look();
         }},
        {"browser: other things pasted",
         [](Rig &rig, Script &user) {
             user.start();
             user.finish();
             user.begin();
             for (const char *pasted : {"", "https://example.com/?code=x", "https://tidal.com/android/login/auth?state=na"}) user.finish(pasted);
             rig.look();
             user.pass(601);
             user.finish();
             rig.look();
         }},
        {"browser: pasted from a worker",
         [](Rig &rig, Script &user) {
             user.start();
             user.begin();
             rig.step("finish on a worker");
             rig.onWorker([&] { rig.finishBrowser("nothing", user.finished()); });
             rig.look();
             rig.runMain();
             rig.look();
         }},
        {"browser: no network, then again",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.begin();
             user.finish();
             rig.breakOff();
             rig.look();
             user.finish();
             rig.answer(503, "");
             user.finish();
             rig.answer(429, "");
             user.finish();
             rig.answer(200, tokens("1", kAda));
             rig.look();
         }},
        {"browser: rejected",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.begin();
             user.finish();
             rig.answer(400, R"({"error":"invalid_grant","sub_status":11003,"error_description":"browser-code"})");
             rig.look();
             user.begin();
             rig.look();
         }},
        {"browser: cancelled or begun again during the exchange",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.begin();
             user.finish();
             user.cancelBrowser();
             rig.look();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.begin();
             user.finish();
             user.begin();
             rig.answer(200, tokens("2", kAda));
             rig.look();
         }},
        {"browser: cancelled between the tokens and the main thread",
         [](Rig &rig, Script &user) {
             user.start();
             user.begin();
             user.finish();
             rig.answerOnly(200, tokens("1", kAda));
             user.cancelBrowser();
             rig.look();
         }},
        {"browser: the tokens can't be saved",
         [](Rig &rig, Script &user) {
             user.start();
             rig.refused = {kRefresh};
             user.begin();
             user.finish();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.startSignedIn("device");
             user.begin();
             user.finish();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.pass(3300);
             rig.look();
         }},
        {"browser: another account",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.begin();
             user.finish();
             rig.answer(200, tokens("1", kBob));
             rig.look();
         }},
        {"browser: the same account without its names",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.begin();
             user.finish();
             rig.answer(200, tokens("1", R"({"userId":1,"countryCode":"CZ"})"));
             rig.look();
             user.start();
             rig.look();
         }},
        {"browser: signed in during a refresh",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.refresh("one");
             user.begin();
             user.finish();
             rig.answer(200, tokens("9", kAda), 1);
             rig.look();
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             user.refresh("two");
             rig.answer(200, R"({"access_token":"a10","expires_in":3600})");
             rig.look();
         }},
        {"browser: signed in during a refresh that is rejected",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.refresh("one");
             user.begin();
             user.finish();
             rig.answer(200, tokens("9", kAda), 1);
             rig.answer(400, kRejected);
             rig.look();
         }},
        {"browser: signed in while refreshed tokens are being saved",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device");
             user.refresh("one");
             user.begin();
             user.finish();
             rig.beforeSaving[kRefresh] = [&rig] { rig.deliver(200, tokens("9", kAda)); rig.note("-- goes on saving"); };
             rig.step("on the main thread");
             rig.deliver(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.runMain();
             rig.look();
             user.start();
             rig.look();
         }},
        {"browser: signed in during the refresh at the start",
         [](Rig &rig, Script &user) {
             user.startSignedIn("device", -100);
             user.begin();
             user.finish();
             rig.answer(200, tokens("9", kAda), 1);
             rig.look();
             rig.answer(400, kRejected);
             rig.look();
         }},
        {"one sign-in at a time",
         [](Rig &rig, Script &user) {
             user.start();
             user.signIn();
             rig.answer(200, codeAnswer("A"));
             user.pass(5);
             user.begin();
             rig.look();
             rig.answer(200, tokens("1", kAda));
             rig.look();
             user.signIn();
             rig.look();
             user.finish();
             rig.answer(200, codeAnswer("B"));
             user.finish("");
             rig.look();
         }},
        {"quit: during a refresh",
         [](Rig &rig, Script &user) {
             user.startSignedIn();
             user.refresh("one");
             rig.step("the client closes");
             rig.api->close();
             rig.answer(200, R"({"access_token":"a1","refresh_token":"r1","expires_in":3600})");
             rig.look();
             user.start();
             rig.look();
         }},
    };
    return all;
}

/// "== name" and what the scenario wrote down, for each.
inline std::map<std::string, std::vector<std::string>> readRecorded(const std::string &path) {
    std::ifstream file(path, std::ios::binary);
    std::map<std::string, std::vector<std::string>> out;
    std::vector<std::string> *lines = nullptr;
    for (std::string line; std::getline(file, line);) {
        if (line.starts_with("== ")) lines = &out[line.substr(3)];
        else if (lines) lines->push_back(line);
    }
    return out;
}

inline std::vector<std::string> linesOf(const std::string &written) {
    std::vector<std::string> out;
    for (std::size_t at = 0; at < written.size();) {
        const std::size_t end = written.find('\n', at);
        out.push_back(written.substr(at, end - at));
        at = end + 1;
    }
    return out;
}

}
JL_COMPONENT_END
