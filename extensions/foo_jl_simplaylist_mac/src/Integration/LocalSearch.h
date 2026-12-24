//
//  LocalSearch.h
//  foo_simplaylist_mac
//
//  The Local search source's hooks for SimPlaylist's own source host (unified-search design 5.5, S30, U1-3). The
//  provider itself is a jl_source_provider service (LocalSourceProvider.mm); these are what the host, the quit and the
//  probe need beyond that interface: among them its search and resolve in a scope (U3-1 P6, H7), which the host calls
//  for Library and Elsewhere while search_split_local is on. Other hosts see the service's, All, unchanged.
//
//  SimPlaylist's own types only: no jl_router type in a signature (D218).
//

#pragma once

#include "../fb2k_sdk.h"
#include "../../../../shared/jl_source_api.h"
#include "simplaylist/LocalScope.h"
#include "simplaylist/ShowHold.h"
#include "simplaylist/TagValues.h"
#include "../Core/CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <string>

namespace simplaylist::search {

// The snapshot's slice: at most this many playlist tracks a run-loop turn on main (S30). The search trial reads
// playlists in the same slices (snap_slice_ms).
inline constexpr size_t kLocalSliceTracks = 8192;

// The core engine's debounce_ms() (S30). The host waits it for query syntax under either engine too (S36): syntax
// always runs on the core.
inline constexpr uint32_t kLocalCoreDebounceMs = 150;

// One track's text in the own index: its eight fields' values (TextIndex.h's order), joined and folded. Any thread; the
// search trial builds its own corpus with it.
std::string ownSearchText(const metadb_handle_ptr &track);

// Local's provider GUID as text, "{XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX}": the host's section order puts it first.
const char *localSourceGuidText();

// Local's search() and resolve() in a scope (core/simplaylist/LocalScope.h): what the service's own do with All. A search keeps the
// scope's hits, in their order, its total, albums and artists theirs; the other scope's search of the same text reuses
// the index's hits (the search queue's last). A resolve of a query ref shows the scope's hits, of an album or artist ref
// the container's tracks in the scope; track refs are taken as they are. Main.
jl_source_task::ptr localSearch(const jl_search_query &query, jl_search_sink::ptr sink, LocalScope scope);
jl_source_task::ptr localResolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify,
                                 LocalScope scope);

// Whether a resolve started now would read a corpus that the library or a playlist has changed since: Local answers from
// the one it has while its rebuild waits or runs, and from the first while that is still being taken, which may have read
// a playlist before its change. False with neither: the first is then taken from things as they are. Main.
bool localCorpusStale();
// localResolve on a corpus that holds every change so far, the rebuild started, or waited for, when the current one
// doesn't (K6's one more resolve). Main.
jl_source_task::ptr localResolveRebuilt(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify,
                                        LocalScope scope);

// Every track of a year, a genre or a BPM (S48), whole values: a genre is compared by its tagKey, so without its case. On
// either engine from Local's own table, so the engine setting changes nothing. rebuilt: as localResolveRebuilt. Main.
jl_source_task::ptr localResolveTag(const TagValues::Ref &tag, jl_resolve_notify::ptr notify, LocalScope scope,
                                    bool rebuilt);

// Inside an on_resolved of Local's, the set of the tracks it delivers (core/simplaylist/ShowHold.h, S43), hashed on the search queue
// with the resolve; null for track refs alone, which no queue resolves, and outside one. Main.
const TrackSet *localResolvedSet();
// Inside the same, the id of the corpus the resolve read; 0 for track refs alone, and outside one. Main.
uint64_t localResolvedCorpus();
// The id of the corpus a resolve started now would read, 0 before the first. A search of a changed library starts the
// rebuild and is still served by the old corpus, so the id can change with no new search (S43's Show key). Main.
uint64_t localCorpusId();
// The library selection's sort pattern, which every query and container resolve of Local's sorts by. Main.
std::string localSortPattern();

// The host's last session closed: the corpus, both engines' indexes and the corpus's callbacks go, and any running
// build is aborted. Searches already queued still complete (cancelled). Main.
void releaseLocalCorpus();

// on_quit, right after the shutdown gate closes: every Local task and build is aborted, the callbacks unregistered, and
// no sink or notify is called from then on. Main.
void stopLocalSearchForQuit();

#if SIMPLAYLIST_PROBE
// What the probe's # search_idle line and the search trial read. Main.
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
    double lastGroupUs = 0;     // the last one's grouping on the search queue, its first kWindow hits
    // Local's longest delivery on main since the last reset: a completion hop's sink calls, the host's work in them
    // included (U3-1 P2, the host trial's main passes); when it began, in nowNs's clock.
    double deliverMaxUs = 0;
    uint64_t deliverMaxAtNs = 0;
    int deliverMaxHop = 0;  // 1: the track page (or the only hop), 2: the albums, artists and completion
    // Album and artist resolves (U3-1 P4) that completed ok, and the last one's pass over the Build on the search queue,
    // its sort included.
    size_t containerResolves = 0;
    double lastContainerResolveMs = 0;
    // The table of years, genres and BPMs (S48): how often it was made since launch and the last making, on whichever queue;
    // a year's, genre's or BPM's resolves that completed ok, and the last one's search and sort, the making left out.
    size_t facetsPasses = 0;
    double lastFacetsMs = 0;
    size_t tagResolves = 0;
    double lastTagMs = 0;
    // The last query or container resolve's set hash (S43), on the search queue: its time, and the tracks hashed.
    double lastSetHashUs = 0;
    size_t lastSetHashTracks = 0;
};
LocalSearchStats localSearchStats();
void resetLocalDeliverMax();
// Every delivery's time on main since launch, as the longest one is timed (U3-1 P6 review: the busy watch's attribution
// takes it at each pass's start and end). Main.
uint64_t localDeliverTotalNs();
// A rebuild of the corpus begun now, as a search of a changed library begins one (S43's rebuilt case): the current one
// serves until it takes over, under a new localCorpusId. Nothing with no corpus, or with a rebuild running. Main.
void probeRebuildLocalCorpus();
#endif

}  // namespace simplaylist::search
