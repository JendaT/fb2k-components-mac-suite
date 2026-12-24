//
//  BackgroundBuildPolicy.h
//  foo_simplaylist_mac
//
//  N1's background layout builder, without the host: which playlists get a layout file built for them, when a
//  turn may start, when a running build reads on, and how it paces itself. Integration/BackgroundLayoutBuilder.h
//  runs it. Times are seconds on one steady clock, given by the caller, so the tables can say exactly what happens.
//
//  No SDK here. Tested by Tests/BackgroundBuildPolicyTests.mm.
//

#pragma once

#include "GroupLayout.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace simplaylist {

// The kill switch. false and the builder never starts: no look, no read, no file. Nothing else changes.
inline constexpr bool kBackgroundBuilderEnabled = true;

struct BackgroundBuildLimits {
    // From the first panel's first open. A launch's own work comes first: the first list, its art, the host's own
    // switch and the add and focus change it brings (D46).
    double startDelaySeconds = 10;
    // How long the first list's art in view is waited for, from that open. A share that has stopped answering can
    // keep a key in view waiting for minutes, and nothing the builder reads is on the share.
    double artWaitSeconds = 60;
    // After an open, a scroll, a playback start or a detection job's end, before a turn starts or a build reads on.
    double quietSeconds = 3;
    // Between one playlist's build and the next look.
    double turnGapSeconds = 0.25;
    // How often it looks while it waits, and how often a paused build looks.
    double lookSeconds = 0.5;
    double pausePollSeconds = 0.05;
    // A list this long or shorter gets no file. Off main, a first read takes about 47 us a track (DEVLOG, S20 (c)),
    // so a miss on it has its whole list read within about 25 ms of the open, and the estimated groups it shows
    // until then are gone in a frame or two. A file would save nothing anyone sees.
    size_t minTracks = 512;
    // A list longer than this gets no file. One turn reads every track: at 47 us a track that's about 4.7 s on one
    // thread and twice that paced. And past about 95k groups its file would be over the 8 MB the store decodes on
    // main, which opens as a miss anyway. Such a list's first open writes its file, as it did before.
    size_t maxTracks = 100000;
    // What a build reads between looks: one queryMulti on its own thread, then its tracks scanned. 64 since N1F
    // (D115), from 256. At 4ec0ce1 a quit during a build waited 146.7 ms, nearly all of it the sleep after a 17 ms
    // chunk (below), and an open during a chunk had its first paint 4.6 ms later in the median, as everything on main
    // slowed while the chunk was out. A quarter of the chunk should bound both to about a quarter, for 4x the calls;
    // to be measured again. Its queries took 89 us a track on a first read and 16 us warm, summed over the pass, so
    // about 6 ms and 1 ms at 64, though the slowest first read was 219 ms at 256. That's also the most an open's
    // window read can find it in the middle of.
    size_t chunkTracks = 64;
    // After a chunk, a sleep asked for as long as the chunk took by the steady clock, from the go after a look to the
    // next look, its query and its scan, not its CPU time; within these. So a chunk up to paceMaxSeconds is followed by
    // at least as long asleep: the thread is in chunks at most about half the time by the clock, and its CPU is less,
    // as a first read mostly waits on the host. A longer chunk gets paceMaxSeconds. The sleep runs longer than asked:
    // at 4ec0ce1, 2.3 to 3.4 times as long on a first read and 3.7 to 7.8 times warm, up to about 150 ms past it. It
    // doesn't look at the gate's flag, so a quit can wait for all of it. DEVLOG, N1F.
    double paceMinSeconds = 0.001;
    double paceMaxSeconds = 0.1;
    // Built files stop once the folder has reached this, half of GroupCacheStore's dirCap: the builder looks before
    // each read and the store's queue before each write (GroupCacheStore::builtBudgetReached). The file that reaches
    // it is written, so built files can pass it by one file, at most the 8 MB decode cap. The sweep only evicts over
    // the cap, so what panels write has nearly the other half before any file goes, and built files go first.
    size_t directoryBudgetBytes = 64u << 20;
    // A build an item event on its playlist cancels goes to the end of the pass again, until it has had this many.
    size_t triesPerPlaylist = 2;
};

// Why a playlist gets no file, on bld_skip's b.
enum class BuildSkip : int32_t {
    None = 0,
    Gone = 1,     // not in the host any more
    Shown = 2,    // on screen: the active playlist, or one a bound panel shows; their own detection saves it
    Held = 3,     // the store holds an entry: opened this session, saved by the store's own rules. S21's clean ones are these
    HasFile = 4,  // a file is there already, for whatever spec: it's validated when opened, and a spec's miss writes over it
    Short = 5,    // minTracks or fewer, an empty list among them
    Long = 6,     // more than maxTracks
    Tried = 7,    // an item event on it cancelled each of its tries
};

struct BuildCandidate {
    bool exists = true;
    bool shown = false;
    bool held = false;
    bool hasFile = false;
    size_t count = 0;
    size_t tries = 0;
};

inline BuildSkip buildSkipFor(const BuildCandidate &candidate, const BackgroundBuildLimits &limits) {
    if (!candidate.exists) return BuildSkip::Gone;
    if (candidate.shown) return BuildSkip::Shown;
    if (candidate.held) return BuildSkip::Held;
    if (candidate.hasFile) return BuildSkip::HasFile;
    if (candidate.count <= limits.minTracks) return BuildSkip::Short;
    if (candidate.count > limits.maxTracks) return BuildSkip::Long;
    if (candidate.tries >= limits.triesPerPlaylist) return BuildSkip::Tried;
    return BuildSkip::None;
}

// The spec to build for, from each panel's: the one they all have, if it groups. None with no panel, with one that
// doesn't group, or with two that differ. Today's one global preset only lets two differ between one panel taking a
// settings change and the next, in one turn. A file holds one spec: building for one panel's while another shows
// another would write files that panel's open misses, and that open writes its own over them.
inline std::optional<GroupSpec> buildSpecFor(const std::vector<GroupSpec> &panels) {
    if (panels.empty()) return std::nullopt;
    const std::string key = panels.front().key();
    for (const GroupSpec &spec : panels) {
        if (!spec.grouped() || spec.key() != key) return std::nullopt;
    }
    return panels.front();
}

// What a look found to wait for, on bld_wait's a. Go means a turn starts.
enum class BuildWait : int32_t {
    Go = 0,
    NoPanel = 1,     // no panel has opened a list
    NoSpec = 2,      // the panels' specs don't group, or differ
    StartDelay = 3,  // too soon after the first open
    FirstList = 4,   // before the first turn: a panel has a job, a window or a lookup out
    Art = 5,         // before the first turn: a key in view still waits for its art, and artWaitSeconds hasn't passed
    Jobs = 6,        // a detection job is out, any panel's
    Quiet = 7,       // an open, a scroll, a playback start or a job's end came less than quietSeconds ago
    TurnGap = 8,     // the last turn ended less than turnGapSeconds ago
};

// How things stand when it looks, all on main but jobsOut and lastActivity, which detection's workers write too.
struct BuildState {
    double now = 0;
    std::optional<double> firstOpen;     // the first panel's first open
    std::optional<double> lastActivity;  // the latest open, scroll, playback start or job's end
    std::optional<double> lastTurnEnd;
    bool started = false;     // a turn has started this session, so the first list's waits are behind it
    bool hasSpec = false;
    bool panelsIdle = false;  // every panel: no job of its own, no window up, no lookup out
    bool artInView = false;   // a key in view of some panel still waits for its art
    int jobsOut = 0;
};

inline BuildWait buildWaitFor(const BuildState &state, const BackgroundBuildLimits &limits) {
    if (!state.firstOpen) return BuildWait::NoPanel;
    if (!state.hasSpec) return BuildWait::NoSpec;
    if (state.now < *state.firstOpen + limits.startDelaySeconds) return BuildWait::StartDelay;
    if (!state.started) {
        if (!state.panelsIdle) return BuildWait::FirstList;
        if (state.artInView && state.now < *state.firstOpen + limits.artWaitSeconds) return BuildWait::Art;
    }
    if (state.jobsOut > 0) return BuildWait::Jobs;
    if (state.lastActivity && state.now < *state.lastActivity + limits.quietSeconds) return BuildWait::Quiet;
    if (state.lastTurnEnd && state.now < *state.lastTurnEnd + limits.turnGapSeconds) return BuildWait::TurnGap;
    return BuildWait::Go;
}

// When it's worth looking again, in seconds from now. None: only a panel's next open can change it, so nothing is
// scheduled until then.
inline std::optional<double> nextLookFor(BuildWait wait, const BuildState &state, const BackgroundBuildLimits &limits) {
    auto until = [&](double at) { return std::max(at - state.now, limits.pausePollSeconds); };
    switch (wait) {
        case BuildWait::Go: return 0.0;
        case BuildWait::NoPanel:
        case BuildWait::NoSpec: return std::nullopt;
        case BuildWait::StartDelay: return until(*state.firstOpen + limits.startDelaySeconds);
        case BuildWait::Quiet: return until(*state.lastActivity + limits.quietSeconds);
        case BuildWait::TurnGap: return until(*state.lastTurnEnd + limits.turnGapSeconds);
        case BuildWait::FirstList:
        case BuildWait::Art:
        case BuildWait::Jobs: return limits.lookSeconds;
    }
    return limits.lookSeconds;
}

// Whether a running build reads its next chunk. Not while a detection job is out, nor for quietSeconds after the
// latest activity. From the worker, between chunks.
inline bool mayReadOn(double now, std::optional<double> lastActivity, int jobsOut, const BackgroundBuildLimits &limits) {
    if (jobsOut > 0) return false;
    return !lastActivity || now >= *lastActivity + limits.quietSeconds;
}

// The sleep asked for after a chunk that took this long by the steady clock.
inline double paceFor(double chunkSeconds, const BackgroundBuildLimits &limits) {
    return std::clamp(chunkSeconds, limits.paceMinSeconds, limits.paceMaxSeconds);
}

// The playlists of one pass, as the host listed them when it began, in its order. A build an item event cancelled
// goes to the end again, and counts a try.
class BuildPass {
public:
    explicit BuildPass(std::vector<PlaylistRef> playlists) : m_queue(playlists.begin(), playlists.end()) {}

    // The next to look at, taken off the queue, or none when the pass is over.
    std::optional<PlaylistRef> next() {
        if (m_queue.empty()) return std::nullopt;
        const PlaylistRef ref = m_queue.front();
        m_queue.pop_front();
        return ref;
    }

    // A build of it started.
    void noteTry(const PlaylistRef &ref) { m_tries[ref]++; }
    size_t triesOf(const PlaylistRef &ref) const {
        const auto found = m_tries.find(ref);
        return found == m_tries.end() ? 0 : found->second;
    }

    // Cancelled by an item event on it: once more at the end, if it has tries left.
    void requeue(const PlaylistRef &ref, const BackgroundBuildLimits &limits) {
        if (triesOf(ref) < limits.triesPerPlaylist) m_queue.push_back(ref);
    }

    // To the front, for the probe's runs, which say which playlist goes first.
    void moveToFront(const PlaylistRef &ref) {
        const auto found = std::find(m_queue.begin(), m_queue.end(), ref);
        if (found == m_queue.end()) return;
        m_queue.erase(found);
        m_queue.push_front(ref);
    }

    size_t left() const { return m_queue.size(); }

private:
    std::deque<PlaylistRef> m_queue;
    std::unordered_map<PlaylistRef, size_t, PlaylistRefHash> m_tries;
};

// What a turn came to, on bld_hop's a.
enum class BuildOutcome : int32_t {
    Queued = 1,       // its file is queued with the store
    Cancelled = 2,    // an item event on it, or an open of it, while it was read: tried again later if tries are left
    Held = 3,         // the store holds it now, as a panel opened it meanwhile
    SpecChanged = 4,  // the panels' spec isn't the one it was read for: tried again at the end, if it has tries left
    Gone = 5,         // the playlist went while it was read
    Budget = 6,       // the folder had reached the budget before it read anything: the pass ends
    Quit = 7,         // the host is going down
    Refused = 8,      // the store wouldn't queue it: closing, or the layout wasn't full
    Failed = 9,       // the host threw while it was read: logged, and tried again at the end if it has tries left
};

// Why a pass ended, on bld_done's c.
enum class BuildStop : int32_t {
    Done = 1,         // every playlist looked at
    Budget = 2,       // the folder reached directoryBudgetBytes
    DiskRefused = 3,  // the store has had a write refused this launch, so it's in memory only
    Quit = 4,
};

// What a running build reads between chunks: the latest activity and the detection jobs out. Written on main and by
// detection's workers, read by the builder's. Seconds on buildClockSeconds.
class BuildActivity {
public:
    void note(double now) {
        double seen = m_last.load(std::memory_order_relaxed);
        while (now > seen && !m_last.compare_exchange_weak(seen, now, std::memory_order_relaxed)) {
        }
    }
    void jobBegan() { m_jobs.fetch_add(1, std::memory_order_relaxed); }
    // Counts as activity too: the builder waits quietSeconds after the last one ends.
    void jobEnded(double now) {
        note(now);
        m_jobs.fetch_sub(1, std::memory_order_relaxed);
    }

    std::optional<double> last() const {
        const double seen = m_last.load(std::memory_order_relaxed);
        if (seen < 0) return std::nullopt;
        return seen;
    }
    int jobs() const { return m_jobs.load(std::memory_order_relaxed); }

private:
    std::atomic<double> m_last{-1};
    std::atomic<int> m_jobs{0};
};

inline double buildClockSeconds() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

// The process's. Never destroyed: a detection worker that outlasts on_quit's wait still ends its job here.
inline BuildActivity &backgroundBuildActivity() {
    static BuildActivity *activity = new BuildActivity();
    return *activity;
}

// A detection job, for as long as it's queued or running: owned by what its block owns, so it ends when the block
// does, whether it ran or was dropped.
class DetectionJobCount {
public:
    DetectionJobCount() { backgroundBuildActivity().jobBegan(); }
    ~DetectionJobCount() { backgroundBuildActivity().jobEnded(buildClockSeconds()); }
    DetectionJobCount(const DetectionJobCount &) = delete;
    DetectionJobCount &operator=(const DetectionJobCount &) = delete;
};

}  // namespace simplaylist
