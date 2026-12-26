//
//  LocalCorpusFlow.cpp
//  foo_simplaylist_mac
//
//  See LocalCorpusFlow.h.
//

#include "LocalCorpusFlow.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

void LocalCorpusFlow::changed() {
    if (!m_current && !m_taking && !m_next) return;
    m_dirty = true;
    m_changes++;
}

void LocalCorpusFlow::noteBrowsing() {
    const LocalBuild *newest = m_taking ? m_taking.get() : m_next ? m_next.get() : m_current.get();
    if (newest && newest->rolesLeftOut != m_work.browsingOn()) changed();
}

bool LocalCorpusFlow::stale() const {
    const LocalBuild *answers = m_current ? m_current.get() : m_taking.get();
    return answers && answers->changes < m_changes;
}

// The snapshot's and every Build's work stops at its next check. A Build a rebuild replaces is left to finish whatever a
// waiting job needs of it.
void LocalCorpusFlow::drop() {
    for (std::shared_ptr<LocalBuild> *build : {&m_current, &m_next, &m_taking}) {
        if (*build) (*build)->abort();
    }
    m_current.reset();
    m_next.reset();
    m_taking.reset();
}

void LocalCorpusFlow::setEngine(LocalEngine setting) {
    // Changing the setting drops the other engine's index (S30): the whole Build goes, and the next one has the new engine.
    if (m_setting && *m_setting != setting) drop();
    m_setting = setting;
}

void LocalCorpusFlow::startSnapshot(bool core, bool own) {
    if (m_taking) {
        m_wanted[0] = m_wanted[0] || core;
        m_wanted[1] = m_wanted[1] || own;
        return;
    }
    m_work.listen(true);
    m_taking = m_work.makeBuild();
    m_wanted[0] = core;
    m_wanted[1] = own;
    m_dirty = false;
    m_taking->changes = m_changes;
    m_taking->rolesLeftOut = m_work.browsingOn();
    m_lastBuild = m_clock.awake();
    m_builds++;
    m_work.takeSnapshot(m_taking);
}

void LocalCorpusFlow::snapshotDone(const std::shared_ptr<LocalBuild> &build, bool ok) {
    if (m_quitting || m_taking != build) return;
    m_taking.reset();
    if (!ok) {
        for (const auto &job : m_pending) job->needsChanges = 0;  // a rebuild that failed: the current one serves
        flushPending();
        return;
    }
    // The first: jobs wait for its engines. A rebuild: jobs use current until next's engines are ready.
    (m_current ? m_next : m_current) = build;
    if (m_wanted[0]) buildEngine(build, LocalEngine::Core);
    if (m_wanted[1]) buildEngine(build, LocalEngine::Own);
    maybeTakeOver();
    flushPending();
}

// An engine for this Build, once. Never ends a job by itself: flushPending does.
void LocalCorpusFlow::buildEngine(const std::shared_ptr<LocalBuild> &build, LocalEngine engine) {
    LocalBuild::Index &index = build->index(engine);
    if (index.begun()) return;
    if (std::optional<std::string> error = m_work.buildIndex(build, engine)) {
        index.failed = true;
        index.error = std::move(*error);
        return;
    }
    index.building = true;
}

void LocalCorpusFlow::indexDone(const std::shared_ptr<LocalBuild> &build, LocalEngine engine, bool ok, std::string error) {
    LocalBuild::Index &index = build->index(engine);
    index.building = false;
    index.ready = ok;
    index.failed = !ok;
    index.error = std::move(error);
    if (!ok && engine == LocalEngine::Core && index.error != "aborted") m_work.say(index.error);
    if (m_quitting) return;
    maybeTakeOver();
    flushPending();
}

void LocalCorpusFlow::facetsDone(const std::shared_ptr<LocalBuild> &build) {
    build->facetsBuilding = false;
    if (m_quitting) return;
    maybeTakeOver();
    flushPending();
}

// An engine the current Build finished after the rebuild began is started on the rebuild here, so it can't wait for it
// forever.
void LocalCorpusFlow::maybeTakeOver() {
    if (!m_next || !m_current) return;
    const std::shared_ptr<LocalBuild> next = m_next;
    bool settled = true;
    for (LocalEngine engine : {LocalEngine::Core, LocalEngine::Own}) {
        if (m_current->index(engine).ready) buildEngine(next, engine);  // nothing once begun
    }
    if (m_current->facetsKept && !next->facetsKept) {
        next->facetsKept = true;  // before the pass: an edit made during it is read again after it
        next->facetsBuilding = m_work.buildFacets(next);
    }
    for (LocalEngine engine : {LocalEngine::Core, LocalEngine::Own}) {
        const LocalBuild::Index &index = next->index(engine);
        settled = settled && !index.building && (!m_current->index(engine).ready || index.ready || index.failed);
    }
    if (!settled || next->facetsBuilding) return;
    m_current = next;
    m_next.reset();
}

// The current corpus rebuilt with the engines it has and this one, unless a rebuild runs.
void LocalCorpusFlow::startRebuild(LocalEngine engine) {
    if (m_taking || m_next) return;
    startSnapshot(m_current->index(LocalEngine::Core).ready || engine == LocalEngine::Core,
                  m_current->index(LocalEngine::Own).ready || engine == LocalEngine::Own);
}

void LocalCorpusFlow::rebuild() {
    if (m_quitting || !m_current || m_taking || m_next) return;
    startSnapshot(m_current->index(LocalEngine::Core).ready, m_current->index(LocalEngine::Own).ready);
}

void LocalCorpusFlow::place(const std::shared_ptr<LocalJob> &job) {
    if (m_quitting) return;
    noteBrowsing();
    if (m_current && m_dirty && m_clock.awake() - m_lastBuild >= kRebuildGap) startRebuild(job->engine);
    if (m_current && !serves(*job)) {
        startRebuild(job->engine);  // without the gap: the job asks for the changes there are now
        m_pending.push_back(job);
        return;
    }
    if (!m_current) {
        startSnapshot(job->engine == LocalEngine::Core, job->engine == LocalEngine::Own);
        m_pending.push_back(job);  // its Build comes with the snapshot
        return;
    }
    job->build = m_current;
    if (job->build->index(job->engine).ready) {
        m_work.run(job);
        return;
    }
    buildEngine(job->build, job->engine);
    m_pending.push_back(job);
    flushPending();  // an engine that failed before ends the job
}

// Jobs that waited for the first snapshot get its Build, and their engine starts; one that needs a newer Build than the
// current waits for the rebuild, started here when none runs; then jobs whose engine is ready run, and jobs whose engine
// failed, whose snapshot failed, or whose task was cancelled while waiting end. Never re-entered: the work calls nothing
// back at once.
void LocalCorpusFlow::flushPending() {
    if (m_quitting) {
        m_pending.clear();
        return;
    }
    for (const auto &job : m_pending) {
        if (job->build || !m_current) continue;
        if (serves(*job)) {
            job->build = m_current;
            buildEngine(m_current, job->engine);
        } else if (!job->aborted()) {
            startRebuild(job->engine);
        }
    }
    const std::vector<std::shared_ptr<LocalJob>> waiting = std::exchange(m_pending, {});
    const auto end = [this](const std::shared_ptr<LocalJob> &job, jl_source_status status, std::string message = {}) {
        job->status = status;
        job->message = std::move(message);
        m_work.end(job);
    };
    for (const std::shared_ptr<LocalJob> &job : waiting) {
        const LocalBuild::Index *index = job->build ? &job->build->index(job->engine) : nullptr;
        if (job->aborted()) {
            end(job, jl_source_cancelled);
        } else if (!index) {
            if (m_taking || m_next) {
                m_pending.push_back(job);  // the first snapshot, or the rebuild it needs, isn't done yet
            } else {
                end(job, jl_source_failed, "Local search couldn't read the library and playlists");
            }
        } else if (index->ready) {
            m_work.run(job);
        } else if (!index->failed) {
            m_pending.push_back(job);
        } else if (job->build->aborted()) {
            end(job, jl_source_cancelled);  // its corpus was dropped (a setting change, a release)
        } else {
            end(job, jl_source_failed,
                job->engine == LocalEngine::Core && !index->error.empty() ? index->error : "Local search couldn't build its index");
        }
    }
}

void LocalCorpusFlow::release() {
    drop();
    m_work.listen(false);
    m_dirty = false;
    m_setting.reset();
    flushPending();
}

void LocalCorpusFlow::stopForQuit() {
    m_quitting = true;
    m_pending.clear();
    drop();
    m_work.listen(false);
}

jl_source_state localStateOf(const LocalSourceFacts &facts, std::string &reason) {
    reason.clear();
    if (facts.libraryLoading) {
        reason = "Library is loading\xE2\x80\xA6";
        return jl_state_loading;
    }
    if (facts.indexMissing) {
        reason = "foobar2000's search index isn't available";
        return jl_state_needs_setup;
    }
    // An empty corpus says so only while nothing has changed since its build. Once the library or a playlist changes (a folder
    // added through [Set Up...]) it reads ready, so the session searches the text again and that search rebuilds it; a rebuild
    // still empty says so again.
    if (facts.knownEmpty) {
        reason = "No Media Library folders";
        return jl_state_needs_setup;
    }
    return jl_state_ready;
}

}  // namespace search
JL_COMPONENT_END
