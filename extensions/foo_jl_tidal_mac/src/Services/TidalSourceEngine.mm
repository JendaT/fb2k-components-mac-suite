//
//  TidalSourceEngine.mm
//  foo_jl_tidal_mac
//

#import "TidalSourceEngine.h"
#import "../Core/TidalErrors.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"
#include <algorithm>
#include <atomic>
#include <deque>
#include <set>
#include <utility>

namespace tidal {

namespace {

constexpr NSInteger kMaxRowsPerKind = 50;
// Searches whose delivered tracks are kept for a later resolve of their rows.
constexpr size_t kRecentSearches = 8;
// Added to a rate-limit wait, so the timer doesn't fire just before its end.
constexpr double kRateLimitMargin = 0.05;

struct KindRow {
    ts_kind kind;
    JLTidalSearchKinds serviceKind;
};
// Also the order of the pages.
constexpr KindRow kKinds[] = {
    {ts_kind_track, JLTidalSearchKindTracks},
    {ts_kind_album, JLTidalSearchKindAlbums},
    {ts_kind_artist, JLTidalSearchKindArtists},
    {ts_kind_playlist, JLTidalSearchKindPlaylists},
};

template <class Model>
std::vector<TidalEntityView> firstRows(const ListOf<Model> &items, size_t limit, TidalEntityView (*map)(const Model &)) {
    std::vector<TidalEntityView> rows;
    const size_t count = std::min(items.size(), limit);
    rows.reserve(count);
    for (size_t i = 0; i < count; ++i) rows.push_back(map(*items[i]));
    return rows;
}

} // namespace

// Main thread only, except stop.
struct SourceTaskState : std::enable_shared_from_this<SourceTaskState> {
    std::weak_ptr<SourceEngine::Core> core;
    bool ended = false;
    bool cancelled = false;
    std::atomic<bool> stop{false};  // set by cancel and shutdown; read by the prepare worker
    JLTidalOperationHandle *operation = nil;
    std::function<void(ts_kind, const std::vector<TidalEntityView> &, uint32_t)> page;
    ResolvePrepare prepare;
    std::function<void(ts_status, const std::string &)> done;

    void clear() {
        page = nullptr;
        prepare = nullptr;
        done = nullptr;
        operation = nil;
    }

    void cancel();
};

using TaskPtr = std::shared_ptr<SourceTaskState>;

// Methods whose blocks outlive the call take their arguments by value: a block
// captures a reference parameter as the reference, which would dangle.
struct SourceEngine::Core : std::enable_shared_from_this<SourceEngine::Core> {
    SourceEngineDeps deps;
    dispatch_queue_t prepareQueue;
    std::set<TaskPtr> live;
    std::deque<NSDictionary<NSString *, JLTidalTrack *> *> recent;  // newest first
    bool closed = false;

    bool quitting() const { return closed || isQuitting(); }

    ts_state state() const { return sourceState(deps.hasSession(), deps.lastRefresh()); }

    TidalSourceStatus statusOf(NSError *error) const {
        return sourceStatus(JLTidalFailure(error), deps.hasSession(), deps.lastRefresh());
    }

    TaskPtr newTask() {
        TaskPtr task = std::make_shared<SourceTaskState>();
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
        auto done = std::move(task->done);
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
        auto self = shared_from_this();
        dispatch_async(dispatch_get_main_queue(), ^{
            self->finish(task, status, message);
        });
    }

    // Calls `run` now, or once a short rate limit has passed; ends the task
    // instead when it can't start. `waited` is the time spent waiting so far.
    void start(TaskPtr task, bool sendsRequest, bool isResolve, std::function<void()> run,
               double waited = 0) {
        auto fail = [&](ts_status status) {
            finishLater(task, status, isResolve ? resolveMessage(status) : std::string());
        };
        if (state() != ts_state_ready) {
            fail(ts_status_signed_out);
            return;
        }
        const double delay = sendsRequest ? deps.rateLimitDelay() : 0;
        if (delay <= 0) {
            run();
            return;
        }
        if (waited + delay > kSourceMaxRateLimitWait) {
            fail(ts_status_rate_limited);
            return;
        }
        auto self = shared_from_this();
        const double wait = delay + kRateLimitMargin;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            // A cancel has its own completion on the way.
            if (task->ended || task->cancelled || self->quitting()) return;
            self->start(task, sendsRequest, isResolve, run, waited + wait);
        });
    }

    void remember(NSArray<JLTidalTrack *> *tracks, const std::vector<TidalEntityView> &rows) {
        if (rows.empty()) return;
        NSMutableDictionary<NSString *, JLTidalTrack *> *byLocation = [NSMutableDictionary dictionary];
        for (size_t i = 0; i < rows.size(); ++i) {
            NSString *location = [NSString stringWithUTF8String:rows[i].location.c_str()];
            if (location.length) byLocation[location] = tracks[i];
        }
        recent.push_front([byLocation copy]);
        if (recent.size() > kRecentSearches) recent.pop_back();
    }

    void deliverSearch(const TaskPtr &task, uint32_t kinds, size_t limit, JLTidalSearchResults *results) {
        // A copy: a page may end the task, which clears its callbacks.
        const auto page = task->page;
        const SearchResults found = results ? results.core : SearchResults{};
        for (const KindRow &row : kKinds) {
            if (!(kinds & (1u << row.kind))) continue;
            if (task->cancelled || task->ended || quitting()) break;
            std::vector<TidalEntityView> rows;
            std::int64_t reported = -1;
            switch (row.kind) {
                case ts_kind_track:
                    rows = firstRows(found.tracks.items, limit, entityViewForTrack);
                    reported = found.tracks.total;
                    remember(results.tracks, rows);
                    break;
                case ts_kind_album:
                    rows = firstRows(found.albums.items, limit, entityViewForAlbum);
                    reported = found.albums.total;
                    break;
                case ts_kind_artist:
                    rows = firstRows(found.artists.items, limit, entityViewForArtist);
                    reported = found.artists.total;
                    break;
                default:
                    rows = firstRows(found.playlists.items, limit, entityViewForPlaylist);
                    reported = found.playlists.total;
                    break;
            }
            if (page) page(row.kind, rows, sourceTotal(reported, found.count(static_cast<SearchKinds>(row.serviceKind))));
        }
        finish(task, task->cancelled ? ts_status_cancelled : ts_status_ok, std::string());
    }

    void runSearch(TaskPtr task, NSString *text, uint32_t kinds, uint32_t limit) {
        JLTidalSearchKinds serviceKinds = 0;
        for (const KindRow &row : kKinds) {
            if (kinds & (1u << row.kind)) serviceKinds |= row.serviceKind;
        }
        if (serviceKinds == 0) {
            finishLater(task, ts_status_ok, std::string());
            return;
        }
        auto self = shared_from_this();
        const NSInteger asked = std::clamp<NSInteger>((NSInteger)limit, 1, kMaxRowsPerKind);
        task->operation = [deps.search searchText:text kinds:serviceKinds limit:asked offset:0 generation:0
                                       completion:^(JLTidalSearchResults *results, NSError *error, NSUInteger) {
            if (task->ended || self->quitting()) return;
            if (task->cancelled) {
                self->finish(task, ts_status_cancelled, std::string());
                return;
            }
            if (error) {
                const TidalSourceStatus status = self->statusOf(error);
                logInfo(("TIDAL search failed: " + status.message).c_str());
                self->finish(task, status.status, status.shown);
                return;
            }
            self->deliverSearch(task, kinds, limit, results);
        }];
    }

    void prepareResolved(TaskPtr task, JLTidalResolveResult *result) {
        auto self = shared_from_this();
        const std::string message = result.message.length ? std::string(result.message.UTF8String) : std::string();
        // The worker owns the prepare from here, so nothing of it is left once
        // the queue has drained.
        const auto prepare = std::make_shared<ResolvePrepare>(
            std::exchange(task->prepare, nullptr));
        NSArray<NSDictionary<NSString *, JLTidalTrack *> *> *searched = recentSnapshot();
        dispatch_async(prepareQueue, ^{
            @autoreleasepool {
                const std::function<bool()> shouldStop = [task] { return task->stop.load() || isQuitting(); };
                const ResolvePrepare work = std::exchange(*prepare, nullptr);
                if (work && !shouldStop()) {
                    ResolvedTracks tracks;
                    tracks.locations = result.locations;
                    tracks.tracksByLocation = knownTracks(result, searched);
                    work(tracks, shouldStop);
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self->finish(task, task->cancelled ? ts_status_cancelled : ts_status_ok,
                             task->cancelled ? std::string() : message);
            });
        });
    }

    NSArray<NSDictionary<NSString *, JLTidalTrack *> *> *recentSnapshot() const {
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *tracks : recent) [out addObject:tracks];
        return out;
    }

    static NSDictionary<NSString *, JLTidalTrack *> *knownTracks(
        JLTidalResolveResult *result, NSArray<NSDictionary<NSString *, JLTidalTrack *> *> *searched) {
        NSMutableDictionary<NSString *, JLTidalTrack *> *known = [result.tracksByLocation mutableCopy];
        for (NSString *location in result.locations) {
            if (known[location]) continue;
            for (NSDictionary<NSString *, JLTidalTrack *> *tracks in searched) {
                JLTidalTrack *track = tracks[location];
                if (!track) continue;
                known[location] = track;
                break;
            }
        }
        return known;
    }

    void runResolve(TaskPtr task, NSArray<JLTidalResolveRef *> *refs) {
        if (refs.count == 0) {
            finishLater(task, ts_status_ok, std::string());
            return;
        }
        auto self = shared_from_this();
        task->operation = [deps.resolve resolveRefs:refs
                                         completion:^(JLTidalResolveResult *result, NSError *error) {
            if (task->ended || self->quitting()) return;
            if (task->cancelled) {
                self->finish(task, ts_status_cancelled, std::string());
                return;
            }
            if (error) {
                const TidalSourceStatus status = self->statusOf(error);
                logInfo(("TIDAL resolve failed: " + status.message).c_str());
                self->finish(task, status.status,
                             status.shown.empty() ? resolveMessage(status.status) : status.shown);
                return;
            }
            self->prepareResolved(task, result);
        }];
    }

    void shutdown() {
        closed = true;
        const std::set<TaskPtr> tasks = std::move(live);
        live.clear();
        for (const TaskPtr &task : tasks) {
            JLTidalOperationHandle *operation = task->operation;
            task->ended = true;
            task->stop = true;
            task->clear();
            [operation cancel];
        }
        recent.clear();
        // A prepare already running or queued sees its stop flag; wait it out,
        // so none touches foobar2000 after on_quit. One whose task was
        // cancelled before is caught here too.
        dispatch_sync(prepareQueue, ^{});
    }
};

void SourceTaskState::cancel() {
    if (ended || cancelled) return;
    cancelled = true;
    stop = true;
    // The services answer a cancel through the main queue, never inside it.
    [operation cancel];
    if (auto engine = core.lock()) engine->finishLater(shared_from_this(), ts_status_cancelled, std::string());
}

SourceTask::SourceTask(std::shared_ptr<SourceTaskState> state) : m_state(std::move(state)) {}

void SourceTask::cancel() {
    m_state->cancel();
}

SourceEngine::SourceEngine(SourceEngineDeps deps) : m_core(std::make_shared<Core>()) {
    m_core->deps = std::move(deps);
    m_core->prepareQueue = dispatch_queue_create(
        "com.foobar2000.tidal.source.prepare",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
}

ts_state SourceEngine::state() const {
    return m_core->state();
}

std::shared_ptr<SourceTask> SourceEngine::search(NSString *text, uint32_t kinds, uint32_t limit,
                                                 SourceSearchSink sink) {
    TaskPtr task = m_core->newTask();
    auto handle = std::make_shared<SourceTask>(task);
    if (task->ended) return handle;
    task->page = std::move(sink.page);
    task->done = std::move(sink.done);

    uint32_t known = 0;
    for (const KindRow &row : kKinds) known |= kinds & (1u << row.kind);
    NSString *query = [text copy];
    Core *core = m_core.get();  // alive in run: start() is its own method
    core->start(task, known != 0, false, [core, task, query, known, limit] {
        core->runSearch(task, query, known, limit);
    });
    return handle;
}

std::shared_ptr<SourceTask> SourceEngine::resolve(NSArray<JLTidalResolveRef *> *refs, ResolvePrepare prepare,
                                                  ResolveDone done) {
    TaskPtr task = m_core->newTask();
    auto handle = std::make_shared<SourceTask>(task);
    if (task->ended) return handle;
    task->prepare = std::move(prepare);
    task->done = std::move(done);

    // Track refs resolve without asking TIDAL, so a rate limit is no reason to
    // refuse them.
    bool sendsRequest = false;
    for (JLTidalResolveRef *ref in refs) sendsRequest = sendsRequest || ref.kind != ts_kind_track;
    NSArray<JLTidalResolveRef *> *wanted = [refs copy];
    Core *core = m_core.get();
    core->start(task, sendsRequest, true, [core, task, wanted] { core->runResolve(task, wanted); });
    return handle;
}

void SourceEngine::shutdown() {
    m_core->shutdown();
}

} // namespace tidal
