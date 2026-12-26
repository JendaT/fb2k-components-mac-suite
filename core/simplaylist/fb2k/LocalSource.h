//
//  LocalSource.h
//  foo_simplaylist_mac
//
//  The Local search source (unified-search design 5.5, S30, S31, U1-3): a source for SearchHost, and through the platform's
//  jl_source_provider for anyone else, over the Media Library and every playlist (LocalCorpus.h). LocalCorpusFlow.h decides
//  when a corpus is built and which one answers, LocalJobs.h has the searches; here are the lanes between them and the host.
//
//  - The snapshot is read on main in slices: the library's get_all_items in one call first, then each playlist, at most
//    kLocalSliceTracks tracks a turn (a long one in ranges). In mode 1 the two live role playlists are left out. The build
//    lane deduplicates it and fills the engines.
//  - Playlist and library changes mark the corpus dirty (role playlists' items never do; a new playlist is empty). The
//    callbacks exist only while a corpus does, and a corpus only after a search: never without a jl_search element.
//  - A search runs on the search lane, and a hop to main delivers the track page with its exact total. With albums or artists
//    to group, a second hop delivers their pages and the completion (D25); otherwise the first carries it.
//  - A resolve's tracks are hashed on the lane as a set (S43, ShowHold.h), which goes with them.
//  - Every job holds a place in the shutdown gate and its own abort; the quit aborts them, and no sink is called after it.
//
//  Main thread, but for the lanes' work. Has to outlive the lanes, so the platform never destroys it.
//

#pragma once

#include "LocalJobs.h"
#include "simplaylist/LocalCorpusFlow.h"
#include "simplaylist/QuitGate.h"
#include "simplaylist/RolePanelPlan.h"

#include <functional>
#include <set>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

// {0732080C-3AC9-4082-8CA7-0A7C7109481F}
inline constexpr GUID kLocalGuid = {0x0732080c, 0x3ac9, 0x4082, {0x8c, 0xa7, 0x0a, 0x7c, 0x71, 0x09, 0x48, 0x1f}};
inline constexpr const char *kLocalGuidText = "{0732080C-3AC9-4082-8CA7-0A7C7109481F}";
inline constexpr const char *kLocalName = "Local";
inline constexpr uint32_t kLocalCaps = jl_cap_resolve | jl_cap_query_syntax | jl_cap_settings;
inline constexpr uint32_t kLocalKinds = jl_kind_bit(jl_kind_track) | jl_kind_bit(jl_kind_album) | jl_kind_bit(jl_kind_artist);

// The library selection's sort pattern, which every query and container resolve of Local's sorts by.
std::string sortPatternSetting();

// How its work went, for tests and measurements.
struct LocalSearchStats {
    bool corpus = false;        // a build exists
    size_t tracks = 0;          // the current build's, deduplicated
    bool coreReady = false;
    bool ownReady = false;
    int engine = 0;             // the setting as last read: 0 core, 1 own
    size_t builds = 0;          // snapshots started since launch
    double lastSnapMs = 0;      // the last snapshot's main-thread time, all slices
    double lastSliceMaxMs = 0;  // its longest slice (snap_slice_ms)
    double lastLibItemsMs = 0;  // its library get_all_items (lib_items_ms)
    double lastCoreBuildMs = 0; // the last core engine's add_tracks, all chunks
    double lastOwnBuildMs = 0;  // the last own engine's fold and add, all tracks
    size_t lastOwnBytes = 0;    // the own index's store
    size_t groupings = 0;       // searches whose albums and artists were grouped to the end (U3-1 P2)
    double lastGroupUs = 0;     // the last one's grouping on the search lane, its first kWindow hits
    // The longest delivery on main since the last reset: a completion hop's sink calls, the host's work in them included
    // (U3-1 P2); when it began, by Clock::awake.
    double deliverMaxUs = 0;
    uint64_t deliverMaxAtNs = 0;
    int deliverMaxHop = 0;  // 1: the track page (or the only hop), 2: the albums, artists and completion
    // Album and artist resolves (U3-1 P4) that completed ok, and the last one's pass over the corpus on the search lane, its
    // sort included.
    size_t containerResolves = 0;
    double lastContainerResolveMs = 0;
    // The table of years, genres and BPMs (S48): how often it was made since launch and the last making, on whichever lane;
    // a year's, genre's or BPM's resolves that completed ok, and the last one's search and sort, the making left out.
    size_t facetsPasses = 0;
    double lastFacetsMs = 0;
    size_t tagResolves = 0;
    double lastTagMs = 0;
    // The last query or container resolve's set hash (S43), on the search lane: its time, and the tracks hashed.
    double lastSetHashUs = 0;
    size_t lastSetHashTracks = 0;
};

// What Local asks of the component around it.
class LocalSurroundings {
public:
    virtual ~LocalSurroundings() = default;
    virtual bool browsingOn() = 0;
    virtual std::optional<size_t> rolePlaylist(PanelRole role) = 0;   // may throw
    virtual bool isRolePlaylist(size_t playlist) = 0;                 // may throw, and may write its owner record
    virtual TrackSet setOf(const metadb_handle_list &tracks) = 0;     // any thread
    // Around Local's own work on main, and a task: for a build that times them.
    virtual void turn(const std::function<void()> &body) { body(); }
    virtual std::shared_ptr<LocalTask> makeTask() { return std::make_shared<LocalTask>(); }
};

class LocalSource final : private LocalCorpusWork {
public:
    LocalSource(LocalSurroundings &around, Executor &executor, QuitGate &gate, const Clock &clock);
    ~LocalSource() override;

    // A search's kinds and limit are the query's. No sink is called before these return, and none after the quit.
    std::shared_ptr<LocalTask> search(const jl_search_query &query, LocalScope scope, std::shared_ptr<SearchSink> sink);
    // A query ref gives its scope's hits, an album or artist ref the container's tracks in the scope; track refs are taken as
    // they are. rebuilt: on a corpus that holds every change so far, the rebuild started, or waited for, when the current one
    // doesn't (K6). A tag (S48) compares whole values, a genre by its tagKey, on either engine from Local's own table.
    std::shared_ptr<LocalTask> resolve(const jl_entity_ref *refs, size_t count, const ResolveHow &how, std::shared_ptr<ResolveSink> sink);

    jl_source_state state(std::string &reason);
    uint32_t debounceMs() const;   // follows the engine setting (S30): the host reads it at each keystroke
    void openSettings();

    uint64_t corpusId() const { return m_flow.current() ? m_flow.current()->id : 0; }   // that a resolve now would read; 0 before the first
    bool stale() {
        m_flow.noteBrowsing();
        return m_flow.stale();
    }
    void release() { m_flow.release(); }   // the host's last session closed
    void stopForQuit();                    // right after the shutdown gate closes

    LocalSearchStats stats() const;
    void resetDeliverMax();
    uint64_t deliverTotalNs() const { return m_deliverTotalNs; }   // every delivery's time on main since launch
    void rebuild() { m_flow.rebuild(); }

private:
    using JobPtr = std::shared_ptr<LocalSearchJob>;
    using CorpusPtr = std::shared_ptr<LocalCorpus>;
    struct Snapshot;
    struct Callbacks;
    struct DeliverTimer;

    void listen(bool on) override;
    bool browsingOn() override { return m_around.browsingOn(); }
    std::shared_ptr<LocalBuild> makeBuild() override;
    void takeSnapshot(std::shared_ptr<LocalBuild> build) override;
    std::optional<std::string> buildIndex(std::shared_ptr<LocalBuild> build, LocalEngine engine) override;
    bool buildFacets(std::shared_ptr<LocalBuild> build) override;
    void run(std::shared_ptr<LocalJob> job) override;
    void end(std::shared_ptr<LocalJob> job) override;
    void say(const std::string &line) override;

    void snapshotStep(const std::shared_ptr<Snapshot> &snapshot);
    void finishSnapshot(const std::shared_ptr<Snapshot> &snapshot);
    void queueRoleCheck(size_t playlist);
    void tagsChanged(metadb_handle_list_cref items);

    JobPtr startJob();
    std::shared_ptr<LocalTask> submit(const JobPtr &job);
    std::shared_ptr<LocalTask> endLater(const JobPtr &job);
    void endedTask(const JobPtr &job);
    void deliver(const JobPtr &job);
    void deliverGroups(const JobPtr &job);
    void deliverGroupPage(const JobPtr &job, jl_entity_kind kind, const std::vector<LocalSearchJob::GroupRow> &rows, uint32_t total);
    void noteStats(const LocalSearchJob &job);
    double msSince(MonoTime start) const { return static_cast<double>((m_clock.awake() - start).count()) / 1e6; }

    LocalSurroundings &m_around;
    Executor &m_executor;
    QuitGate &m_gate;
    const Clock &m_clock;
    LocalCorpusFlow m_flow;
    const std::shared_ptr<Lane> m_searchLane, m_buildLane;
    LocalSearcher m_searcher;   // the search lane's alone
    uint64_t m_lastBuildId = 0;
    std::vector<std::shared_ptr<LocalTask>> m_live;
    std::unique_ptr<Callbacks> m_callbacks;
    std::set<size_t> m_roleChecks;   // playlists whose item events wait for a role check
    bool m_roleCheckQueued = false;
    titleformat_object::ptr m_titleScript, m_artistScript, m_albumScript, m_groupScript;
    LocalSearchStats m_stats;
    uint64_t m_deliverTotalNs = 0;
};

}  // namespace search
JL_COMPONENT_END
