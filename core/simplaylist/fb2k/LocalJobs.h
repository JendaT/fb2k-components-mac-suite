//
//  LocalJobs.h
//  foo_simplaylist_mac
//
//  Local's searches and resolves, as its search lane runs them (LocalSource.h) over a LocalCorpus.
//
//  - A search: the core runs LocalQuery::build's text through create_ex and the index; the own index matches parse()'s
//    words, folded, narrowed to the last hits when LocalQuery::narrows allows. The first `limit` rows are formatted. With
//    hits and albums or artists asked for, the first LocalGroups::kWindow hits are then grouped, one script a hit; a count
//    past the window is unknown, which the host prints as "N+" (D24).
//  - A resolve of the text the last search ran takes its hits, otherwise it searches again; either way the hits are sorted
//    by the library selection's sort pattern (sort_by_format_v2), or by the query's own SORT BY on the core. One of an album
//    or artist row (U3-1 P4) goes over the corpus's tracks: each formatted with the script the rows were grouped with, those
//    whose key is the row's id kept, sorted by the same pattern (for an album its disc and track order, for an artist album
//    artist, date and album). One of a year, a genre or a BPM (S48) reads the corpus's table.
//  - Scopes (U3-1 P6; LocalScope.h): a scoped search searches as any other, then keeps its scope's hits: the own engine's by
//    their rows, the core's through the corpus's rows by handle, made for the first (no cost with the split off). The last
//    hits stay unscoped, so the other scope's search of the same text reuses them.
//  - A bpm: (S48) filters the hits, or alone is searched in the table, on either engine.
//

#pragma once

#include "LocalCorpus.h"
#include "simplaylist/LocalQuery.h"
#include "simplaylist/LocalScope.h"
#include "simplaylist/SearchHost.h"
#include "simplaylist/ShowHold.h"
#include "simplaylist/TagValues.h"

#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

// A search or resolve that runs, as whoever asked for it holds it.
class LocalTask : public SearchTask {
public:
    void cancel() override { m_abort.abort(); }
    abort_callback &abort() { return m_abort; }
    bool aborted() const { return m_abort.is_aborting(); }

private:
    abort_callback_impl m_abort;
};

// From main to the search lane and back.
struct LocalSearchJob final : LocalJob {
    bool aborted() const override { return task->aborted(); }
    LocalCorpus &corpus() const { return static_cast<LocalCorpus &>(*build); }

    struct Row {
        std::string id;
        std::string location;
        uint32_t subsong = 0;
        std::string title, artist, album;
        double duration = 0;
        metadb_handle_ptr handle;
    };
    // An album or artist row, read from its group's first hit.
    struct GroupRow {
        std::string id;  // the group's key
        std::string title, subtitle, detail;
    };

    std::shared_ptr<LocalTask> task;
    LocalQuery::Parsed parsed;
    std::string query;  // core: LocalQuery::build's
    uint32_t limit = 0;
    LocalScope scope = LocalScope::All;
    bool page = true;  // search: deliver a page of tracks (not for a kind the host didn't ask for)
    bool wantAlbums = false;   // search: the kinds grouped after the tracks (D25)
    bool wantArtists = false;
    std::shared_ptr<SearchSink> sink;

    bool resolve = false;
    std::shared_ptr<ResolveSink> notify;
    bool container = false;   // resolve: an album's or artist's tracks, its key LocalGroups' as the row's id
    jl_entity_kind containerKind = jl_kind_album;
    std::string containerKey;
    std::optional<TagValues::Ref> tag;   // resolve: the tracks of a year, a genre or a BPM

    bool facets = false;   // it needs the corpus's table
    metadb_handle_list refold, refacet;   // the corpus's, taken along
    titleformat_object::ptr titleScript, artistScript, albumScript, sortScript, groupScript;

    // The lane's answer.
    size_t total = 0;
    std::vector<Row> rows;
    metadb_handle_list hits;       // resolve: sorted
    std::optional<TrackSet> set;   // resolve: the hits' (S43)
    bool grouping = false;         // set before the first hop to main: a second one follows with the groups
    // The grouping's answer, written after the first hop and read on main at the second. The first reads none of it, and the
    // grouping reads nothing the first writes.
    jl_source_status groupStatus = jl_source_ok;
    std::vector<GroupRow> albums, artists;
    uint32_t albumTotal = jl_total_unknown;
    uint32_t artistTotal = jl_total_unknown;

    // How long it took, for LocalStats.
    double facetsMs = 0;       // the table's making, when this job made it
    double containerMs = 0, tagMs = 0, setHashUs = 0, groupUs = 0;

    bool doneSent = false;   // main's
};

uint32_t clampedTotal(size_t total);   // jl_total_unknown is another number's

class LocalSearcher {
public:
    explicit LocalSearcher(const Clock &clock) : m_clock(clock) {}

    // The search lane's. None throws.
    void run(LocalSearchJob &job);     // the tag edits, then the search or the resolve, with rows or in order
    void group(LocalSearchJob &job);   // the albums and artists of its hits

private:
    // The last search's hits, for narrowing and for a resolve of the same text.
    struct Last {
        uint64_t corpus = 0;
        LocalEngine engine = LocalEngine::Core;
        std::string key;  // the query (core) or the folded words joined by spaces (own)
        std::vector<std::string> words;
        std::vector<TextIndex::Row> rows;  // own
        metadb_handle_list hits;
        bool sorted = false;        // core: hits came with flag_sort
        bool explicitSort = false;  // core: the query has a SORT BY
        bool valid = false;
    };
    using Rows = std::vector<TextIndex::Row>;

    void applyRefold(LocalSearchJob &job);
    void applyRefacet(LocalSearchJob &job);
    void search(LocalSearchJob &job);
    bool searchCore(LocalSearchJob &job, bool &sortedByQuery);   // false: it failed, and the job says how
    const Rows *searchOwn(LocalSearchJob &job);                  // the rows the hits are, one a hit; null for no words
    void bpmHits(LocalSearchJob &job, Rows &rows);
    void filterByBpm(LocalSearchJob &job, const Rows *rows, Rows &kept);
    void scopeHits(LocalSearchJob &job, const Rows *rows);
    void container(LocalSearchJob &job);
    void tag(LocalSearchJob &job);
    const TrackFacets &facetsOf(LocalSearchJob &job);
    double msSince(MonoTime start) const { return static_cast<double>((m_clock.awake() - start).count()) / 1e6; }

    const Clock &m_clock;
    Last m_last;
};

// Whether a text has a bpm: and nothing else to search: no clause, and no word left once folded.
bool bpmAlone(const LocalQuery::Parsed &parsed);

}  // namespace search
JL_COMPONENT_END
