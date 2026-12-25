//
//  LocalSourceProvider.mm
//  foo_simplaylist_mac
//
//  The Local search source (unified-search design 5.5, S30, S31, U1-3): a jl_source_provider over the union of the
//  Media Library and every playlist (Shape U), with two engines.
//
//  The corpus, a Build:
//  - The snapshot is read on main in slices: the library's get_all_items in one call first, then each playlist, at most
//    kLocalSliceTracks tracks a run-loop turn (a long one in ranges). In mode 1 the two live role playlists are left
//    out.
//  - On the build queue it is deduplicated in its own order (the first place a track has wins): by handle, and a path
//    with a non-ASCII byte also by its NFC form and subsong (core/simplaylist/CorpusDedup.h), so a file the library has in an SMB
//    share's decomposed form and a playlist in the composed one is found once.
//  - The core engine: create_index over no tracks on main (it bugchecks off main on the Mac core 2.26, U1-0), then
//    add_tracks on the build queue kAddChunk tracks at a time, the build's abort checked between chunks. Its last
//    reference goes on main: a Build is always deleted there.
//  - The own engine: on the build queue, each track's eight fields (TextIndex.h) read through get_info_ref, folded
//    (SearchFold.h) and added.
//  - An engine is built on the current Build the first time a search needs it; the other one only if a search needs it
//    too (query syntax always runs on core). Changing the setting drops the Build, so the next search builds afresh.
//  - Playlist and library changes mark the corpus dirty (role playlists' items never do; a new playlist is empty).
//    A search start rebuilds a dirty corpus at least kRebuildGapNs after the last build began, with the engines the
//    current one has, and searches the current one until the new one is ready. A resolve may ask for the changes there
//    are now (localResolveRebuilt, K6): it waits for a Build whose snapshot began after them. Tag edits reach the
//    core's index by themselves (U1-0); the own index folds edited tracks again before its next search.
//  The callbacks exist only while a Build does, and a Build only after a search: never without a jl_search element.
//
//  A search, on the search queue: the core runs LocalQuery::build's text through create_ex and the index; the own index
//  matches parse()'s words, folded, narrowed to the last hits when LocalQuery::narrows allows. The first `limit` rows
//  are formatted there, and a hop to main delivers the track page with its exact total (hop 1). With hits and albums or
//  artists asked for, the search queue then groups the first LocalGroups::kWindow hits, one script per hit, the abort
//  checked every kAbortStride hits, and a second hop delivers the album page, the artist page and the completion (hop 2,
//  D25); otherwise hop 1 carries the completion. A count past the window is unknown, which the host prints as "N+"
//  (D24). A resolve of the text the last search ran takes its hits, otherwise it searches again; either way the hits are
//  sorted by the library selection's sort pattern (sort_by_format_v2), or by the query's own SORT BY on the core. A
//  resolve of an album or artist row (U3-1 P4) goes over the current Build's tracks on the search queue: each formatted
//  with the script the rows were grouped with, those whose key is the row's id kept, sorted by the same pattern, the
//  abort checked every kContainerAbortStride tracks. Either resolve's tracks are then hashed there as a set (S43,
//  core/simplaylist/ShowHold.h), which the host reads inside on_resolved (localResolvedSet). Every job holds a place in the shutdown gate and its own abort;
//  on_quit aborts them and no sink is called after it.
//
//  Scopes (U3-1 P6, H7; core/simplaylist/LocalScope.h): the dedup marks where the library's tracks end, and the Build keeps how many
//  it kept (libraryRows), its first rows. A scoped search searches as any other, then keeps its scope's hits: the own
//  engine's by their rows, the core's through a handle-to-row map the first scoped search on a Build makes on the search
//  queue and the Build keeps (no cost with the split off). The last hits stay unscoped, so the other scope's search of
//  the same text reuses them. A container's resolve goes over its scope's rows alone.
//
//  Year, genre and BPM (S48; core/simplaylist/TagValues.h, TrackFacets.h): a table of each track's, made on the search queue the first
//  time a click on one (localResolveTag) or a typed bpm: needs it, and searched without an engine. A rebuild makes it on
//  the build queue before it takes over, when the current Build has it, so typing never waits for it twice. Tag edits
//  since are read again before its next use. Any failure on the way drops the table, and the next use makes it anew.
//

#include "LocalSearch.h"

#include "../../../../shared/jl_source_api.h"
#include "simplaylist/ConfigDefaults.h"
#include "../Core/ConfigHelper.h"
#include "simplaylist/CorpusDedup.h"
#include "simplaylist/LocalGroups.h"
#include "simplaylist/LocalQuery.h"
#include "simplaylist/LocalScope.h"
#include "simplaylist/PlaylistEditHost.h"
#if SIMPLAYLIST_PROBE
#include "../Core/ProbeMainTime.h"
#endif
#include "simplaylist/SearchFold.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/TextIndex.h"
#include "simplaylist/fb2k/TitleFormatHelper.h"
#include "simplaylist/TrackFacets.h"
#include "../Core/CoreNames.h"
#include "PlayRouterService.h"
#include "TagRead.h"

#import <Foundation/Foundation.h>

#include <algorithm>
#include <atomic>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace {

using simplaylist::GateHeld;
using simplaylist::hostShutdownGate;
using simplaylist::PlaylistRole;
using simplaylist::TitleFormatHelper;
using simplaylist::search::kLocalCoreDebounceMs;
using simplaylist::search::kLocalSliceTracks;

enum class Engine { Core, Own };

constexpr size_t kAddChunk = 4096;                             // add_tracks per step off main (S30)
constexpr size_t kFoldAbortStride = 4096;                      // the own build's abort checks
constexpr size_t kContainerAbortStride = 4096;                 // a container resolve's abort checks (U3-1 P4)
constexpr uint64_t kRebuildGapNs = 2000ull * 1000 * 1000;      // 5.5's rule

// {0732080C-3AC9-4082-8CA7-0A7C7109481F}
constexpr GUID kLocalGuid = {0x0732080c, 0x3ac9, 0x4082, {0x8c, 0xa7, 0x0a, 0x7c, 0x71, 0x09, 0x48, 0x1f}};
constexpr const char *kLocalGuidText = "{0732080C-3AC9-4082-8CA7-0A7C7109481F}";

// The own index's fields (S30), in TextIndex.h's order.
constexpr const char *kOwnFields[] = {"artist",   "album artist", "album", "title",
                                       "composer", "performer",    "genre", "date"};

std::atomic<bool> g_quitting{false};

uint64_t nowNs() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
double msSince(uint64_t startNs) { return (double)(nowNs() - startNs) / 1e6; }

Engine engineSetting() {
    const int64_t engine =
        simplaylist_config::getConfigInt(simplaylist_config::kSearchEngine, simplaylist_config::kDefaultSearchEngine);
    return engine == 1 ? Engine::Own : Engine::Core;
}

void logLocal(const char *what) { FB2K_console_formatter() << "[SimPlaylist] Local search: " << what; }

// --- The corpus ---

struct Build {
    uint64_t id = 0;
    std::shared_ptr<abort_callback_impl> abort = std::make_shared<abort_callback_impl>();  // its snapshot and engines
    metadb_handle_list tracks;  // deduplicated, in the snapshot's order; fixed once the build queue has made it
    search_index::ptr core;     // made on main, filled on the build queue, searched on the search queue
    TextIndex own;              // filled on the build queue, then the search queue's alone
    std::unordered_map<const metadb_handle *, TextIndex::Row> rowOf;  // with own
    size_t libraryRows = 0;  // the first tracks, the library's (CorpusDedup::libraryKept); fixed with tracks (U3-1 P6)
    // The search queue's alone: every track's row, made by the first scoped core search (scopeHits), then kept.
    std::unordered_map<const metadb_handle *, size_t> scopeRowOf;
    bool scopeRowOfMade = false;
    // Each track's year, BPM and genres (S48), a row a track: the search queue's, but for a rebuild's, which the build queue
    // makes before the Build takes over.
    TrackFacets facets;
    bool facetsMade = false;
    // Main's.
    bool coreReady = false;
    bool coreBuilding = false;
    bool ownReady = false;
    bool ownBuilding = false;
    bool coreFailed = false;
    bool ownFailed = false;
    std::string coreError;
    metadb_handle_list refold;  // own: tracks whose tags changed, folded again by the next own search
    bool facetsKept = false;      // the table is made, or its making has been asked for: tag edits are noted for it
    bool facetsBuilding = false;  // on the build queue, before the Build takes over
    metadb_handle_list refacet;   // tracks whose tags changed, read again before the table's next use
    uint64_t changes = 0;  // State::changes as its snapshot began: every change up to that one is in it
};
using BuildPtr = std::shared_ptr<Build>;

// A Build is deleted on main, whoever lets go of it last: its core index's release must be there (U1-0).
BuildPtr makeBuild() {
    static uint64_t lastId = 0;
    BuildPtr build(new Build, [](Build *b) {
        if (core_api::is_main_thread()) {
            delete b;
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            delete b;
        });
    });
    build->id = ++lastId;
    return build;
}

std::string ownText(const metadb_handle_ptr &track) { return simplaylist::search::ownSearchText(track); }

}  // namespace

std::string simplaylist::search::ownSearchText(const metadb_handle_ptr &track) {
    metadb_info_container::ptr info;
    if (!track->get_info_ref(info)) return std::string();
    const file_info &fi = info->info();
    std::vector<std::string> values;
    for (const char *field : kOwnFields) {
        const size_t count = fi.meta_get_count_by_name(field);
        for (size_t i = 0; i < count; i++) {
            const char *value = fi.meta_get(field, i);
            if (value && *value) values.emplace_back(value);
        }
    }
    std::vector<std::string_view> views(values.begin(), values.end());
    return searchFold(TextIndex::joinFields(views));
}

namespace {

// --- Tasks ---

class LocalTask : public jl_source_task {
public:
#if SIMPLAYLIST_PROBE
    // Unified-search U3-2 P1: main's time in the abort's making, cancel and destruction, where the core's abort registry
    // and the task's mutex are taken, is timed (ProbeMainTime.h). Its span is built before the abort and destroyed after
    // it, so a release in a hop block's disposal is timed too.
    LocalTask() { m_probeSpan.built(); }
    ~LocalTask() { m_probeSpan.dying(); }
    void cancel() override {
        simplaylist::probe_time::Span span(simplaylist::probe_time::kAbort);
        m_abort.abort();
    }
#else
    void cancel() override { m_abort.abort(); }
#endif
    abort_callback_impl &abort() { return m_abort; }
    bool aborted() const { return m_abort.is_aborting(); }

private:
#if SIMPLAYLIST_PROBE
    simplaylist::probe_time::MemberSpan m_probeSpan{simplaylist::probe_time::kAbort};
#endif
    abort_callback_impl m_abort;
};
using LocalTaskPtr = service_ptr_t<LocalTask>;

struct Row {
    std::string id;
    std::string location;
    uint32_t subsong = 0;
    std::string title;
    std::string artist;
    std::string album;
    double duration = 0;
    metadb_handle_ptr handle;
};

// An album or artist row, read from its group's first hit.
struct GroupRow {
    std::string id;  // the group's key
    std::string title;
    std::string subtitle;
    std::string detail;
};

// A search or a resolve, from main to the search queue and back.
struct Job {
    LocalTaskPtr task;
    BuildPtr build;
    Engine engine = Engine::Core;
    LocalQuery::Parsed parsed;
    std::string query;  // core: LocalQuery::build's
    uint32_t limit = 0;
    bool page = true;  // search: deliver an on_page (not for a kind the host didn't ask for)
    bool wantAlbums = false;   // search: the kinds grouped after the tracks (D25)
    bool wantArtists = false;
    simplaylist::LocalScope scope = simplaylist::LocalScope::All;  // U3-1 P6: the hits or tracks kept
    bool resolve = false;
    // resolve: an album's or artist's tracks (U3-1 P4), its key LocalGroups' as the row's id.
    bool container = false;
    jl_entity_kind containerKind = jl_kind_album;
    std::string containerKey;
    double containerMs = 0;  // its pass over the Build, on the search queue
    std::optional<TagValues::Ref> tag;  // resolve: the tracks of a year, a genre or a BPM (S48)
    bool facets = false;                // it needs the Build's table
    double facetsMs = 0;                // the table's making, when this job made it
    double tagMs = 0;                   // the tag's search and sort
    jl_search_sink::ptr sink;
    jl_resolve_notify::ptr notify;
    metadb_handle_list refold;
    metadb_handle_list refacet;
    titleformat_object::ptr titleScript, artistScript, albumScript, sortScript, groupScript;
    // The worker's answer.
    jl_source_status status = jl_source_ok;
    std::string message;
    size_t total = 0;
    std::vector<Row> rows;
    metadb_handle_list hits;  // resolve: sorted
    std::optional<simplaylist::TrackSet> set;  // resolve: the hits' (S43)
    double setHashUs = 0;
    uint64_t needsChanges = 0;  // a resolve of localResolveRebuilt's: the Build::changes it needs at least (K6)
    // Set on the search queue before hop 1: a hop 2 follows with the groups.
    bool grouping = false;
    // The grouping's answer, written on the search queue after hop 1 and read on main at hop 2. Hop 1 reads none of it,
    // and the grouping reads nothing hop 1 writes.
    jl_source_status groupStatus = jl_source_ok;
    std::vector<GroupRow> albums, artists;
    uint32_t albumTotal = jl_total_unknown;
    uint32_t artistTotal = jl_total_unknown;
    double groupUs = 0;
    // Main's: the completion has been sent (hop 1 for a task cancelled before it).
    bool doneSent = false;
};
using JobPtr = std::shared_ptr<Job>;

// The search queue's own: the last search's hits, for narrowing and for a resolve of the same text.
struct Last {
    uint64_t buildId = 0;
    Engine engine = Engine::Core;
    std::string key;  // the query (core) or the folded words joined by spaces (own)
    std::vector<std::string> words;
    std::vector<TextIndex::Row> rows;  // own
    metadb_handle_list hits;
    bool sorted = false;        // core: hits came with flag_sort
    bool explicitSort = false;  // core: the query has a SORT BY
    bool valid = false;
};
Last g_last;  // the search queue's alone

// --- Main's state ---

class LocalCallbacks;

struct Snapshot {
    BuildPtr build;
    metadb_handle_list items;
    size_t playlist = 0;
    size_t item = 0;
    size_t libraryItems = 0;
    std::set<size_t> roles;  // mode 1: the role playlists, left out
    double totalMs = 0;
    double sliceMaxMs = 0;
    double libItemsMs = 0;
    bool engines[2] = {false, false};  // to build once taken: [core, own]
};
using SnapshotPtr = std::shared_ptr<Snapshot>;

struct Pending {
    JobPtr job;
};

struct State {
    BuildPtr current;
    SnapshotPtr snapshot;  // a snapshot or its deduplication in progress
    BuildPtr next;         // a rebuild whose engines are being built
    bool dirty = false;
    uint64_t changes = 0;  // how often it was marked so; a Build keeps the number its snapshot began at
    uint64_t lastBuildNs = 0;
    bool settingRead = false;
    Engine setting = Engine::Core;
    std::vector<Pending> pending;  // waiting for an engine of their build
    std::vector<LocalTaskPtr> live;
    std::unique_ptr<LocalCallbacks> callbacks;
    std::set<size_t> roleChecks;  // playlists whose item events wait for a role check
    bool roleCheckQueued = false;
    dispatch_queue_t searchQueue = nil;
    dispatch_queue_t buildQueue = nil;
    titleformat_object::ptr titleScript, artistScript, albumScript, groupScript;
#if SIMPLAYLIST_PROBE
    simplaylist::search::LocalSearchStats stats;
    uint64_t deliverTotalNs = 0;  // localDeliverTotalNs
#endif
};

State &state() {
    static State *s = new State;  // main's, never destroyed: quit order is the shutdown callbacks'
    if (!s->searchQueue) {
        s->searchQueue = dispatch_queue_create(
            "jl.search.local",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        s->buildQueue = dispatch_queue_create(
            "jl.search.local.build",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    }
    return *s;
}

void markDirty() {
    State &s = state();
    if (!s.current && !s.snapshot && !s.next) return;
    s.dirty = true;
    s.changes++;
}

// The snapshot's and every Build's work stops at its next check: for a dropped corpus, a release and the quit. A Build
// a rebuild replaces is left to finish whatever a waiting job needs of it. Main.
void abortBuilds() {
    State &s = state();
    for (const BuildPtr &build : {s.current, s.next, s.snapshot ? s.snapshot->build : BuildPtr()}) {
        if (build) build->abort->abort();
    }
}

void startSnapshot(bool core, bool own);
void buildEngine(const BuildPtr &build, Engine engine);
void maybeTakeOver();
void runJob(const JobPtr &job);
void flushPending();

// Role playlists' item events never mark the corpus dirty. Their role is read one hop later, outside the callback: the
// router's find may write its owner record, which a playlist callback mustn't.
void queueRoleCheck(size_t playlist) {
    State &s = state();
    s.roleChecks.insert(playlist);
    if (s.roleCheckQueued) return;
    s.roleCheckQueued = true;
    dispatch_async(dispatch_get_main_queue(), ^{
        State &st = state();
        st.roleCheckQueued = false;
        std::set<size_t> playlists;
        playlists.swap(st.roleChecks);
        if (g_quitting) return;
        try {
            for (size_t playlist : playlists) {
                if (simplaylist::playlistRoleOfIndex(playlist) == PlaylistRole::None) {
                    markDirty();
                    return;
                }
            }
        } catch (...) {
            markDirty();
        }
    });
}

class LocalPlaylistCallback : public playlist_callback_impl_base {
public:
    LocalPlaylistCallback()
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_replaced |
                                      flag_on_playlists_removed) {}
    void on_items_added(t_size playlist, t_size, metadb_handle_list_cref, const bit_array &) override {
        queueRoleCheck(playlist);
    }
    void on_items_removed(t_size playlist, const bit_array &, t_size, t_size) override { queueRoleCheck(playlist); }
    void on_items_replaced(t_size playlist, const bit_array &,
                           const pfc::list_base_const_t<t_on_items_replaced_entry> &) override {
        queueRoleCheck(playlist);
    }
    void on_playlists_removed(const bit_array &, t_size, t_size) override { markDirty(); }
};

class LocalLibraryCallback : public library_callback_v2_dynamic_impl_base {
public:
    void on_items_added(metadb_handle_list_cref) override { markDirty(); }
    void on_items_removed(metadb_handle_list_cref) override { markDirty(); }
    void on_items_modified_v2(metadb_handle_list_cref, metadb_io_callback_v2_data &) override {}
    void on_library_initialized() override { markDirty(); }
};

// Tag edits: the own index folds the tracks again before its next search, and the table of years, genres and BPMs reads them
// again before its next use. A display hook's change (fromhook) leaves the
// tags as they were.
class LocalMetadbCallback : public metadb_io_callback_dynamic_impl_base {
public:
    void on_changed_sorted(metadb_handle_list_cref items, bool fromhook) override {
        if (fromhook) return;
        State &s = state();
        for (const BuildPtr &build : {s.current, s.next}) {
            if (build && (build->ownReady || build->ownBuilding)) build->refold.add_items(items);
            if (build && build->facetsKept) build->refacet.add_items(items);
        }
    }
};

class LocalCallbacks {
    LocalPlaylistCallback m_playlists;
    LocalLibraryCallback m_library;
    LocalMetadbCallback m_metadb;
};

void ensureCallbacks() {
    State &s = state();
    if (!s.callbacks) s.callbacks = std::make_unique<LocalCallbacks>();
}

// --- Building ---

void finishSnapshot(const SnapshotPtr &snap);

// One run-loop turn's slice: the library first, whole, then playlists in ranges of at most kLocalSliceTracks.
void snapshotStep(SnapshotPtr snap) {
#if SIMPLAYLIST_PROBE
    simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kLocal);  // U3-2 P1
#endif
    State &s = state();
    if (g_quitting || s.snapshot != snap || snap->build->abort->is_aborting()) return;
    const uint64_t start = nowNs();
    size_t taken = 0;
    try {
        auto manager = playlist_manager::get();
        const size_t count = manager->get_playlist_count();
        metadb_handle_list part;  // playlist_get_items clears its output, so each range lands here first
        while (taken < kLocalSliceTracks && snap->playlist < count) {
            const size_t playlist = snap->playlist;
            if (snap->roles.count(playlist)) {
                snap->playlist++;
                snap->item = 0;
                continue;
            }
            const size_t items = manager->playlist_get_item_count(playlist);
            if (snap->item >= items) {
                snap->playlist++;
                snap->item = 0;
                continue;
            }
            const size_t length = std::min(kLocalSliceTracks - taken, items - snap->item);
            manager->playlist_get_items(playlist, part, pfc::bit_array_range(snap->item, length));
            snap->items.add_items(part);
            snap->item += length;
            taken += length;
        }
    } catch (const std::exception &e) {
        logLocal(e.what());
        snap->playlist = SIZE_MAX;
    }
    const double ms = msSince(start);
    snap->totalMs += ms;
    snap->sliceMaxMs = std::max(snap->sliceMaxMs, ms);
    size_t count = 0;
    try {
        count = playlist_manager::get()->get_playlist_count();
    } catch (...) {
    }
    if (snap->playlist >= count) {
        finishSnapshot(snap);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        snapshotStep(snap);
    });
}

// Starts a snapshot for a new Build with these engines. Main.
void startSnapshot(bool core, bool own) {
    State &s = state();
    if (s.snapshot) {
        s.snapshot->engines[0] = s.snapshot->engines[0] || core;
        s.snapshot->engines[1] = s.snapshot->engines[1] || own;
        return;
    }
    ensureCallbacks();
    auto snap = std::make_shared<Snapshot>();
    snap->build = makeBuild();
    snap->engines[0] = core;
    snap->engines[1] = own;
    s.snapshot = snap;
    s.dirty = false;
    snap->build->changes = s.changes;
    s.lastBuildNs = nowNs();
#if SIMPLAYLIST_PROBE
    s.stats.builds++;
#endif
    // The library, in one call (its cost at the daily count is lib_items_ms), and the role playlists to leave out.
    const uint64_t start = nowNs();
    try {
        library_manager_v4::ptr library;
        if (library_manager_v4::tryGet(library) && library->is_initialized()) library->get_all_items(snap->items);
        snap->libraryItems = snap->items.get_count();
        for (simplaylist::PanelRole role : {simplaylist::PanelRole::Browser, simplaylist::PanelRole::NowPlaying}) {
            const std::optional<size_t> found = simplaylist::findRole(role);
            if (found) snap->roles.insert(*found);
        }
    } catch (const std::exception &e) {
        logLocal(e.what());
    }
    snap->libItemsMs = msSince(start);
    snap->totalMs += snap->libItemsMs;
    snap->sliceMaxMs = snap->libItemsMs;
    dispatch_async(dispatch_get_main_queue(), ^{
        snapshotStep(snap);
    });
}

void dedupDone(const SnapshotPtr &snap, bool ok);

// The snapshot taken: its deduplication on the build queue, in the snapshot's own order.
void finishSnapshot(const SnapshotPtr &snap) {
    State &s = state();
    struct Work {
        SnapshotPtr snap;
    };
    auto work = std::make_shared<GateHeld<Work>>(hostShutdownGate(), Work{snap});
    if (!*work) return;
    dispatch_async(s.buildQueue, ^{
        Work &w = work->value();
        bool ok = true;
        try {
            Build &build = *w.snap->build;
            const size_t count = w.snap->items.get_count();
            simplaylist::CorpusDedup dedup;  // by handle, and a non-ASCII path by its NFC form (CorpusDedup.h)
            dedup.reserve(count);
            build.tracks.prealloc(count);
            const size_t libraryItems = w.snap->libraryItems;
            for (size_t i = 0; i < count; i++) {
                if ((i % kAddChunk) == 0 && w.snap->build->abort->is_aborting()) {
                    ok = false;
                    break;
                }
                if (i == libraryItems) dedup.markLibraryEnd();  // the playlists' tracks from here (U3-1 P6)
                const metadb_handle_ptr &track = w.snap->items[i];
                if (!track.is_valid() || !dedup.keep(track.get_ptr(), track->get_path(), track->get_subsong_index())) {
                    continue;  // a later place, or the same file through another Unicode form of its path
                }
                build.tracks.add_item(track);
            }
            build.libraryRows = dedup.libraryKept();
            w.snap->items.remove_all();
        } catch (...) {
            ok = false;
        }
        SnapshotPtr done = w.snap;
        dispatch_async(dispatch_get_main_queue(), ^{
            dedupDone(done, ok);
        });
    });
}

void dedupDone(const SnapshotPtr &snap, bool ok) {
    State &s = state();
    if (g_quitting || s.snapshot != snap) return;
    s.snapshot.reset();
#if SIMPLAYLIST_PROBE
    s.stats.lastSnapMs = snap->totalMs;
    s.stats.lastSliceMaxMs = snap->sliceMaxMs;
    s.stats.lastLibItemsMs = snap->libItemsMs;
#endif
    if (!ok) {
        for (Pending &pending : s.pending) pending.job->needsChanges = 0;  // a rebuild that failed: the current one serves
        flushPending();
        return;
    }
    const BuildPtr &build = snap->build;
    if (!s.current) {
        s.current = build;  // the first: searches wait for its engines
    } else {
        s.next = build;  // a rebuild: searches use current until next's engines are ready
    }
    if (snap->engines[0]) buildEngine(build, Engine::Core);
    if (snap->engines[1]) buildEngine(build, Engine::Own);
    maybeTakeOver();
    flushPending();
}

void engineDone(const BuildPtr &build, Engine engine, bool ok, std::string error, double ms);

// An engine for this Build, once: on the build queue, or failed at once (no index service). Never completes a job by
// itself: flushPending does, a hop later. Main.
void buildEngine(const BuildPtr &build, Engine engine) {
    State &s = state();
    auto abort = build->abort;
    if (engine == Engine::Core) {
        if (build->coreReady || build->coreBuilding || build->coreFailed) return;
        search_index_manager::ptr sim;
        try {
            if (!search_index_manager::tryGet(sim)) {
                build->coreFailed = true;
                build->coreError = "foobar2000's search index isn't available";
                return;
            }
            build->core = sim->create_index(metadb_handle_list(), nullptr);  // main only (U1-0)
        } catch (const std::exception &e) {
            build->coreFailed = true;
            build->coreError = e.what();
            return;
        }
        build->coreBuilding = true;
    } else {
        if (build->ownReady || build->ownBuilding || build->ownFailed) return;
        build->ownBuilding = true;
    }
    struct Work {
        BuildPtr build;
        Engine engine;
        std::shared_ptr<abort_callback_impl> abort;
    };
    auto work = std::make_shared<GateHeld<Work>>(hostShutdownGate(), Work{build, engine, abort});
    if (!*work) return;
    dispatch_async(s.buildQueue, ^{
        Work &w = work->value();
        bool ok = true;
        std::string error;
        const uint64_t start = nowNs();
        Build &b = *w.build;
        try {
            const size_t count = b.tracks.get_count();
            if (w.engine == Engine::Core) {
                for (size_t at = 0; at < count; at += kAddChunk) {
                    w.abort->check();
                    const size_t length = std::min(kAddChunk, count - at);
                    b.core->add_tracks(pfc::list_partial_ref_t<metadb_handle_ptr>(b.tracks, at, length), nullptr);
                }
            } else {
                b.own.reserve(count, count * 100);
                b.rowOf.reserve(count);
                for (size_t i = 0; i < count; i++) {
                    if ((i % kFoldAbortStride) == 0) w.abort->check();
                    const metadb_handle_ptr &track = b.tracks[i];
                    const TextIndex::Row row = b.own.add(ownText(track));
                    b.rowOf.emplace(track.get_ptr(), row);
                }
            }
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
        BuildPtr done = w.build;
        const Engine engine = w.engine;
        dispatch_async(dispatch_get_main_queue(), ^{
            engineDone(done, engine, ok, error, ms);
        });
    });
}

void engineDone(const BuildPtr &build, Engine engine, bool ok, std::string error, double ms) {
    [[maybe_unused]] State &s = state();  // the probe's stats
    if (engine == Engine::Core) {
        build->coreBuilding = false;
        build->coreReady = ok;
        build->coreFailed = !ok;
        build->coreError = std::move(error);
        if (!ok) build->core.release();
#if SIMPLAYLIST_PROBE
        if (ok) s.stats.lastCoreBuildMs = ms;
#endif
    } else {
        build->ownBuilding = false;
        build->ownReady = ok;
        build->ownFailed = !ok;
#if SIMPLAYLIST_PROBE
        if (ok) {
            s.stats.lastOwnBuildMs = ms;
            s.stats.lastOwnBytes = build->own.storedBytes();
        }
#endif
    }
    if (!ok && engine == Engine::Core && build->coreError != "aborted") logLocal(build->coreError.c_str());
    if (g_quitting) return;
    maybeTakeOver();
    flushPending();
}

// The Build's table of years, genres and BPMs, made once: into a table of its own first, so a stop leaves nothing half
// made. The search queue, or the build queue before the Build takes over; throws exception_aborted.
void makeFacets(Build &build, abort_callback &abort) {
    if (build.facetsMade) return;
    TrackFacets made;
    const size_t count = build.tracks.get_count();
    made.reserve(count);
    for (size_t i = 0; i < count; i++) {
        if ((i % kFoldAbortStride) == 0) abort.check();
        const simplaylist::TagFacts facts = simplaylist::tagFactsOf(simplaylist::tagTextsOf(build.tracks[i]));
        made.add(facts.year, facts.bpm, facts.genreKeys);
    }
    build.facets = std::move(made);
    build.facetsMade = true;
}

// The same for a rebuild, on the build queue. One that fails is no reason to wait: the first use makes it. Main.
void buildFacets(const BuildPtr &build) {
    if (build->facetsKept) return;
    build->facetsKept = true;  // before the pass: an edit made during it is read again after it
    auto work = std::make_shared<GateHeld<BuildPtr>>(hostShutdownGate(), build);
    if (!*work) return;
    build->facetsBuilding = true;
    dispatch_async(state().buildQueue, ^{
        BuildPtr done = work->value();
        [[maybe_unused]] const uint64_t start = nowNs();
        try {
            makeFacets(*done, *done->abort);
        } catch (...) {
        }
        [[maybe_unused]] const double ms = msSince(start);
        dispatch_async(dispatch_get_main_queue(), ^{
            done->facetsBuilding = false;
#if SIMPLAYLIST_PROBE
            if (done->facetsMade) {
                state().stats.facetsPasses++;
                state().stats.lastFacetsMs = ms;
            }
#endif
            if (g_quitting) return;
            maybeTakeOver();
            flushPending();
        });
    });
}

// A rebuild takes over once it has every engine the current Build has, or couldn't build one, and its table of years,
// genres and BPMs when the current one has that. An engine the current Build finished after the rebuild began is started
// on the rebuild here, so it can't wait for it forever. Main.
void maybeTakeOver() {
    State &s = state();
    if (!s.next || !s.current) return;
    const BuildPtr next = s.next;
    if (s.current->coreReady) buildEngine(next, Engine::Core);  // nothing once started, ready or failed
    if (s.current->ownReady) buildEngine(next, Engine::Own);
    if (s.current->facetsKept) buildFacets(next);
    const bool coreSettled = !s.current->coreReady || next->coreReady || next->coreFailed;
    const bool ownSettled = !s.current->ownReady || next->ownReady || next->ownFailed;
    if (coreSettled && ownSettled && !next->coreBuilding && !next->ownBuilding && !next->facetsBuilding) {
        s.current = next;  // the search queue's last hits are keyed by Build id, so they lapse with the old one
        s.next.reset();
    }
}

// --- Searching ---

bool engineReady(const Build &build, Engine engine) {
    return engine == Engine::Core ? build.coreReady : build.ownReady;
}
bool engineFailed(const Build &build, Engine engine) {
    return engine == Engine::Core ? build.coreFailed : build.ownFailed;
}

void deliver(const JobPtr &job);
void deliverNow(const JobPtr &job);

// Whether a job may run on the current Build: one of localResolveRebuilt's waits for a Build with the changes it needs.
bool servesJob(const State &s, const Job &job) { return s.current && s.current->changes >= job.needsChanges; }

// The current corpus rebuilt with the engines it has and this one, unless a rebuild runs. Main.
void startRebuild(Engine engine) {
    State &s = state();
    if (s.snapshot || s.next) return;
    startSnapshot(s.current->coreReady || engine == Engine::Core, s.current->ownReady || engine == Engine::Own);
}

// Jobs that waited for the first snapshot get its Build, and their engine starts; one that needs a newer Build than the
// current waits for the rebuild, started here when none runs; then jobs whose engine is ready go to the search queue, and
// jobs whose engine failed, whose snapshot failed, or whose task was cancelled while waiting complete, one hop later
// (deliver). Main; never re-entered (buildEngine and deliver complete nothing at once).
void flushPending() {
    State &s = state();
    if (g_quitting) {
        s.pending.clear();
        return;
    }
    for (Pending &pending : s.pending) {
        if (pending.job->build || !s.current) continue;
        if (servesJob(s, *pending.job)) {
            pending.job->build = s.current;
            buildEngine(s.current, pending.job->engine);
        } else if (!pending.job->task->aborted()) {
            startRebuild(pending.job->engine);
        }
    }
    std::vector<Pending> waiting;
    waiting.swap(s.pending);
    for (Pending &pending : waiting) {
        const JobPtr &job = pending.job;
        if (job->task->aborted()) {
            job->status = jl_source_cancelled;
            deliver(job);
        } else if (!job->build) {
            if (s.snapshot || s.next) {
                s.pending.push_back(std::move(pending));  // the first snapshot, or the rebuild it needs, isn't done yet
            } else {
                job->status = jl_source_failed;
                job->message = "Local search couldn't read the library and playlists";
                deliver(job);
            }
        } else if (engineReady(*job->build, job->engine)) {
            runJob(job);
        } else if (engineFailed(*job->build, job->engine)) {
            if (job->build->abort->is_aborting()) {
                job->status = jl_source_cancelled;  // its corpus was dropped (a setting change, a release)
            } else {
                job->status = jl_source_failed;
                job->message = job->engine == Engine::Core && !job->build->coreError.empty()
                                   ? job->build->coreError
                                   : "Local search couldn't build its index";
            }
            deliver(job);
        } else {
            s.pending.push_back(std::move(pending));
        }
    }
}

void formatRows(Job &job) {
    const size_t count = std::min<size_t>(job.limit, job.hits.get_count());
    job.rows.reserve(count);
    pfc::string8 text;
    for (size_t i = 0; i < count; i++) {
        const metadb_handle_ptr &track = job.hits[i];
        Row row;
        const playable_location &location = track->get_location();
        row.location = location.get_path();
        row.subsong = location.get_subsong();
        row.id = row.location;
        if (row.subsong) row.id += "#" + std::to_string(row.subsong);
        const auto format = [&](const titleformat_object::ptr &script, std::string &out) {
            if (script.is_valid() && track->format_title(nullptr, text, script, nullptr)) out = text.c_str();
        };
        format(job.titleScript, row.title);
        format(job.artistScript, row.artist);
        format(job.albumScript, row.album);
        row.duration = std::max(0.0, track->get_length());
        row.handle = track;
        job.rows.push_back(std::move(row));
    }
}

// The own index's tag edits, before its next search, whether or not that search was cancelled meanwhile: the job took
// them from its Build. Search queue; never throws.
void applyRefold(Job &job) {
    if (job.engine != Engine::Own || job.refold.get_count() == 0) return;
    Build &build = *job.build;
    try {
        for (size_t i = 0; i < job.refold.get_count(); i++) {
            const auto found = build.rowOf.find(job.refold[i].get_ptr());
            if (found != build.rowOf.end()) build.own.replace(found->second, ownText(job.refold[i]));
        }
    } catch (...) {
    }
    if (g_last.buildId == build.id && g_last.engine == Engine::Own) g_last.valid = false;
    job.refold.remove_all();
}

// Every track's row in the Build, by handle, made once and kept. abort: none for a caller that must not stop half way.
// Search queue; throws exception_aborted.
const std::unordered_map<const metadb_handle *, size_t> &rowMap(Build &build, abort_callback *abort) {
    if (!build.scopeRowOfMade) {
        std::unordered_map<const metadb_handle *, size_t> made;
        const size_t tracks = build.tracks.get_count();
        made.reserve(tracks);
        for (size_t i = 0; i < tracks; i++) {
            if (abort && (i % kFoldAbortStride) == 0) abort->check();
            made.emplace(build.tracks[i].get_ptr(), i);
        }
        build.scopeRowOf = std::move(made);
        build.scopeRowOfMade = true;
    }
    return build.scopeRowOf;
}

// The table's tag edits, before its next use, whether or not that job was cancelled meanwhile: the job took them from its
// Build. With no table made yet there is nothing to change: its pass reads the tags as they are. A failure drops the
// table, so no old value stays in it. An own job finds the rows in its index's map; the core has none. Search queue; never
// throws.
void applyRefacet(Job &job) {
    if (job.refacet.get_count() == 0) return;
    Build &build = *job.build;
    if (build.facetsMade) {
        try {
            const auto apply = [&](const auto &rows) {
                for (size_t i = 0; i < job.refacet.get_count(); i++) {
                    const auto found = rows.find(job.refacet[i].get_ptr());
                    if (found == rows.end()) continue;
                    const simplaylist::TagFacts facts = simplaylist::tagFactsOf(simplaylist::tagTextsOf(job.refacet[i]));
                    build.facets.replace(found->second, facts.year, facts.bpm, facts.genreKeys);
                }
            };
            if (job.engine == Engine::Own) {
                apply(build.rowOf);
            } else {
                apply(rowMap(build, nullptr));
            }
        } catch (...) {
            build.facetsMade = false;
            build.facets = TrackFacets();
        }
    }
    job.refacet.remove_all();
}

// The Build's table, made now if it isn't yet. Search queue; throws exception_aborted.
const TrackFacets &facetsOf(Job &job, abort_callback &abort) {
    Build &build = *job.build;
    if (!build.facetsMade) {
        const uint64_t start = nowNs();
        makeFacets(build, abort);
        job.facetsMs = msSince(start);
    }
    return build.facets;
}

// Whether a BPM is in every bpm: of the text.
bool inBpmRanges(const LocalQuery::Parsed &parsed, uint16_t bpm) {
    return std::all_of(parsed.bpm.begin(), parsed.bpm.end(),
                       [bpm](const TagValues::BpmRange &range) { return range.holds(bpm); });
}

// A bpm: with nothing else to search (S48): every track in its ranges, on either engine, from the table. rows: theirs.
// Search queue; throws exception_aborted.
void bpmHits(Job &job, std::vector<TextIndex::Row> &rows, abort_callback &abort) {
    const TrackFacets &facets = facetsOf(job, abort);
    if (!facets.bpm(job.parsed.bpm.front(), rows, [&abort] { return abort.is_aborting(); })) throw exception_aborted();
    std::erase_if(rows, [&](TextIndex::Row row) { return !inBpmRanges(job.parsed, facets.bpm(row)); });
    job.hits.remove_all();
    job.hits.prealloc(rows.size());
    for (TextIndex::Row row : rows) job.hits.add_item(job.build->tracks[row]);
}

// A search's hits less those outside its bpm: (S48). The own engine's are looked up in the table by their rows, one a hit,
// and kept has the rows left; the core's hits have no rows, so each one's tag is read. Search queue; throws
// exception_aborted.
void filterByBpm(Job &job, const std::vector<TextIndex::Row> *rows, std::vector<TextIndex::Row> &kept, abort_callback &abort) {
    const size_t count = job.hits.get_count();
    if (count == 0) return;
    const TrackFacets *facets = rows ? &facetsOf(job, abort) : nullptr;
    metadb_handle_list hits;
    for (size_t i = 0; i < count; i++) {
        if ((i % kFoldAbortStride) == 0) abort.check();
        const uint16_t bpm =
            facets ? facets->bpm((*rows)[i]) : TagValues::bpmOf(simplaylist::tagTextsOf(job.hits[i]).bpm);
        if (!inBpmRanges(job.parsed, bpm)) continue;
        hits.add_item(job.hits[i]);
        if (rows) kept.push_back((*rows)[i]);
    }
    job.hits = hits;
}

// A scoped job's hits (U3-1 P6): its scope's, in their order. The own engine's by the rows its search gave, one a hit; the
// core's by each hit's row in the Build, through the map the first scoped core search on the Build makes and the Build
// keeps. Search queue; throws exception_aborted.
void scopeHits(Job &job, Build &build, const std::vector<TextIndex::Row> *rows, abort_callback &abort) {
    const size_t count = job.hits.get_count();
    if (job.scope == simplaylist::LocalScope::All || count == 0) return;  // no hits: no map made for none
    metadb_handle_list kept;
    if (rows && rows->size() == count) {
        for (size_t i = 0; i < count; i++) {
            if ((i % kFoldAbortStride) == 0) abort.check();
            if (simplaylist::inScope(job.scope, (*rows)[i], build.libraryRows)) kept.add_item(job.hits[i]);
        }
    } else {
        const auto &rowOf = rowMap(build, &abort);
        for (size_t i = 0; i < count; i++) {
            if ((i % kFoldAbortStride) == 0) abort.check();
            const auto found = rowOf.find(job.hits[i].get_ptr());
            // The index holds the Build's tracks alone: a hit it has no row for is left out.
            if (found != rowOf.end() && simplaylist::inScope(job.scope, found->second, build.libraryRows)) {
                kept.add_item(job.hits[i]);
            }
        }
    }
    job.hits = kept;
}

// Whether a text has a bpm: and nothing else to search: no clause, and no word left once folded (S48).
bool bpmAlone(const LocalQuery::Parsed &parsed) {
    return !parsed.bpm.empty() && parsed.clauses.empty() &&
           std::all_of(parsed.words.begin(), parsed.words.end(),
                       [](const std::string &word) { return searchFold(word).empty(); });
}

// The search queue's part of a job: the search, then the rows or the sort. Never throws.
void searchOnQueue(Job &job) {
    Build &build = *job.build;
    abort_callback &abort = job.task->abort();
    try {
        abort.check();
        bool sortedByQuery = false;
        const std::vector<TextIndex::Row> *rowsOfHits = nullptr;  // own, or the table: the rows the hits are, one a hit
        std::vector<TextIndex::Row> bpmRows;                       // with a bpm: (S48), what rowsOfHits is then
        if (bpmAlone(job.parsed)) {
            bpmHits(job, bpmRows, abort);  // the last hits stay as they are
            rowsOfHits = &bpmRows;
        } else if (job.engine == Engine::Core) {
            const std::string &key = job.query;
            // The last hits serve unless a resolve needs the query's own SORT BY order and they came without it.
            const bool same = g_last.valid && g_last.buildId == build.id && g_last.engine == Engine::Core &&
                              g_last.key == key && !(job.resolve && g_last.explicitSort && !g_last.sorted);
            if (same) {
                job.hits = g_last.hits;
                sortedByQuery = g_last.sorted;
            } else {
                search_filter_manager_v2::ptr sfm;
                if (!search_filter_manager_v2::tryGet(sfm)) {
                    job.status = jl_source_failed;
                    job.message = "foobar2000's search isn't available";
                    return;
                }
                search_filter_v2::ptr filter;
                try {
                    filter = sfm->create_ex(key.c_str(), nullptr,
                                            search_filter_manager_v2::KFlagSuppressNotify |
                                                search_filter_manager_v2::KFlagAllowSort);
                } catch (const std::exception &e) {
                    job.status = jl_source_query_error;
                    job.message = e.what();
                    return;
                }
                search_filter_v3::ptr v3;
                const bool explicitSort = filter->service_query_t(v3) && v3->is_sort_explicit();
                const uint32_t flags = job.resolve && explicitSort ? (uint32_t)search_index::flag_sort : 0u;
                fb2k::arrayRef found = build.core->search(filter, nullptr, flags, abort);
                job.hits.remove_all();
                if (found.is_valid()) job.hits.add_items(found->as_list_of<metadb_handle>());
                sortedByQuery = flags != 0;
                g_last.buildId = build.id;
                g_last.engine = Engine::Core;
                g_last.key = key;
                g_last.hits = job.hits;
                g_last.sorted = sortedByQuery;
                g_last.explicitSort = explicitSort;
                g_last.valid = true;
            }
        } else {
            std::vector<std::string> words;
            std::string key;
            for (const std::string &word : job.parsed.words) {
                std::string folded = searchFold(word);
                if (folded.empty()) continue;
                if (!key.empty()) key += ' ';
                key += folded;
                words.push_back(std::move(folded));
            }
            const bool sameBuild = g_last.valid && g_last.buildId == build.id && g_last.engine == Engine::Own;
            if (words.empty()) {
                job.hits.remove_all();  // nothing left to match once folded: no rows, never every row
            } else if (sameBuild && g_last.key == key) {
                job.hits = g_last.hits;
                rowsOfHits = &g_last.rows;
            } else {
                const bool narrow = sameBuild && LocalQuery::narrows(g_last.words, words);
                std::vector<TextIndex::Row> rows;
                const bool done = build.own.search(words, narrow ? &g_last.rows : nullptr, rows,
                                                   [&abort] { return abort.is_aborting(); });
                if (!done) throw exception_aborted();
                job.hits.remove_all();
                job.hits.prealloc(rows.size());
                for (TextIndex::Row row : rows) job.hits.add_item(build.tracks[row]);
                g_last.buildId = build.id;
                g_last.engine = Engine::Own;
                g_last.key = key;
                g_last.words = std::move(words);
                g_last.rows = std::move(rows);
                g_last.hits = job.hits;
                g_last.sorted = false;
                g_last.valid = true;
                rowsOfHits = &g_last.rows;
            }
        }
        if (!job.parsed.bpm.empty() && rowsOfHits != &bpmRows) {
            filterByBpm(job, rowsOfHits, bpmRows, abort);  // the last hits stay whole: a text with another bpm: reuses them
            if (rowsOfHits) rowsOfHits = &bpmRows;
        }
        scopeHits(job, build, rowsOfHits, abort);  // the last hits stay unscoped: the other scope's search reuses them
        job.total = job.hits.get_count();
        if (job.resolve) {
            if (!sortedByQuery && job.sortScript.is_valid() && job.hits.get_count() > 1) {
                metadb_handle_list_helper::sort_by_format_v2(job.hits, job.sortScript, nullptr, 1, abort);
            }
        } else if (job.page) {
            formatRows(job);
        }
    } catch (const exception_aborted &) {
        job.status = jl_source_cancelled;
        job.rows.clear();
        job.hits.remove_all();
    } catch (const std::exception &e) {
        job.status = jl_source_failed;
        job.message = e.what();
        job.rows.clear();
        job.hits.remove_all();
    } catch (...) {
        job.status = jl_source_failed;
        job.message = "Local search failed";
        job.rows.clear();
        job.hits.remove_all();
    }
}

uint32_t clampedTotal(size_t total) { return total > UINT32_MAX - 1 ? UINT32_MAX - 1 : (uint32_t)total; }

// Hop 2's work, on the search queue: the first kWindow hits' album and artist keys, one script call a hit, grouped
// (core/simplaylist/LocalGroups.h); each row read from its group's first hit. A track with no album joins no album, one with no
// artist no artist. Never throws.
void groupOnQueue(Job &job) {
    const uint64_t start = nowNs();
    abort_callback &abort = job.task->abort();
    try {
        const size_t total = job.hits.get_count();
        const size_t window = std::min(LocalGroups::kWindow, total);
        std::vector<LocalGroups::Fields> fields;
        std::vector<std::string> albumKeys;
        std::vector<std::string> artistKeys;
        fields.reserve(window);
        albumKeys.reserve(window);
        artistKeys.reserve(window);
        pfc::string8 text;
        for (size_t i = 0; i < window; i++) {
            if (i % LocalGroups::kAbortStride == 0) abort.check();
            text.reset();
            if (job.groupScript.is_valid()) job.hits[i]->format_title(nullptr, text, job.groupScript, nullptr);
            fields.push_back(LocalGroups::split(std::string_view(text.c_str(), text.length())));
            albumKeys.push_back(LocalGroups::albumKey(fields.back()));
            artistKeys.push_back(LocalGroups::artistKey(fields.back()));
        }
        abort.check();
        if (job.wantAlbums) {
            const LocalGroups::Result albums = LocalGroups::group(albumKeys, total, job.limit);
            for (const LocalGroups::Group &group : albums.groups) {
                const LocalGroups::Fields &first = fields[group.first];
                job.albums.push_back(GroupRow{group.key, first.album, first.albumArtist, first.year});
            }
            job.albumTotal = albums.total ? clampedTotal(*albums.total) : jl_total_unknown;
        }
        if (job.wantArtists) {
            const LocalGroups::Result artists = LocalGroups::group(artistKeys, total, job.limit);
            for (const LocalGroups::Group &group : artists.groups) {
                job.artists.push_back(GroupRow{group.key, fields[group.first].artist, "", ""});
            }
            job.artistTotal = artists.total ? clampedTotal(*artists.total) : jl_total_unknown;
        }
    } catch (const exception_aborted &) {
        job.groupStatus = jl_source_cancelled;
    } catch (...) {
        job.groupStatus = jl_source_failed;
    }
    if (job.groupStatus != jl_source_ok) {
        job.albums.clear();
        job.artists.clear();
    }
    job.groupUs = (double)(nowNs() - start) / 1e3;
}

// A container's resolve (U3-1 P4), on the search queue: every track of the Build whose album or artist key, formatted with
// LocalGroups::kScript as the rows were grouped, equals the row's id, in the Build's order; then sorted as a Show's hits
// are, by the library selection's pattern (for an album its disc and track order, for an artist album artist, date and
// album). A scoped job's goes over its scope's rows alone (U3-1 P6). Never throws.
void containerOnQueue(Job &job) {
    const uint64_t start = nowNs();
    const Build &build = *job.build;
    abort_callback &abort = job.task->abort();
    try {
        job.hits.remove_all();
        const size_t count = job.containerKey.empty() ? 0 : build.tracks.get_count();
        pfc::string8 text;
        for (size_t i = 0; i < count; i++) {
            if (i % kContainerAbortStride == 0) abort.check();
            if (!simplaylist::inScope(job.scope, i, build.libraryRows)) continue;  // U3-1 P6: its scope's rows alone
            text.reset();
            if (job.groupScript.is_valid()) build.tracks[i]->format_title(nullptr, text, job.groupScript, nullptr);
            const LocalGroups::Fields fields = LocalGroups::split(std::string_view(text.c_str(), text.length()));
            const bool match = job.containerKind == jl_kind_album ? LocalGroups::albumKey(fields) == job.containerKey
                                                                  : LocalGroups::artistKey(fields) == job.containerKey;
            if (match) job.hits.add_item(build.tracks[i]);
        }
        abort.check();
        job.total = job.hits.get_count();
        if (job.sortScript.is_valid() && job.hits.get_count() > 1) {
            metadb_handle_list_helper::sort_by_format_v2(job.hits, job.sortScript, nullptr, 1, abort);
        }
    } catch (const exception_aborted &) {
        job.status = jl_source_cancelled;
        job.hits.remove_all();
    } catch (const std::exception &e) {
        job.status = jl_source_failed;
        job.message = e.what();
        job.hits.remove_all();
    } catch (...) {
        job.status = jl_source_failed;
        job.message = "Local search failed";
        job.hits.remove_all();
    }
    job.containerMs = msSince(start);
}

// A year's, genre's or BPM's resolve (S48), on the search queue: the tracks the table has under its key, in the Build's
// order, its scope's alone, then sorted as a container's are. Never throws.
void tagOnQueue(Job &job) {
    Build &build = *job.build;
    abort_callback &abort = job.task->abort();
    try {
        abort.check();
        job.hits.remove_all();
        const TrackFacets &facets = facetsOf(job, abort);
        const uint64_t start = nowNs();
        const TrackFacets::Aborted aborted = [&abort] { return abort.is_aborting(); };
        std::vector<uint32_t> rows;
        bool done = true;
        switch (job.tag->kind) {
            case TagValues::Kind::Year: done = facets.year(TagValues::yearOf(job.tag->key), rows, aborted); break;
            case TagValues::Kind::Genre: done = facets.genre(job.tag->key, rows, aborted); break;
            case TagValues::Kind::Bpm: done = facets.bpm(TagValues::bpmRange(job.tag->key), rows, aborted); break;
        }
        if (!done) throw exception_aborted();
        for (uint32_t row : rows) {
            if (simplaylist::inScope(job.scope, row, build.libraryRows)) job.hits.add_item(build.tracks[row]);
        }
        job.total = job.hits.get_count();
        if (job.sortScript.is_valid() && job.hits.get_count() > 1) {
            metadb_handle_list_helper::sort_by_format_v2(job.hits, job.sortScript, nullptr, 1, abort);
        }
        job.tagMs = msSince(start);
    } catch (const exception_aborted &) {
        job.status = jl_source_cancelled;
        job.hits.remove_all();
    } catch (const std::exception &e) {
        job.status = jl_source_failed;
        job.message = e.what();
        job.hits.remove_all();
    } catch (...) {
        job.status = jl_source_failed;
        job.message = "Local search failed";
        job.hits.remove_all();
    }
}

void deliverGroups(const JobPtr &job);

// A resolve's hits as a set (S43), on the search queue: what a Show of them leaves in the Browser is checked against it.
void hashOnQueue(Job &job) {
    const uint64_t start = nowNs();
    job.set = simplaylist::trackSetOf(job.hits);
    job.setHashUs = (double)(nowNs() - start) / 1e3;
}

void runJob(const JobPtr &job) {
    State &s = state();
    if (job->engine == Engine::Own) {
        job->refold = job->build->refold;
        job->build->refold.remove_all();
    }
    if (job->facets) {
        job->build->facetsKept = true;  // before its pass: an edit made during it is the next job's to read again
        job->refacet = job->build->refacet;
        job->build->refacet.remove_all();
    }
    auto work = std::make_shared<GateHeld<JobPtr>>(hostShutdownGate(), job);
    if (!*work) return;  // quitting: no completion is due
    dispatch_async(s.searchQueue, ^{
        JobPtr j = work->value();
        applyRefold(*j);
        applyRefacet(*j);
        if (j->task->aborted()) {
            j->status = jl_source_cancelled;
        } else if (j->tag) {
            tagOnQueue(*j);
        } else if (j->container) {
            containerOnQueue(*j);
        } else {
            searchOnQueue(*j);
        }
        if (j->resolve && j->status == jl_source_ok && !j->task->aborted()) hashOnQueue(*j);
        j->grouping = !j->resolve && j->status == jl_source_ok && (j->wantAlbums || j->wantArtists) &&
                      j->hits.get_count() > 0 && !j->task->aborted();
        dispatch_async(dispatch_get_main_queue(), ^{
            deliverNow(j);
        });
        if (!j->grouping) return;
        groupOnQueue(*j);
        dispatch_async(dispatch_get_main_queue(), ^{
            deliverGroups(j);
        });
    });
}

// Completes a job one hop later, so never inside the search() or resolve() that started it. Main. The block holds its own
// JobPtr: a block captures a C++ reference as the reference, and flushPending's caller-side JobPtr is gone by the hop
// (knowledge_base/16_BLOCKS_AND_CPP_REFERENCES.md).
void deliver(const JobPtr &job) {
    JobPtr held = job;
    dispatch_async(dispatch_get_main_queue(), ^{
        deliverNow(held);
    });
}

#if SIMPLAYLIST_PROBE
// A delivery's time on main, its sink calls and the host's work in them, kept when it is the longest since the reset.
struct DeliverTimer {
    const int hop;
    const uint64_t start = nowNs();
    explicit DeliverTimer(int hop) : hop(hop) {}
    ~DeliverTimer() {
        const uint64_t ns = nowNs() - start;
        const double us = (double)ns / 1e3;
        state().deliverTotalNs += ns;
        simplaylist::search::LocalSearchStats &stats = state().stats;
        if (us > stats.deliverMaxUs) {
            stats.deliverMaxUs = us;
            stats.deliverMaxAtNs = start;
            stats.deliverMaxHop = hop;
        }
    }
};
#endif

// localResolvedSet's and localResolvedCorpus's answers while an on_resolved runs. Main's.
const simplaylist::TrackSet *g_resolvedSet = nullptr;
uint64_t g_resolvedCorpus = 0;
struct ResolvedScope {
    explicit ResolvedScope(const Job &job) {
        g_resolvedSet = job.set ? &*job.set : nullptr;
        g_resolvedCorpus = job.build ? job.build->id : 0;
    }
    ~ResolvedScope() {
        g_resolvedSet = nullptr;
        g_resolvedCorpus = 0;
    }
    ResolvedScope(const ResolvedScope &) = delete;
    ResolvedScope &operator=(const ResolvedScope &) = delete;
};

// The job's completion, on main, or for a search that groups its hop 1: the track page alone, hop 2 completing it. Nothing
// after on_quit; a task cancelled meanwhile ends cancelled, at once, and its hop 2 then sends nothing.
void deliverNow(const JobPtr &job) {
#if SIMPLAYLIST_PROBE
    const DeliverTimer timer(1);
#endif
    State &s = state();
    if (job->task->aborted()) job->status = jl_source_cancelled;
    const bool last = !job->grouping || job->status != jl_source_ok;
    if (last) {
        job->doneSent = true;
        s.live.erase(std::remove(s.live.begin(), s.live.end(), job->task), s.live.end());
    }
#if SIMPLAYLIST_PROBE
    if (job->container && job->status == jl_source_ok) {
        s.stats.containerResolves++;
        s.stats.lastContainerResolveMs = job->containerMs;
    }
    if (job->facetsMs > 0) {
        s.stats.facetsPasses++;
        s.stats.lastFacetsMs = job->facetsMs;
    }
    if (job->tag && job->status == jl_source_ok) {
        s.stats.tagResolves++;
        s.stats.lastTagMs = job->tagMs;
    }
    if (job->set && job->status == jl_source_ok) {
        s.stats.lastSetHashUs = job->setHashUs;
        s.stats.lastSetHashTracks = job->set->count;
    }
#endif
    if (g_quitting) return;
    try {
        if (job->resolve) {
            metadb_handle_list none;
            const ResolvedScope resolved(*job);
            job->notify->on_resolved(job->status, job->status == jl_source_ok ? job->hits : none, job->message.c_str());
            return;
        }
        if (job->status == jl_source_ok && job->page) {
            std::vector<jl_entity_view> views(job->rows.size());
            for (size_t i = 0; i < job->rows.size(); i++) {
                const Row &row = job->rows[i];
                jl_entity_view &view = views[i];
                view.kind = jl_kind_track;
                view.flags = 0;
                view.id = row.id.c_str();
                view.location = row.location.c_str();
                view.subsong = row.subsong;
                view.title = row.title.c_str();
                view.subtitle = row.artist.c_str();
                view.detail = row.album.c_str();
                view.duration = row.duration;
                view.isrc = "";
                view.badge = "";
                view.badge_note = "";
                view.artwork = "";
                view.handle = row.handle.get_ptr();
            }
            job->sink->on_page(jl_kind_track, views.data(), views.size(), clampedTotal(job->total));
        }
        if (last) job->sink->on_done(job->status, job->message.c_str());
    } catch (const std::exception &e) {
        logLocal(e.what());
    } catch (...) {
        logLocal("a host sink threw");
    }
}

void deliverGroupPage(const JobPtr &job, jl_entity_kind kind, const std::vector<GroupRow> &rows, uint32_t total) {
    std::vector<jl_entity_view> views(rows.size());
    for (size_t i = 0; i < rows.size(); i++) {
        const GroupRow &row = rows[i];
        jl_entity_view &view = views[i];
        view.kind = kind;
        view.flags = 0;
        view.id = row.id.c_str();
        view.location = "";
        view.subsong = 0;
        view.title = row.title.c_str();
        view.subtitle = row.subtitle.c_str();
        view.detail = row.detail.c_str();
        view.duration = 0;
        view.isrc = "";
        view.badge = "";
        view.badge_note = "";
        view.artwork = "";
        view.handle = nullptr;
    }
    job->sink->on_page(kind, views.data(), views.size(), total);
}

// Hop 2, on main: the album page, the artist page and the completion; a task cancelled since ends cancelled with no
// page, and one hop 1 completed gets nothing more.
void deliverGroups(const JobPtr &job) {
#if SIMPLAYLIST_PROBE
    const DeliverTimer timer(2);
#endif
    State &s = state();
#if SIMPLAYLIST_PROBE
    if (job->groupStatus == jl_source_ok) {
        s.stats.groupings++;
        s.stats.lastGroupUs = job->groupUs;
    }
#endif
    if (job->doneSent) return;
    job->doneSent = true;
    s.live.erase(std::remove(s.live.begin(), s.live.end(), job->task), s.live.end());
    if (g_quitting) return;
    const jl_source_status status = job->task->aborted() ? jl_source_cancelled : job->groupStatus;
    try {
        if (status == jl_source_ok) {
            if (job->wantAlbums) deliverGroupPage(job, jl_kind_album, job->albums, job->albumTotal);
            if (job->wantArtists) deliverGroupPage(job, jl_kind_artist, job->artists, job->artistTotal);
        }
        job->sink->on_done(status, status == jl_source_failed ? "Local search couldn't group albums and artists" : "");
    } catch (const std::exception &e) {
        logLocal(e.what());
    } catch (...) {
        logLocal("a host sink threw");
    }
}

// Every search and resolve comes through here. Main.
LocalTaskPtr submit(JobPtr job) {
#if SIMPLAYLIST_PROBE
    simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kLocal);  // U3-2 P1
#endif
    State &s = state();
    auto task = fb2k::service_new<LocalTask>();
    job->task = task;
    if (g_quitting) {
        task->cancel();
        return task;
    }
    s.live.push_back(task);
    const Engine setting = engineSetting();
    if (s.settingRead && setting != s.setting) {
        // Changing the setting drops the other engine's index (S30): the whole Build goes, and the next one has the new
        // engine.
        abortBuilds();
        s.current.reset();
        s.next.reset();
        s.snapshot.reset();
    }
    s.settingRead = true;
    s.setting = setting;
#if SIMPLAYLIST_PROBE
    s.stats.engine = setting == Engine::Own ? 1 : 0;
#endif
    job->engine = LocalQuery::needsCore(job->parsed) || setting == Engine::Core ? Engine::Core : Engine::Own;
    job->query = LocalQuery::build(job->parsed);
    // The table: a tag's, and a bpm:'s but for one that filters the core's hits, whose tags are read one by one.
    job->facets = job->tag || (!job->parsed.bpm.empty() && (job->engine == Engine::Own || bpmAlone(job->parsed)));
    if (!s.titleScript.is_valid()) {
        s.titleScript = TitleFormatHelper::compileWithFallback("%title%", "%filename%");
        s.artistScript = TitleFormatHelper::compileWithFallback("%artist%", "");
        s.albumScript = TitleFormatHelper::compileWithFallback("%album%", "");
        s.groupScript = TitleFormatHelper::compileWithFallback(LocalGroups::kScript, "");
    }
    job->titleScript = s.titleScript;
    job->artistScript = s.artistScript;
    job->albumScript = s.albumScript;
    job->groupScript = s.groupScript;
    if (job->resolve) {
        const std::string pattern = simplaylist::search::localSortPattern();
        if (!pattern.empty()) job->sortScript = TitleFormatHelper::compileWithFallback(pattern.c_str(), "");
    }
    // A dirty corpus is rebuilt at a search start, at least kRebuildGapNs after the last build began, with the engines
    // the current one has; the current one serves until then.
    if (s.current && s.dirty && nowNs() - s.lastBuildNs >= kRebuildGapNs) startRebuild(job->engine);
    if (s.current && !servesJob(s, *job)) {
        startRebuild(job->engine);  // without the gap: the job asks for the changes there are now
        s.pending.push_back(Pending{job});
        return task;
    }
    if (!s.current) {
        startSnapshot(job->engine == Engine::Core, job->engine == Engine::Own);
        s.pending.push_back(Pending{job});  // its Build comes with the snapshot
        return task;
    }
    job->build = s.current;
    if (engineReady(*job->build, job->engine)) {
        runJob(job);
        return task;
    }
    buildEngine(job->build, job->engine);
    s.pending.push_back(Pending{job});
    flushPending();  // an engine that failed before completes the job, a hop later
    return task;
}

// The service's search() and resolve(), in a scope (U3-1 P6): All for the service's own, Library or Elsewhere for the
// host's split (LocalSearch.h's localSearch and localResolve). Main.
jl_source_task::ptr searchIn(const jl_search_query &query, jl_search_sink::ptr sink, simplaylist::LocalScope scope) {
    auto job = std::make_shared<Job>();
    job->scope = scope;
    job->parsed = LocalQuery::parse(query.text ? query.text : "");
    job->limit = query.limit;
    job->sink = sink;
    const bool tracks = (query.kinds & jl_kind_bit(jl_kind_track)) != 0;
    job->wantAlbums = (query.kinds & jl_kind_bit(jl_kind_album)) != 0;
    job->wantArtists = (query.kinds & jl_kind_bit(jl_kind_artist)) != 0;
    if (job->parsed.kind == LocalQuery::Kind::Empty || !(tracks || job->wantAlbums || job->wantArtists)) {
        auto task = fb2k::service_new<LocalTask>();
        job->task = task;
        job->page = job->parsed.kind == LocalQuery::Kind::Empty && tracks;
        state().live.push_back(task);
        deliver(job);  // nothing to search: ok, no rows
        return task;
    }
    job->page = tracks;
    return submit(job);
}

jl_source_task::ptr resolveIn(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify,
                              simplaylist::LocalScope scope, uint64_t needsChanges = 0) {
    auto job = std::make_shared<Job>();
    job->scope = scope;  // a query's hits and a container's tracks; track refs are taken as they are
    job->needsChanges = needsChanges;
    job->resolve = true;
    job->notify = notify;
    const jl_entity_ref *query = nullptr;
    const jl_entity_ref *container = nullptr;  // an album or artist row's (U3-1 P4)
    metadb_handle_list tracks;
    size_t skipped = 0;
    for (size_t i = 0; i < count; i++) {
        if (refs[i].kind == jl_kind_query && !query) {
            query = &refs[i];
        } else if ((refs[i].kind == jl_kind_album || refs[i].kind == jl_kind_artist) && !container && refs[i].id &&
                   *refs[i].id) {
            container = &refs[i];
        } else if (refs[i].kind == jl_kind_track && refs[i].location && *refs[i].location) {
            try {
                const make_playable_location location(refs[i].location, refs[i].subsong);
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
    // One container a resolve: its tracks over the Build, any other refs with it left out.
    if (container) {
        job->container = true;
        job->containerKind = container->kind;
        job->containerKey = container->id;
        return submit(job);
    }
    // Track refs alone: their own handles, in order, one hop later.
    auto task = fb2k::service_new<LocalTask>();
    job->task = task;
    job->hits = tracks;
    if (skipped) {
        job->message = std::to_string(skipped) + (skipped == 1 ? " track" : " tracks") + " couldn't be found";
    }
    state().live.push_back(task);
    deliver(job);
    return task;
}

jl_source_task::ptr resolveTagIn(const TagValues::Ref &tag, jl_resolve_notify::ptr notify, simplaylist::LocalScope scope,
                                 uint64_t needsChanges) {
    auto job = std::make_shared<Job>();
    job->scope = scope;
    job->needsChanges = needsChanges;
    job->resolve = true;
    job->notify = notify;
    job->tag = tag;
    return submit(job);
}

class LocalSourceProvider : public jl_source_provider {
public:
    GUID get_guid() override { return kLocalGuid; }
    void get_name(pfc::string_base &out) override { out = "Local"; }
    uint32_t get_capabilities() override { return jl_cap_resolve | jl_cap_query_syntax | jl_cap_settings; }
    uint32_t get_kinds() override {
        return jl_kind_bit(jl_kind_track) | jl_kind_bit(jl_kind_album) | jl_kind_bit(jl_kind_artist);
    }
    jl_context natural_context(jl_entity_kind) override { return jl_context_list; }
    // Follows the engine setting (S30): the host reads it at each keystroke.
    uint32_t debounce_ms() override { return engineSetting() == Engine::Own ? 0 : kLocalCoreDebounceMs; }
    uint32_t search_deadline_ms() override { return 0; }
    uint32_t resolve_deadline_ms() override { return 0; }

    jl_source_state get_state(pfc::string_base &reason) override {
        reason = "";
        try {
            library_manager_v4::ptr library;
            if (library_manager_v4::tryGet(library) && !library->is_initialized()) {
                reason = "Library is loading\xE2\x80\xA6";
                return jl_state_loading;
            }
            search_index_manager::ptr sim;
            if (engineSetting() == Engine::Core && !search_index_manager::tryGet(sim)) {
                reason = "foobar2000's search index isn't available";
                return jl_state_needs_setup;
            }
            // An empty corpus says so only while nothing has changed since its build. Once the library or a playlist
            // changes (a folder added through [Set Up...]) it reads ready, so the session searches the text again and that
            // search rebuilds it (submit); a rebuild still empty says so again.
            const State &s = state();
            if (s.current && !s.snapshot && !s.dirty && s.current->tracks.get_count() == 0) {
                reason = "No Media Library folders";
                return jl_state_needs_setup;
            }
        } catch (...) {
        }
        return jl_state_ready;
    }

    void open_settings() override {
        try {
            library_manager::get()->show_preferences();
        } catch (const std::exception &e) {
            logLocal(e.what());
        }
    }

    jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) override {
        return searchIn(query, std::move(sink), simplaylist::LocalScope::All);
    }

    jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) override {
        return resolveIn(refs, count, std::move(notify), simplaylist::LocalScope::All);
    }
};

FB2K_SERVICE_FACTORY(LocalSourceProvider);

}  // namespace

namespace simplaylist::search {

const TrackSet *localResolvedSet() { return g_resolvedSet; }
uint64_t localResolvedCorpus() { return g_resolvedCorpus; }

// With no corpus, or one the next submit drops for another engine, the next resolve's is a new one.
uint64_t localCorpusId() {
    const State &s = state();
    return s.current ? s.current->id : 0;
}

std::string localSortPattern() {
    return simplaylist_config::getConfigString(simplaylist_config::kLibrarySelectionSortPattern,
                                               simplaylist_config::kDefaultLibrarySelectionSortPattern);
}

const char *localSourceGuidText() { return kLocalGuidText; }

jl_source_task::ptr localSearch(const jl_search_query &query, jl_search_sink::ptr sink, LocalScope scope) {
    return searchIn(query, std::move(sink), scope);
}

jl_source_task::ptr localResolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify,
                                 LocalScope scope) {
    return resolveIn(refs, count, std::move(notify), scope);
}

bool localCorpusStale() {
    const State &s = state();
    const Build *answers = s.current ? s.current.get() : s.snapshot ? s.snapshot->build.get() : nullptr;
    return answers && answers->changes < s.changes;
}

jl_source_task::ptr localResolveRebuilt(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify,
                                        LocalScope scope) {
    return resolveIn(refs, count, std::move(notify), scope, state().changes);
}

jl_source_task::ptr localResolveTag(const TagValues::Ref &tag, jl_resolve_notify::ptr notify, LocalScope scope,
                                    bool rebuilt) {
    return resolveTagIn(tag, std::move(notify), scope, rebuilt ? state().changes : 0);
}

void releaseLocalCorpus() {
    State &s = state();
    abortBuilds();
    s.snapshot.reset();
    s.next.reset();
    s.current.reset();
    s.callbacks.reset();
    s.dirty = false;
    s.settingRead = false;
    flushPending();  // jobs waiting for a Build complete, failed
}

void stopLocalSearchForQuit() {
    State &s = state();
    g_quitting = true;
    for (const LocalTaskPtr &task : s.live) task->cancel();
    s.live.clear();
    abortBuilds();
    s.pending.clear();
    s.snapshot.reset();
    s.next.reset();
    s.current.reset();
    s.callbacks.reset();
}

#if SIMPLAYLIST_PROBE
LocalSearchStats localSearchStats() {
    const State &s = state();
    LocalSearchStats stats = s.stats;
    stats.corpus = (bool)s.current;
    stats.tracks = s.current ? s.current->tracks.get_count() : 0;
    stats.coreReady = s.current && s.current->coreReady;
    stats.ownReady = s.current && s.current->ownReady;
    return stats;
}

void resetLocalDeliverMax() {
    State &s = state();
    s.stats.deliverMaxUs = 0;
    s.stats.deliverMaxAtNs = 0;
    s.stats.deliverMaxHop = 0;
}

uint64_t localDeliverTotalNs() { return state().deliverTotalNs; }

void probeRebuildLocalCorpus() {
    const State &s = state();
    if (g_quitting || !s.current || s.snapshot || s.next) return;
    startSnapshot(s.current->coreReady, s.current->ownReady);
}
#endif

}  // namespace simplaylist::search
