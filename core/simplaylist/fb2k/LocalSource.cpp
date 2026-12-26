//
//  LocalSource.cpp
//  foo_simplaylist_mac
//
//  See LocalSource.h.
//

#include "LocalSource.h"

#include "ConfigStore.h"
#include "SearchTracksSdk.h"
#include "TitleFormatHelper.h"
#include "common/ShutdownGate.h"
#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/LocalGroups.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

namespace {

LocalEngine engineSetting() {
    const int64_t engine = simplaylist_config::getConfigInt(simplaylist_config::kSearchEngine, simplaylist_config::kDefaultSearchEngine);
    return engine == 1 ? LocalEngine::Own : LocalEngine::Core;
}

void sayLocal(const char *what) { FB2K_console_formatter() << "[SimPlaylist] Local search: " << what; }

template <class Call>
void guarded(Call &&call) {
    try {
        call();
    } catch (const std::exception &e) {
        sayLocal(e.what());
    } catch (...) {
        sayLocal("a host sink threw");
    }
}

template <class T>
std::shared_ptr<GateHeld<T, QuitGate>> held(QuitGate &gate, T value) {
    auto made = std::make_shared<GateHeld<T, QuitGate>>(gate, std::move(value));
    return *made ? made : nullptr;
}

jl_entity_view viewOf(jl_entity_kind kind) {
    jl_entity_view view{};
    view.kind = kind;
    view.id = view.location = view.title = view.subtitle = view.detail = view.isrc = view.badge = view.badge_note = view.artwork = "";
    return view;
}

}  // namespace

std::string sortPatternSetting() {
    return simplaylist_config::getConfigString(simplaylist_config::kLibrarySelectionSortPattern,
                                               simplaylist_config::kDefaultLibrarySelectionSortPattern);
}

struct LocalSource::Snapshot {
    CorpusPtr corpus;
    metadb_handle_list items;
    size_t playlist = 0;
    size_t item = 0;
    size_t libraryItems = 0;
    std::set<size_t> roles;  // mode 1: the role playlists, left out
    double totalMs = 0;
    double sliceMaxMs = 0;
    double libItemsMs = 0;
};

// --- The host's changes ---

struct LocalSource::Callbacks {
    struct Playlists : playlist_callback_impl_base {
        explicit Playlists(LocalSource &s)
            : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_replaced | flag_on_playlists_removed),
              source(s) {}
        void on_items_added(t_size playlist, t_size, metadb_handle_list_cref, const bit_array &) override { source.queueRoleCheck(playlist); }
        void on_items_removed(t_size playlist, const bit_array &, t_size, t_size) override { source.queueRoleCheck(playlist); }
        void on_items_replaced(t_size playlist, const bit_array &, const pfc::list_base_const_t<t_on_items_replaced_entry> &) override {
            source.queueRoleCheck(playlist);
        }
        void on_playlists_removed(const bit_array &, t_size, t_size) override { source.m_flow.changed(); }
        LocalSource &source;
    };
    struct Library : library_callback_v2_dynamic_impl_base {
        explicit Library(LocalSource &s) : source(s) {}
        void on_items_added(metadb_handle_list_cref) override { source.m_flow.changed(); }
        void on_items_removed(metadb_handle_list_cref) override { source.m_flow.changed(); }
        void on_items_modified_v2(metadb_handle_list_cref, metadb_io_callback_v2_data &) override {}
        void on_library_initialized() override { source.m_flow.changed(); }
        LocalSource &source;
    };
    struct Tags : metadb_io_callback_dynamic_impl_base {
        explicit Tags(LocalSource &s) : source(s) {}
        // A display hook's change (fromhook) leaves the tags as they were.
        void on_changed_sorted(metadb_handle_list_cref items, bool fromhook) override {
            if (!fromhook) source.tagsChanged(items);
        }
        LocalSource &source;
    };
    explicit Callbacks(LocalSource &source) : playlists(source), library(source), tags(source) {}
    Playlists playlists;
    Library library;
    Tags tags;
};

LocalSource::LocalSource(LocalSurroundings &around, Executor &executor, QuitGate &gate, const Clock &clock)
    : m_around(around),
      m_executor(executor),
      m_gate(gate),
      m_clock(clock),
      m_flow(*this, clock),
      m_searchLane(executor.makeLane("jl.search.local", Priority::UserInitiated)),
      m_buildLane(executor.makeLane("jl.search.local.build", Priority::Utility)),
      m_searcher(clock) {}

LocalSource::~LocalSource() = default;

void LocalSource::listen(bool on) {
    if (!on) {
        m_callbacks.reset();
    } else if (!m_callbacks) {
        m_callbacks = std::make_unique<Callbacks>(*this);
    }
}

// Role playlists' item events never mark the corpus dirty. Their role is read one hop later, outside the callback: the
// router's find may write its owner record, which a playlist callback mustn't.
void LocalSource::queueRoleCheck(size_t playlist) {
    m_roleChecks.insert(playlist);
    if (m_roleCheckQueued) return;
    m_roleCheckQueued = true;
    m_executor.postMain([this] {
        m_roleCheckQueued = false;
        const std::set<size_t> playlists = std::exchange(m_roleChecks, {});
        if (m_flow.quitting()) return;
        try {
            for (size_t changed : playlists) {
                if (!m_around.isRolePlaylist(changed)) {
                    m_flow.changed();
                    return;
                }
            }
        } catch (...) {
            m_flow.changed();
        }
    });
}

void LocalSource::tagsChanged(metadb_handle_list_cref items) {
    for (const std::shared_ptr<LocalBuild> &build : {m_flow.current(), m_flow.next()}) {
        if (!build) continue;
        LocalCorpus &corpus = static_cast<LocalCorpus &>(*build);
        const LocalBuild::Index &own = corpus.index(LocalEngine::Own);
        if (own.ready || own.building) noteChanged(corpus.refold, corpus.refoldMark, items);
        if (corpus.facetsKept) noteChanged(corpus.refacet, corpus.refacetMark, items);
    }
}

// --- Building ---

// Deleted on main, whoever lets go of it last: its core index's release must be there (U1-0).
std::shared_ptr<LocalBuild> LocalSource::makeBuild() {
    CorpusPtr corpus(new LocalCorpus, [&executor = m_executor](LocalCorpus *last) {
        if (executor.onMain()) {
            delete last;
            return;
        }
        executor.postMain([last] { delete last; });
    });
    corpus->id = ++m_lastBuildId;
    return corpus;
}

// The library, in one call, and the role playlists to leave out; then the playlists, a slice a turn.
void LocalSource::takeSnapshot(std::shared_ptr<LocalBuild> build) {
    auto snapshot = std::make_shared<Snapshot>();
    snapshot->corpus = std::static_pointer_cast<LocalCorpus>(build);
    const MonoTime start = m_clock.awake();
    try {
        library_manager_v4::ptr library;
        if (library_manager_v4::tryGet(library) && library->is_initialized()) library->get_all_items(snapshot->items);
        snapshot->libraryItems = snapshot->items.get_count();
        for (PanelRole role : {PanelRole::Browser, PanelRole::NowPlaying}) {
            if (const std::optional<size_t> found = m_around.rolePlaylist(role)) snapshot->roles.insert(*found);
        }
    } catch (const std::exception &e) {
        sayLocal(e.what());
    }
    snapshot->libItemsMs = msSince(start);
    snapshot->totalMs += snapshot->libItemsMs;
    snapshot->sliceMaxMs = snapshot->libItemsMs;
    m_executor.postMain([this, snapshot] { snapshotStep(snapshot); });
}

void LocalSource::snapshotStep(const std::shared_ptr<Snapshot> &snapshot) {
    m_around.turn([&] {
        if (!m_flow.taking(*snapshot->corpus)) return;
        const MonoTime start = m_clock.awake();
        size_t taken = 0;
        try {
            auto manager = playlist_manager::get();
            const size_t count = manager->get_playlist_count();
            metadb_handle_list part;  // playlist_get_items clears its output, so each range lands here first
            while (taken < kLocalSliceTracks && snapshot->playlist < count) {
                const size_t playlist = snapshot->playlist;
                const size_t items = snapshot->roles.count(playlist) ? 0 : manager->playlist_get_item_count(playlist);
                if (snapshot->item >= items) {
                    snapshot->playlist++;
                    snapshot->item = 0;
                    continue;
                }
                const size_t length = std::min(kLocalSliceTracks - taken, items - snapshot->item);
                manager->playlist_get_items(playlist, part, pfc::bit_array_range(snapshot->item, length));
                snapshot->items.add_items(part);
                snapshot->item += length;
                taken += length;
            }
        } catch (const std::exception &e) {
            sayLocal(e.what());
            snapshot->playlist = SIZE_MAX;
        }
        const double ms = msSince(start);
        snapshot->totalMs += ms;
        snapshot->sliceMaxMs = std::max(snapshot->sliceMaxMs, ms);
        size_t count = 0;
        try {
            count = playlist_manager::get()->get_playlist_count();
        } catch (...) {
        }
        if (snapshot->playlist >= count) {
            finishSnapshot(snapshot);
            return;
        }
        m_executor.postMain([this, snapshot] { snapshotStep(snapshot); });
    });
}

void LocalSource::finishSnapshot(const std::shared_ptr<Snapshot> &snapshot) {
    const auto work = held(m_gate, snapshot);
    if (!work) return;
    m_buildLane->post([this, work] {
        const std::shared_ptr<Snapshot> taken = work->value();
        bool ok = false;
        try {
            ok = taken->corpus->take(taken->items, taken->libraryItems);
            taken->items.remove_all();
        } catch (...) {
            ok = false;
        }
        m_executor.postMain([this, taken, ok] {
            if (m_flow.taking(*taken->corpus)) {
                m_stats.lastSnapMs = taken->totalMs;
                m_stats.lastSliceMaxMs = taken->sliceMaxMs;
                m_stats.lastLibItemsMs = taken->libItemsMs;
            }
            m_flow.snapshotDone(taken->corpus, ok);
        });
    });
}

std::optional<std::string> LocalSource::buildIndex(std::shared_ptr<LocalBuild> build, LocalEngine engine) {
    const CorpusPtr corpus = std::static_pointer_cast<LocalCorpus>(build);
    if (engine == LocalEngine::Core) {
        search_index_manager::ptr manager;
        try {
            if (!search_index_manager::tryGet(manager)) return "foobar2000's search index isn't available";
            corpus->core = manager->create_index(metadb_handle_list(), nullptr);  // main only (U1-0)
        } catch (const std::exception &e) {
            return e.what();
        }
    }
    const auto work = held(m_gate, corpus);
    if (!work) return std::nullopt;
    m_buildLane->post([this, work, engine] {
        const CorpusPtr filled = work->value();
        std::string error;
        bool ok = true;
        const MonoTime start = m_clock.awake();
        try {
            filled->fill(engine);
        } catch (const exception_aborted &) {
            ok = false;
            error = "aborted";
        } catch (const std::exception &e) {
            ok = false;
            error = e.what();
        } catch (...) {
            ok = false;
            error = "failed";
        }
        const double ms = msSince(start);
        m_executor.postMain([this, filled, engine, ok, error, ms] {
            if (engine == LocalEngine::Core) {
                if (ok) m_stats.lastCoreBuildMs = ms;
                if (!ok) filled->core.release();
            } else if (ok) {
                m_stats.lastOwnBuildMs = ms;
                m_stats.lastOwnBytes = filled->own.storedBytes();
            }
            m_flow.indexDone(filled, engine, ok, error);
        });
    });
    return std::nullopt;
}

// One that fails is no reason to wait: the first use makes it.
bool LocalSource::buildFacets(std::shared_ptr<LocalBuild> build) {
    const auto work = held(m_gate, std::static_pointer_cast<LocalCorpus>(build));
    if (!work) return false;
    m_buildLane->post([this, work] {
        const CorpusPtr corpus = work->value();
        const MonoTime start = m_clock.awake();
        try {
            corpus->makeFacets(corpus->stop);
        } catch (...) {
        }
        const double ms = msSince(start);
        m_executor.postMain([this, corpus, ms] {
            if (corpus->facetsMade) {
                m_stats.facetsPasses++;
                m_stats.lastFacetsMs = ms;
            }
            m_flow.facetsDone(corpus);
        });
    });
    return true;
}

void LocalSource::say(const std::string &line) { sayLocal(line.c_str()); }

// --- Searching ---

LocalSource::JobPtr LocalSource::startJob() {
    auto job = std::make_shared<LocalSearchJob>();
    job->task = m_around.makeTask();
    return job;
}

// Every search and resolve that needs a corpus comes through here.
std::shared_ptr<LocalTask> LocalSource::submit(const JobPtr &job) {
    m_around.turn([&] {
        if (m_flow.quitting()) {
            job->task->cancel();
            return;
        }
        m_live.push_back(job->task);
        const LocalEngine setting = engineSetting();
        m_flow.setEngine(setting);
        m_stats.engine = setting == LocalEngine::Own ? 1 : 0;
        // Query syntax always runs on the core.
        job->engine = LocalQuery::needsCore(job->parsed) || setting == LocalEngine::Core ? LocalEngine::Core : LocalEngine::Own;
        job->query = LocalQuery::build(job->parsed);
        // The table: a tag's, and a bpm:'s but for one that filters the core's hits, whose tags are read one by one.
        job->facets = job->tag || (!job->parsed.bpm.empty() && (job->engine == LocalEngine::Own || bpmAlone(job->parsed)));
        if (!m_titleScript.is_valid()) {
            m_titleScript = TitleFormatHelper::compileWithFallback("%title%", "%filename%");
            m_artistScript = TitleFormatHelper::compileWithFallback("%artist%", "");
            m_albumScript = TitleFormatHelper::compileWithFallback("%album%", "");
            m_groupScript = TitleFormatHelper::compileWithFallback(LocalGroups::kScript, "");
        }
        job->titleScript = m_titleScript;
        job->artistScript = m_artistScript;
        job->albumScript = m_albumScript;
        job->groupScript = m_groupScript;
        if (job->resolve) {
            const std::string pattern = sortPatternSetting();
            if (!pattern.empty()) job->sortScript = TitleFormatHelper::compileWithFallback(pattern.c_str(), "");
        }
        m_flow.place(job);
    });
    return job->task;
}

// A job with its answer in it already.
std::shared_ptr<LocalTask> LocalSource::endLater(const JobPtr &job) {
    m_live.push_back(job->task);
    end(job);
    return job->task;
}

std::shared_ptr<LocalTask> LocalSource::search(const jl_search_query &query, LocalScope scope, std::shared_ptr<SearchSink> sink) {
    const JobPtr job = startJob();
    job->scope = scope;
    job->parsed = LocalQuery::parse(query.text ? query.text : "");
    job->limit = query.limit;
    job->sink = std::move(sink);
    const bool tracks = (query.kinds & jl_kind_bit(jl_kind_track)) != 0;
    job->wantAlbums = (query.kinds & jl_kind_bit(jl_kind_album)) != 0;
    job->wantArtists = (query.kinds & jl_kind_bit(jl_kind_artist)) != 0;
    const bool empty = job->parsed.kind == LocalQuery::Kind::Empty;
    if (empty || !(tracks || job->wantAlbums || job->wantArtists)) {
        job->page = empty && tracks;
        return endLater(job);  // nothing to search: ok, no rows
    }
    job->page = tracks;
    return submit(job);
}

std::shared_ptr<LocalTask> LocalSource::resolve(const jl_entity_ref *refs, size_t count, const ResolveHow &how,
                                                std::shared_ptr<ResolveSink> sink) {
    const JobPtr job = startJob();
    job->scope = how.scope;  // a query's hits and a container's tracks; track refs are taken as they are
    job->needsChanges = how.rebuilt ? m_flow.changes() : 0;
    job->resolve = true;
    job->notify = std::move(sink);
    if (how.tag) {
        job->tag = how.tag;
        return submit(job);
    }
    const jl_entity_ref *query = nullptr;
    const jl_entity_ref *container = nullptr;  // an album or artist row's (U3-1 P4)
    size_t skipped = 0;
    metadb_handle_list tracks;
    for (size_t i = 0; i < count; i++) {
        const jl_entity_ref &ref = refs[i];
        if (ref.kind == jl_kind_query && !query) {
            query = &ref;
        } else if ((ref.kind == jl_kind_album || ref.kind == jl_kind_artist) && !container && ref.id && *ref.id) {
            container = &ref;
        } else if (ref.kind == jl_kind_track && ref.location && *ref.location) {
            try {
                const make_playable_location location(ref.location, ref.subsong);
                tracks.add_item(metadb::get()->handle_create(location));
            } catch (...) {
                skipped++;
            }
        } else {
            skipped++;
        }
    }
    if (query) {
        job->parsed = LocalQuery::parse(query->id ? query->id : "");
        if (job->parsed.kind != LocalQuery::Kind::Empty) return submit(job);
    }
    // One container a resolve: its tracks over the corpus, any other refs with it left out.
    if (container) {
        job->container = true;
        job->containerKind = container->kind;
        job->containerKey = container->id;
        return submit(job);
    }
    // Track refs alone: their own handles, in order.
    job->hits = tracks;
    if (skipped) job->message = std::to_string(skipped) + (skipped == 1 ? " track" : " tracks") + " couldn't be found";
    return endLater(job);
}

void LocalSource::run(std::shared_ptr<LocalJob> placed) {
    const JobPtr job = std::static_pointer_cast<LocalSearchJob>(placed);
    LocalCorpus &corpus = job->corpus();
    if (job->engine == LocalEngine::Own) {
        job->refold = corpus.refold;
        corpus.refold.remove_all();
        corpus.refoldMark = kChangedDedupFloor;
    }
    if (job->facets) {
        corpus.facetsKept = true;  // before its pass: an edit made during it is the next job's to read again
        job->refacet = corpus.refacet;
        corpus.refacet.remove_all();
        corpus.refacetMark = kChangedDedupFloor;
    }
    const auto work = held(m_gate, job);
    if (!work) return;  // quitting: no completion is due
    m_searchLane->post([this, work] {
        const JobPtr running = work->value();
        m_searcher.run(*running);
        const bool ok = running->status == jl_source_ok && !running->task->aborted();
        if (running->resolve && ok) {
            const MonoTime start = m_clock.awake();
            running->set = m_around.setOf(running->hits);
            running->setHashUs = msSince(start) * 1e3;
        }
        running->grouping = !running->resolve && ok && (running->wantAlbums || running->wantArtists) && running->hits.get_count() > 0;
        m_executor.postMain([this, running] { deliver(running); });
        if (!running->grouping) return;
        m_searcher.group(*running);
        m_executor.postMain([this, running] { deliverGroups(running); });
    });
}

// One hop later, so never inside the search() or resolve() that started it.
void LocalSource::end(std::shared_ptr<LocalJob> job) {
    m_executor.postMain([this, ended = std::static_pointer_cast<LocalSearchJob>(job)] { deliver(ended); });
}

// --- Delivering ---

// A delivery's time on main, its sink calls and the host's work in them, kept when it is the longest since the reset.
struct LocalSource::DeliverTimer {
    DeliverTimer(LocalSource &s, int h) : source(s), hop(h), start(s.m_clock.awake()) {}
    ~DeliverTimer() {
        const uint64_t ns = static_cast<uint64_t>((source.m_clock.awake() - start).count());
        source.m_deliverTotalNs += ns;
        const double us = static_cast<double>(ns) / 1e3;
        if (us > source.m_stats.deliverMaxUs) {
            source.m_stats.deliverMaxUs = us;
            source.m_stats.deliverMaxAtNs = static_cast<uint64_t>(start.count());
            source.m_stats.deliverMaxHop = hop;
        }
    }
    LocalSource &source;
    const int hop;
    const MonoTime start;
};

void LocalSource::noteStats(const LocalSearchJob &job) {
    const bool ok = job.status == jl_source_ok;
    if (job.container && ok) {
        m_stats.containerResolves++;
        m_stats.lastContainerResolveMs = job.containerMs;
    }
    if (job.facetsMs > 0) {
        m_stats.facetsPasses++;
        m_stats.lastFacetsMs = job.facetsMs;
    }
    if (job.tag && ok) {
        m_stats.tagResolves++;
        m_stats.lastTagMs = job.tagMs;
    }
    if (job.set && ok) {
        m_stats.lastSetHashUs = job.setHashUs;
        m_stats.lastSetHashTracks = job.set->count;
    }
}

void LocalSource::endedTask(const JobPtr &job) {
    job->doneSent = true;
    std::erase(m_live, job->task);
}

// The job's completion, or for a search that groups its first hop: the track page alone, the second completing it. Nothing
// after the quit; a task cancelled meanwhile ends cancelled, at once, and its second hop then sends nothing.
void LocalSource::deliver(const JobPtr &job) {
    const DeliverTimer timer(*this, 1);
    if (job->task->aborted()) job->status = jl_source_cancelled;
    const bool ok = job->status == jl_source_ok;
    const bool last = !job->grouping || !ok;
    if (last) endedTask(job);
    noteStats(*job);
    if (m_flow.quitting()) return;
    guarded([&] {
        if (job->resolve) {
            const metadb_handle_list none;
            job->notify->resolved(job->status, HandleTracks(ok ? job->hits : none), job->message.c_str(),
                                  {job->set ? &*job->set : nullptr, job->build ? job->build->id : 0});
            return;
        }
        if (ok && job->page) {
            std::vector<jl_entity_view> views;
            views.reserve(job->rows.size());
            for (const LocalSearchJob::Row &row : job->rows) {
                jl_entity_view &view = views.emplace_back(viewOf(jl_kind_track));
                view.id = row.id.c_str();
                view.location = row.location.c_str();
                view.subsong = row.subsong;
                view.title = row.title.c_str();
                view.subtitle = row.artist.c_str();
                view.detail = row.album.c_str();
                view.duration = row.duration;
                view.handle = row.handle.get_ptr();
            }
            job->sink->page(jl_kind_track, views.data(), views.size(), clampedTotal(job->total));
        }
        if (last) job->sink->done(job->status, job->message.c_str());
    });
}

void LocalSource::deliverGroupPage(const JobPtr &job, jl_entity_kind kind, const std::vector<LocalSearchJob::GroupRow> &rows,
                                   uint32_t total) {
    std::vector<jl_entity_view> views;
    views.reserve(rows.size());
    for (const LocalSearchJob::GroupRow &row : rows) {
        jl_entity_view &view = views.emplace_back(viewOf(kind));
        view.id = row.id.c_str();
        view.title = row.title.c_str();
        view.subtitle = row.subtitle.c_str();
        view.detail = row.detail.c_str();
    }
    job->sink->page(kind, views.data(), views.size(), total);
}

// The second hop: the album page, the artist page and the completion; a task cancelled since ends cancelled with no page, and
// one the first completed gets nothing more.
void LocalSource::deliverGroups(const JobPtr &job) {
    const DeliverTimer timer(*this, 2);
    if (job->groupStatus == jl_source_ok) {
        m_stats.groupings++;
        m_stats.lastGroupUs = job->groupUs;
    }
    if (job->doneSent) return;
    endedTask(job);
    if (m_flow.quitting()) return;
    const jl_source_status status = job->task->aborted() ? jl_source_cancelled : job->groupStatus;
    guarded([&] {
        if (status == jl_source_ok) {
            if (job->wantAlbums) deliverGroupPage(job, jl_kind_album, job->albums, job->albumTotal);
            if (job->wantArtists) deliverGroupPage(job, jl_kind_artist, job->artists, job->artistTotal);
        }
        job->sink->done(status, status == jl_source_failed ? "Local search couldn't group albums and artists" : "");
    });
}

// --- The source ---

jl_source_state LocalSource::state(std::string &reason) {
    LocalSourceFacts facts;
    try {
        library_manager_v4::ptr library;
        facts.libraryLoading = library_manager_v4::tryGet(library) && !library->is_initialized();
        search_index_manager::ptr index;
        facts.indexMissing = !facts.libraryLoading && engineSetting() == LocalEngine::Core && !search_index_manager::tryGet(index);
        m_flow.noteBrowsing();  // turned off, the role playlists may fill an empty corpus
        facts.knownEmpty = m_flow.knownEmpty();
    } catch (...) {
    }
    return localStateOf(facts, reason);
}

uint32_t LocalSource::debounceMs() const { return engineSetting() == LocalEngine::Own ? 0 : kLocalCoreDebounceMs; }

void LocalSource::openSettings() {
    try {
        library_manager::get()->show_preferences();
    } catch (const std::exception &e) {
        sayLocal(e.what());
    }
}

void LocalSource::stopForQuit() {
    for (const std::shared_ptr<LocalTask> &task : m_live) task->cancel();
    m_live.clear();
    m_flow.stopForQuit();
    for (titleformat_object::ptr *script : {&m_titleScript, &m_artistScript, &m_albumScript, &m_groupScript}) script->release();
}

LocalSearchStats LocalSource::stats() const {
    LocalSearchStats stats = m_stats;
    const std::shared_ptr<LocalBuild> &current = m_flow.current();
    stats.builds = m_flow.builds();
    stats.corpus = current != nullptr;
    stats.tracks = current ? current->trackCount() : 0;
    stats.coreReady = current && current->index(LocalEngine::Core).ready;
    stats.ownReady = current && current->index(LocalEngine::Own).ready;
    return stats;
}

void LocalSource::resetDeliverMax() {
    m_stats.deliverMaxUs = 0;
    m_stats.deliverMaxAtNs = 0;
    m_stats.deliverMaxHop = 0;
}

}  // namespace search
JL_COMPONENT_END
