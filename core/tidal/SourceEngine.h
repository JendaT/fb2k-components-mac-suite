//
//  SourceEngine.h
//
//  TIDAL's search source without the SDK: runs a host's searches and resolves
//  through SearchService and ResolveService and keeps the delivery rules of
//  shared/jl_source_api.h. The provider only converts types.
//
//  Every method and every callback is on the main thread, except
//  ResolvePrepare. For each task:
//  - nothing is called inside the search(), resolve() or cancel() call;
//  - the completion comes exactly once, last, also after a cancel, and no
//    page comes after a cancel;
//  - nothing is called once foobar2000 is quitting or after shutdown().
//

#pragma once

#include "tidal/ResolveService.h"

JL_COMPONENT_BEGIN(tidal)

// Longest a task waits for the rate limiter before it ends rate_limited, in
// seconds. A waiting task takes no request slot.
inline constexpr double kSourceMaxRateLimitWait = 3.0;

struct SourceSearchSink {
    // The rows live for the call only.
    std::function<void(ts_kind kind, const std::vector<TidalEntityView> &rows, uint32_t total)> page;
    std::function<void(ts_status status, const std::string &message)> done;
};

struct SourceEngineDeps {
    std::shared_ptr<Executor> executor;
    std::shared_ptr<const SearchService> search;
    std::shared_ptr<const ResolveService> resolve;
    SessionCheck hasSession;
    std::function<TidalRefresh()> lastRefresh;
    std::function<double()> rateLimitDelay;  // seconds until TIDAL may be asked again; 0 = now
};

struct ResolvedTracks {
    // tidal://track/<id>, in play order.
    std::vector<std::string> locations;
    // The tracks known for them: those fetched for this resolve and those of
    // the last searches' rows. A location may be missing here.
    TracksByLocation tracksByLocation;
};

// Runs once per successful resolve, before its completion, on the engine's own
// serial lane. It must never wait for the main thread, and must return soon
// after shouldStop() turns true: shutdown() waits for it.
using ResolvePrepare = std::function<void(const ResolvedTracks &tracks, const std::function<bool()> &shouldStop)>;
using ResolveDone = std::function<void(ts_status status, const std::string &message)>;

// The provider's guard over a host's sink, main thread: one completion, no page
// after a cancel, and a completion after a cancel says cancelled. The engine
// keeps these rules for its own tasks; the provider needs them for what the
// engine never saw: a search() or resolve() that threw before the engine
// returned a task, whose failure is still on its way to main when the host
// cancels.
class SourceDelivery {
public:
    // Idempotent; also after the completion.
    void cancel() { cancelled_ = true; }

    // Whether a page may go to the host now.
    bool mayPage() const { return !completed_ && !cancelled_; }

    // Whether the completion goes to the host: true once only. After a cancel
    // it turns `status` into cancelled and clears `message`.
    bool complete(ts_status &status, std::string &message) {
        if (completed_) return false;
        completed_ = true;
        if (cancelled_) {
            status = ts_status_cancelled;
            message.clear();
        }
        return true;
    }

private:
    bool completed_ = false;
    bool cancelled_ = false;
};

struct SourceTaskState;

class SourceTask {
public:
    explicit SourceTask(std::shared_ptr<SourceTaskState> state);
    // Idempotent; the completion follows a hop later.
    void cancel();

private:
    std::shared_ptr<SourceTaskState> state_;
};

class SourceEngine {
public:
    explicit SourceEngine(SourceEngineDeps deps);

    // Property reads only.
    ts_state state() const;

    // Both always return a task. The engine keeps a running one alive until it
    // ends: dropping it doesn't cancel. `kinds` is a mask of 1 << ts_kind;
    // kinds TIDAL doesn't have are ignored. `limit` is rows per kind.
    std::shared_ptr<SourceTask> search(std::string text, uint32_t kinds, uint32_t limit, SourceSearchSink sink);
    std::shared_ptr<SourceTask> resolve(std::vector<ResolveRef> refs, ResolvePrepare prepare, ResolveDone done);

    // Drops every task without a callback and returns once no prepare is
    // running. Later calls start nothing.
    void shutdown();

private:
    struct Core;
    friend struct SourceTaskState;
    std::shared_ptr<Core> core_;
};

JL_COMPONENT_END
