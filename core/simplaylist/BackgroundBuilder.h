//
//  BackgroundBuilder.h
//  foo_simplaylist_mac
//
//  N1: after launch, at low priority, the layout file of each playlist that has none, one at a time, so its first open
//  is a hit. What reads a playlist is given to it; it writes through CachedLayouts::writeBuilt.
//
//  What it builds and when is BackgroundBuildPolicy.h: one pass over the playlists as the host lists them, from
//  some seconds after the first panel's first open, once that list has its layout and its art in view, and only with a
//  spec every panel agrees on. A turn waits for quiet: no detection job out, and nothing for a few seconds since an
//  open, a scroll or a playback start. A running build pauses between chunks for the same, so an open never waits for
//  more than the chunk it found going. It reads the metadb only, on a lane of its own at utility priority, a chunk at a
//  time (64 tracks), and after each chunk sleeps: it asks for as long as the chunk took by the steady clock, its query and
//  its scan, within 1 and 100 ms (paceFor). That's at least as long asleep as in a chunk up to 100 ms, so at most about
//  half its time in chunks by the clock, not by CPU. The sleeps run longer than asked: at 4ec0ce1, with 256-track chunks,
//  it was in queries for 27% of its reading time on a first-read pass and 11% on a warm one, with its CPU at 7% and 10% of
//  it. Never activates or changes a playlist.
//
//  The shutdown gate stops it: its worker holds the list and the compiled patterns in a place in the gate, and looks
//  at the gate's flag between chunks, before its pacing sleep, after it and while it pauses. The sleep and the pause's
//  polls wake when the gate closes (pauseUnlessClosing), so a quit waits for the rest of the chunk out at most, its query
//  and its scan; before FX4 it could be the rest of the sleep instead, overshoot included, as the flag is looked at before
//  the sleep, not in it. kBackgroundBuilderEnabled is the switch.
//

#pragma once

#include "BackgroundBuildPolicy.h"
#include "CachedLayouts.h"
#include "DetectionCore.h"
#include "QuitGate.h"
#include "common/Executor.h"

JL_COMPONENT_BEGIN(simplaylist)

// The process's: it outlives its lane's tasks, so make it once and never delete it. Main thread, but for what's marked
// otherwise.
class BackgroundBuilder {
public:
    // One playlist's tracks and the compiled patterns, made on main and read whole on the lane.
    class Read {
    public:
        virtual ~Read() = default;
        virtual size_t count() const = 0;
        // A full layout with its fingerprint. between() is asked before each chunk, may sleep and says whether to stop:
        // null then.
        virtual GroupLayoutPtr run(size_t chunkTracks, const Cancelled &between) = 0;
    };
    struct Panels {
        std::vector<GroupSpec> specs;  // one a panel
        bool idle = true;              // every panel
    };
    struct Listed {
        size_t number = SIZE_MAX;      // the host's, and SIZE_MAX for a playlist that's gone
        bool shown = false;            // the active playlist, or one a bound panel shows, whose own detection saves it
        size_t count = 0;
    };

    class Host {
    public:
        virtual ~Host() = default;
        virtual bool enabled() = 0;
        virtual double now() = 0;                                   // seconds, on activity's clock. Any thread
        virtual Panels panels() = 0;
        virtual bool isWaitingForArtInView() = 0;                   // asked only before the first turn
        virtual std::vector<PlaylistRef> playlists() = 0;           // in the host's order
        virtual std::optional<PlaylistRef> first() { return std::nullopt; }   // of those, one to begin the pass with
        virtual Listed find(const PlaylistRef &ref) = 0;
        virtual std::unique_ptr<Read> read(const PlaylistRef &ref, const GroupSpec &spec) = 0;
        virtual CachedLayouts &layouts() = 0;
        virtual size_t layoutBytes(const std::string &directory) = 0;   // CachedLayouts::layoutBytes. On the lane
        virtual bool guarded(const char *what, const std::function<void()> &body) = 0;   // false: it threw. Any thread
        virtual uint64_t threadMicroseconds() { return 0; }             // the calling thread's processor time, for the marks
    };

    BackgroundBuilder(Host &host, Executor &executor, QuitGate &gate, BuildActivity &activity)
        : m_host(host), m_executor(executor), m_gate(gate), m_activity(activity) {}
    BackgroundBuilder(const BackgroundBuilder &) = delete;
    BackgroundBuilder &operator=(const BackgroundBuilder &) = delete;

    // A panel opened a list or refreshed the one it has: activity. The first one starts the clock on the delay. A build of
    // that playlist stops, as the panel's own detection saves it.
    void noteOpen(const std::optional<PlaylistRef> &ref);
    // An item event on that playlist, from inside the host's callback: a build of it stops, and it's tried again at the end
    // of the pass, if it has tries left.
    void noteEdited(const PlaylistRef &ref);
    // For on_quit, after the gate has closed: nothing is looked at again. A build reading sees the gate's flag at its next
    // chunk, and leaves its place.
    void stopForQuit();
    // The host has been enabled since the first open.
    void enabledNow();

    struct Progress {
        bool passOver = false;
        bool reading = false;     // a build is out
        size_t chunksRead = 0;    // of that build, so far: stored as the pacing sleep after a chunk begins
        bool chunkOut = false;    // one of its chunks is being read now, its query first
        size_t built = 0;         // files queued this pass
        size_t skipped = 0;
    };
    Progress progress() const;

private:
    struct Result;
    using Cancel = CancelToken;

    void scheduleLook(double seconds);
    void look();
    void startTurn(const GroupSpec &spec);
    void startBuild(const PlaylistRef &ref, const Listed &listed, const GroupSpec &spec);
    Result readOnLane(Read &read, const Cancel &cancel, const std::string &directory);
    void buildDidFinish(const PlaylistRef &ref, const Cancel &cancel, const Result &result);
    void endPass(BuildStop stop);

    Host &m_host;
    Executor &m_executor;
    QuitGate &m_gate;
    BuildActivity &m_activity;
    const BackgroundBuildLimits m_limits;

    std::optional<double> m_firstOpen;
    std::optional<double> m_lastTurnEnd;
    bool m_started = false;
    bool m_passOver = false;
    bool m_stopped = false;
    std::optional<BuildPass> m_pass;
    size_t m_built = 0;
    size_t m_skipped = 0;
    std::optional<BuildWait> m_lastWait;
    TimerToken m_look;           // a new one replaces the one before
    bool m_lookPending = false;
    std::optional<PlaylistRef> m_building;  // the build out, if any
    Cancel m_buildingCancel;
    std::string m_buildingSpecKey;
    std::atomic<size_t> m_chunksRead{0};    // these two the lane writes
    std::atomic<bool> m_chunkOut{false};    // from the go between chunks to the next look, or the read's end
    std::shared_ptr<Lane> m_lane;
};

JL_COMPONENT_END
