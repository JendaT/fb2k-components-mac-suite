//
//  SearchHost.h
//  foo_simplaylist_mac
//
//  The host of the search sources (unified-search design 5.5, U1-3): searched as the jl_search element types, with
//  SearchSession.h deciding when, and what each source's line says. The services of shared/jl_source_api.h around the
//  sources, the router and Local's corpus are given to it (Integration/SourceHost.mm, on the Mac).
//
//  - Discovery: the providers are listed on main when the first session opens (components can't appear later), and
//    kept by GUID, in SearchSession::sourceBefore's order.
//  - Local split (U3-1 P6, H7; search_split_local, a test setting, off by default): read when a session opens. On, Local
//    is two sources, Library then Elsewhere (LocalScope.h), each searched and resolved in its scope through
//    SearchProvider's scope; off, one, All. The element opens a new session
//    when the value changes.
//  - Guarding: every provider call is in a catch (...), which on the Mac catches an Objective-C exception too. One that
//    throws hides that source for the process, logged once.
//  - One task per source: a keystroke cancels the running search; a delivery for any other generation is dropped.
//  - Rows (U3-1): a page's rows, at most 10 a kind, are copied into the session (SearchSession::RowData); their handles
//    stay here beside them, until the source's next text, and a stale row has none.
//  - Enter: the marked source's resolve of a query ref for the text, every handle it gives shown through
//    SearchRouter::show (no cap since W18b, D455). The next keystroke cancels it.
//  - Row verbs (U3-1 P4, SearchRowVerbs.h): a track row's rows played (SearchRouter::play), shown or queued by
//    their handles, or through resolve() as track refs when a row has none; a container row's tracks through resolve()
//    of {kind, id}, shown with the row's title as the label, or queued. One resolve at a time, Enter's or a verb's: the
//    next of either, or a keystroke that changes the text, cancels the running one.
//  - Drags (U3-1 P5): a usable track row's, or playable mix row's (S47), location, subsong, id and kind, its provider's
//    GUID, and its handle's file stats (dragTrack), for the element's drag item. A container, a stale row or Show all has
//    none.
//  - The last Show (S43): its key (SearchElementPolicy.h's ShowKey) and its hold (ShowHold.h). While the Browser
//    holds it, Return, Show all or a row's Show with the same key writes nothing (Held). A session that replaces this one
//    takes the hold over and not the key, which names this session's searches.
//  - A settle (S43, K2): Instant's Show while typing, of the marked source when it is Local's, by Return's key and hold.
//    It starts no search, gives way to everything asked for, and asks the element once more right before it writes. A
//    Return with the same key takes a running one over instead of starting again.
//  - A navigation (S43, K6): the album or artist of a track in any playlist, shown as a container row's Show is, by
//    Local's key for it, over all of Local whatever the split. SearchNavigation.h decides its steps: one more resolve
//    when the corpus was out of date and the track isn't in the result, the shell asked for the element's page when no
//    Browser panel is on screen, no write when the Browser holds the same tracks already. It is the session's one resolve,
//    so the next keystroke, Return or verb cancels it.
//  - A navigation to another source (S50): what a provider says is related to one of its own tracks, its radio, album or
//    artist (shared/jl_source_api_v2.h). The provider is asked for that interface once, at the first track asked about
//    (sourceOfTrack). Its answer is resolved as a container row is; the corpus, the second resolve and Held are Local's
//    alone, so a repeat asks the source and writes again. A link's whose resolve ends offline or timed out becomes Local's
//    navigation (S51); a failure once it isn't wanted any more is silent. The origin names the track, never the provider's id
//    (SourceRelations.h).
//  - Deadlines: SearchSession's for searches; a resolve's is its provider's resolve_deadline_ms (default 60 s).
//  - When the last session closes, Local's corpus goes. At quit every task is cancelled and no sink
//    does anything from then on.
//
//  Main thread throughout.
//

#pragma once

#include "BrowserHistory.h"
#include "FoundShow.h"
#include "LocalScope.h"
#include "SearchElementPolicy.h"
#include "SearchRowVerbs.h"
#include "SearchSession.h"
#include "ShowHold.h"
#include "SourceRelations.h"
#include "TagValues.h"
#include "VolumeLocality.h"
#include "common/Executor.h"
#include "common/Settings.h"
#include "common/SourceTypes.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

// --- What the host is given ---

// A track, held; the host never looks into it.
using TrackHandle = std::shared_ptr<metadb_handle>;

// Tracks a source resolved or rows hold. Good for the call they come with alone; kept() is a copy that stays.
class SearchTracks {
public:
    virtual ~SearchTracks() = default;
    virtual size_t count() const = 0;
    virtual const char *path(size_t i) const = 0;
    virtual uint32_t subsong(size_t i) const = 0;
    virtual bool is(size_t i, const TrackHandle &track) const = 0;
    virtual std::shared_ptr<const SearchTracks> kept() const = 0;
    // The tracks without the places that have none, and place moved up by those before it; null when every place has one,
    // with place as it was.
    virtual std::shared_ptr<const SearchTracks> withoutGaps(size_t &place) const = 0;
};

class SearchTask {
public:
    virtual ~SearchTask() = default;
    virtual void cancel() = 0;   // may throw
};

// A search's answers, by the rules of jl_search_sink. Whether the session took what came and changed something.
class SearchSink {
public:
    virtual ~SearchSink() = default;
    virtual bool page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) = 0;
    virtual bool done(jl_source_status status, const char *message) = 0;
};

// What Local alone says with the tracks of a resolve.
struct LocalResolved {
    const TrackSet *set = nullptr;   // the tracks', when they were hashed
    uint64_t corpus = 0;             // the one it read; 0 for none
};
class ResolveSink {
public:
    virtual ~ResolveSink() = default;
    virtual void resolved(jl_source_status status, const SearchTracks &tracks, const char *message, const LocalResolved &local) = 0;
};

// How Local resolves; another source has only the defaults.
struct ResolveHow {
    LocalScope scope = LocalScope::All;
    std::optional<TagValues::Ref> tag;   // a year's, genre's or BPM's tracks (S48): there are no refs then
    bool rebuilt = false;                // on a corpus that holds every change so far
};

// A source. Every call may throw.
class SearchProvider {
public:
    struct Facts {
        std::string name;
        std::string guid;   // braces, upper-case hex
        uint32_t caps = 0;
        uint32_t kinds = 0;
        uint32_t searchDeadline = 0;
        uint32_t resolveDeadline = 0;
    };
    virtual ~SearchProvider() = default;
    virtual void read(Facts &out) = 0;   // the name first, which a throw at the rest is said with
    virtual jl_source_state state(std::string &reason) = 0;
    virtual uint32_t debounceMs() = 0;
    virtual jl_context naturalContext(jl_entity_kind kind) = 0;
    virtual void openSettings() = 0;
    // source: the session's, for a record of the searches.
    virtual std::shared_ptr<SearchTask> search(const jl_search_query &query, LocalScope scope, size_t source,
                                               std::shared_ptr<SearchSink> sink) = 0;
    virtual std::shared_ptr<SearchTask> resolve(const jl_entity_ref *refs, size_t count, const ResolveHow &how,
                                                std::shared_ptr<ResolveSink> sink) = 0;
    // jl_source_provider_v2's; false for a source without it.
    virtual bool related(const std::string &location, uint32_t subsong, jl_relation relation, jl_entity_kind &kind, std::string &id) = 0;
};

// The router, as a Show or a verb needs it (jl_router; PlayRouterService.h on the Mac says what each does).
class SearchRouter {
public:
    virtual ~SearchRouter() = default;
    virtual bool browsingOn() = 0;
    virtual bool show(const SearchTracks &tracks, const FoundShow &show, const TrackSet *set, ShowBy by,
                      std::optional<ShowHold> &hold) = 0;
    virtual bool play(const SearchTracks &tracks, size_t start, const FoundShow &show, bool single) = 0;
    virtual bool queue(const SearchTracks &tracks) = 0;
    virtual bool holds(ShowHold &hold) = 0;
    virtual std::optional<ShowHold> browserHold() = 0;   // what the Browser holds of the Show in it, whoever showed that
    virtual std::optional<size_t> placeInBrowser(const SearchTracks &tracks, size_t i) = 0;   // of that track, as things are now
};

// What else the host reads and says.
class SearchSurroundings {
public:
    virtual ~SearchSurroundings() = default;
    virtual void providers(const std::function<void(std::shared_ptr<SearchProvider>)> &each) = 0;   // may throw midway
    virtual void say(const std::string &line) = 0;   // the console, after "[SimPlaylist] Search: "

    virtual TrackHandle keep(metadb_handle *track) = 0;                                 // null for null
    virtual TrackHandle trackAt(const std::string &location, uint32_t subsong) = 0;     // null where the host makes none
    virtual std::shared_ptr<const SearchTracks> tracksOf(const std::vector<TrackHandle> &tracks) = 0;
    virtual HostFileStats fileStats(const TrackHandle &track) = 0;                      // from memory

    // Local's (LocalSearch.h on the Mac).
    virtual std::string localGuid() = 0;
    virtual uint64_t localCorpus() = 0;
    virtual bool localStale() = 0;
    virtual std::string localSortPattern() = 0;
    virtual void releaseLocal() = 0;
    virtual void stopLocal() = 0;

    // One of the host's own turns of main; body runs in it.
    virtual void turn(const std::function<void()> &body) { body(); }
};

// --- What the element is given ---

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
// track in any playlist. The element gives the three functions; each is called on main.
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
class HostSession {
public:
    struct Impl;
    explicit HostSession(std::shared_ptr<Impl> impl);   // SearchHost::open's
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
    // A verb on a result item (U3-1 P4): what it would do now (SearchRowVerbs.h), Browsing's mode, the item's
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
    // Whether the Browser still holds this session's last Show, or the one it took over (S43; SearchRouter's
    // holds). False before one, and in mode 0.
    bool browserHoldsShow();
    // The hold of a session this one replaces, which has none from here on.
    void takeHold(HostSession &from);
    // The generation of the Show the hold is for, and of the one the Browser itself holds (SearchRouter's browserHold), by
    // which a Show of this session's that Back brought back is known (S52); 0 with none.
    uint64_t heldGeneration() const;
    uint64_t browserGeneration() const;
    // Back brought a Show of this session's back (S52): the hold is the Browser's own. Asked for again, the same Show is
    // written, as its key isn't known any more.
    void takeBrowserHold();
    // A running resolve that would write the Browser dropped, its done never called: a Return's, a row's Show, a settle's
    // or a navigation's. A Play or a Queue goes on.
    void dropShow();
    // To the next visible source, -1 or +1; whether it moved.
    bool moveMark(int delta);
    // The Enter target set directly (U3-1): chosen, a click on a source's line or header; not, focus on one of its rows.
    void markSource(size_t source, bool chosen = true);
    // The mark as it stands, and one put back (S49, SourceWalk.h).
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

    // Which of the host's providers (SearchHost::providers) a source of this session is; SIZE_MAX for no such source.
    size_t providerOf(size_t source) const;

private:
    std::shared_ptr<Impl> m_impl;
};

// The process's: outlives its sessions and everything it posted.
class SearchHost {
public:
    SearchHost(SearchSurroundings &surroundings, SearchRouter &router, Executor &executor, const Clock &clock, SettingsStore &settings);
    ~SearchHost();
    SearchHost(const SearchHost &) = delete;
    SearchHost &operator=(const SearchHost &) = delete;

    // A jl_search element's session. changed runs on main when a line may read differently on its own (a delivery, a
    // timer), never inside a call to this session: after its own calls the element reads the lines itself.
    std::shared_ptr<HostSession> open(std::function<void()> changed);

    // The first provider with an answer to one of asked, each asked once; nothing for a track of none, a library file. The
    // first call lists the providers. No I/O. Main, for a menu or a click, never for a row drawn or hovered over.
    std::optional<TrackSource> sourceOfTrack(const std::string &location, uint32_t subsong,
                                             const std::vector<SourceRelations::Relation> &asked);

    // on_quit, right after the shutdown gate closes: every session's tasks cancelled, then Local's. The
    // providers' services and the rows' tracks are let go of.
    void stopForQuit();

    // The providers as they were listed, in their order, and what has become of them.
    struct Provider {
        std::shared_ptr<SearchProvider> service;  // null after stopForQuit
        SearchProvider::Facts facts;
        bool broken = false;         // threw once: hidden for the process
        size_t throws = 0;
        uint32_t lastDebounce = 0;   // as last read; 0 before that
    };
    bool listed() const;
    const std::vector<Provider> &providers() const;
    // jl_context_single for a track, asked now.
    bool playsSingly(size_t provider);

private:
    friend class HostSession;
    struct State;
    const std::unique_ptr<State> m_state;
};

}  // namespace search
JL_COMPONENT_END
