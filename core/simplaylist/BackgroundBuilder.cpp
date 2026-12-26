//
//  BackgroundBuilder.cpp
//  foo_simplaylist_mac
//

#include "BackgroundBuilder.h"

#include "OpenPathMarks.h"

JL_COMPONENT_BEGIN(simplaylist)

// What the worker hands main. Nothing of the host's: the layout is plain values.
struct BackgroundBuilder::Result {
    BuildOutcome outcome = BuildOutcome::Failed;
    GroupLayoutPtr layout;
};

namespace {

// Marks only: a normal build has no use for them.
[[maybe_unused]] double sinceMs(double from, double to) { return (to - from) * 1000.0; }

}  // namespace

void BackgroundBuilder::scheduleLook(double seconds) {
    if (m_stopped || m_passOver) return;
    m_lookPending = true;
    m_look = m_executor.after(std::chrono::ceil<Millis>(std::chrono::duration<double>(seconds)), [this] {
        // Paced by time, so its lines are in no list operation's (SPL_CONSOLE_ASIDE).
        SPL_CONSOLE_ASIDE();
        m_host.guarded("Background layout builder", [this] { look(); });
    });
}

void BackgroundBuilder::endPass(BuildStop stop) {
    m_passOver = true;
    m_pass.reset();
    SPL_MARK(bld_done, (int32_t)m_built, (int32_t)m_skipped, (int32_t)stop);
    (void)stop;
}

// On the lane. Reads the list a chunk at a time, pausing between chunks while anything else is going on, and stops when
// it's cancelled or the host is going down.
BackgroundBuilder::Result BackgroundBuilder::readOnLane(Read &read, const Cancel &cancel, const std::string &directory) {
    Result result;
    const auto stop = [&] { return cancel.cancelled() || m_gate.isShuttingDown(); };
    const auto stopped = [&] { return m_gate.isShuttingDown() ? BuildOutcome::Quit : BuildOutcome::Cancelled; };
    if (stop()) {
        result.outcome = stopped();
        return result;
    }
    // A stat of each file in the folder, off main. A built file is the one thing this adds there. The store's lane
    // asks the same before it writes, so the file that reaches the budget is written and this ends the pass at the
    // next turn. Only a write that lands between this look and the lane's can still refuse a file this has read.
    if (CachedLayouts::builtBudgetReached(m_host.layoutBytes(directory), m_limits.directoryBudgetBytes)) {
        result.outcome = BuildOutcome::Budget;
        return result;
    }

    // The pacing sleep and a pause's poll: woken when on_quit closes the gate, so a quit waits for the chunk out at most,
    // not the rest of a sleep, which the system can make run long (N1F).
    const auto sleepFor = [&](double seconds) { m_gate.pauseUnlessClosing(std::chrono::duration<double>(seconds)); };
    const auto mayGoOn = [&] { return mayReadOn(m_host.now(), m_activity.last(), m_activity.jobs(), m_limits); };
    const size_t count = read.count();
    size_t chunks = 0;
    size_t waits = 0;
    double chunkStart = 0;
    m_chunksRead.store(0, std::memory_order_relaxed);

    SPL_BEGIN(bld_read);
    [[maybe_unused]] const uint64_t cpuStart = m_host.threadMicroseconds();
    const Cancelled between = [&]() -> bool {
        m_chunkOut.store(false, std::memory_order_relaxed);
        if (stop()) return true;
        if (chunks > 0) {
            m_chunksRead.store(chunks, std::memory_order_relaxed);
            sleepFor(paceFor(m_host.now() - chunkStart, m_limits));
        }
        if (!mayGoOn()) {
            SPL_MARK(bld_yield, (int32_t)std::min(count, chunks * m_limits.chunkTracks));
            waits++;
            [[maybe_unused]] const double waitStart = m_host.now();
            while (!mayGoOn()) {
                if (stop()) return true;
                sleepFor(m_limits.pausePollSeconds);
            }
            SPL_MARK(bld_resume, (int32_t)sinceMs(waitStart, m_host.now()));
        }
        if (stop()) return true;
        chunkStart = m_host.now();
        chunks++;
        m_chunkOut.store(true, std::memory_order_relaxed);
        return false;
    };
    result.layout = read.run(m_limits.chunkTracks, between);
    m_chunkOut.store(false, std::memory_order_relaxed);
    [[maybe_unused]] const size_t tracks = result.layout ? count : std::min(count, chunks * m_limits.chunkTracks);
    SPL_END(bld_read, (int32_t)tracks, (int32_t)waits, (int32_t)(m_host.threadMicroseconds() - cpuStart));
    (void)waits;
    result.outcome = result.layout ? BuildOutcome::Queued : stopped();
    return result;
}

void BackgroundBuilder::buildDidFinish(const PlaylistRef &ref, const Cancel &cancel, const Result &result) {
    if (m_building != ref) return;  // not the build out now
    SPL_BEGIN(bld_hop);
    m_building.reset();
    m_lastTurnEnd = m_host.now();

    BuildOutcome outcome = result.outcome;
    if (outcome == BuildOutcome::Queued) {
        CachedLayouts &store = m_host.layouts();
        const std::optional<GroupSpec> spec = buildSpecFor(m_host.panels().specs);
        if (m_gate.isShuttingDown() || m_stopped) {
            outcome = BuildOutcome::Quit;
        } else if (cancel.cancelled()) {
            outcome = BuildOutcome::Cancelled;  // an edit or an open since the worker finished
        } else if (m_host.find(ref).number == SIZE_MAX) {
            outcome = BuildOutcome::Gone;
        } else if (store.holds(ref)) {
            outcome = BuildOutcome::Held;
        } else if (!spec || spec->key() != m_buildingSpecKey) {
            outcome = BuildOutcome::SpecChanged;
        } else if (!store.writeBuilt(ref, result.layout, m_limits.directoryBudgetBytes)) {
            outcome = BuildOutcome::Refused;
        } else {
            m_built++;
        }
    }
    m_buildingSpecKey.clear();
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
            if (m_pass) m_pass->requeue(ref, m_limits);
            break;
        default:
            break;
    }
    scheduleLook(m_limits.turnGapSeconds);
}

void BackgroundBuilder::startBuild(const PlaylistRef &ref, const Listed &listed, const GroupSpec &spec) {
    m_started = true;
    m_pass->noteTry(ref);

    SPL_BEGIN(bld_handles);
    auto work = std::make_shared<GateHeld<std::unique_ptr<Read>, QuitGate>>(m_gate, m_host.read(ref, spec));
    SPL_END(bld_handles, (int32_t)listed.number, (int32_t)listed.count);
    (void)listed;
    if (!*work) return;  // closing: on_quit stops the rest

    m_building = ref;
    m_buildingCancel = Cancel();
    m_buildingSpecKey = spec.key();
    m_chunksRead.store(0, std::memory_order_relaxed);
    if (!m_lane) m_lane = m_executor.makeLane("foo_simplaylist.background_layouts", Priority::Utility);
    m_lane->post([this, ref, work = std::move(work), cancel = m_buildingCancel, directory = m_host.layouts().directory()] {
        m_host.guarded("Background layout build", [&] {
            // Main hears back whatever happens here, or the builder would wait for this build for good.
            Result result;
            m_host.guarded("Background layout build", [&] { result = readOnLane(*work->value(), cancel, directory); });
            // Captures no part of the work: its place in the gate would then wait for main. A build's answer comes when the
            // read is done, in no list operation's lines (SPL_CONSOLE_ASIDE).
            m_executor.postMain([this, ref, cancel, result] {
                SPL_CONSOLE_ASIDE();
                m_host.guarded("Background layout build done", [&] { buildDidFinish(ref, cancel, result); });
            });
        });
    });
}

// The next playlist the pass has that needs a file, started; or the pass's end.
void BackgroundBuilder::startTurn(const GroupSpec &spec) {
    CachedLayouts &store = m_host.layouts();
    if (store.diskRefused()) {
        endPass(BuildStop::DiskRefused);
        return;
    }
    if (!m_pass) {
        m_pass.emplace(m_host.playlists());
        if (const std::optional<PlaylistRef> first = m_host.first()) m_pass->moveToFront(*first);
        SPL_MARK(bld_pass, (int32_t)m_pass->left(), (int32_t)sinceMs(*m_firstOpen, m_host.now()));
    }
    while (const std::optional<PlaylistRef> ref = m_pass->next()) {
        const Listed listed = m_host.find(*ref);
        BuildCandidate candidate;
        candidate.exists = listed.number != SIZE_MAX;
        candidate.shown = listed.shown;
        candidate.held = store.holds(*ref);
        candidate.hasFile = candidate.exists && !candidate.shown && !candidate.held && store.hasFile(*ref);
        candidate.count = listed.count;
        candidate.tries = m_pass->triesOf(*ref);
        const BuildSkip skip = buildSkipFor(candidate, m_limits);
        if (skip == BuildSkip::None) {
            startBuild(*ref, listed, spec);
            return;
        }
        m_skipped++;
        SPL_MARK(bld_skip, candidate.exists ? (int32_t)listed.number : -1, (int32_t)skip, (int32_t)candidate.count);
    }
    endPass(BuildStop::Done);
}

void BackgroundBuilder::look() {
    m_lookPending = false;
    if (m_stopped || m_passOver || m_building || m_gate.isShuttingDown() || !m_host.enabled()) return;

    const Panels panels = m_host.panels();
    const std::optional<GroupSpec> spec = buildSpecFor(panels.specs);
    BuildState state;
    state.now = m_host.now();
    state.firstOpen = panels.specs.empty() ? std::nullopt : m_firstOpen;
    state.lastActivity = m_activity.last();
    state.lastTurnEnd = m_lastTurnEnd;
    state.started = m_started;
    state.hasSpec = spec.has_value();
    state.panelsIdle = panels.idle;
    state.artInView = !m_started && m_host.isWaitingForArtInView();
    state.jobsOut = m_activity.jobs();

    const BuildWait wait = buildWaitFor(state, m_limits);
    if (m_lastWait != wait) {
        m_lastWait = wait;
        SPL_MARK(bld_wait, (int32_t)wait);
    }
    if (wait != BuildWait::Go) {
        if (const std::optional<double> next = nextLookFor(wait, state, m_limits)) scheduleLook(*next);
        return;
    }
    startTurn(*spec);
}

void BackgroundBuilder::noteOpen(const std::optional<PlaylistRef> &ref) {
    const double now = m_host.now();
    m_activity.note(now);
    if (!m_firstOpen) m_firstOpen = now;
    if (ref) noteEdited(*ref);
    if (!m_lookPending && !m_building && m_host.enabled()) scheduleLook(m_limits.quietSeconds);
}

void BackgroundBuilder::noteEdited(const PlaylistRef &ref) {
    if (m_building == ref) m_buildingCancel.cancel();
}

void BackgroundBuilder::stopForQuit() {
    m_stopped = true;
    m_look.reset();
    m_buildingCancel.cancel();
}

void BackgroundBuilder::enabledNow() {
    if (m_firstOpen && !m_lookPending && !m_building) scheduleLook(m_limits.quietSeconds);
}

BackgroundBuilder::Progress BackgroundBuilder::progress() const {
    Progress now;
    now.passOver = m_passOver;
    now.reading = m_building.has_value();
    now.chunksRead = m_chunksRead.load(std::memory_order_relaxed);
    now.chunkOut = m_chunkOut.load(std::memory_order_relaxed);
    now.built = m_built;
    now.skipped = m_skipped;
    return now;
}

JL_COMPONENT_END
