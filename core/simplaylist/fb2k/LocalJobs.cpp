//
//  LocalJobs.cpp
//  foo_simplaylist_mac
//
//  See LocalJobs.h.
//

#include "LocalJobs.h"

#include "TagRead.h"
#include "simplaylist/LocalGroups.h"
#include "simplaylist/SearchFold.h"

#include <algorithm>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

namespace {

constexpr size_t kContainerAbortStride = 4096;

// Whether a BPM is in every bpm: of the text.
bool inBpmRanges(const LocalQuery::Parsed &parsed, uint16_t bpm) {
    return std::all_of(parsed.bpm.begin(), parsed.bpm.end(), [bpm](const TagValues::BpmRange &range) { return range.holds(bpm); });
}

void formatRows(LocalSearchJob &job) {
    const size_t count = std::min<size_t>(job.limit, job.hits.get_count());
    job.rows.reserve(count);
    pfc::string8 made;
    for (size_t i = 0; i < count; i++) {
        const metadb_handle_ptr &track = job.hits[i];
        LocalSearchJob::Row row;
        const playable_location &location = track->get_location();
        row.location = location.get_path();
        row.subsong = location.get_subsong();
        row.id = row.location;
        if (row.subsong) row.id += "#" + std::to_string(row.subsong);
        const auto format = [&](const titleformat_object::ptr &script, std::string &out) {
            if (script.is_valid() && track->format_title(nullptr, made, script, nullptr)) out = made.c_str();
        };
        format(job.titleScript, row.title);
        format(job.artistScript, row.artist);
        format(job.albumScript, row.album);
        row.duration = std::max(0.0, track->get_length());
        row.handle = track;
        job.rows.push_back(std::move(row));
    }
}

LocalGroups::Fields groupFields(const LocalSearchJob &job, const metadb_handle_ptr &track, pfc::string8 &made) {
    made.reset();
    if (job.groupScript.is_valid()) track->format_title(nullptr, made, job.groupScript, nullptr);
    return LocalGroups::split(std::string_view(made.c_str(), made.length()));
}

void sortHits(LocalSearchJob &job) {
    if (job.sortScript.is_valid() && job.hits.get_count() > 1) {
        metadb_handle_list_helper::sort_by_format_v2(job.hits, job.sortScript, nullptr, 1, job.task->abort());
    }
}

// A job's work; whatever it throws is the job's status.
template <class Work>
void statusOf(LocalSearchJob &job, Work &&work) {
    try {
        work();
        return;
    } catch (const exception_aborted &) {
        job.status = jl_source_cancelled;
    } catch (const std::exception &e) {
        job.status = jl_source_failed;
        job.message = e.what();
    } catch (...) {
        job.status = jl_source_failed;
        job.message = "Local search failed";
    }
    job.rows.clear();
    job.hits.remove_all();
}

}  // namespace

uint32_t clampedTotal(size_t total) { return total > UINT32_MAX - 1 ? UINT32_MAX - 1 : static_cast<uint32_t>(total); }

bool bpmAlone(const LocalQuery::Parsed &parsed) {
    return !parsed.bpm.empty() && parsed.clauses.empty() &&
           std::all_of(parsed.words.begin(), parsed.words.end(), [](const std::string &word) { return searchFold(word).empty(); });
}

void LocalSearcher::run(LocalSearchJob &job) {
    applyRefold(job);
    applyRefacet(job);
    if (job.task->aborted()) {
        job.status = jl_source_cancelled;
    } else if (job.tag) {
        tag(job);
    } else if (job.container) {
        container(job);
    } else {
        search(job);
    }
}

// The own index's tag edits, before its next search, whether or not that search was cancelled meanwhile: the job took them
// from its corpus.
void LocalSearcher::applyRefold(LocalSearchJob &job) {
    if (job.engine != LocalEngine::Own || job.refold.get_count() == 0) return;
    LocalCorpus &corpus = job.corpus();
    try {
        for (size_t i = 0; i < job.refold.get_count(); i++) {
            const auto found = corpus.rowOf.find(job.refold[i].get_ptr());
            if (found != corpus.rowOf.end()) corpus.own.replace(found->second, ownSearchText(job.refold[i]));
        }
    } catch (...) {
    }
    if (m_last.corpus == corpus.id && m_last.engine == LocalEngine::Own) m_last.valid = false;
    job.refold.remove_all();
}

// The table's tag edits, before its next use, whether or not that job was cancelled meanwhile. With no table made yet there
// is nothing to change: its pass reads the tags as they are. A failure drops the table, so no old value stays in it. An own
// job finds the rows in its index's map; the core has none.
void LocalSearcher::applyRefacet(LocalSearchJob &job) {
    if (job.refacet.get_count() == 0) return;
    LocalCorpus &corpus = job.corpus();
    if (corpus.facetsMade) {
        try {
            const auto apply = [&](const auto &rows) {
                for (size_t i = 0; i < job.refacet.get_count(); i++) {
                    const auto found = rows.find(job.refacet[i].get_ptr());
                    if (found != rows.end()) replaceFacets(corpus.facets, found->second, job.refacet[i]);
                }
            };
            if (job.engine == LocalEngine::Own) {
                apply(corpus.rowOf);
            } else {
                apply(corpus.rows(nullptr));
            }
        } catch (...) {
            corpus.facetsMade = false;
            corpus.facets = TrackFacets();
        }
    }
    job.refacet.remove_all();
}

const TrackFacets &LocalSearcher::facetsOf(LocalSearchJob &job) {
    LocalCorpus &corpus = job.corpus();
    if (!corpus.facetsMade) {
        const MonoTime start = m_clock.awake();
        corpus.makeFacets(job.task->abort());
        job.facetsMs = msSince(start);
    }
    return corpus.facets;
}

// A bpm: with nothing else to search: every track in its ranges, on either engine, from the table. rows: theirs.
void LocalSearcher::bpmHits(LocalSearchJob &job, Rows &rows) {
    abort_callback &abort = job.task->abort();
    const TrackFacets &facets = facetsOf(job);
    if (!facets.bpm(job.parsed.bpm.front(), rows, [&abort] { return abort.is_aborting(); })) throw exception_aborted();
    std::erase_if(rows, [&](TextIndex::Row row) { return !inBpmRanges(job.parsed, facets.bpm(row)); });
    job.hits.remove_all();
    job.hits.prealloc(rows.size());
    for (TextIndex::Row row : rows) job.hits.add_item(job.corpus().tracks[row]);
}

// A search's hits less those outside its bpm:. The own engine's are looked up in the table by their rows, one a hit, and
// kept has the rows left; the core's hits have no rows, so each one's tag is read.
void LocalSearcher::filterByBpm(LocalSearchJob &job, const Rows *rows, Rows &kept) {
    const size_t count = job.hits.get_count();
    if (count == 0) return;
    abort_callback &abort = job.task->abort();
    const TrackFacets *facets = rows ? &facetsOf(job) : nullptr;
    metadb_handle_list hits;
    for (size_t i = 0; i < count; i++) {
        if ((i % kFoldAbortStride) == 0) abort.check();
        const uint16_t bpm = facets ? facets->bpm((*rows)[i]) : TagValues::bpmOf(tagTextsOf(job.hits[i]).bpm);
        if (!inBpmRanges(job.parsed, bpm)) continue;
        hits.add_item(job.hits[i]);
        if (rows) kept.push_back((*rows)[i]);
    }
    job.hits = hits;
}

// A scoped job's hits, in their order: the own engine's by the rows its search gave, one a hit; the core's by each hit's row
// in the corpus.
void LocalSearcher::scopeHits(LocalSearchJob &job, const Rows *rows) {
    const size_t count = job.hits.get_count();
    if (job.scope == LocalScope::All || count == 0) return;  // no hits: no map made for none
    abort_callback &abort = job.task->abort();
    LocalCorpus &corpus = job.corpus();
    metadb_handle_list kept;
    if (rows && rows->size() == count) {
        for (size_t i = 0; i < count; i++) {
            if ((i % kFoldAbortStride) == 0) abort.check();
            if (inScope(job.scope, (*rows)[i], corpus.libraryRows)) kept.add_item(job.hits[i]);
        }
    } else {
        const auto &rowOf = corpus.rows(&abort);
        for (size_t i = 0; i < count; i++) {
            if ((i % kFoldAbortStride) == 0) abort.check();
            const auto found = rowOf.find(job.hits[i].get_ptr());
            // The index holds the corpus's tracks alone: a hit it has no row for is left out.
            if (found != rowOf.end() && inScope(job.scope, found->second, corpus.libraryRows)) kept.add_item(job.hits[i]);
        }
    }
    job.hits = kept;
}

bool LocalSearcher::searchCore(LocalSearchJob &job, bool &sortedByQuery) {
    LocalCorpus &corpus = job.corpus();
    // The last hits serve unless a resolve needs the query's own SORT BY order and they came without it.
    if (m_last.valid && m_last.corpus == corpus.id && m_last.engine == LocalEngine::Core && m_last.key == job.query &&
        !(job.resolve && m_last.explicitSort && !m_last.sorted)) {
        job.hits = m_last.hits;
        sortedByQuery = m_last.sorted;
        return true;
    }
    search_filter_manager_v2::ptr filters;
    if (!search_filter_manager_v2::tryGet(filters)) {
        job.status = jl_source_failed;
        job.message = "foobar2000's search isn't available";
        return false;
    }
    search_filter_v2::ptr filter;
    try {
        filter = filters->create_ex(job.query.c_str(), nullptr,
                                    search_filter_manager_v2::KFlagSuppressNotify | search_filter_manager_v2::KFlagAllowSort);
    } catch (const std::exception &e) {
        job.status = jl_source_query_error;
        job.message = e.what();
        return false;
    }
    search_filter_v3::ptr v3;
    const bool explicitSort = filter->service_query_t(v3) && v3->is_sort_explicit();
    const uint32_t flags = job.resolve && explicitSort ? static_cast<uint32_t>(search_index::flag_sort) : 0u;
    fb2k::arrayRef found = corpus.core->search(filter, nullptr, flags, job.task->abort());
    job.hits.remove_all();
    if (found.is_valid()) job.hits.add_items(found->as_list_of<metadb_handle>());
    sortedByQuery = flags != 0;
    m_last.corpus = corpus.id;
    m_last.engine = LocalEngine::Core;
    m_last.key = job.query;
    m_last.hits = job.hits;
    m_last.sorted = sortedByQuery;
    m_last.explicitSort = explicitSort;
    m_last.valid = true;
    return true;
}

const LocalSearcher::Rows *LocalSearcher::searchOwn(LocalSearchJob &job) {
    LocalCorpus &corpus = job.corpus();
    std::vector<std::string> words;
    std::string key;
    for (const std::string &word : job.parsed.words) {
        std::string folded = searchFold(word);
        if (folded.empty()) continue;
        if (!key.empty()) key += ' ';
        key += folded;
        words.push_back(std::move(folded));
    }
    if (words.empty()) {
        job.hits.remove_all();  // nothing left to match once folded: no rows, never every row
        return nullptr;
    }
    const bool sameCorpus = m_last.valid && m_last.corpus == corpus.id && m_last.engine == LocalEngine::Own;
    if (sameCorpus && m_last.key == key) {
        job.hits = m_last.hits;
        return &m_last.rows;
    }
    const bool narrow = sameCorpus && LocalQuery::narrows(m_last.words, words);
    abort_callback &abort = job.task->abort();
    Rows rows;
    if (!corpus.own.search(words, narrow ? &m_last.rows : nullptr, rows, [&abort] { return abort.is_aborting(); })) {
        throw exception_aborted();
    }
    job.hits.remove_all();
    job.hits.prealloc(rows.size());
    for (TextIndex::Row row : rows) job.hits.add_item(corpus.tracks[row]);
    m_last.corpus = corpus.id;
    m_last.engine = LocalEngine::Own;
    m_last.key = key;
    m_last.words = std::move(words);
    m_last.rows = std::move(rows);
    m_last.hits = job.hits;
    m_last.sorted = false;
    m_last.valid = true;
    return &m_last.rows;
}

void LocalSearcher::search(LocalSearchJob &job) {
    statusOf(job, [&] {
        job.task->abort().check();
        bool sortedByQuery = false;
        const Rows *rowsOfHits = nullptr;  // own, or the table: the rows the hits are, one a hit
        Rows bpmRows;                      // with a bpm:, what rowsOfHits is then
        if (bpmAlone(job.parsed)) {
            bpmHits(job, bpmRows);  // the last hits stay as they are
            rowsOfHits = &bpmRows;
        } else if (job.engine == LocalEngine::Core) {
            if (!searchCore(job, sortedByQuery)) return;
        } else {
            rowsOfHits = searchOwn(job);
        }
        if (!job.parsed.bpm.empty() && rowsOfHits != &bpmRows) {
            filterByBpm(job, rowsOfHits, bpmRows);  // the last hits stay whole: a text with another bpm: reuses them
            if (rowsOfHits) rowsOfHits = &bpmRows;
        }
        scopeHits(job, rowsOfHits);  // the last hits stay unscoped: the other scope's search reuses them
        job.total = job.hits.get_count();
        if (job.resolve) {
            if (!sortedByQuery) sortHits(job);
        } else if (job.page) {
            formatRows(job);
        }
    });
}

// The first kWindow hits' album and artist keys, one script call a hit, grouped (LocalGroups.h); each row read from its
// group's first hit. A track with no album joins no album, one with no artist no artist.
void LocalSearcher::group(LocalSearchJob &job) {
    const MonoTime start = m_clock.awake();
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
        pfc::string8 made;
        for (size_t i = 0; i < window; i++) {
            if (i % LocalGroups::kAbortStride == 0) abort.check();
            fields.push_back(groupFields(job, job.hits[i], made));
            albumKeys.push_back(LocalGroups::albumKey(fields.back()));
            artistKeys.push_back(LocalGroups::artistKey(fields.back()));
        }
        abort.check();
        if (job.wantAlbums) {
            const LocalGroups::Result albums = LocalGroups::group(albumKeys, total, job.limit);
            for (const LocalGroups::Group &group : albums.groups) {
                const LocalGroups::Fields &first = fields[group.first];
                job.albums.push_back({group.key, first.album, first.albumArtist, first.year});
            }
            job.albumTotal = albums.total ? clampedTotal(*albums.total) : jl_total_unknown;
        }
        if (job.wantArtists) {
            const LocalGroups::Result artists = LocalGroups::group(artistKeys, total, job.limit);
            for (const LocalGroups::Group &group : artists.groups) {
                job.artists.push_back({group.key, fields[group.first].artist, "", ""});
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
    job.groupUs = msSince(start) * 1e3;
}

void LocalSearcher::container(LocalSearchJob &job) {
    const MonoTime start = m_clock.awake();
    statusOf(job, [&] {
        const LocalCorpus &corpus = job.corpus();
        abort_callback &abort = job.task->abort();
        job.hits.remove_all();
        const size_t count = job.containerKey.empty() ? 0 : corpus.tracks.get_count();
        pfc::string8 made;
        for (size_t i = 0; i < count; i++) {
            if (i % kContainerAbortStride == 0) abort.check();
            if (!inScope(job.scope, i, corpus.libraryRows)) continue;
            const LocalGroups::Fields fields = groupFields(job, corpus.tracks[i], made);
            const bool match = job.containerKind == jl_kind_album ? LocalGroups::albumKey(fields) == job.containerKey
                                                                  : LocalGroups::artistKey(fields) == job.containerKey;
            if (match) job.hits.add_item(corpus.tracks[i]);
        }
        abort.check();
        job.total = job.hits.get_count();
        sortHits(job);
    });
    job.containerMs = msSince(start);
}

// The tracks the table has under the tag's key, in the corpus's order, its scope's alone, then sorted as a container's are.
void LocalSearcher::tag(LocalSearchJob &job) {
    statusOf(job, [&] {
        const LocalCorpus &corpus = job.corpus();
        abort_callback &abort = job.task->abort();
        abort.check();
        job.hits.remove_all();
        const TrackFacets &facets = facetsOf(job);
        const MonoTime start = m_clock.awake();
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
            if (inScope(job.scope, row, corpus.libraryRows)) job.hits.add_item(corpus.tracks[row]);
        }
        job.total = job.hits.get_count();
        sortHits(job);
        job.tagMs = msSince(start);
    });
}

}  // namespace search
JL_COMPONENT_END
