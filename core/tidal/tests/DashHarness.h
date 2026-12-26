#pragma once
// DASH downloads on stand-ins for the network, the clock and the threads, with the log kept.
#include "common/tests/Fakes.h"
#include "tidal/DashCache.h"
#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

struct DashHarness {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakeHttp> http = std::make_shared<FakeHttp>();
    DashServices services{http, executor, std::shared_ptr<Clock>(executor, &executor->clock())};

    DashHarness() {
        log().clear();
        setLogBackend([](LogLevel level, const char *line) { log().push_back((level == LogLevel::Error ? "E " : "D ") + std::string(line)); });
        debugLoggingCacheRef() = true;
    }
    ~DashHarness() { setLogBackend(nullptr); }

    static std::vector<std::string> &log() {
        static std::vector<std::string> lines;
        return lines;
    }

    void settle() { executor->runAll(); }
    /// The nth of the requests that wait gets this answer.
    void answer(std::size_t n, Result<HttpResponse> response) {
        http->setAnswer([response](const HttpRequest &) { return response; });
        http->deliver(n);
        settle();
    }
    void answer(std::size_t n, std::string_view body) { answer(n, FakeHttp::text(200, body)); }
    /// Every request, also those that the answers lead to.
    void answerAll(std::string_view body) {
        settle();
        while (http->waiting() > 0) answer(0, body);
    }
    void pass(int milliseconds) {
        executor->advance(Millis(milliseconds));
        settle();
    }
    /// Of all requests so far, without the host and the query.
    std::vector<std::string> asked() const {
        std::vector<std::string> out;
        for (const HttpRequest &r : http->requests()) {
            const std::string address = shownAddress(r.url);
            out.push_back(address.substr(address.find('/', 8) + 1));
        }
        return out;
    }
};

struct Seen {
    std::string bytes;
    bool complete = false, failed = false;
    bool operator==(const Seen &) const = default;
};
template <class Source> Seen look(const Source &source) {
    Seen seen;
    source.withBytes([&](ByteView bytes, bool complete, bool failed) { seen = {std::string(bytes.begin(), bytes.end()), complete, failed}; });
    return seen;
}
inline std::string textOf(const SharedBytes &bytes) { return bytes ? std::string(bytes->begin(), bytes->end()) : "(none)"; }

JL_COMPONENT_END
