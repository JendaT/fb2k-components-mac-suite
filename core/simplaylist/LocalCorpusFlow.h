//
//  LocalCorpusFlow.h
//  foo_simplaylist_mac
//
//  The life of the Local search source's corpus (unified-search design 5.5, S30, U1-3; fb2k/LocalSource.h has the tracks and
//  the indexes): which Build answers a search, when another is made, and what waits for it.
//
//  - A Build's snapshot is taken first; then an engine is built on it the first time a job needs it, the other one only if a
//    job needs it too. Changing the engine setting drops the Build, so the next job builds afresh.
//  - Changes of the library and the playlists mark the corpus dirty. A job rebuilds a dirty corpus at least kRebuildGap after
//    the last build began, with the engines the current one has, and is answered from the current one until the new one is
//    ready. A job may ask for the changes there are now (LocalJob::needsChanges, K6): it waits for a Build whose snapshot
//    began after them.
//  - Browsing turned on or off is such a change, though nothing tells of it: the role playlists go out or come in. It is
//    seen when a job is placed, and by noteBrowsing.
//  - A rebuild takes over once it has every engine and the table that the current Build has, or couldn't build one.
//  - A job that waits is run once its Build has its engine, or ends: cancelled with its task or its corpus, or failed.
//  - The changes are listened for only while a Build does exist, and a Build only after a job.
//
//  Main thread throughout. A job never ends inside the call that placed it.
//

#pragma once

#include "common/DateTime.h"
#include "common/SourceTypes.h"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

enum class LocalEngine { Core, Own };

// A Build, as its life goes. Whoever does the work derives his own.
class LocalBuild {
public:
    virtual ~LocalBuild() = default;
    // Its snapshot, engines and table stop at their next check.
    virtual void abort() = 0;
    virtual bool aborted() const = 0;
    virtual size_t trackCount() const = 0;

    struct Index {
        bool ready = false;
        bool building = false;
        bool failed = false;
        std::string error;
        bool begun() const { return ready || building || failed; }
    };
    Index &index(LocalEngine engine) { return m_index[(size_t)engine]; }
    const Index &index(LocalEngine engine) const { return m_index[(size_t)engine]; }

    uint64_t id = 0;
    uint64_t changes = 0;         // every change up to that one is in it
    bool rolesLeftOut = false;    // Browsing as its snapshot began: on, and the role playlists are left out
    bool facetsKept = false;      // the table is made, or its making has been asked for: tag edits are noted for it
    bool facetsBuilding = false;  // before the Build takes over

private:
    Index m_index[2];
};

class LocalJob {
public:
    virtual ~LocalJob() = default;
    virtual bool aborted() const = 0;   // its task was cancelled

    LocalEngine engine = LocalEngine::Core;
    uint64_t needsChanges = 0;          // the LocalBuild::changes it needs at least
    std::shared_ptr<LocalBuild> build;  // the one that answers it
    jl_source_status status = jl_source_ok;
    std::string message;
};

// The work itself. Nothing here calls the flow back at once, but a turn of main later.
class LocalCorpusWork {
public:
    virtual ~LocalCorpusWork() = default;
    virtual void listen(bool on) = 0;                               // to the changes; on again is nothing new
    virtual bool browsingOn() = 0;
    virtual std::shared_ptr<LocalBuild> makeBuild() = 0;            // with an id no other had
    virtual void takeSnapshot(std::shared_ptr<LocalBuild> build) = 0;                       // then snapshotDone
    // Then indexDone; or why it can't even begin.
    virtual std::optional<std::string> buildIndex(std::shared_ptr<LocalBuild> build, LocalEngine engine) = 0;
    virtual bool buildFacets(std::shared_ptr<LocalBuild> build) = 0;                        // then facetsDone; false: it won't, at the quit
    virtual void run(std::shared_ptr<LocalJob> job) = 0;            // on its Build, whose engine is ready
    virtual void end(std::shared_ptr<LocalJob> job) = 0;            // with the status it has
    virtual void say(const std::string &line) = 0;
};

class LocalCorpusFlow {
public:
    static constexpr Millis kRebuildGap{2000};   // 5.5's rule

    LocalCorpusFlow(LocalCorpusWork &work, const Clock &clock) : m_work(work), m_clock(clock) {}
    LocalCorpusFlow(const LocalCorpusFlow &) = delete;
    LocalCorpusFlow &operator=(const LocalCorpusFlow &) = delete;

    // The engine setting as read for the next job.
    void setEngine(LocalEngine setting);
    void place(const std::shared_ptr<LocalJob> &job);

    void changed();   // the library or a playlist
    uint64_t changes() const { return m_changes; }
    // Browsing on or off since the newest corpus began counts as a change. Before stale() and knownEmpty().
    void noteBrowsing();
    // Whether a job placed now would read a corpus from before a change: the current one while its rebuild waits or runs,
    // the first while that is still being taken. False with neither: the first is then taken from things as they are.
    bool stale() const;

    const std::shared_ptr<LocalBuild> &current() const { return m_current; }
    const std::shared_ptr<LocalBuild> &next() const { return m_next; }   // a rebuild whose engines are being built
    // The Build whose snapshot is being taken; one that isn't any more needs no further slice.
    bool taking(const LocalBuild &build) const { return !m_quitting && m_taking && m_taking.get() == &build && !build.aborted(); }
    // Whether there is a corpus and it is empty, with nothing changed since.
    bool knownEmpty() const { return m_current && !m_taking && !m_dirty && m_current->trackCount() == 0; }

    void snapshotDone(const std::shared_ptr<LocalBuild> &build, bool ok);
    void indexDone(const std::shared_ptr<LocalBuild> &build, LocalEngine engine, bool ok, std::string error);
    void facetsDone(const std::shared_ptr<LocalBuild> &build);

    // A rebuild now, with the engines the current one has. Nothing with none, or with a rebuild running.
    void rebuild();
    // The corpus goes, and jobs that wait for one end, failed.
    void release();
    void stopForQuit();
    bool quitting() const { return m_quitting; }

    size_t builds() const { return m_builds; }   // snapshots begun so far

private:
    void drop();
    void startSnapshot(bool core, bool own);
    void startRebuild(LocalEngine engine);
    void buildEngine(const std::shared_ptr<LocalBuild> &build, LocalEngine engine);
    void maybeTakeOver();
    void flushPending();
    bool serves(const LocalJob &job) const { return m_current && m_current->changes >= job.needsChanges; }

    LocalCorpusWork &m_work;
    const Clock &m_clock;
    std::shared_ptr<LocalBuild> m_current, m_next;
    std::shared_ptr<LocalBuild> m_taking;
    bool m_wanted[2] = {false, false};   // the engines to build once it is taken
    bool m_dirty = false;
    uint64_t m_changes = 0;
    MonoTime m_lastBuild{0};
    std::optional<LocalEngine> m_setting;
    std::vector<std::shared_ptr<LocalJob>> m_pending;
    bool m_quitting = false;
    size_t m_builds = 0;
};

// Local's own state: what its line says when it can't search.
struct LocalSourceFacts {
    bool libraryLoading = false;
    bool indexMissing = false;   // the core is the engine, and it has no index service
    bool knownEmpty = false;     // LocalCorpusFlow's
};
jl_source_state localStateOf(const LocalSourceFacts &facts, std::string &reason);

}  // namespace search
JL_COMPONENT_END
