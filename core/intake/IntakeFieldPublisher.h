//
//  IntakeFieldPublisher.h
//  foo_jl_intake
//
//  The state behind the title-formatting fields %intake_status%,
//  %intake_target% and %intake_collection% (B13 item 4; doc 04
//  "Title-formatting fields") and the refreshes it owes the hosts.
//
//  value() (any thread, many at once): reads one immutable FieldState
//  (IntakeFieldState: the view and the volume table) through an atomic
//  pointer, with no lock and no shared_ptr copy, and thread-local scratch
//  buffers.
//
//  Publication (main thread only): a new FieldState is swapped in for every
//  view the loader publishes (it arrives on the loader queue and hops to
//  main) and for every volume table change. The state it replaces is
//  deleted on the main thread 10 s later, so no value() still running can hold
//  it; after shutdown() nothing is deleted any more.
//
//  "Used": an atomic flag set by the first value() or noteUsed(). Until then
//  no host holds a value, so nothing is diffed and nothing is refreshed:
//  users who never use the fields pay for one FieldState per publish, the
//  volume seed, and the learn check on decorated mac-volume rows (below)
//  only. The flag and the state pointer are both
//  sequentially consistent, so a publish either sees the flag (and diffs)
//  or the first call reads the new state.
//
//  Refresh (main thread): each publish after first use adds the rows that
//  may have changed to a FieldDirtySet. At most once per second (and 0.25 s
//  after the first change, to coalesce a burst), when that set holds
//  something, every playlist's rows are read once (Host::readRows), the
//  set is moved out with the volume table of that moment, the rows are
//  tested on a lane of their own, and FieldRows::refresh gets the
//  matching tracks (each once) back on the main thread. No call when nothing matched.
//  One Debug line per refresh: "fields: refreshed N of M playlist rows in X
//  ms (main thread Y ms)". Items in no playlist (a library viewer, the
//  Properties dialog) are not refreshed: they show the new values only
//  when their host formats them again for another reason.
//
//  Volume table (IntakeVolumeTable): seeded on another lane,
//  so a share that does not answer cannot block the main thread: for each
//  mount under /Volumes (Host::readMounts),
//  Host::canonicalPath("<mount>/") and Host::nativePath of
//  the "mac-volume://<UUID>/" it returns, each call timed (one Info line
//  for a call over 20 ms). The table is published on the main thread. Re-seeded on
//  every mount or unmount notification and on Refresh, coalesced with a
//  seed still running. Also learned from the decorate path
//  (noteNativePath), from the start: SimPlaylist keeps the
//  decorations of rows it drew and does not decorate them again when a
//  field is first used, so learning only after first use would leave a
//  stale volume id of rows already on screen unknown.
//
//  The system may still ask for values at exit: whoever makes the session's
//  publisher never destroys it.
//

#pragma once

#include "common/Base.h"
#include "common/Executor.h"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "intake/IntakeFieldState.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeView.h"
#include "intake/IntakeVolumeTable.h"

JL_COMPONENT_BEGIN(intake)

// Every playlist's rows, as one refresh reads them.
class FieldRows {
public:
    virtual ~FieldRows() = default;
    virtual size_t count() const = 0;
    virtual const char *path(size_t row) const = 0;   // null: nothing to test
    virtual const void *track(size_t row) const = 0;  // the same for every row of a track
    virtual void keep(size_t row) = 0;                // its track is to be refreshed; once per track
    virtual void releaseRows() = 0;                   // count() and the rows are not asked for again
    // Main thread, only when something was kept: the hosts format the kept
    // tracks again.
    virtual void refresh() = 0;
};

class FieldPublisher {
public:
    struct Host {
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        // Main thread.
        std::function<std::shared_ptr<FieldRows>()> readRows;
        // The seed's lane. The two paths: foobar2000's own form of a native
        // folder and back; "" when it has none. They may throw.
        MountReader readMounts;
        std::function<std::string(const std::string &native)> canonicalPath;
        std::function<std::string(const std::string &canonical)> nativePath;
    };
    explicit FieldPublisher(Host host);
    ~FieldPublisher();
    FieldPublisher(const FieldPublisher &) = delete;
    FieldPublisher &operator=(const FieldPublisher &) = delete;

    // Any thread: field `index` (IntakeFields) of the item `path` gives, valid
    // until this thread's next call. False: no value, no such field.
    // `readPath` runs only when a value may come of it.
    bool value(uint32_t index, const std::function<const char *()> &readPath, std::string_view &out);

    // Main thread, before the first publication: a field was asked for before
    // there was a publisher, so a host holds rows without a value.
    void noteUsed();

    // Main thread, on_init: starts the first volume seed.
    void start();

    // Any thread (the loader's lane): the view the loader just published.
    // Swapped in on the main thread, in publish order.
    void publishView(std::shared_ptr<const IntakeView> view);

    // Main thread: re-reads the mount table and re-seeds the volume table on
    // the seed's lane (a no-op before start and after shutdown).
    // `why` ("mount change", "refresh") is for the Debug line.
    void reseedVolumes(const char *why);

    // Any thread (decorate): `itemPath` was converted to `native` by
    // g_get_native_path (IntakeNativePath). A mac-volume row of a volume id the
    // table does not know teaches it the volume's root (published on the main
    // thread, and refreshed once the fields are used), whether or not a field
    // was used yet. For a row of a known volume: the id split, an atomic load
    // and an id lookup in a short table. For an id already on its way or
    // refused: that plus a short lock.
    void noteNativePath(const char *itemPath, const char *native);

    // Main thread, on_quit: no publication, refresh, seed or deletion after
    // this; value() keeps answering from the last state.
    void shutdown();

private:
    struct RefreshJob;
    struct SeedResult;

    bool swapState();
    void retire(const FieldState *old);
    void swapView(std::shared_ptr<const IntakeView> view);
    void publishVolumes(std::shared_ptr<const VolumeTable> next);
    void scheduleRefresh();
    void runRefresh();
    void filterRows(RefreshJob &job) const;
    void finishRefresh(RefreshJob &job);
    void startSeed(std::string why);
    SeedResult seed() const;
    void finishSeed(SeedResult &result, const std::string &why);
    void learnVolume(std::string_view itemPath, std::string_view uuid, const char *native);
    void learnOnMain(const std::string &id, const std::string &root);
    MonoTime now() const { return host_.clock->continuous(); }

    const Host host_;
    const std::shared_ptr<Lane> seedLane_;
    const std::shared_ptr<Lane> filterLane_;

    // Read by value() on any thread; written on the main thread.
    std::atomic<const FieldState *> state_{nullptr};
    std::atomic<bool> used_{false};      // set by the first value() or noteUsed(); never cleared
    std::atomic<bool> quitting_{false};  // shutdown()

    // Main thread only.
    bool started_ = false;
    std::shared_ptr<const IntakeView> view_;  // null until the first publish
    std::shared_ptr<const VolumeTable> volumes_ = VolumeTable::empty();
    std::map<const FieldState *, TimerToken> retired_;
    FieldDirtySet dirty_;
    TimerToken refreshTimer_;
    bool refreshScheduled_ = false;
    bool refreshRunning_ = false;
    std::optional<MonoTime> lastRefresh_;
    bool seedRunning_ = false;
    bool seedAgain_ = false;

    // Any thread (the decorate path): volume ids with a learn on its way to
    // the main thread, and ids whose rows failed the learn check (forgotten
    // at the next seed).
    std::mutex learnMutex_;
    std::vector<std::string> learnPending_;
    std::vector<std::string> learnRefused_;
};

JL_COMPONENT_END
