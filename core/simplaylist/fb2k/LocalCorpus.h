//
//  LocalCorpus.h
//  foo_simplaylist_mac
//
//  The Local source's corpus (unified-search design 5.5, S30, S31, U1-3): the union of the Media Library and every playlist
//  (Shape U), with two engines.
//
//  - The snapshot's tracks are deduplicated in their own order (the first place a track has wins): by handle, and a path
//    with a non-ASCII byte also by its NFC form and subsong (CorpusDedup.h), so a file the library has in an SMB share's
//    decomposed form and a playlist in the composed one is found once. The library's come first, and libraryRows says how
//    many were kept (U3-1 P6, LocalScope.h).
//  - The core engine: create_index over no tracks on main (it bugchecks off main on the Mac core 2.26, U1-0), then
//    add_tracks kAddChunk tracks at a time, the abort checked between chunks. Its last reference goes on main, so a corpus
//    is always deleted there.
//  - The own engine: each track's eight fields (TextIndex.h) read through get_info_ref, folded (SearchFold.h) and added.
//  - A table of each track's year, genres and BPM (S48; TagValues.h, TrackFacets.h).
//
//  Tag edits reach the core's index by themselves (U1-0); the own index and the table read edited tracks again before their
//  next use: main notes the tracks here, and the next job takes them along.
//

#pragma once

#include "simplaylist/ChangedTracks.h"
#include "simplaylist/LocalCorpusFlow.h"
#include "simplaylist/TextIndex.h"
#include "simplaylist/TrackFacets.h"

#include <SDK/foobar2000.h>

#include <memory>
#include <string>
#include <unordered_map>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

inline constexpr size_t kFoldAbortStride = 4096;   // tracks between two checks of the abort

// One track's text in the own index: its eight fields' values (TextIndex.h's order), joined and folded. Any thread.
std::string ownSearchText(const metadb_handle_ptr &track);

struct LocalCorpus final : LocalBuild {
    static constexpr size_t kAddChunk = 4096;   // add_tracks per step off main (S30)

    void abort() override { stop.abort(); }
    bool aborted() const override { return stop.is_aborting(); }
    size_t trackCount() const override { return tracks.get_count(); }

    // The build lane's. Each once.
    bool take(const metadb_handle_list &items, size_t libraryItems);   // the snapshot, the library's first; false when aborted
    void fill(LocalEngine engine);                                     // throws, exception_aborted among them
    // Made once: into a table of its own first, so a stop leaves nothing half made. The search lane, or the build lane before
    // the corpus takes over; throws exception_aborted.
    void makeFacets(abort_callback &abort);
    // Every track's row, by handle, made once and kept. abort: none for a caller that must not stop half way. The search
    // lane; throws exception_aborted.
    const std::unordered_map<const metadb_handle *, size_t> &rows(abort_callback *abort);

    abort_callback_impl stop;    // its snapshot and engines
    metadb_handle_list tracks;   // deduplicated, in the snapshot's order; fixed once taken
    size_t libraryRows = 0;      // the first tracks, the library's; fixed with tracks
    search_index::ptr core;      // made on main, filled on the build lane, searched on the search lane
    TextIndex own;               // filled on the build lane, then the search lane's alone
    std::unordered_map<const metadb_handle *, TextIndex::Row> rowOf;   // with own
    TrackFacets facets;          // a row a track
    bool facetsMade = false;

    // Main's: tracks whose tags changed.
    metadb_handle_list refold;    // for the own index
    metadb_handle_list refacet;   // for the table
    // Past these counts the two drop their duplicates (ChangedTracks.h).
    size_t refoldMark = kChangedDedupFloor;
    size_t refacetMark = kChangedDedupFloor;

private:
    std::unordered_map<const metadb_handle *, size_t> m_rows;
    bool m_rowsMade = false;
};

// A track's row in the table, as its tags are now.
void replaceFacets(TrackFacets &facets, size_t row, const metadb_handle_ptr &track);

}  // namespace search
JL_COMPONENT_END
