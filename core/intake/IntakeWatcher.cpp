//
//  IntakeWatcher.cpp
//  foo_jl_intake
//

#include "intake/IntakeWatcher.h"

#include "intake/IntakeLog.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <mutex>

JL_COMPONENT_BEGIN(intake)

namespace {

// RootChanged is not listed: it arrives only with
// kFSEventStreamCreateFlagWatchRoot, which the stream does not use (see
// the header). A watched folder that moves is a directory event instead.
constexpr uint32_t kRescanFlags = fsevent::kMustScanSubDirs | fsevent::kUserDropped | fsevent::kKernelDropped |
                                  fsevent::kMount | fsevent::kUnmount;

// A directory renamed, moved or removed. FSEvents keeps item flags sticky
// for a while, so a later event on the same folder may repeat them: at
// worst one more coalesced load.
constexpr uint32_t kDirectoryMoveFlags = fsevent::kItemRenamed | fsevent::kItemRemoved;

} // anonymous namespace

struct IntakeWatcher::Impl : std::enable_shared_from_this<IntakeWatcher::Impl> {
    Impl(WatchHost h, Handler f, WatcherOptions o, EventSink s)
        : host(std::move(h)), options(o), hasSink(static_cast<bool>(s)),
          lane(host.executor->makeLane("com.foobar2000.intake.watch", Priority::Utility)),
          window(o.quietSeconds, o.maxWaitSeconds), builder(host.style), handler(std::move(f)), sink(std::move(s)) {}

    const WatchHost host;
    const WatcherOptions options;
    const bool hasSink;  // a sink was given: only then are events collected for it
    const std::shared_ptr<Lane> lane;
    std::atomic<bool> stopped{false};

    // Lane only.
    struct Retiring {  // replaced, flushed, released after a delay
        std::unique_ptr<WatchStream> stream;
        TimerToken release;
    };
    std::unique_ptr<WatchStream> stream;
    std::vector<Retiring> retiring;
    std::vector<std::string> paths;
    WatchEventId since = kWatchSinceNow;     // where the next stream starts
    DebounceWindow window;
    WatchBatchBuilder builder;
    TimerToken timer;

    // Held while the handler or the sink runs, so stop() returns only after
    // a running call finished. Recursive: stop() from inside the handler
    // must not deadlock.
    std::recursive_mutex handlerMutex;
    Handler handler;
    EventSink sink;
    bool calling = false;  // the handler or the sink runs

    mutable std::mutex statsMutex;
    WatcherStats stats;

    // --- stream ---

    void startStream() {
        // A weak reference: events that arrive after the last owner let go do
        // nothing. The lane takes it, so that the last owner is never the
        // thread the events come on.
        std::string error;
        stream = host.streams->start(
            paths, since, options.latencySeconds,
            [lane = lane, weak = weak_from_this()](std::vector<WatchEvent> events) {
                lane->post([weak, events = std::move(events)] {
                    if (std::shared_ptr<Impl> self = weak.lock()) self->onEvents(events);
                });
            },
            error);
        if (!stream) {
            noteStartFailure(error);
            return;
        }
        {
            std::lock_guard<std::mutex> lock(statsMutex);
            stats.streamStarts++;
            stats.streamRunning = true;
            stats.sinceEventId = since;
        }
        logInfo("watching " + std::to_string(paths.size()) + " folder(s) for sidecar changes");
        if (isLogEnabled(LogLevel::Debug)) {
            std::string line = "watch:";
            for (const std::string &p : paths) line += " " + p;
            line += since == kWatchSinceNow ? std::string(" (from now)")
                                            : " (replaying since event " + std::to_string(since) + ")";
            logDebug(line);
        }
    }

    void noteStartFailure(const std::string &what) {
        {
            std::lock_guard<std::mutex> lock(statsMutex);
            stats.streamStartFailures++;
            stats.streamRunning = false;
        }
        logError(what + " for " + std::to_string(paths.size()) +
                 " folder(s); sidecar changes need Refresh until the next watch change");
    }

    // Every stream, the current one and the retiring ones (stop()).
    void releaseStream() {
        retiring.clear();
        if (!stream) return;
        stream.reset();
        std::lock_guard<std::mutex> lock(statsMutex);
        stats.streamRunning = false;
    }

    // A replaced stream: flushed now, so what sits in its latency buffer is
    // delivered, and released once that had time to arrive.
    void retireStream(std::unique_ptr<WatchStream> old) {
        old->flush();
        const WatchStream *const which = old.get();
        const Millis delay(static_cast<Millis::rep>(std::ceil((options.latencySeconds + 0.5) * 1000)));
        TimerToken release = lane->after(delay, [weak = weak_from_this(), which] {
            std::shared_ptr<Impl> self = weak.lock();
            if (!self) return;
            std::erase_if(self->retiring, [which](const Retiring &r) { return r.stream.get() == which; });
        });
        retiring.push_back({std::move(old), std::move(release)});
    }

    // `sinceEventId` applies only when a stream is created here: an
    // unchanged set keeps its running stream (see the header). No batch of
    // its own: what changed before the start comes as replayed events.
    void applyPaths(std::vector<std::string> next, WatchEventId sinceEventId, bool force) {
        if (stopped) return;
        std::sort(next.begin(), next.end());
        next.erase(std::unique(next.begin(), next.end()), next.end());
        const bool same = next == paths && (stream != nullptr || paths.empty());
        if (same && !force) return;
        std::unique_ptr<WatchStream> previous = std::move(stream);
        paths = std::move(next);
        since = sinceEventId;
        {
            std::lock_guard<std::mutex> lock(statsMutex);
            stats.paths = paths;
            stats.streamRunning = false;
        }
        if (paths.empty()) {
            logDebug("watch: no folders, no stream");
        } else {
            startStream();
        }
        // After the new stream started: no gap between the two.
        if (previous) retireStream(std::move(previous));
    }

    // --- events ---

    void onEvents(const std::vector<WatchEvent> &events) {
        if (stopped) return;
        if (hasSink) passToSink(events);
        bool relevant = false;
        for (const WatchEvent &e : events) {
            // The end of a replay (the stream was created with an event id):
            // a marker on the watched path, not a change.
            if (e.flags & fsevent::kHistoryDone) {
                {
                    std::lock_guard<std::mutex> lock(statsMutex);
                    stats.historyDone++;
                }
                logDebug("watch: replay done");
                continue;
            }
            if (e.flags & kRescanFlags) {
                builder.addRescan();
                relevant = true;
                continue;
            }
            if ((e.flags & fsevent::kItemIsDir) && (e.flags & kDirectoryMoveFlags)) {
                if (builder.addDirectory(e.path)) relevant = true;
                continue;
            }
            if (builder.addPath(e.path)) relevant = true;
        }
        if (!relevant) return;
        if (window.add(host.now())) arm();
    }

    // B12: the whole callback, unfiltered (see the header).
    void passToSink(const std::vector<WatchEvent> &events) {
        std::lock_guard<std::recursive_mutex> lock(handlerMutex);
        if (stopped || !sink) return;
        std::vector<AutoScanEvent> views;
        views.reserve(events.size());
        for (const WatchEvent &e : events) views.push_back({e.path, e.flags, e.id});
        calling = true;
        sink(views);
        calling = false;
    }

    // Rounded up: a timer that fired before the window is due would only be
    // set again.
    void arm() {
        const auto left = std::max(window.due() - host.now(), DebounceWindow::Duration::zero());
        timer = lane->after(std::chrono::ceil<Millis>(left), [weak = weak_from_this()] {
            if (std::shared_ptr<Impl> self = weak.lock()) self->onTimer();
        });
    }

    void onTimer() {
        if (stopped) return;
        if (window.fire(host.now())) {
            deliver();
        } else if (window.pending()) {
            arm();
        }
    }

    void deliver() {
        WatchBatch batch = builder.take();
        if (batch.empty()) return;
        std::lock_guard<std::recursive_mutex> lock(handlerMutex);
        if (stopped || !handler) return;
        {
            std::lock_guard<std::mutex> statsLock(statsMutex);
            stats.batchesDelivered++;
        }
        calling = true;
        handler(std::move(batch));
        calling = false;
    }
};

IntakeWatcher::IntakeWatcher(WatchHost host, Handler handler, WatcherOptions options, EventSink sink)
    : impl_(std::make_shared<Impl>(std::move(host), std::move(handler), options, std::move(sink))) {}

IntakeWatcher::~IntakeWatcher() {
    stop();
}

void IntakeWatcher::setPaths(std::vector<std::string> paths, WatchEventId sinceEventId) {
    if (impl_->stopped) return;
    impl_->lane->post([impl = impl_, paths = std::move(paths), sinceEventId]() mutable {
        impl->applyPaths(std::move(paths), sinceEventId, false);
    });
}

void IntakeWatcher::restart(WatchEventId sinceEventId) {
    if (impl_->stopped) return;
    impl_->lane->post([impl = impl_, sinceEventId] { impl->applyPaths(impl->paths, sinceEventId, true); });
}

void IntakeWatcher::stop() {
    // Kept here: the handler may own the watcher, and it goes below.
    const std::shared_ptr<Impl> impl = impl_;
    if (impl->stopped.exchange(true)) return;
    bool insideHandler;
    {
        std::lock_guard<std::recursive_mutex> lock(impl->handlerMutex);
        insideHandler = impl->calling;  // another thread's call would hold the mutex
        impl->handler = nullptr;
        impl->sink = nullptr;
    }
    impl->lane->post([impl] {
        impl->releaseStream();
        impl->timer.reset();
        impl->window.reset();
        impl->builder.take();
    });
    if (insideHandler) return;
    if (!impl->lane->waitIdle(Millis(250))) {
        logInfo("watch: the stream is still being set up; it is released as soon as that ends");
    }
}

WatcherStats IntakeWatcher::stats() const {
    std::lock_guard<std::mutex> lock(impl_->statsMutex);
    return impl_->stats;
}

JL_COMPONENT_END
