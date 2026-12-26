//
//  LocalCorpus.cpp
//  foo_simplaylist_mac
//
//  See LocalCorpus.h.
//

#include "LocalCorpus.h"

#include "TagRead.h"
#include "simplaylist/CorpusDedup.h"
#include "simplaylist/SearchFold.h"

#include <algorithm>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

namespace {

// The own index's fields (S30), in TextIndex.h's order.
constexpr const char *kOwnFields[] = {"artist", "album artist", "album", "title", "composer", "performer", "genre", "date"};

TagFacts factsOf(const metadb_handle_ptr &track) {
    return tagFactsOf(tagTextsOf(track), [](const std::string &genre) { return tagKey(genre); });
}

}  // namespace

std::string ownSearchText(const metadb_handle_ptr &track) {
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

bool LocalCorpus::take(const metadb_handle_list &items, size_t libraryItems) {
    const size_t count = items.get_count();
    CorpusDedup dedup;
    dedup.reserve(count);
    tracks.prealloc(count);
    bool whole = true;
    for (size_t i = 0; i < count; i++) {
        if ((i % kAddChunk) == 0 && aborted()) {
            whole = false;
            break;
        }
        if (i == libraryItems) dedup.markLibraryEnd();  // the playlists' tracks from here
        const metadb_handle_ptr &track = items[i];
        if (!track.is_valid() || !dedup.keep(track.get_ptr(), track->get_path(), track->get_subsong_index())) {
            continue;  // a later place, or the same file through another Unicode form of its path
        }
        tracks.add_item(track);
    }
    libraryRows = dedup.libraryKept();
    return whole;
}

void LocalCorpus::fill(LocalEngine engine) {
    const size_t count = tracks.get_count();
    if (engine == LocalEngine::Core) {
        for (size_t at = 0; at < count; at += kAddChunk) {
            stop.check();
            const size_t length = std::min(kAddChunk, count - at);
            core->add_tracks(pfc::list_partial_ref_t<metadb_handle_ptr>(tracks, at, length), nullptr);
        }
        return;
    }
    own.reserve(count, count * 100);
    rowOf.reserve(count);
    for (size_t i = 0; i < count; i++) {
        if ((i % kFoldAbortStride) == 0) stop.check();
        const metadb_handle_ptr &track = tracks[i];
        const TextIndex::Row row = own.add(ownSearchText(track));
        rowOf.emplace(track.get_ptr(), row);
    }
}

void LocalCorpus::makeFacets(abort_callback &abort) {
    if (facetsMade) return;
    TrackFacets made;
    const size_t count = tracks.get_count();
    made.reserve(count);
    for (size_t i = 0; i < count; i++) {
        if ((i % kFoldAbortStride) == 0) abort.check();
        const TagFacts facts = factsOf(tracks[i]);
        made.add(facts.year, facts.bpm, facts.genreKeys);
    }
    facets = std::move(made);
    facetsMade = true;
}

const std::unordered_map<const metadb_handle *, size_t> &LocalCorpus::rows(abort_callback *abort) {
    if (!m_rowsMade) {
        std::unordered_map<const metadb_handle *, size_t> made;
        const size_t count = tracks.get_count();
        made.reserve(count);
        for (size_t i = 0; i < count; i++) {
            if (abort && (i % kFoldAbortStride) == 0) abort->check();
            made.emplace(tracks[i].get_ptr(), i);
        }
        m_rows = std::move(made);
        m_rowsMade = true;
    }
    return m_rows;
}

void replaceFacets(TrackFacets &facets, size_t row, const metadb_handle_ptr &track) {
    const TagFacts facts = factsOf(track);
    facets.replace(row, facts.year, facts.bpm, facts.genreKeys);
}

}  // namespace search
JL_COMPONENT_END
