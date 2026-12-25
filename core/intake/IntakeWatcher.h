//
//  IntakeWatcher.h
//  foo_jl_intake
//
//  Turns file events into batches for the loader (PLAN.md B4, 3.2, 3.5).
//  SDK-free; Integration (IntakeService) only owns its lifetime. The events
//  come from a WatchStream, which the system supplies: FSEvents on the Mac.
//
//  The stream: file-level events (kFSEventStreamCreateFlagFileEvents), 0.5 s
//  latency, handled on the watcher's own lane, starting at the
//  event id handed over with the paths (below). Each event path goes through
//  IntakeWatchFilter: only sidecar names count, and their directories are
//  collected (WatchBatchBuilder). A directory renamed, moved (Finder, the
//  Trash) or removed counts too, as itself: its sidecars move with it
//  without an event of their own. That includes a watched folder itself,
//  which FSEvents reports as a directory event on its own path. Events
//  FSEvents could not deliver one by one (MustScanSubDirs, UserDropped,
//  KernelDropped, Mount, Unmount) mark the batch "rescan". The HistoryDone
//  marker that ends a replay is not a change and is skipped. The stream is
//  not created with kFSEventStreamCreateFlagWatchRoot: that flag keeps the
//  watched folder and each of its ancestors open, which on a share would
//  keep the volume busy. Relevant events open or extend a debounce window
//  (IntakeDebounce: 1 s quiet, at most 3 s), and when it fires the handler
//  gets one WatchBatch. Nothing polls: with no events, nothing runs.
//
//  setPaths() hands over the watch set (IntakeWatchSet::streamPaths()) and
//  the event id the stream starts at; the stream is replaced only when the
//  set differs from the current one (the id of an unchanged set is
//  ignored), and an empty set means no stream. restart() replaces it with
//  the same paths (a volume mounted or unmounted). Stream creation runs on
//  the watcher's lane, never on the caller's thread: FSEvents may resolve
//  the paths it is given, which is I/O on a share for a network path.
//
//  No change between the loader's `status` and the stream goes unseen:
//  IntakeLoader takes FSEventsGetCurrentEventId() just before each `status`
//  call and hands that id over with the watch set built from the load, and
//  the stream is created with it as sinceWhen. FSEvents then replays what
//  happened since (sidecar writes, folder moves), through the same filter
//  as live events: only a relevant event in that gap costs a load, and a
//  start with nothing to replay costs none. With kWatchSinceNow (no id yet,
//  a restart() that came before its reload's `status`) the stream starts
//  from its creation. Network volumes (SMB) may keep no history to replay
//  (fseventsd keeps none for them; untested here): there the gap between
//  the `status` call and the stream's start (at startup, or when a new set
//  adds a folder there) stays open, and the next sidecar event there or
//  Refresh repairs a change made in it. Should FSEvents answer the request
//  with a rescan event instead, that is one more load.
//
//  Across a replacement the new stream starts before the old one stops,
//  and the old one is flushed (WatchStream::flush) and released about
//  latency + 0.5 s later, so events still in its latency buffer are
//  delivered. An event both streams report (live in the old one, replayed
//  by the new one) lands in one batch once, or costs one more coalesced
//  load.
//
//  stop() (on_quit, before the loader goes): from its return on, the
//  handler is never called again and is released; a handler call already
//  running finishes first. The stream (and any old one not yet released) is
//  released on the watcher's lane; stop() waits for that up to 250 ms and then
//  returns anyway, so a lane stuck in a stream creation on a stalled share
//  cannot hold up quitting (the release then follows when the lane frees).
//  Idempotent; the destructor calls it. Called from inside the handler (on
//  the watcher's lane) it does not deadlock, but cannot wait for the
//  release, which then runs right after the handler returns.
//
//  Event sink (B12, optional, given at construction): called on the
//  watcher's lane once per FSEvents callback with every event of it (path
//  as FSEvents spelled it, empty when it had none; flags; event id), before
//  the filter above looks at them, rescans and markers included. The paths
//  are valid for the call only. It never changes what reaches the handler,
//  and with no sink nothing is built. IntakeService feeds the auto-scan
//  from it (IntakeAutoScan autoScanHits). stop() treats it like the handler:
//  from its return on it is never called again and is released, and a call
//  already running finishes first.
//
//  Thread-safety: every public member may be called from any thread. The
//  handler and the sink run on the watcher's lane.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "common/Executor.h"
#include "intake/IntakeAutoScan.h"  // AutoScanEvent
#include "intake/IntakeDebounce.h"
#include "intake/IntakeWatchFilter.h"

JL_COMPONENT_BEGIN(intake)

// One file event, with FSEvents' flags (IntakeAutoScan fsevent) whatever the
// system. What the handler and the auto-scan need of them:
//  - A folder that was renamed, moved or removed has kItemIsDir, also when it
//    is no longer there to be looked at: without it the event counts as a
//    file's, and the sidecars that went with the folder go unnoticed.
//  - A rename is an event for the old name and one for the new, each with
//    kItemRenamed; the name on the other side of a watched folder has none.
//  - A file has kItemIsFile. kItemCreated without kItemModified, kItemRenamed,
//    kItemRemoved or kItemCloned says it is still being written, and holds the
//    auto-scan until an event with one of those comes for it.
//  - Events lost: kMustScanSubDirs, with the folder they were lost under or
//    with no path. The auto-scan takes it for new music there.
struct WatchEvent {
    std::string path;  // empty: the event had none
    uint32_t flags = 0;
    // Ids rise in the order things happened and come from the counter that
    // LoaderSettings::currentEventId and the auto-scan's mutes read: what
    // happened before a reading has an id up to it, what happens after it a
    // higher one, however late the event is sent.
    WatchEventId id = 0;
};

// The flags of the one event, without a path, that a stream sends first when
// it can't replay what happened since `since`: everything may have changed
// (the handler gets a rescan), but nothing is known to have arrived, so the
// auto-scan passes it over like the mounting of a volume. A stream from
// kWatchSinceNow sends none.
inline constexpr uint32_t kNoHistoryFlags = fsevent::kMount;

// Sends events until it is destroyed.
struct WatchStream {
    virtual ~WatchStream() = default;
    // Sends what it still holds back; doesn't wait for it.
    virtual void flush() = 0;
};

struct WatchStreams {
    virtual ~WatchStreams() = default;
    // Watches every folder of `paths` with all below it, from `since` on: it
    // replays what happened after that id, or watches already when it sends
    // the event of kNoHistoryFlags.
    // Null when that fails, with what in `error`. It runs on the watcher's
    // lane and may take long there; so do the stream's flush() and its end.
    // `onEvents` may be called on any thread, and once more after the end.
    virtual std::unique_ptr<WatchStream> start(const std::vector<std::string> &paths, WatchEventId since,
                                               double latencySeconds,
                                               std::function<void(std::vector<WatchEvent> events)> onEvents,
                                               std::string &error) = 0;
};

// The system the watcher runs on.
struct WatchHost {
    std::shared_ptr<Executor> executor;  // makes the watcher's lane
    std::shared_ptr<WatchStreams> streams;
    std::function<DebounceWindow::TimePoint()> now;
    path::Style style = path::kNative;
};

struct WatcherOptions {
    double latencySeconds = 0.5;  // an old stream is released latency + 0.5 s after its replacement started
    double quietSeconds = DebounceWindow::kQuietSeconds;
    double maxWaitSeconds = DebounceWindow::kMaxWaitSeconds;
};

struct WatcherStats {
    size_t streamStarts = 0;         // streams created and started
    size_t streamStartFailures = 0;  // WatchStreams::start failed
    size_t batchesDelivered = 0;     // handler calls
    size_t historyDone = 0;          // HistoryDone markers seen (replays finished)
    std::vector<std::string> paths;  // the current watch set
    WatchEventId sinceEventId = kWatchSinceNow;  // the current stream's sinceWhen
    bool streamRunning = false;
};

class IntakeWatcher {
public:
    using Handler = std::function<void(WatchBatch batch)>;
    // See the top of this file (B12).
    using EventSink = std::function<void(const std::vector<AutoScanEvent> &events)>;

    IntakeWatcher(WatchHost host, Handler handler, WatcherOptions options = WatcherOptions(), EventSink sink = nullptr);
    ~IntakeWatcher();
    IntakeWatcher(const IntakeWatcher &) = delete;
    IntakeWatcher &operator=(const IntakeWatcher &) = delete;

    // See the top of this file. Paths are sorted and deduplicated here.
    // `sinceEventId`: where a new stream starts (kWatchSinceNow: from now).
    void setPaths(std::vector<std::string> paths, WatchEventId sinceEventId = kWatchSinceNow);
    void restart(WatchEventId sinceEventId = kWatchSinceNow);
    void stop();

    WatcherStats stats() const;

    struct Impl;

private:
    std::shared_ptr<Impl> impl_;
};

JL_COMPONENT_END
