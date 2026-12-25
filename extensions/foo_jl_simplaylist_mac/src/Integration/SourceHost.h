//
//  SourceHost.h
//  foo_simplaylist_mac
//
//  SimPlaylist's host for search sources (unified-search design 5.5, U1-3): the jl_source_provider services of
//  shared/jl_source_api.h, searched as the jl_search element types, with core/simplaylist/SearchSession.h deciding when, and what
//  each source's line says.
//
//  - Discovery: the providers are enumerated on main when the first session opens (components can't appear later), and
//    kept by GUID, in SearchSession::sourceBefore's order.
//  - Local split (U3-1 P6, H7; search_split_local, a test setting, off by default): read when a session opens. On, Local
//    is two sources, Library then Elsewhere (core/simplaylist/LocalScope.h), each searched and resolved in its scope through
//    LocalSearch.h's localSearch and localResolve; off, one, the service's own calls. The element opens a new session
//    when the value changes.
//  - Guarding: every provider call is in a catch (...), which here catches an Objective-C exception too. One that
//    throws hides that source for the process, logged once.
//  - One task per source: a keystroke cancels the running search; a delivery for any other generation is dropped.
//  - Rows (U3-1): a page's rows, at most 10 a kind, are copied into the session (SearchSession::RowData); their handles
//    stay here beside them, until the source's next text, and a stale row has none.
//  - Enter: the marked source's resolve of a query ref for the text, every handle it gives shown through
//    PlayRouterService::showFound (no cap since W18b, D455). The next keystroke cancels it.
//  - Row verbs (U3-1 P4, core/simplaylist/SearchRowVerbs.h): a track row's rows played (playFound), shown or queued (queueFound) by
//    their handles, or through resolve() as track refs when a row has none; a container row's tracks through resolve()
//    of {kind, id}, shown with the row's title as the label, or queued. One resolve at a time, Enter's or a verb's: the
//    next of either, or a keystroke that changes the text, cancels the running one.
//  - Drags (U3-1 P5): a usable track row's, or playable mix row's (S47), location, subsong, id and kind, its provider's
//    GUID, and its handle's file stats (dragTrack), for the element's drag item. A container, a stale row or Show all has
//    none.
//  - The last Show (S43): its key (core/simplaylist/SearchElementPolicy.h's ShowKey) and its hold (core/simplaylist/ShowHold.h). While the Browser
//    holds it, Return, Show all or a row's Show with the same key writes nothing (Held). A session that replaces this one
//    takes the hold over and not the key, which names this session's searches.
//  - A settle (S43, K2): Instant's Show while typing, of the marked source when it is Local's, by Return's key and hold.
//    It starts no search, gives way to everything asked for, and asks the element once more right before it writes. A
//    Return with the same key takes a running one over instead of starting again.
//  - A navigation (S43, K6): the album or artist of a track in any playlist, shown as a container row's Show is, by
//    Local's key for it, over all of Local whatever the split. core/simplaylist/SearchNavigation.h decides its steps: one more resolve
//    when the corpus was out of date and the track isn't in the result, the shell asked for the element's page when no
//    Browser panel is on screen, no write when the Browser holds the same tracks already. It is the session's one resolve,
//    so the next keystroke, Return or verb cancels it.
//  - A navigation to another source (S50): what a provider says is related to one of its own tracks, its radio, album or
//    artist (shared/jl_source_api_v2.h). The provider is asked for that interface once, at the first track asked about
//    (sourceOfTrack). Its answer is resolved as a container row is; the corpus, the second resolve and Held are Local's
//    alone, so a repeat asks the source and writes again. A link's whose resolve ends offline or timed out becomes Local's
//    navigation (S51); a failure once it isn't wanted any more is silent. The origin names the track, never the provider's id
//    (core/simplaylist/SourceRelations.h).
//  - Deadlines: SearchSession's for searches; a resolve's is its provider's resolve_deadline_ms (default 60 s).
//  - When the last session closes, Local's corpus goes (LocalSearch.h). At quit every task is cancelled and no sink
//    does anything from then on.
//
//  SimPlaylist's own types only in its signatures (D218). Main thread throughout.
//

#pragma once

#include "simplaylist/SearchElementPolicy.h"
#include "simplaylist/SearchRowVerbs.h"
#include "simplaylist/SearchSession.h"
#include "simplaylist/SourceRelations.h"
#include "simplaylist/TagValues.h"
#include "../Core/CoreNames.h"
#include "../Core/VolumeLocality.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace simplaylist::search {

struct HostLine {
    bool visible = false;
    std::string text;    // the marked source's ends in " ↵"
    std::string action;  // a button after the text ("Sign In…", "Set Up…"), which openSettings answers; empty for none
    bool marked = false;
};

// What a track's or playable mix's row's drag carries (U3-1 P5, D26, S47): its location and subsong, the provider's id for
// it, its kind as jl_kind_name has it ("track", "mix"), the provider's GUID as text (the entity's src), and what the host
// keeps for the track's file, from its handle's get_filestats (memory, no file read; none for a row with no handle).
struct HostDragTrack {
    std::string location;
    uint32_t subsong = 0;
    std::string id;
    std::string kind;
    std::string providerGuid;
    HostFileStats stats;
};

enum class ShowOutcome {
    Shown,      // the Browser holds the result, all of it; the text is empty
    Held,       // the Browser held it already (S43): nothing was written; the text is empty
    NoMatches,  // nothing found: nothing was written; the text is "No matches in <source>"
    Failed,     // the source failed or timed out; the text says so
    Refused,    // Browsing is off, or the router refused; the text says which list, or is empty for the Browser
    Nothing,    // no text, or no source to show from; a verb with nothing to do
    Played,     // a row verb (U3-1 P4): Now Playing holds the tracks and plays; the text is empty or what was skipped
    Queued,     // a row verb: the tracks are queued; the text as Played's
    NoPanel,    // a navigation (K6): no Browser panel on screen, and the shell brought none: nothing was written
};

// A navigation (S43, K6): an album's or artist's tracks, or a year's, genre's or BPM's (S48), into the Browser, from a
// track in any playlist. The element gives the three functions, as this file holds no AppKit; each is called on main.
struct HostNavigation {
    SearchSession::EntityKind kind = SearchSession::EntityKind::Album;  // or Artist
    std::string key;    // Local's id for it: LocalGroups' albumKey or artistKey
    std::optional<TagValues::Ref> tag;  // a year, genre or BPM; kind and key are then not read
    std::string label;  // its name, the origin's label
    std::string location;  // the track it comes from
    uint32_t subsong = 0;
    // Another source's than Local (S50): its GUID text. tag is then not read, and kind and key are Local's for a link that
    // goes on there when that source can't be reached (S51, SearchNavigation.h's goesOnToLocal); no key, and it doesn't.
    std::string provider;
    SourceRelations::Relation relation = SourceRelations::Relation::Radio;  // and what of the track's
    std::function<bool()> wanted;          // false once the user acted so that it is to be dropped, in silence
    std::function<bool()> browserVisible;  // whether the user can see a Browser panel
    std::function<void()> askForPage;      // ask the shell to show the element's page
};

// The source a track is from (S50): a provider that answers related() for it, and what it answered.
struct TrackSource {
    std::string provider;  // its GUID text
    std::string name;
    SearchSession::SourceState state = SearchSession::SourceState::Ready;
    std::vector<SourceRelations::Relation> has;  // of the asked ones, in their order

    bool answers(SourceRelations::Relation relation) const;
    bool ready() const { return state == SearchSession::SourceState::Ready; }
};
// The first provider with an answer to one of asked, each asked once; nothing for a track of none, a library file. The
// first call lists the providers. No I/O. Main, for a menu or a click, never for a row drawn or hovered over.
std::optional<TrackSource> sourceOfTrack(const std::string &location, uint32_t subsong,
                                         const std::vector<SourceRelations::Relation> &asked);

class HostSession {
public:
    // A jl_search element's session. changed runs on main when a line may read differently on its own (a delivery, a
    // timer), never inside a call to this session: after its own calls the element reads the lines itself.
    static std::shared_ptr<HostSession> open(std::function<void()> changed);
    ~HostSession();
    HostSession(const HostSession &) = delete;
    HostSession &operator=(const HostSession &) = delete;

    // The field's text as typed.
    void setText(const std::string &typed);
    // Return in the field: enter-only sources start, and the marked source's full result is shown, unless the Browser holds
    // it already (Held). done runs once on
    // main, always a hop later, unless the next keystroke (a resolve's Show), the session's end or the quit comes
    // first.
    void returnPressed(std::function<void(ShowOutcome, std::string)> done);
    // Whether a Show's resolve is running, Enter's, a row verb's or a settle's (the strip's spinner after 150 ms).
    bool showing() const;
    // S43's settle (K2): the marked source's full result shown as Return shows it, by the same key and hold, and nothing
    // else: no enter-only source starts, and none is made due. mayWrite is asked on main right before the write: false,
    // or more tracks than the ceiling, and nothing is written. done as returnPressed's: Nothing for that, for a marked
    // source that isn't Local's or isn't under the ceiling, and while another Show or verb resolves.
    void settle(std::function<bool()> mayWrite, std::function<void(ShowOutcome, std::string)> done);
    // A settle's running resolve cancelled, its done never called; a Return's or a verb's goes on.
    void cancelSettle();
    // The Enter target; none with no text. Whether it is one of Local's, and what its track total says to a settle.
    std::optional<size_t> markedSource() const;
    bool localMarked() const;
    InstantHits markedHits() const;
    // Whether the marked source can search now; not while its line says why it can't (Local's library still loading).
    bool markedReady() const;
    // A verb on a result item (U3-1 P4): what it would do now (core/simplaylist/SearchRowVerbs.h), Browsing's mode, the item's
    // usability and the provider's natural context read; Prompt and None are the element's to show.
    SearchRowVerbs::Plan verbPlan(const SearchSession::LayoutItem &item, SearchRowVerbs::Verb verb);
    // Does it. done as returnPressed's: once, on main, always a hop later, unless the next keystroke that changes the
    // text, the next verb or Return, the session's end or the quit comes first. Show all marks its source and is
    // returnPressed. Shown, Held, Played or Queued; Failed, NoMatches or Refused with their text; Nothing for None; Refused with
    // no text for Prompt.
    void rowVerb(const SearchSession::LayoutItem &item, SearchRowVerbs::Verb verb,
                 std::function<void(ShowOutcome, std::string)> done);
    // Does a navigation (K6). done once, on main, always a hop later, unless what cancels a Show, cancelNavigation or the
    // quit comes first: Shown, or Held when the Browser holds the same tracks of the same album or artist already, with the
    // place in the Browser of the track it came from, none when it isn't there; NoPanel; Failed for no tracks, a source that
    // isn't ready or a resolve that failed; Refused; Nothing when wanted said no. Its Show's origin has the label, and the
    // field's text as its query. The field's text, the mark and the results are as they were. The text is another source's
    // (S50): why it failed, or what it left out; empty for Local.
    void navigate(HostNavigation navigation,
                  std::function<void(ShowOutcome, std::optional<size_t>, std::string)> done);
    // A running navigation dropped, its done never called; a Return's, a verb's or a settle's goes on.
    void cancelNavigation();
    // Whether the Browser still holds this session's last Show, or the one it took over (S43; PlayRouterService.h's
    // browserHoldsShow). False before one, and in mode 0.
    bool browserHoldsShow();
    // The hold of a session this one replaces, which has none from here on.
    void takeHold(HostSession &from);
    // To the next visible source, -1 or +1; whether it moved.
    bool moveMark(int delta);
    // The Enter target set directly (U3-1): chosen, a click on a source's line or header; not, focus on one of its rows.
    void markSource(size_t source, bool chosen = true);
    // The mark as it stands, and one put back (S49, core/simplaylist/SourceWalk.h).
    SearchSession::Mark mark() const;
    void putBackMark(SearchSession::Mark mark);
    // A line's button: the provider's open_settings.
    void openSettings(size_t source);

    size_t sourceCount() const;
    // What a source searches, for its line's tooltip (S46); "" for a provider other than Local.
    std::string sourceNote(size_t source) const;
    // Whether this session lists Local as Library and Elsewhere: search_split_local as open() read it.
    bool splitLocal() const;
    // toShow: SearchSession::line's, the marked line's "↵ to show" (S43).
    HostLine line(size_t source, bool toShow = false) const;
    // The results, line by line (SearchSession::Session::layout).
    std::vector<SearchSession::LayoutItem> layout() const;
    // A filled or stale item's row, copied; nothing for any other item, or a filled one whose search was replaced.
    std::optional<SearchSession::RowData> rowAt(const SearchSession::LayoutItem &item) const;
    // SearchSession's: whether the results have anything to show, and whether a focused item is still usable (U3-1).
    bool hasSomethingToShow() const;
    bool stillUsable(const SearchSession::LayoutItem &focused) const;

    // How many rows of a kind a source holds now (SearchSession's heldRows).
    size_t heldRows(size_t source, SearchSession::EntityKind kind) const;
    // A usable track or playable mix row's drag; nothing for a container, a stale or placeholder row, Show all, or a row
    // with no location.
    std::optional<HostDragTrack> dragTrack(const SearchSession::LayoutItem &item) const;

#if SIMPLAYLIST_PROBE
    // The provider (providerName's index) behind a source of this session.
    size_t probeProvider(size_t source) const;
#endif

    struct Impl;

private:
    explicit HostSession(std::shared_ptr<Impl> impl);
    std::shared_ptr<Impl> m_impl;
};

// on_quit, right after the shutdown gate closes: every session's tasks cancelled, then Local's (LocalSearch.h). Main.
void stopSearchForQuit();

#if SIMPLAYLIST_PROBE
// The probe's # search_idle line: whether the providers were enumerated, and how many. Main.
bool providersEnumerated();
size_t providerCount();

// The search_host trial's view (U1-4). Main throughout.
std::string providerName(size_t provider);
bool providerHidden(size_t provider);  // threw: hidden for the process
size_t providerThrowLogs(size_t provider);  // its "threw" console lines

// Every search the host starts while recording is on, one record each, with the provider's calls on it.
struct HostProbeTask {
    size_t provider = 0;
    size_t source = 0;        // the session's source it searched for (two sources may share a provider)
    uint64_t startNs = 0;     // the host called search() (CLOCK_UPTIME_RAW, as the probe's nowNs)
    uint64_t trackPageNs = 0; // the first on_page of the track kind; 0 none
    uint64_t cancelNs = 0;    // the host called cancel(); 0 never
    uint64_t doneNs = 0;      // the first on_done; 0 none
    uint32_t doneStatus = 0;  // its jl_source_status
    uint32_t dones = 0;       // on_done calls
    uint32_t pages = 0;       // on_page calls
    uint32_t pagesAfterCancel = 0;  // on_page calls after the host's cancel()
    uint32_t pagesChanged = 0;      // the session took and changed something (SearchSession::page)
    uint32_t pagesChangedAfterCancel = 0;  // never, if the host drops a cancelled task's deliveries
    uint32_t rows = 0;        // rows offered, all kinds
    // Each kind's last page's total, by jl_entity_kind; UINT32_MAX (jl_total_unknown) unknown or no page of the kind.
    uint32_t totals[SearchSession::kKindCount] = {UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX, UINT32_MAX};
    bool doneTaken = false;   // the session took the on_done
};
void hostProbeRecord(bool on);  // on clears what was recorded
const std::vector<HostProbeTask> &hostProbeTasks();
// A provider's recorded calls checked by shared/jl_source_contract.h (kinds as declared, the host's limit): each broken
// rule's name and count, in the header's rule order.
std::vector<std::pair<std::string, size_t>> hostProbeViolations(size_t provider);

// A provider as the host has read it (U3-2): its kinds and capabilities from when it listed the providers, its debounce
// from the last query (0 before one). single is its natural context for a track, asked now as the host asks it at each verb.
struct HostProbeProvider {
    uint32_t kinds = 0;
    bool enterOnly = false;
    bool resolve = false;
    bool single = false;
    uint32_t debounceMs = 0;
};
HostProbeProvider hostProbeProvider(size_t provider);
#endif

}  // namespace simplaylist::search
