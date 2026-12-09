//
//  BackgroundLayoutBuilder.mm
//  foo_simplaylist_mac
//
//  See BackgroundLayoutBuilder.h.
//

#include "BackgroundLayoutBuilder.h"

#import "../UI/SimPlaylistController.h"
#import "../Core/AlbumArtCache.h"
#import "PlaylistCallbacks.h"
#include "../Core/BackgroundBuildPolicy.h"
#include "../Core/GroupCacheStore.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/ShutdownGate.h"
#include "GroupDetectionService.h"
#include "LayoutCache.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"

#include <atomic>
#include <chrono>
#include <memory>
#include <time.h>
#include <vector>

namespace simplaylist {

namespace {

// What a build's block owns, in the shutdown gate from when it's queued: the list and the compiled patterns are the
// host's objects.
struct BuildWork {
    BackgroundDetection detection;

    BuildWork(TrackListPtr tracks, const GroupSpec &spec) : detection(std::move(tracks), spec) {}
};

// What the worker hands main. Nothing of the host's: the layout is NSArrays.
struct BuildResult {
    BuildOutcome outcome = BuildOutcome::Cancelled;
    GroupLayoutPtr layout;
};

// The process's builder. Main thread, but for chunksRead and chunkOut, which the worker writes.
struct Builder {
    BackgroundBuildLimits limits;
    std::optional<double> firstOpen;
    std::optional<double> lastTurnEnd;
    bool started = false;
    bool passOver = false;
    bool stopped = false;
    std::optional<BuildPass> pass;
    size_t built = 0;
    size_t skipped = 0;
    std::optional<BuildWait> lastWait;
    // Each schedule moves this, and a look that finds it moved is one that was replaced.
    uint64_t lookGeneration = 0;
    bool lookPending = false;
    // The build out, if any.
    std::optional<PlaylistRef> building;
    std::shared_ptr<std::atomic<bool>> buildingCancel;
    std::string buildingSpecKey;
    std::atomic<size_t> chunksRead{0};
    // A chunk is being read: from the go between chunks to the next look, or the read's end.
    std::atomic<bool> chunkOut{false};
    dispatch_queue_t queue = nullptr;
#if SIMPLAYLIST_PROBE
    bool probeEnabled = false;
    std::string probeFirst;
#endif
};

Builder &builder() {
    // Never destroyed: a worker that outlasts on_quit's wait still hands main its answer, which finds nothing to do.
    static Builder *instance = new Builder();
    return *instance;
}

bool builderAllowed() {
    if (!kBackgroundBuilderEnabled) return false;
#if SIMPLAYLIST_PROBE
    if (SPL_PROBE_ARMED() && !builder().probeEnabled) return false;
#endif
    return true;
}

// Marks only: a normal build has no use for them.
[[maybe_unused]] double sinceMs(double from, double to) {
    return (to - from) * 1000.0;
}

uint64_t threadCpuMicroseconds() {
    return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1000;
}

// The pacing sleep and a pause's poll: woken when on_quit closes the gate, so a quit waits for the chunk out at most,
// not the rest of a sleep, which the system can make run long (N1F).
void sleepFor(double seconds) {
    hostShutdownGate().pauseUnlessClosing(std::chrono::duration<double>(seconds));
}

std::vector<PlaylistRef> playlistsInOrder() {
    std::vector<PlaylistRef> refs;
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return refs;
    const t_size count = manager->get_playlist_count();
    refs.reserve(count);
    for (t_size i = 0; i < count; i++) refs.push_back(PlaylistRef::fromGuid(manager->playlist_get_guid(i)));
    return refs;
}

// The spec every panel has, if it groups, and whether every panel is idle.
std::optional<GroupSpec> panelsSpec(bool *outIdle, bool *outAny) {
    NSArray<SimPlaylistController *> *panels = SimPlaylistCallbackManager_controllers();
    std::vector<GroupSpec> specs;
    bool idle = true;
    for (SimPlaylistController *panel in panels) {
        specs.push_back([panel backgroundBuildSpec]);
        if (![panel isIdleForBackgroundBuild]) idle = false;
    }
    if (outIdle) *outIdle = idle;
    if (outAny) *outAny = panels.count > 0;
    return buildSpecFor(specs);
}

void look(uint64_t generation);

void scheduleLook(double seconds) {
    Builder &b = builder();
    if (b.stopped || b.passOver) return;
    const uint64_t generation = ++b.lookGeneration;
    b.lookPending = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Paced by time, so its lines are in no list operation's (SPL_CONSOLE_ASIDE).
        SPL_CONSOLE_ASIDE();
        runGuarded("Background layout builder", ^{
            look(generation);
        });
    });
}

void endPass(BuildStop stop) {
    Builder &b = builder();
    b.passOver = true;
    b.pass.reset();
    SPL_MARK(bld_done, (int32_t)b.built, (int32_t)b.skipped, (int32_t)stop);
}

// On the builder's queue. Reads the list a chunk at a time, pausing between chunks while anything else is going on,
// and stops when it's cancelled or the host is going down.
BuildResult runBuild(BuildWork &work, const std::shared_ptr<std::atomic<bool>> &cancel, const std::string &directory,
                     const BackgroundBuildLimits &limits) {
    BuildResult result;
    auto stop = [&cancel] { return cancel->load(std::memory_order_acquire) || hostIsShuttingDown(); };
    if (stop()) {
        result.outcome = hostIsShuttingDown() ? BuildOutcome::Quit : BuildOutcome::Cancelled;
        return result;
    }
    // A stat of each file in the folder, off main. A built file is the one thing this adds there. The store's queue
    // asks the same before it writes, so the file that reaches the budget is written and this ends the pass at the
    // next turn. Only a write that lands between this look and the queue's can still refuse a file this has read.
    if (GroupCacheStore::builtBudgetReached(GroupCacheStore::layoutBytes(directory), limits.directoryBudgetBytes)) {
        result.outcome = BuildOutcome::Budget;
        return result;
    }

    BuildActivity &activity = backgroundBuildActivity();
    const size_t count = work.detection.count();
    size_t chunks = 0;
    size_t waits = 0;
    double chunkStart = 0;
    std::atomic<size_t> &chunksRead = builder().chunksRead;
    std::atomic<bool> &chunkOut = builder().chunkOut;
    chunksRead.store(0, std::memory_order_relaxed);

    SPL_BEGIN(bld_read);
    [[maybe_unused]] const uint64_t cpuStart = threadCpuMicroseconds();
    const Cancelled between = [&]() -> bool {
        chunkOut.store(false, std::memory_order_relaxed);
        if (stop()) return true;
        if (chunks > 0) {
            chunksRead.store(chunks, std::memory_order_relaxed);
            sleepFor(paceFor(buildClockSeconds() - chunkStart, limits));
        }
        if (!mayReadOn(buildClockSeconds(), activity.last(), activity.jobs(), limits)) {
            SPL_MARK(bld_yield, (int32_t)std::min(count, chunks * limits.chunkTracks));
            waits++;
            [[maybe_unused]] const double waitStart = buildClockSeconds();
            while (!mayReadOn(buildClockSeconds(), activity.last(), activity.jobs(), limits)) {
                if (stop()) return true;
                sleepFor(limits.pausePollSeconds);
            }
            SPL_MARK(bld_resume, (int32_t)sinceMs(waitStart, buildClockSeconds()));
        }
        if (stop()) return true;
        chunkStart = buildClockSeconds();
        chunks++;
        chunkOut.store(true, std::memory_order_relaxed);
        return false;
    };
    result.layout = work.detection.run(limits.chunkTracks, between);
    chunkOut.store(false, std::memory_order_relaxed);
    [[maybe_unused]] const size_t read = result.layout ? count : std::min(count, chunks * limits.chunkTracks);
    SPL_END(bld_read, (int32_t)read, (int32_t)waits, (int32_t)(threadCpuMicroseconds() - cpuStart));
    if (result.layout) {
        result.outcome = BuildOutcome::Queued;
    } else {
        result.outcome = hostIsShuttingDown() ? BuildOutcome::Quit : BuildOutcome::Cancelled;
    }
    return result;
}

void buildDidFinish(const PlaylistRef &ref, const std::shared_ptr<std::atomic<bool>> &cancel, const BuildResult &result) {
    Builder &b = builder();
    if (b.building != ref) return;  // not the build out now: stopped for quit
    SPL_BEGIN(bld_hop);
    b.building.reset();
    b.buildingCancel.reset();
    b.lastTurnEnd = buildClockSeconds();

    BuildOutcome outcome = result.outcome;
    if (outcome == BuildOutcome::Queued) {
        GroupCacheStore &store = layoutCacheStore();
        SdkPlaylistHost host;
        const std::optional<GroupSpec> spec = panelsSpec(nullptr, nullptr);
        if (hostIsShuttingDown() || b.stopped) {
            outcome = BuildOutcome::Quit;
        } else if (cancel->load(std::memory_order_acquire)) {
            outcome = BuildOutcome::Cancelled;  // an edit or an open since the worker finished
        } else if (!host.exists(ref)) {
            outcome = BuildOutcome::Gone;
        } else if (store.holds(ref)) {
            outcome = BuildOutcome::Held;
        } else if (!spec || spec->key() != b.buildingSpecKey) {
            outcome = BuildOutcome::SpecChanged;
        } else if (!store.writeBuilt(ref, result.layout, b.limits.directoryBudgetBytes)) {
            outcome = BuildOutcome::Refused;
        } else {
            b.built++;
        }
    }
    b.buildingSpecKey.clear();
    SPL_END(bld_hop, (int32_t)outcome);

    switch (outcome) {
        case BuildOutcome::Quit:
            return;
        case BuildOutcome::Budget:
            endPass(BuildStop::Budget);
            return;
        case BuildOutcome::Cancelled:
        case BuildOutcome::SpecChanged:  // read for the old spec: the new one is what's wanted now
        case BuildOutcome::Failed:
            if (b.pass) b.pass->requeue(ref, b.limits);
            break;
        default:
            break;
    }
    scheduleLook(b.limits.turnGapSeconds);
}

void startBuild(const PlaylistRef &ref, t_size index, size_t count, const GroupSpec &spec) {
    Builder &b = builder();
    b.started = true;
    b.pass->noteTry(ref);
    SdkPlaylistHost host;

    SPL_BEGIN(bld_handles);
    auto work = std::make_shared<GateHeld<BuildWork>>(hostShutdownGate(), host.snapshotAt(index), spec);
    SPL_END(bld_handles, (int32_t)index, (int32_t)count);
    if (!*work) return;  // closing: on_quit stops the rest

    auto cancel = std::make_shared<std::atomic<bool>>(false);
    b.building = ref;
    b.buildingCancel = cancel;
    b.buildingSpecKey = spec.key();
    b.chunksRead.store(0, std::memory_order_relaxed);
    if (!b.queue) {
        b.queue = dispatch_queue_create("foo_simplaylist.background_layouts",
                                        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    }
    const std::string directory = layoutCacheStore().directory();
    const BackgroundBuildLimits limits = b.limits;
    const PlaylistRef built = ref;
    dispatchAsyncGuarded(b.queue, "Background layout build", ^{
        // Main hears back whatever happens here, or the builder would wait for this build for good.
        __block BuildResult result;
        result.outcome = BuildOutcome::Failed;
        runGuarded("Background layout build", ^{
            result = runBuild(work->value(), cancel, directory, limits);
        });
        // Captures no part of the work: its place in the gate would then wait for main. dispatchAsyncGuarded written
        // out, so the scope holds its guard's line too: a build's answer comes when the read is done, in no list
        // operation's (SPL_CONSOLE_ASIDE).
        dispatch_async(dispatch_get_main_queue(), ^{
            SPL_CONSOLE_ASIDE();
            runGuarded("Background layout build done", ^{
                buildDidFinish(built, cancel, result);
            });
        });
    });
}

// The next playlist the pass has that needs a file, started; or the pass's end.
void startTurn(const GroupSpec &spec) {
    Builder &b = builder();
    GroupCacheStore &store = layoutCacheStore();
    if (store.diskRefused()) {
        endPass(BuildStop::DiskRefused);
        return;
    }
    SdkPlaylistHost host;
    if (!b.pass) {
        b.pass.emplace(playlistsInOrder());
#if SIMPLAYLIST_PROBE
        if (!b.probeFirst.empty()) {
            const t_size first = playlist_manager::get()->find_playlist(b.probeFirst.c_str());
            if (const std::optional<PlaylistRef> ref = host.refAt(first)) b.pass->moveToFront(*ref);
        }
#endif
        SPL_MARK(bld_pass, (int32_t)b.pass->left(), (int32_t)sinceMs(*b.firstOpen, buildClockSeconds()));
    }
    const std::optional<PlaylistRef> active = host.activePlaylist();
    auto manager = playlist_manager::get();
    while (const std::optional<PlaylistRef> ref = b.pass->next()) {
        const t_size index = host.indexOf(*ref);
        BuildCandidate candidate;
        candidate.exists = index != SIZE_MAX;
        // On screen: the active playlist, or one a bound panel shows (p7-design 3.3), whose own detection saves it.
        candidate.shown = active == ref || SimPlaylistCallbackManager::instance().isWatched(*ref);
        candidate.held = store.holds(*ref);
        candidate.hasFile = candidate.exists && !candidate.shown && !candidate.held && store.hasFile(*ref);
        candidate.count = candidate.exists ? manager->playlist_get_item_count(index) : 0;
        candidate.tries = b.pass->triesOf(*ref);
        const BuildSkip skip = buildSkipFor(candidate, b.limits);
        if (skip == BuildSkip::None) {
            startBuild(*ref, index, candidate.count, spec);
            return;
        }
        b.skipped++;
        SPL_MARK(bld_skip, candidate.exists ? (int32_t)index : -1, (int32_t)skip, (int32_t)candidate.count);
    }
    endPass(BuildStop::Done);
}

void look(uint64_t generation) {
    Builder &b = builder();
    if (generation != b.lookGeneration) return;  // replaced by a later schedule
    b.lookPending = false;
    if (b.stopped || b.passOver || b.building || hostIsShuttingDown() || !builderAllowed()) return;

    bool idle = true;
    bool any = false;
    const std::optional<GroupSpec> spec = panelsSpec(&idle, &any);
    BuildState state;
    state.now = buildClockSeconds();
    state.firstOpen = any ? b.firstOpen : std::nullopt;
    state.lastActivity = backgroundBuildActivity().last();
    state.lastTurnEnd = b.lastTurnEnd;
    state.started = b.started;
    state.hasSpec = spec.has_value();
    state.panelsIdle = idle;
    // Only asked before the first turn, and it takes the cache's lock.
    state.artInView = !b.started && [[AlbumArtCache sharedCache] isWaitingForArtInView];
    state.jobsOut = backgroundBuildActivity().jobs();

    const BuildWait wait = buildWaitFor(state, b.limits);
    if (b.lastWait != wait) {
        b.lastWait = wait;
        SPL_MARK(bld_wait, (int32_t)wait);
    }
    if (wait != BuildWait::Go) {
        if (const std::optional<double> next = nextLookFor(wait, state, b.limits)) scheduleLook(*next);
        return;
    }
    startTurn(*spec);
}

}  // namespace

void backgroundBuilderNoteOpen(const std::optional<PlaylistRef> &ref) {
    Builder &b = builder();
    const double now = buildClockSeconds();
    backgroundBuildActivity().note(now);
    if (!b.firstOpen) b.firstOpen = now;
    if (b.building && ref && *b.building == *ref && b.buildingCancel) b.buildingCancel->store(true, std::memory_order_release);
    if (!b.lookPending && !b.building && builderAllowed()) scheduleLook(b.limits.quietSeconds);
}

void backgroundBuilderNoteActivity() {
    backgroundBuildActivity().note(buildClockSeconds());
}

void backgroundBuilderNoteEdited(const PlaylistRef &ref) {
    Builder &b = builder();
    if (b.building && *b.building == ref && b.buildingCancel) b.buildingCancel->store(true, std::memory_order_release);
}

void stopBackgroundBuilderForQuit() {
    Builder &b = builder();
    b.stopped = true;
    b.lookGeneration++;
    if (b.buildingCancel) b.buildingCancel->store(true, std::memory_order_release);
}

#if SIMPLAYLIST_PROBE

void probeEnableBackgroundBuilder(const std::string &firstName) {
    Builder &b = builder();
    b.probeEnabled = true;
    b.probeFirst = firstName;
    if (b.firstOpen && !b.lookPending && !b.building) scheduleLook(b.limits.quietSeconds);
}

BackgroundBuilderProbeState probeBackgroundBuilderState() {
    Builder &b = builder();
    BackgroundBuilderProbeState state;
    state.enabled = builderAllowed();
    state.passOver = b.passOver;
    state.reading = b.building.has_value();
    state.chunksRead = b.chunksRead.load(std::memory_order_relaxed);
    state.chunkOut = b.chunkOut.load(std::memory_order_relaxed);
    state.built = b.built;
    state.skipped = b.skipped;
    return state;
}

#endif

}  // namespace simplaylist
