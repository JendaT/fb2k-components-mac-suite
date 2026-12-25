//
//  FakeWorld.h
//  foo_jl_scrobble_mac
//
//  A Scrobbler without a platform: time, network, Keychain, browser and the
//  queue's file are the test's.
//

#pragma once

#include "common/Numbers.h"
#include "common/Url.h"
#include "common/tests/Fakes.h"
#include "scrobble/Scrobbler.h"
#include "Scenarios.h"

namespace fake {

using namespace jl;
using namespace jl::scrobble;

/// Answers when it is told to, the requests by their number
struct Network final : HttpClient {
    struct Sent { HttpRequest request; HttpDone done; };
    std::vector<Sent> sent;
    std::function<void(const HttpRequest&)> told;
    void send(HttpRequest request, CancelToken, HttpDone done) override {
        sent.push_back({request, std::move(done)});
        if (told) told(request);
    }
    Result<HttpResponse> sendAndWait(HttpRequest, const std::function<bool()>&) override { return Error{ErrorKind::Failed, 0, "not used"}; }
    /// False: nothing waits for that
    bool finish(std::size_t index, Result<HttpResponse> result) {
        const HttpDone done = index < sent.size() ? std::exchange(sent[index].done, nullptr) : nullptr;
        if (done) done(std::move(result));
        return static_cast<bool>(done);
    }
};

struct Secrets final : SecretStore {
    std::map<std::string, std::string> held;
    Result<std::string> load(const std::string& name) override {
        const auto found = held.find(name);
        if (found == held.end()) return Error{ErrorKind::NotFound, 0, name};
        return found->second;
    }
    Status save(const std::string& name, const std::string& secret) override { held[name] = secret; return std::monostate(); }
    Status erase(const std::string& name) override { held.erase(name); return std::monostate(); }
};

/// Always the same distance from UTC
struct Calendar final : LocalCalendar {
    std::chrono::seconds offset{scenarios::kUtcOffset};
    CivilTime local(WallTime t) const override { return utcCivil(t + offset); }
    WallTime startOfDay(Date d) const override { return fromUtc({d}) - offset; }
    std::string displayDate(WallTime) const override { return {}; }
};

struct File final : QueueFile {
    std::optional<std::vector<Track>> held;
    int saves = 0;
    std::optional<std::vector<Track>> load() override { return held; }
    void save(const std::vector<Track>& pending) override {
        ++saves;
        held = pending.empty() ? std::nullopt : std::optional(pending);
    }
};

/// Answers every question with the same button
struct Questions final : Prompts {
    std::function<int(const Prompt&)> answer;
    std::shared_ptr<Executor> executor;
    void ask(Prompt p, std::function<void(int)> onMain) override {
        executor->postMain([this, p = std::move(p), onMain = std::move(onMain)] { onMain(answer ? answer(p) : p.cancel); });
    }
};

struct Lines final : Log {
    std::function<void(std::string_view)> told;
    void line(std::string_view text) override { if (told) told(text); }
};

struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>(fromUnixSeconds(scenarios::kStart));
    std::shared_ptr<Calendar> calendar = std::make_shared<Calendar>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    std::shared_ptr<Executor> runsOn = executor;    // or one that hands its main thread to the platform's
    std::shared_ptr<Network> network = std::make_shared<Network>();
    std::shared_ptr<Secrets> secrets = std::make_shared<Secrets>();
    std::map<std::string, std::shared_ptr<File>> files;                             // by the queue's name, all made with the Scrobbler
    std::shared_ptr<File> file = files.emplace("scrobble_cache", std::make_shared<File>()).first->second;     // Last.fm's
    std::function<std::shared_ptr<QueueFile>(const std::string& name)> queueFile = [this](const std::string& name) {     // or the platform's
        return files.try_emplace(name, std::make_shared<File>()).first->second;
    };
    std::shared_ptr<Questions> questions = std::make_shared<Questions>();
    std::shared_ptr<Lines> lines = std::make_shared<Lines>();
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    std::function<void(const std::string&)> opened;

    std::unique_ptr<Scrobbler> scrobbler() {
        Services s;
        s.clock = clock;
        s.calendar = calendar;
        s.executor = runsOn;
        s.http = network;
        s.settings = settings;
        s.secrets = secrets;
        s.log = lines;
        questions->executor = runsOn;
        s.prompts = questions;
        AuthFlow::Host host;
        host.openUrl = [this](const std::string& url) { if (opened) opened(url); };
        host.isPicture = [](const Bytes& data) { return data.size() > 3 && data[0] == 'G' && data[1] == 'I' && data[2] == 'F'; };
        return std::make_unique<Scrobbler>(s, Scrobbler::Parts{network, queueFile, ApiKeys{scenarios::kKey, scenarios::kSecret}, host, {"1.5.0", "foobar2000 for Mac", "macOS"}});
    }
    /// Time goes on, and lanes have their turn after each step
    void advance(double seconds) {
        const auto end = clock->awake() + std::chrono::duration_cast<MonoTime>(std::chrono::duration<double>(seconds));
        const Millis step{100};
        executor->advance(Millis(0));
        executor->runAll();
        while (clock->awake() + step <= end) {
            executor->advance(step);
            executor->runAll();
        }
    }
};

/// The account of a service, by its id
inline Account& named(Scrobbler& s, const std::string& id) {
    const auto& all = s.accounts.all();
    const auto found = std::ranges::find_if(all, [&](const auto& a) { return a->info().id == id; });
    CHECK(found != all.end());
    return found == all.end() ? *all.front() : **found;
}

inline Track track(const scenarios::Play& p, WallTime now) {
    Track t = makeTrack(p.artist, p.title, p.duration, now);
    t.timestamp -= p.secondsAgo;
    return t;
}
/// What the platform's client makes of a system error
inline Error failure(const HttpRequest& request, std::int64_t code, const std::string& text) {
    if (code == -1001) return {ErrorKind::Timeout, 0, request.url};
    return {ErrorKind::Unreachable, static_cast<int>(code), request.url + ": " + text};
}

} // namespace fake
