//
//  SourceEngine.cpp
//

#include "tidal/SourceEngine.h"

#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include <algorithm>
#include <cmath>
#include <deque>
#include <set>

JL_COMPONENT_BEGIN(tidal)
namespace {

constexpr std::int64_t kMaxRowsPerKind = 50;
// Searches whose delivered tracks are kept for a later resolve of their rows.
constexpr std::size_t kRecentSearches = 8;
// Added to a rate-limit wait, so the timer doesn't fire just before its end.
constexpr double kRateLimitMargin = 0.05;

struct KindRow {
    ts_kind kind;
    SearchKind serviceKind;
};
// Also the order of the pages.
constexpr KindRow kKinds[] = {
    {ts_kind_track, SearchTracks},
    {ts_kind_album, SearchAlbums},
    {ts_kind_artist, SearchArtists},
    {ts_kind_playlist, SearchPlaylists},
};

template <class Model>
std::vector<TidalEntityView> firstRows(const ListOf<Model> &items, std::size_t limit, TidalEntityView (*map)(const Model &)) {
    std::vector<TidalEntityView> rows;
    const std::size_t count = std::min(items.size(), limit);
    rows.reserve(count);
    for (std::size_t i = 0; i < count; ++i) rows.push_back(map(*items[i]));
    return rows;
}

using RecentTracks = std::deque<std::shared_ptr<const TracksByLocation>>;  // newest first

/// Those fetched, and for the other locations those of the latest search that
/// had them.
TracksByLocation knownTracks(const ResolveResult &result, const RecentTracks &recent) {
    TracksByLocation known = result.tracksByLocation;
    for (const std::string &location : result.locations) {
        if (known.contains(location)) continue;
        for (const auto &tracks : recent) {
            const auto it = tracks->find(location);
            if (it == tracks->end()) continue;
            known.insert(*it);
            break;
        }
    }
    return known;
}

} // namespace

// Main thread only, except stop.
struct SourceTaskState : std::enable_shared_from_this<SourceTaskState> {
    std::weak_ptr<SourceEngine::Core> core;
    bool ended = false;
    bool cancelled = false;
    std::atomic<bool> stop{false};  // set by cancel and shutdown; read by the prepare worker
    std::shared_ptr<OperationHandle> operation;
    TimerToken wait;  // for the rate limit
    std::function<void(ts_kind, const std::vector<TidalEntityView> &, uint32_t)> page;
    ResolvePrepare prepare;
    ResolveDone done;

    void clear() {
        page = nullptr;
        prepare = nullptr;
        done = nullptr;
        operation = nullptr;
        wait.reset();
    }

    void cancel();
};

using TaskPtr = std::shared_ptr<SourceTaskState>;

struct SourceEngine::Core : std::enable_shared_from_this<SourceEngine::Core> {
    explicit Core(SourceEngineDeps d)
        : deps(std::move(d)), prepares(deps.executor->makeLane("com.foobar2000.tidal.source.prepare", Priority::UserInitiated)) {}

    const SourceEngineDeps deps;
    const std::shared_ptr<Lane> prepares;
    std::set<TaskPtr> live;
    RecentTracks recent;
    bool closed = false;

    bool quitting() const { return closed || isQuitting(); }

    ts_state state() const { return sourceState(deps.hasSession(), deps.lastRefresh()); }

    TidalSourceStatus statusOf(const std::optional<Failure> &failure) const {
        return sourceStatus(failure, deps.hasSession(), deps.lastRefresh());
    }

    TaskPtr newTask() {
        const TaskPtr task = std::make_shared<SourceTaskState>();
        task->core = weak_from_this();
        if (quitting()) {
            task->ended = true;
        } else {
            live.insert(task);
        }
        return task;
    }

    // The one way to complete a task. After a cancel it says cancelled, also when
    // an earlier ending was already on its way to main.
    void finish(const TaskPtr &task, ts_status status, const std::string &message) {
        if (task->ended || quitting()) return;
        task->ended = true;
        const bool cancelled = task->cancelled;
        const auto done = std::move(task->done);
        task->clear();
        live.erase(task);
        if (!done) return;
        if (cancelled) {
            done(ts_status_cancelled, std::string());
        } else {
            done(status, message);
        }
    }

    void finishLater(TaskPtr task, ts_status status, std::string message) {
        deps.executor->postMain([self = shared_from_this(), task = std::move(task), status, message = std::move(message)] {
            self->finish(task, status, message);
        });
    }

    // Calls `run` now, or once a short rate limit has passed; ends the task
    // instead when it can't start. `waited` is the time spent waiting so far.
    void start(const TaskPtr &task, bool sendsRequest, bool isResolve, const Task &run, double waited = 0) {
        const auto fail = [&](ts_status status) {
            finishLater(task, status, isResolve ? resolveMessage(status) : std::string());
        };
        if (state() != ts_state_ready) return fail(ts_status_signed_out);
        const double delay = sendsRequest ? deps.rateLimitDelay() : 0;
        if (delay <= 0) return run();
        if (waited + delay > kSourceMaxRateLimitWait) return fail(ts_status_rate_limited);
        const double wait = delay + kRateLimitMargin;
        const Millis rounded(static_cast<Millis::rep>(std::ceil(wait * 1000)));
        task->wait = deps.executor->after(rounded, [=, self = shared_from_this()] {
            // A cancel has its own completion on the way.
            if (task->ended || task->cancelled || self->quitting()) return;
            self->start(task, sendsRequest, isResolve, run, waited + wait);
        });
    }

    void remember(const ListOf<Track> &tracks, const std::vector<TidalEntityView> &rows) {
        if (rows.empty()) return;
        TracksByLocation byLocation;
        for (std::size_t i = 0; i < rows.size(); ++i) {
            if (!rows[i].location.empty()) byLocation[rows[i].location] = tracks[i];
        }
        recent.push_front(std::make_shared<const TracksByLocation>(std::move(byLocation)));
        if (recent.size() > kRecentSearches) recent.pop_back();
    }

    void deliverSearch(const TaskPtr &task, uint32_t kinds, std::size_t limit, const SearchResults &found) {
        // A copy: a page may end the task, which clears its callbacks.
        const auto page = task->page;
        for (const KindRow &row : kKinds) {
            if (!(kinds & (1u << row.kind))) continue;
            if (task->cancelled || task->ended || quitting()) break;
            std::vector<TidalEntityView> rows;
            std::int64_t reported = -1;
            switch (row.serviceKind) {
                case SearchTracks:
                    rows = firstRows(found.tracks.items, limit, entityViewForTrack);
                    reported = found.tracks.total;
                    remember(found.tracks.items, rows);
                    break;
                case SearchAlbums:
                    rows = firstRows(found.albums.items, limit, entityViewForAlbum);
                    reported = found.albums.total;
                    break;
                case SearchArtists:
                    rows = firstRows(found.artists.items, limit, entityViewForArtist);
                    reported = found.artists.total;
                    break;
                case SearchPlaylists:
                    rows = firstRows(found.playlists.items, limit, entityViewForPlaylist);
                    reported = found.playlists.total;
                    break;
            }
            if (page) page(row.kind, rows, sourceTotal(reported, found.count(row.serviceKind)));
        }
        finish(task, task->cancelled ? ts_status_cancelled : ts_status_ok, std::string());
    }

    void runSearch(const TaskPtr &task, const std::string &text, uint32_t kinds, uint32_t limit) {
        SearchKinds serviceKinds = 0;
        for (const KindRow &row : kKinds) {
            if (kinds & (1u << row.kind)) serviceKinds |= row.serviceKind;
        }
        if (serviceKinds == 0) return finishLater(task, ts_status_ok, std::string());
        const std::int64_t asked = std::clamp<std::int64_t>(limit, 1, kMaxRowsPerKind);
        task->operation = deps.search->search(
            {.text = text, .kinds = serviceKinds, .limit = asked},
            [=, self = shared_from_this()](const Shared<SearchResults> &results, const std::optional<Failure> &failure) {
                if (task->ended || self->quitting()) return;
                if (task->cancelled) return self->finish(task, ts_status_cancelled, std::string());
                if (failure) {
                    const TidalSourceStatus status = self->statusOf(failure);
                    logInfo(("TIDAL search failed: " + status.message).c_str());
                    return self->finish(task, status.status, status.shown);
                }
                self->deliverSearch(task, kinds, limit, *results);
            });
    }

    void prepareResolved(const TaskPtr &task, std::shared_ptr<const ResolveResult> result) {
        // The worker owns the prepare from here, so nothing of it is left once
        // the lane has drained.
        const auto prepare = std::make_shared<ResolvePrepare>(std::exchange(task->prepare, nullptr));
        prepares->post([self = shared_from_this(), task, result = std::move(result), prepare, searched = recent] {
            {
                const std::function<bool()> shouldStop = [task] { return task->stop.load() || isQuitting(); };
                const ResolvePrepare work = std::exchange(*prepare, nullptr);
                if (work && !shouldStop()) work({result->locations, knownTracks(*result, searched)}, shouldStop);
            }
            self->finishLater(task, ts_status_ok, result->message);
        });
    }

    void runResolve(const TaskPtr &task, const std::vector<ResolveRef> &refs) {
        if (refs.empty()) return finishLater(task, ts_status_ok, std::string());
        task->operation = deps.resolve->resolve(refs, [=, self = shared_from_this()](const std::shared_ptr<const ResolveResult> &result,
                                                                                     const std::optional<Failure> &failure) {
            if (task->ended || self->quitting()) return;
            if (task->cancelled) return self->finish(task, ts_status_cancelled, std::string());
            if (failure) {
                const TidalSourceStatus status = self->statusOf(failure);
                logInfo(("TIDAL resolve failed: " + status.message).c_str());
                return self->finish(task, status.status, status.shown.empty() ? resolveMessage(status.status) : status.shown);
            }
            self->prepareResolved(task, result);
        });
    }

    void shutdown() {
        closed = true;
        const std::set<TaskPtr> tasks = std::exchange(live, {});
        for (const TaskPtr &task : tasks) {
            const auto operation = task->operation;
            task->ended = true;
            task->stop = true;
            task->clear();
            if (operation) operation->cancel();
        }
        recent.clear();
        // A prepare already running or queued sees its stop flag; wait it out,
        // so none touches foobar2000 after on_quit. One whose task was
        // cancelled before is caught here too.
        prepares->runAndWait([] {});
    }
};

void SourceTaskState::cancel() {
    if (ended || cancelled) return;
    cancelled = true;
    stop = true;
    // The services answer a cancel through the main thread, never inside it.
    if (operation) operation->cancel();
    if (const auto engine = core.lock()) engine->finishLater(shared_from_this(), ts_status_cancelled, std::string());
}

SourceTask::SourceTask(std::shared_ptr<SourceTaskState> state) : state_(std::move(state)) {}

void SourceTask::cancel() { state_->cancel(); }

SourceEngine::SourceEngine(SourceEngineDeps deps) : core_(std::make_shared<Core>(std::move(deps))) {}

ts_state SourceEngine::state() const { return core_->state(); }

std::shared_ptr<SourceTask> SourceEngine::search(std::string text, uint32_t kinds, uint32_t limit, SourceSearchSink sink) {
    const TaskPtr task = core_->newTask();
    const auto handle = std::make_shared<SourceTask>(task);
    if (task->ended) return handle;
    task->page = std::move(sink.page);
    task->done = std::move(sink.done);

    uint32_t known = 0;
    for (const KindRow &row : kKinds) known |= kinds & (1u << row.kind);
    Core *const core = core_.get();  // alive in run: start() is its own method
    core->start(task, known != 0, false,
                [core, task, text = std::move(text), known, limit] { core->runSearch(task, text, known, limit); });
    return handle;
}

std::shared_ptr<SourceTask> SourceEngine::resolve(std::vector<ResolveRef> refs, ResolvePrepare prepare, ResolveDone done) {
    const TaskPtr task = core_->newTask();
    const auto handle = std::make_shared<SourceTask>(task);
    if (task->ended) return handle;
    task->prepare = std::move(prepare);
    task->done = std::move(done);

    // Track refs resolve without asking TIDAL, so a rate limit is no reason to
    // refuse them.
    const bool sendsRequest = std::ranges::any_of(refs, [](const ResolveRef &ref) { return ref.kind != ts_kind_track; });
    Core *const core = core_.get();
    core->start(task, sendsRequest, true, [core, task, refs = std::move(refs)] { core->runResolve(task, refs); });
    return handle;
}

void SourceEngine::shutdown() { core_->shutdown(); }

JL_COMPONENT_END
