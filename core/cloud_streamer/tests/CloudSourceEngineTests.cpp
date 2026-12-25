#include <algorithm>
#include <set>
#include "ThreadExecutor.h"
#include "cloud_streamer/CloudSourceEngine.h"
#include "common/tests/Check.h"

// CloudSourceEngine on the real CloudSearchDispatcher with a made-up backend, so the threads are real. A made-up host
// records every call, and the contract of the search sources checks the log.
using namespace jl;
using namespace jl::cloud_streamer;
namespace contract = jl::source_contract;
using contract::EventType;

static ThreadExecutor& executor() {
    static auto* const made = new ThreadExecutor;
    return *made;
}

// ---------------------------------------------------------------------------
// The backend

struct FakeBackend {
    std::atomic<int> calls{0};
    std::atomic<int> sawAbort{0};
    std::atomic<bool> hold{false};  // wait, polling abort, until it is cleared
    // Set these only while no call runs.
    int count = 3;
    std::set<int> unplayable;       // these tracks have an API address
    JLCloudError error = JLCloudError::None;
    bool networkDown = false;

    std::mutex mutex;
    std::vector<std::string> queries;
    int maxResults = 0;
    int timeoutSeconds = 0;
};

static std::string locationOf(CloudService service, int i) {
    return (service == CloudService::Mixcloud ? "mixcloud://user/item-" : "soundcloud://user/item-") +
           std::to_string(i);
}

static CloudTrack makeTrack(CloudService service, int i, bool playable) {
    const std::string n = std::to_string(i);
    CloudTrack track;
    track.title = "Title " + n;
    track.artist = "Artist";
    track.webURL = playable ? std::string("https://") + (service == CloudService::Mixcloud ? "www.mixcloud.com" : "soundcloud.com") + "/user/item-" + n
                            : "https://api.example.com/items/" + n;
    track.internalURL = trackAddressFor(track.webURL);
    track.duration = 60 + i;
    track.trackId = "id-" + n;
    track.thumbnailURL = "https://img.example.com/" + n + ".jpg";
    return track;
}

static SearchBackend backendFor(FakeBackend* backend, CloudService service) {
    return [backend, service](const std::string& query, int maxResults, int timeoutSeconds, std::atomic<bool>* abort) {
        {
            std::lock_guard<std::mutex> lock(backend->mutex);
            backend->queries.push_back(query);
            backend->maxResults = maxResults;
            backend->timeoutSeconds = timeoutSeconds;
        }
        backend->calls++;
        SearchOutcome result;
        const auto start = std::chrono::steady_clock::now();
        while (backend->hold.load()) {
            if (abort->load()) {
                backend->sawAbort++;
                result.error = JLCloudError::SearchCancelled;
                return result;
            }
            if (std::chrono::steady_clock::now() - start > std::chrono::seconds(20)) break;
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
        if (backend->error != JLCloudError::None) {
            result.error = backend->error;
            result.networkDown = backend->networkDown;
            result.message = "raw backend text";
            return result;
        }
        for (int i = 0; i < backend->count; i++) result.tracks.push_back(makeTrack(service, i, backend->unplayable.count(i) == 0));
        return result;
    };
}

// ---------------------------------------------------------------------------
// The host

struct Row {
    uint32_t kind, flags, subsong;
    std::string id, location, title, subtitle, detail, isrc, badge, badgeNote, artwork;
    double duration;
    bool complete;  // no null string, and no handle
};

using Location = std::pair<std::string, uint32_t>;

static std::vector<Location> locationsOf(const TrackHandles& handles) {
    std::vector<Location> out;
    for (const TrackHandle& handle : handles) out.push_back(*static_cast<const Location*>(handle.get()));
    return out;
}

struct HostLog {
    std::vector<contract::Event> events;
    bool inside = false;
    void add(EventType type, uint32_t task, uint32_t kind = 0, uint32_t count = 0, uint32_t status = 0) {
        events.push_back({type, task, kind, count, status, executor().onMain(), inside});
    }
};

class FakeSink : public SearchSink {
public:
    FakeSink(HostLog* log, uint32_t task) : m_log(log), m_task(task) {}

    void onPage(jl_entity_kind kind, const jl_entity_view* items, size_t count, uint32_t total) override {
        m_log->add(EventType::Page, m_task, kind, static_cast<uint32_t>(count));
        pages++;
        lastTotal = total;
        for (size_t i = 0; i < count; i++) {
            const jl_entity_view& v = items[i];
            auto text = [](const char* s) { return std::string(s ? s : "(null)"); };
            rows.push_back({v.kind, v.flags, v.subsong, text(v.id), text(v.location), text(v.title), text(v.subtitle),
                            text(v.detail), text(v.isrc), text(v.badge), text(v.badge_note), text(v.artwork),
                            v.duration,
                            v.id && v.location && v.title && v.subtitle && v.detail && v.isrc && v.badge &&
                                v.badge_note && v.artwork && !v.handle});
        }
        auto turned = m_turnedAfterPage;
        executor().postMain([turned] { turned->store(true); });
        if (whenPage) whenPage();
    }

    void onDone(jl_source_status s, const std::string& text) override {
        m_log->add(EventType::Done, m_task, 0, 0, s);
        done++;
        status = s;
        message = text;
        sameTurn = !m_turnedAfterPage->load();
        if (whenDone) whenDone();
    }

    int pages = 0;
    int done = 0;
    uint32_t lastTotal = 0;
    jl_source_status status = jl_source_ok;
    std::string message;
    bool sameTurn = false;  // no main-queue hop between the page and the end
    std::vector<Row> rows;
    std::function<void()> whenPage, whenDone;

private:
    HostLog* m_log;
    uint32_t m_task;
    std::shared_ptr<std::atomic<bool>> m_turnedAfterPage = std::make_shared<std::atomic<bool>>(false);
};

class FakeNotify : public ResolveSink {
public:
    FakeNotify(HostLog* log, uint32_t task) : m_log(log), m_task(task) {}

    void onResolved(jl_source_status s, const TrackHandles& tracks, const std::string& text) override {
        m_log->add(EventType::Resolved, m_task, 0, 0, s);
        done++;
        status = s;
        message = text;
        locations = locationsOf(tracks);
    }

    int done = 0;
    jl_source_status status = jl_source_ok;
    std::string message;
    std::vector<Location> locations;

private:
    HostLog* m_log;
    uint32_t m_task;
};

template <typename Receiver>
struct Call {
    uint32_t id = 0;
    std::shared_ptr<Receiver> to;
    uint64_t task = 0;
    Receiver* operator->() const { return to.get(); }
};
using Search = Call<FakeSink>;
using Resolve = Call<FakeNotify>;

// One source with its host. Never freed: pending hops may outlive a test.
struct World {
    explicit World(CloudService s) : service(s) {
        const std::shared_ptr<Executor> shared(&executor(), [](Executor*) {});
        dispatcher = new CloudSearchDispatcher(shared, {backendFor(&backend, CloudService::SoundCloud),
                                                        backendFor(&backend, CloudService::Mixcloud),
                                                        backendFor(&backend, CloudService::YouTube)});
        CloudSourceHooks hooks;
        hooks.start = [this](const std::string& query, int maxResults, int timeout, SearchCompletion completion) {
            return dispatcher->start(query, service == CloudService::Mixcloud ? SearchSite::Mixcloud : SearchSite::SoundCloud,
                                     SearchClient::Provider, maxResults, timeout, std::move(completion));
        };
        hooks.networkDown = [this] { return networkDown; };
        hooks.seed = [this](const CloudTrack& track) { seeded.push_back(track.internalURL); };
        hooks.makeHandle = [this](const std::string& location, uint32_t subsong) -> TrackHandle {
            if (noHandle.count(location)) return nullptr;
            return std::make_shared<Location>(location, subsong);
        };
        hooks.loadInfo = [this](const TrackHandles& handles) { loaded.push_back(locationsOf(handles)); };
        hooks.log = [this](const std::string& line) { lines.push_back(line); };
        engine = new CloudSourceEngine(service, shared, hooks);
    }

    Search search(const char* text, uint32_t limit = 10, uint32_t kinds = UINT32_MAX) {
        Search call;
        call.id = ++nextTask;
        call.to = std::make_shared<FakeSink>(&log, call.id);
        // Freed at once after the call: the engine has to copy what it keeps.
        std::string borrowed = text;
        jl_search_query query = {borrowed.c_str(), kinds, limit, jl_query_enter};
        log.add(EventType::Start, call.id);
        log.inside = true;
        call.task = engine->search(query, call.to);
        log.inside = false;
        borrowed.assign(borrowed.size(), '?');
        return call;
    }

    Resolve resolve(const std::vector<jl_entity_ref>& refs) {
        Resolve call;
        call.id = ++nextTask;
        call.to = std::make_shared<FakeNotify>(&log, call.id);
        log.add(EventType::Start, call.id);
        log.inside = true;
        call.task = engine->resolve(refs.data(), refs.size(), call.to);
        log.inside = false;
        return call;
    }

    Resolve resolveQuery(const char* text) { return resolve({{jl_kind_query, text, "", 0}}); }

    template <typename Receiver>
    void cancel(const Call<Receiver>& call) {
        log.add(EventType::Cancel, call.id);
        const bool before = std::exchange(log.inside, true);
        engine->cancel(call.task);
        log.inside = before;
    }

    void quit() {
        log.add(EventType::Quit, 0);
        engine->shutdown();
        dispatcher->shutdown();
    }

    // The first count locations of the backend's result.
    std::vector<Location> expected(int count) const {
        std::vector<Location> out;
        for (int i = 0; i < count; i++) {
            if (backend.unplayable.count(i) == 0) out.emplace_back(locationOf(service, i), 0);
        }
        return out;
    }

    void checkContract() {
        executor().spinFor(0.03);  // anything extra still on its way
        const auto broken = contract::violations(log.events, {identityFor(service).kinds, 10});
        CHECK(broken.empty());
        for (const auto& v : broken) std::printf("contract: %s (event %zu, task %u)\n", contract::ruleName(v.rule), v.index, v.task);
    }

    const CloudService service;
    FakeBackend backend;
    CloudSearchDispatcher* dispatcher = nullptr;
    CloudSourceEngine* engine = nullptr;
    bool networkDown = false;
    std::set<std::string> noHandle;
    std::vector<std::string> seeded;
    std::vector<std::vector<Location>> loaded;
    std::vector<std::string> lines;
    HostLog log;
    uint32_t nextTask = 0;
};

static World* newWorld(CloudService service = CloudService::SoundCloud) { return new World(service); }

template <typename... Calls>
static bool finished(const Calls&... calls) {
    return executor().spinUntil([&] { return ((calls->done > 0) && ...); });
}

// 50 tracks, limit 10: one page of 10, unknown total, done in the same turn
TEST(page) {
    for (CloudService service : {CloudService::SoundCloud, CloudService::Mixcloud}) {
        World* w = newWorld(service);
        w->backend.count = 50;
        Search s = w->search("deep house");
        CHECK(s.task != 0);  // a task
        CHECK(finished(s));  // done
        CHECK(s->pages == 1 && s->rows.size() == 10);  // one page of 10
        CHECK(s->lastTotal == jl_total_unknown);  // unknown total
        CHECK(s->status == jl_source_ok && s->message.empty());  // ok, no message
        CHECK(s->sameTurn);  // done in the page's turn
        CHECK(w->seeded.size() == 10);  // only the delivered rows are seeded
        CHECK(w->backend.maxResults == 50);  // asked for 50
        CHECK(w->backend.timeoutSeconds == searchTimeoutSeconds(service));  // own timeout
        CHECK(w->backend.queries == std::vector<std::string>{"deep house"});  // the text as given
        CHECK(w->lines.size() == (service == CloudService::SoundCloud ? 1u : 0u));  // only a yt-dlp start is logged
        w->checkContract();
    }
}

// Three tracks; none
TEST(few) {
    World* w = newWorld();
    Search three = w->search("a");
    CHECK(finished(three));  // done
    CHECK(three->pages == 1 && three->rows.size() == 3 && three->lastTotal == jl_total_unknown);  // three rows
    w->backend.count = 0;
    Search none = w->search("b");
    CHECK(finished(none));  // done
    CHECK(none->pages == 0 && none->status == jl_source_ok && none->message.empty());  // no page, ok
    w->backend.error = JLCloudError::SearchNoResults;
    Search noResults = w->search("c");
    CHECK(finished(noResults));  // done
    CHECK(noResults->pages == 0 && noResults->status == jl_source_ok);  // code 100: no page, ok
    Resolve held = w->resolveQuery("c");
    CHECK(finished(held));  // resolved
    CHECK(held->status == jl_source_ok && held->locations.empty() && held->message.empty());  // nothing, ok
    CHECK(w->loaded.empty());  // no info read for nothing
    CHECK(w->backend.calls == 3);  // an empty result is a result
    w->checkContract();
}

// Every kind of failure, for a search and a resolve joined to it
TEST(failure) {
    struct { JLCloudError raw; bool down; jl_source_status status; const char* message; const char* resolved; }
    cases[] = {
        {JLCloudError::SearchCancelled, false, jl_source_cancelled, "", ""},
        {JLCloudError::SearchTimeout, false, jl_source_timeout, "", ""},
        {JLCloudError::RateLimited, false, jl_source_rate_limited, "", "SoundCloud is busy"},
        {JLCloudError::YtDlpNotFound, false, jl_source_failed, "yt-dlp isn't working", "yt-dlp isn't working"},
        {JLCloudError::YtDlpFailed, false, jl_source_failed, "", ""},
        {JLCloudError::YtDlpFailed, true, jl_source_offline, "", "SoundCloud is offline"},
    };
    for (const auto& c : cases) {
        World* w = newWorld();
        w->backend.error = c.raw;
        w->networkDown = c.down;
        Search s = w->search("a");
        Resolve r = w->resolveQuery("a");
        CHECK(finished(s, r));  // both ended
        CHECK(s->pages == 0 && s->status == c.status && s->message == c.message);  // search status and message
        CHECK(r->status == c.status && r->message == c.resolved && r->locations.empty());  // resolve the same
        const bool logged = std::any_of(w->lines.begin(), w->lines.end(), [](const std::string& line) {
            return line.find("raw backend text") != std::string::npos;
        });
        CHECK(logged == (c.status != jl_source_cancelled));  // the raw text goes to the console
        w->checkContract();
    }

    World* w = newWorld(CloudService::Mixcloud);
    w->backend.error = JLCloudError::NetworkError;
    w->backend.networkDown = true;
    Search s = w->search("a");
    CHECK(finished(s));  // ended
    CHECK(s->status == jl_source_offline);  // offline by the job's own flag
    w->checkContract();
}

// A search that can't start still ends
TEST(noStart) {
    World* w = newWorld();
    w->dispatcher->shutdown();
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    CHECK(finished(s, r));  // both ended
    CHECK(s->status == jl_source_failed && r->status == jl_source_failed);  // failed
    Search bad = w->search("\xff");
    CHECK(finished(bad));  // text that isn't UTF-8 ended
    CHECK(bad->status == jl_source_failed);  // failed
    w->checkContract();
}

// Search then resolve of the same text in one turn: one backend call
TEST(join) {
    World* w = newWorld();
    w->backend.count = 50;
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    CHECK(finished(s, r));  // both ended
    CHECK(w->backend.calls == 1);  // one backend call
    CHECK(s->rows.size() == 10 && r->locations == w->expected(50));  // 10 rows, 50 tracks in order
    CHECK(r->status == jl_source_ok && r->message.empty());  // ok
    CHECK(w->loaded.size() == 1 && w->loaded[0] == r->locations);  // their info is read
    std::vector<EventType> order;
    for (const auto& e : w->log.events) {
        if (e.type != EventType::Start) order.push_back(e.type);
    }
    CHECK((order == std::vector<EventType>{EventType::Page, EventType::Done, EventType::Resolved}));  // page, done, resolved
    w->checkContract();
}

// Resolve first, then the search
TEST(joinReverse) {
    World* w = newWorld();
    Resolve r = w->resolveQuery("a");
    Search s = w->search("a");
    CHECK(finished(s, r));  // both ended
    CHECK(w->backend.calls == 1);  // one backend call
    CHECK(s->rows.size() == 3 && r->locations == w->expected(3));  // both got the result
    w->checkContract();
}

// Resolve after the search ended: the held result
TEST(held) {
    World* w = newWorld();
    Search s = w->search("a");
    CHECK(finished(s));  // search ended
    Resolve r = w->resolveQuery("a");
    CHECK(finished(r));  // resolved
    CHECK(w->backend.calls == 1);  // no new backend call
    CHECK(r->locations == w->expected(3));  // the search's tracks
    CHECK(w->loaded.size() == 1 && w->loaded[0] == r->locations);  // their info is read
    Search again = w->search("a");
    CHECK(finished(again));  // searched again
    CHECK(w->backend.calls == 2);  // a repeated search is a fresh one
    w->checkContract();
}

// Resolve after a failed or cancelled search: a new call
TEST(afterFailure) {
    World* w = newWorld();
    w->backend.error = JLCloudError::YtDlpFailed;
    Search s = w->search("a");
    CHECK(finished(s));  // failed
    w->backend.error = JLCloudError::None;
    Resolve r = w->resolveQuery("a");
    CHECK(finished(r));  // resolved
    CHECK(w->backend.calls == 2 && r->locations == w->expected(3));  // searched again
    w->checkContract();
}

TEST(okThenFailure) {
    World* w = newWorld();
    Search first = w->search("a");
    CHECK(finished(first));  // ok first
    w->backend.error = JLCloudError::YtDlpFailed;
    Search second = w->search("a");
    CHECK(finished(second));  // then failed
    CHECK(second->status == jl_source_failed);  // failed
    w->backend.error = JLCloudError::None;
    Resolve r = w->resolveQuery("a");
    CHECK(finished(r));  // resolved
    CHECK(w->backend.calls == 3);  // the older result isn't handed back
    w->checkContract();
}

TEST(okThenCancel) {
    World* w = newWorld();
    Search first = w->search("a");
    CHECK(finished(first));  // ok first
    w->backend.hold = true;
    Search second = w->search("a");
    CHECK(executor().spinUntil([&] { return w->backend.calls == 2; }));  // second running
    w->cancel(second);
    CHECK(finished(second));  // then cancelled
    Resolve r = w->resolveQuery("a");
    w->backend.hold = false;
    CHECK(finished(r));  // resolved
    CHECK(w->backend.calls == 3 && r->locations == w->expected(3));  // the older result isn't handed back
    w->checkContract();
}

// Resolve of a text never searched
TEST(resolveAlone) {
    World* w = newWorld(CloudService::Mixcloud);
    Resolve r = w->resolveQuery("a");
    CHECK(finished(r));  // resolved
    CHECK(w->backend.calls == 1 && r->locations == w->expected(3));  // one call
    Resolve empty = w->resolveQuery("");
    CHECK(finished(empty));  // empty text ends
    CHECK(empty->status == jl_source_ok && empty->locations.empty() && w->backend.calls == 1);  // with nothing
    w->checkContract();
}

// Cancelling one of two leaves the other running
TEST(cancelSearchOnly) {
    for (bool cancelSearch : {true, false}) {
        World* w = newWorld();
        w->backend.hold = true;
        Search s = w->search("a");
        Resolve r = w->resolveQuery("a");
        CHECK(executor().spinUntil([&] { return w->backend.calls == 1; }));  // running
        if (cancelSearch) w->cancel(s); else w->cancel(r);
        CHECK(cancelSearch ? finished(s) : finished(r));  // the cancelled one ended while the backend runs
        executor().spinFor(0.05);
        CHECK(w->backend.sawAbort == 0);  // the job isn't aborted
        w->backend.hold = false;
        CHECK(finished(s, r));  // the other ended
        if (cancelSearch) {
            CHECK(s->status == jl_source_cancelled && s->pages == 0);  // search cancelled
            CHECK(r->status == jl_source_ok && r->locations == w->expected(3));  // resolve got its tracks
        } else {
            CHECK(r->status == jl_source_cancelled && r->locations.empty());  // resolve cancelled
            CHECK(s->status == jl_source_ok && s->rows.size() == 3);  // search got its rows
        }
        w->checkContract();
    }
}

TEST(cancelBoth) {
    World* w = newWorld();
    w->backend.hold = true;
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    CHECK(executor().spinUntil([&] { return w->backend.calls == 1; }));  // running
    w->cancel(s);
    w->cancel(r);
    CHECK(executor().spinUntil([&] { return w->backend.sawAbort == 1; }));  // the job is aborted
    CHECK(finished(s, r));  // both ended
    CHECK(s->status == jl_source_cancelled && r->status == jl_source_cancelled);  // cancelled
    w->checkContract();
}

// Cancel, then the same text at once: never joined to the dying search
TEST(cancelRestart) {
    World* w = newWorld();
    w->backend.hold = true;
    Search first = w->search("a");
    CHECK(executor().spinUntil([&] { return w->backend.calls == 1; }));  // running
    w->cancel(first);
    Search second = w->search("a");
    CHECK(executor().spinUntil([&] { return w->backend.sawAbort == 1; }));  // first aborted
    w->backend.hold = false;
    CHECK(finished(first, second));  // both ended
    CHECK(w->backend.calls == 2);  // a new backend call
    CHECK(first->status == jl_source_cancelled && first->pages == 0);  // first cancelled
    CHECK(second->status == jl_source_ok && second->rows.size() == 3);  // second has rows
    w->checkContract();
}

// One completion, however often and whenever it is cancelled
TEST(cancelTwice) {
    World* w = newWorld();
    w->backend.hold = true;
    Search twice = w->search("a");
    w->cancel(twice);
    w->cancel(twice);
    CHECK(finished(twice));  // ended
    executor().spinFor(0.05);
    CHECK(twice->done == 1 && twice->status == jl_source_cancelled);  // once
    w->backend.hold = false;
    w->checkContract();
}

TEST(cancelAfterDone) {
    World* w = newWorld();
    Search s = w->search("a");
    CHECK(finished(s));  // ended
    w->cancel(s);
    executor().spinFor(0.05);
    CHECK(s->done == 1 && s->status == jl_source_ok);  // nothing more
    w->checkContract();
}

TEST(cancelInPage) {
    World* w = newWorld();
    Search s = w->search("a");
    s->whenPage = [&] { w->cancel(s); };
    CHECK(finished(s));  // ended
    executor().spinFor(0.05);
    CHECK(s->pages == 1 && s->done == 1 && s->status == jl_source_cancelled);  // one page, then cancelled once
    s->whenPage = nullptr;
    w->checkContract();
}

TEST(cancelOtherInDone) {
    World* w = newWorld();
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    s->whenDone = [&] { w->cancel(r); };
    CHECK(finished(s, r));  // both ended
    CHECK(r->done == 1 && r->status == jl_source_cancelled && r->locations.empty());  // the resolve is cancelled
    s->whenDone = nullptr;
    w->checkContract();
}

// Cancel of the tasks that never needed a search
TEST(cancelHops) {
    World* w = newWorld();
    Search s = w->search("a");
    CHECK(finished(s));  // held
    Resolve held = w->resolveQuery("a");
    Resolve refs = w->resolve({{jl_kind_track, "1", "soundcloud://user/one", 0}});
    Search empty = w->search("");
    w->cancel(held);
    w->cancel(refs);
    w->cancel(empty);
    CHECK(finished(held, refs, empty));  // ended
    CHECK(held->status == jl_source_cancelled && held->locations.empty());  // held result dropped
    CHECK(refs->status == jl_source_cancelled && refs->locations.empty());  // refs dropped
    CHECK(empty->status == jl_source_cancelled);  // empty search cancelled
    CHECK(w->loaded.empty());  // no info read for them
    w->checkContract();
}

// A new search from inside on_done
TEST(searchInDone) {
    World* w = newWorld();
    Search first = w->search("a");
    Search second;
    first->whenDone = [&] { second = w->search("b"); };
    CHECK(executor().spinUntil([&] { return second.to && second->done > 0; }));  // second ended
    CHECK(first->done == 1 && second->status == jl_source_ok && second->rows.size() == 3);  // both whole
    first->whenDone = nullptr;
    w->checkContract();
}

// Two texts at once: each its own search
TEST(twoTexts) {
    World* w = newWorld();
    Search a = w->search("a");
    Search b = w->search("b");
    CHECK(finished(a, b));  // both ended
    CHECK(w->backend.calls == 2 && a->rows.size() == 3 && b->rows.size() == 3);  // both whole
    w->checkContract();
}

// Track refs: in order, one bad location in the middle
TEST(refs) {
    World* w = newWorld();
    Resolve r = w->resolve({{jl_kind_track, "1", "soundcloud://user/one", 0},
                            {jl_kind_track, "2", "https://api.example.com/2", 0},
                            {jl_kind_track, "3", "soundcloud://user/three", 4}});
    CHECK(finished(r));  // resolved
    CHECK((r->locations == std::vector<Location>{{"soundcloud://user/one", 0}, {"soundcloud://user/three", 4}}));  // the others in order, with their subsongs
    CHECK(r->status == jl_source_ok && r->message == "1 track couldn't be found");  // counted
    CHECK(w->loaded.size() == 1 && w->loaded[0] == r->locations);  // their info is read
    CHECK(w->backend.calls == 0);  // no search

    w->noHandle = {"soundcloud://user/one"};
    Resolve album = w->resolve({{jl_kind_album, "x", "", 0}, {jl_kind_track, "1", "soundcloud://user/one", 0}});
    CHECK(finished(album));  // resolved
    CHECK(album->locations.empty() && album->message == "2 tracks couldn't be found");  // an album and a refused handle are counted
    CHECK(w->loaded.size() == 1);  // nothing to read
    w->checkContract();
}

TEST(refsMix) {
    World* w = newWorld(CloudService::Mixcloud);
    Resolve r = w->resolve({{jl_kind_mix, "dj/one", "mixcloud://dj/one", 0}});
    CHECK(finished(r));  // resolved
    CHECK((r->locations == std::vector<Location>{{"mixcloud://dj/one", 0}}) && r->message.empty());  // the mix
    Resolve missing = w->resolve({{jl_kind_mix, "dj", "", 0}});
    CHECK(finished(missing));  // resolved
    CHECK(missing->message == "1 mix couldn't be found");  // named for what it is
    w->checkContract();
}

// Quit with a search and a resolve waiting
TEST(quitWaiting) {
    World* w = newWorld();
    w->backend.hold = true;
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    CHECK(executor().spinUntil([&] { return w->backend.calls == 1; }));  // running
    w->quit();
    CHECK(executor().spinUntil([&] { return w->backend.sawAbort == 1; }));  // the job is aborted
    executor().spinFor(0.1);
    CHECK(s->pages == 0 && s->done == 0 && r->done == 0);  // no call afterwards
    Search late = w->search("b");
    Resolve lateResolve = w->resolveQuery("b");
    CHECK(late.task != 0 && lateResolve.task != 0);  // still a task
    w->cancel(late);
    w->cancel(s);
    executor().spinFor(0.05);
    CHECK(late->done == 0 && lateResolve->done == 0 && s->done == 0);  // and it stays silent
    CHECK(w->backend.calls == 1);  // nothing is started
    w->checkContract();
}

// Quit with every kind of hop already queued
TEST(quitHops) {
    World* w = newWorld();
    Search ended = w->search("a");
    CHECK(finished(ended));  // held
    w->backend.hold = true;
    Search running = w->search("b");
    Search cancelled = w->search("b");
    w->cancel(cancelled);
    Resolve refs = w->resolve({{jl_kind_track, "1", "soundcloud://user/one", 0}});
    Resolve held = w->resolveQuery("a");
    Search empty = w->search("");
    w->quit();
    executor().spinFor(0.1);
    CHECK(cancelled->done == 0 && refs->done == 0 && held->done == 0 && empty->done == 0 && running->done == 0);  // no call
    w->checkContract();
}

// Quit from inside a completion
TEST(quitInPage) {
    World* w = newWorld();
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    s->whenPage = [&] { w->quit(); };
    CHECK(executor().spinUntil([&] { return s->pages == 1; }));  // page
    executor().spinFor(0.05);
    CHECK(s->done == 0 && r->done == 0);  // no call after it
    s->whenPage = nullptr;
    w->checkContract();
}

// The views
TEST(views) {
    for (CloudService service : {CloudService::SoundCloud, CloudService::Mixcloud}) {
        World* w = newWorld(service);
        Search s = w->search("a");
        CHECK(finished(s));  // done
        CHECK(s->rows.size() == 3);  // three rows
        for (size_t i = 0; i < s->rows.size(); i++) {
            const Row& row = s->rows[i];
            const std::string n = std::to_string(i);
            CHECK(row.complete);  // every string set, no handle
            CHECK(row.kind == static_cast<uint32_t>(rowKind(service)) && row.flags == 0 && row.subsong == 0);  // kind, flags, subsong
            CHECK(row.id == "id-" + n && row.location == locationOf(service, static_cast<int>(i)));  // id and location
            CHECK(row.title == "Title " + n && row.subtitle == "Artist" && row.duration == 60.0 + static_cast<double>(i));  // texts, length
            CHECK(row.artwork == "https://img.example.com/" + n + ".jpg");  // artwork
            CHECK(row.detail.empty() && row.isrc.empty() && row.badge.empty() && row.badgeNote.empty());  // the rest empty
        }
        w->checkContract();
    }
}

// Rows that can't be played are left out everywhere, and not counted as missing
TEST(unplayable) {
    World* w = newWorld();
    w->backend.count = 4;
    w->backend.unplayable = {1};
    Search s = w->search("a");
    Resolve r = w->resolveQuery("a");
    CHECK(finished(s, r));  // both ended
    CHECK(s->rows.size() == 3 && s->rows[1].location == locationOf(w->service, 2));  // left out of the page
    CHECK(r->locations == w->expected(4) && r->message.empty());  // left out of the resolve, no message
    w->checkContract();
}

// Limit 0, and kinds without this source's own
TEST(limit0) {
    World* w = newWorld();
    Search s = w->search("a", 0);
    CHECK(finished(s));  // done
    CHECK(s->pages == 0 && s->status == jl_source_ok && w->seeded.empty());  // no page, ok
    w->checkContract();

    World* other = newWorld();
    Search albums = other->search("a", 10, jl_kind_bit(jl_kind_album) | jl_kind_bit(jl_kind_mix));
    CHECK(finished(albums));  // done
    CHECK(albums->pages == 0 && albums->status == jl_source_ok && other->backend.calls == 0);  // ok, no search
    other->checkContract();
}
