#pragma once
// The client's harness for the services on top of it: a catalogue that answers by path, requests that hang, and what
// the services say in the log.
#include "ClientHarness.h"
#include "common/Text.h"
#include "tidal/SearchService.h"
#include "tidal/TidalLog.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

inline std::vector<std::string> &loggedLines() {
    static std::vector<std::string> lines;
    return lines;
}

/// The lines since the last call that start with one of `starts`.
inline std::vector<std::string> takeLog(std::initializer_list<std::string_view> starts) {
    std::vector<std::string> out;
    for (const std::string &line : std::exchange(loggedLines(), {})) {
        if (std::ranges::any_of(starts, [&](std::string_view start) { return line.starts_with(start); })) out.push_back(line);
    }
    return out;
}

/// For one test.
struct LogCapture {
    LogCapture() {
        loggedLines().clear();
        debugLoggingCacheRef() = true;
        setLogBackend([](LogLevel, const char *line) { loggedLines().push_back(std::string(line).substr(std::string("[Tidal] ").size())); });
    }
    ~LogCapture() {
        setLogBackend(nullptr);
        debugLoggingCacheRef() = false;
    }
};

/// A result that is shared, and how often it came.
template <class T> struct SharedOutcome {
    int calls = 0;
    std::shared_ptr<const T> value;
    std::optional<Failure> failure;

    auto done() {
        return [this](const std::shared_ptr<const T> &result, const std::optional<Failure> &why) {
            ++calls;
            value = result;
            failure = why;
        };
    }
    bool succeeded() const { return calls == 1 && value && !failure; }
    bool failedWith(ErrorCode code) const { return calls == 1 && failure && failure->code == code; }
};

inline std::string pathOf(const std::string &url) {
    std::string path = url.substr(std::string("https://api.tidal.com").size());
    return path.substr(0, path.find('?'));
}

/// The raw text of a query value; empty when it is missing.
inline std::string queryValue(const std::string &url, const std::string &name) {
    const std::string query = url.substr(url.find('?') + 1);
    for (const std::string_view part : text::split(query, "&")) {
        if (part.starts_with(name + "=")) return std::string(part.substr(name.size() + 1));
    }
    return "";
}

/// Whether the comma-separated `types` of a search have `type`.
inline bool hasType(const std::string &types, const std::string &type) { return ("," + types + ",").find("," + type + ",") != std::string::npos; }

inline HttpResponse json(const std::string &body) { return FakeHttp::text(200, body); }
inline HttpResponse refusal(int status) { return FakeHttp::text(status, ""); }

inline std::string trackItems(int first, int count) {
    std::vector<std::string> items;
    for (int i = first; i < first + count; ++i) items.push_back("{\"id\":" + std::to_string(i) + ",\"title\":\"t" + std::to_string(i) + "\"}");
    return "[" + text::join(items, ",") + "]";
}
inline std::string itemsOf(const std::string &list) { return "{\"items\":" + list + "}"; }

struct ServiceHarness : ClientHarness {
    using Responder = std::function<Result<HttpResponse>(const std::string &url)>;

    bool isSignedIn = true;
    ListOf<Track> seeded;
    int seedCalls = 0;

    void respond(Responder responder) {
        http->setAnswer([responder = std::move(responder)](const HttpRequest &r) { return responder(r.url); });
    }
    SessionCheck hasSession() { return [this] { return isSignedIn; }; }
    TrackSeeder seeder() {
        return [this](const ListOf<Track> &tracks) {
            ++seedCalls;
            seeded.insert(seeded.end(), tracks.begin(), tracks.end());
        };
    }

    std::vector<std::string> urls() const {
        std::vector<std::string> out;
        for (const HttpRequest &r : http->requests()) out.push_back(r.url);
        return out;
    }
    std::size_t sent() const { return http->requests().size(); }
    std::string url(std::size_t n) const { return n < sent() ? http->requests()[n].url : "https://api.tidal.com?"; }
    std::size_t sentTo(const std::string &path) const {
        return static_cast<std::size_t>(std::ranges::count_if(urls(), [&](const std::string &url) { return pathOf(url) == path; }));
    }
    bool slotsBack() const { return gates->shared.inUse() == 0 && gates->source.inUse() == 0; }

    /// Everything but the requests that `hangs` picks. Answers must then only
    /// be given here.
    void answerAllBut(const std::function<bool(const std::string &url)> &hangs) {
        for (;;) {
            settle();
            const auto all = urls();
            for (; seen_ < all.size(); ++seen_) open_.push_back(seen_);
            const auto next = std::ranges::find_if(open_, [&](std::size_t n) { return !hangs(all[n]); });
            if (next == open_.end()) return;
            const auto position = static_cast<std::size_t>(next - open_.begin());
            open_.erase(next);
            http->deliver(position);
        }
    }

private:
    std::size_t seen_ = 0;
    std::vector<std::size_t> open_;  // requests without an answer, in order
};

JL_COMPONENT_END
