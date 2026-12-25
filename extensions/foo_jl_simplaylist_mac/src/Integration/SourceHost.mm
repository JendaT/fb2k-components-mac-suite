//
//  SourceHost.mm
//  foo_simplaylist_mac
//
//  SimPlaylist's host for search sources (SourceHost.h). Provider calls are guarded with catch (...), which in this
//  64-bit Objective-C++ code also catches an Objective-C exception (DecorationCoordinator's pattern).
//

#include "SourceHost.h"

#include "../../../../shared/jl_source_api_v2.h"
#include "simplaylist/ConfigDefaults.h"
#include "../Core/ConfigHelper.h"
#include "simplaylist/LocalQuery.h"
#include "simplaylist/LocalScope.h"
#if SIMPLAYLIST_PROBE
#include "../Core/ProbeMainTime.h"
#endif
#include "simplaylist/SearchElementPolicy.h"
#include "simplaylist/SearchNavigation.h"
#include "simplaylist/SearchSession.h"
#include "simplaylist/ShowHold.h"
#include "../Core/CoreNames.h"
#include "LocalSearch.h"
#include "PlayRouterService.h"

#import <Foundation/Foundation.h>

#if SIMPLAYLIST_PROBE
#include "../../../../shared/jl_source_contract.h"

#include <pthread.h>
#endif

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <optional>
#include <utility>
#include <vector>

namespace simplaylist::search {

namespace {

constexpr int64_t kStatePollMs = 1000;  // a source not ready is asked again this often while text is typed

int64_t nowMs() { return (int64_t)(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000); }

std::string textOfGuid(const GUID &g) {
    char out[40];
    snprintf(out, sizeof out, "{%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X}", (unsigned)g.Data1,
             (unsigned)g.Data2, (unsigned)g.Data3, g.Data4[0], g.Data4[1], g.Data4[2], g.Data4[3], g.Data4[4],
             g.Data4[5], g.Data4[6], g.Data4[7]);
    return out;
}

void logHost(const std::string &what) { FB2K_console_formatter() << "[SimPlaylist] Search: " << what.c_str(); }

struct Provider {
    jl_source_provider::ptr service;
    std::string guid;  // textOfGuid
    std::string name;
    uint32_t caps = 0;
    uint32_t kinds = 0;
    uint32_t searchDeadline = 0;
    uint32_t resolveDeadline = 0;
    bool broken = false;  // threw once: hidden for the process
    std::optional<jl_source_provider_v2::ptr> related;  // S50: once asked for, null for one without it
#if SIMPLAYLIST_PROBE
    size_t throwLogs = 0;
    uint32_t probeDebounce = 0;  // as readStates last read it
#endif
};

struct Registry {
    bool enumerated = false;
    std::vector<Provider> providers;
    size_t sessions = 0;
    std::vector<std::weak_ptr<HostSession::Impl>> live;
    bool quitting = false;
};

Registry &registry() {
    static Registry *r = new Registry;  // main's, never destroyed
    return *r;
}

// A provider call. On a throw the provider is broken for the process, logged once, and false comes back.
template <typename F>
bool guarded(Provider &provider, const char *what, F &&call) {
    if (provider.broken) return false;
    try {
        call();
        return true;
    } catch (const std::exception &e) {
        logHost(provider.name + " " + what + " threw: " + e.what() + "; hidden until foobar2000 restarts");
    } catch (...) {
        logHost(provider.name + " " + what + " threw; hidden until foobar2000 restarts");
    }
#if SIMPLAYLIST_PROBE
    provider.throwLogs++;
#endif
    provider.broken = true;
    return false;
}

// Every jl_source_provider, once, in SearchSession::sourceBefore's order. Main.
void enumerateProviders() {
    Registry &r = registry();
    if (r.enumerated) return;
    r.enumerated = true;
    try {
        for (auto service : jl_source_provider::enumerate()) {
            Provider provider;
            provider.service = service;
            provider.name = "?";
            const bool ok = guarded(provider, "get_name", [&] {
                pfc::string8 name;
                service->get_name(name);
                provider.name = name.c_str();
                provider.guid = textOfGuid(service->get_guid());
                provider.caps = service->get_capabilities();
                provider.kinds = service->get_kinds() & ~jl_kind_bit(jl_kind_query);
                provider.searchDeadline = service->search_deadline_ms();
                provider.resolveDeadline = service->resolve_deadline_ms();
            });
            if (!ok || provider.name.empty() || provider.kinds == 0) continue;
            r.providers.push_back(std::move(provider));
        }
    } catch (...) {
        logHost("the search sources couldn't be listed");
    }
    const std::string local = localSourceGuidText();
    std::stable_sort(r.providers.begin(), r.providers.end(), [&local](const Provider &a, const Provider &b) {
        return SearchSession::sourceBefore(a.guid, a.name, b.guid, b.name, local);
    });
}

// SearchSession's enums mirror the header's, so a value passes by a cast.
using SearchSession::EntityKind;
using SearchSession::SourceState;
using SearchSession::Status;
static_assert((uint32_t)EntityKind::Track == jl_kind_track && (uint32_t)EntityKind::Album == jl_kind_album &&
              (uint32_t)EntityKind::Artist == jl_kind_artist && (uint32_t)EntityKind::Playlist == jl_kind_playlist &&
              (uint32_t)EntityKind::Mix == jl_kind_mix && (uint32_t)EntityKind::Query == jl_kind_query);
static_assert((uint32_t)Status::Ok == jl_source_ok && (uint32_t)Status::Cancelled == jl_source_cancelled &&
              (uint32_t)Status::Failed == jl_source_failed && (uint32_t)Status::QueryError == jl_source_query_error &&
              (uint32_t)Status::SignedOut == jl_source_signed_out && (uint32_t)Status::Offline == jl_source_offline &&
              (uint32_t)Status::RateLimited == jl_source_rate_limited &&
              (uint32_t)Status::Timeout == jl_source_timeout);
static_assert((uint32_t)SourceState::Ready == jl_state_ready &&
              (uint32_t)SourceState::SignedOut == jl_state_signed_out &&
              (uint32_t)SourceState::Offline == jl_state_offline &&
              (uint32_t)SourceState::NeedsSetup == jl_state_needs_setup &&
              (uint32_t)SourceState::Loading == jl_state_loading);
static_assert(SearchSession::kTotalUnknown == jl_total_unknown);
static_assert(SearchSession::kKindCount == (size_t)jl_kind_query + 1);
static_assert(SearchSession::kindBit(EntityKind::Mix) == jl_kind_bit(jl_kind_mix));
using SourceRelations::Relation;
static_assert((uint32_t)Relation::Radio == jl_relation_radio && (uint32_t)Relation::Album == jl_relation_album &&
              (uint32_t)Relation::Artist == jl_relation_artist);

// What a provider says is related to the track (S50), for its own resolve(); nothing for a track that isn't its own, a
// relation it doesn't have, a provider without the interface, and one that threw.
struct RelatedRef {
    jl_entity_kind kind = jl_kind_mix;
    std::string id;
};
std::optional<RelatedRef> relatedOf(Provider &p, const std::string &location, uint32_t subsong, Relation relation) {
    std::optional<RelatedRef> out;
    guarded(p, "related", [&] {
        if (!p.related) {
            p.related.emplace();
            p.service->service_query_t(*p.related);
        }
        if (p.related->is_empty()) return;
        jl_entity_kind kind = jl_kind_mix;
        pfc::string8 id;
        if ((*p.related)->related(location.c_str(), subsong, (jl_relation)relation, kind, id)) {
            out = RelatedRef{kind, id.c_str()};
        }
    });
    return out;
}

SearchSession::Status statusOf(jl_source_status status) {
    return status <= jl_source_timeout ? (SearchSession::Status)status : SearchSession::Status::Failed;
}

SearchSession::SourceState stateOf(jl_source_state state) {
    return state <= jl_state_loading ? (SearchSession::SourceState)state : SearchSession::SourceState::Ready;
}

// A view's fields the session keeps, copied (the view is borrowed for the call); the page's kind is the row's.
SearchSession::RowData rowDataOf(const jl_entity_view &view, jl_entity_kind kind) {
    const auto text = [](const char *value) { return std::string(value ? value : ""); };
    SearchSession::RowData row;
    row.kind = (SearchSession::EntityKind)kind;
    row.flags = view.flags;
    row.id = text(view.id);
    row.location = text(view.location);
    row.subsong = view.subsong;
    row.title = text(view.title);
    row.subtitle = text(view.subtitle);
    row.detail = text(view.detail);
    row.duration = std::isfinite(view.duration) && view.duration > 0 ? view.duration : 0;
    row.badge = text(view.badge);
    row.badgeNote = text(view.badge_note);
    return row;
}

#if SIMPLAYLIST_PROBE
// The search_host trial's record (U1-4): a HostProbeTask per search started while on, and each provider's calls as
// jl_source_contract.h's events. Ids only grow, so a sink of a cleared record finds none.
struct ProbeLog {
    bool on = false;
    uint32_t base = 0;    // ids up to this one were cleared
    uint32_t nextId = 0;
    uint32_t inside = 0;  // the task whose search() call is running
    std::vector<HostProbeTask> tasks;
    std::vector<std::vector<jl_source_contract::Event>> events;  // by provider
};

ProbeLog &probeLog() {
    static ProbeLog *log = new ProbeLog;  // main's, never destroyed
    return *log;
}

uint64_t probeNow() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

HostProbeTask *probeTaskOf(uint32_t id) {
    ProbeLog &log = probeLog();
    if (!log.on || id <= log.base || id - log.base > log.tasks.size()) return nullptr;
    return &log.tasks[id - log.base - 1];
}

void probeEvent(uint32_t id, jl_source_contract::EventType type, uint32_t kind = 0, uint32_t count = 0,
                uint32_t status = 0) {
    ProbeLog &log = probeLog();
    HostProbeTask *task = probeTaskOf(id);
    if (!task) return;
    if (log.events.size() <= task->provider) log.events.resize(task->provider + 1);
    jl_source_contract::Event event;
    event.type = type;
    event.task = id;
    event.kind = kind;
    event.count = count;
    event.status = status;
    event.onMain = pthread_main_np() != 0;
    event.insideCall = type != jl_source_contract::EventType::Start && log.inside == id;
    log.events[task->provider].push_back(event);
}

// A search about to start, for a session's source: its record and Start event; 0 while not recording.
uint32_t probeStart(size_t provider, size_t source) {
    ProbeLog &log = probeLog();
    if (!log.on) return 0;
    HostProbeTask task;
    task.provider = provider;
    task.source = source;
    task.startNs = probeNow();
    log.tasks.push_back(task);
    const uint32_t id = log.base + (uint32_t)log.tasks.size();
    log.nextId = id;
    probeEvent(id, jl_source_contract::EventType::Start);
    return id;
}

void probeCancel(uint32_t id) {
    HostProbeTask *task = probeTaskOf(id);
    if (!task) return;
    if (task->cancelNs == 0) task->cancelNs = probeNow();
    probeEvent(id, jl_source_contract::EventType::Cancel);
}
#endif

}  // namespace

struct HostSession::Impl : std::enable_shared_from_this<HostSession::Impl> {
    std::function<void()> changed;
    std::vector<size_t> providerOf;  // session source -> registry provider
    std::vector<LocalScope> scopes;  // session source -> its scope: All but for Local split (U3-1 P6)
    bool split = false;              // search_split_local as open() read it
    SearchSession::Session session;
    std::vector<jl_source_task::ptr> tasks;
    std::vector<jl_source_state> states;  // as last read
    std::vector<std::string> reasons;     // the providers' own words for them
    std::string text;  // normalized, as the sources get it
    std::string label;
    bool enterFlag = false;
    // Some source wasn't ready at the last read: its state is read again every kStatePollMs. rereadStates sets it too.
    bool notReady = false;
    std::optional<int64_t> timerAt;
    bool closed = false;
    // The Show: one resolve at a time, Enter's or a row verb's (U3-1 P4).
    jl_source_task::ptr showTask;
    uint64_t showGeneration = 0;
    std::function<void(ShowOutcome, std::string)> showDone;
    size_t showSource = 0;
    // A navigation under way (K6), held by its resolve's use and by the turn it waits for the shell's page.
    struct Navigation {
        HostNavigation ask;
        metadb_handle_ptr track;      // the one it comes from
        bool corpusStale = false;     // SearchNavigation::Facts'
        bool resolvedAgain = false;
        bool pageAsked = false;
        std::string message;          // what another source said with its tracks (S50)
        std::optional<size_t> place;  // the track's, in the Browser, once the navigation landed

        void findTrack() {
            try {
                track = metadb::get()->handle_create(make_playable_location(ask.location.c_str(), ask.subsong));
            } catch (...) {  // a location no handle is made for: it is found by its path, or not at all
            }
        }
    };
    // What a Show's or verb's tracks are for, resolved or held.
    struct ResolveUse {
        enum class Then { Show, Play, Queue } then = Then::Show;
        FoundShow show;          // Show's and Play's origin
        size_t start = 0;        // Play: the start among the tracks
        bool single = false;     // Play: the track at start alone (the provider's natural context)
        // Play from track refs: the start is where the row's location and subsong come back, since a ref the provider
        // skips moves it; start serves when nothing was skipped.
        bool findStart = false;
        std::string startLocation;
        uint32_t startSubsong = 0;
        size_t refs = 0;         // track refs: how many went
        bool query = false;      // Enter's: a query ref, whose empty result is "No matches in <source>"
        ShowKey key;             // Show's (S43)
        std::function<bool()> mayWrite;  // a settle's (S43), asked right before its write; none for what was asked for
        std::optional<LocalScope> scope;  // in place of the source's own: a navigation's All (K6)
        std::shared_ptr<Navigation> navigation;  // K6's: the tracks go through navigationStep, not act
        std::string failText;    // a failure with no message of the provider's
    };
    ResolveUse showUse;
    // The last Show that reached the Browser (S43): its key, and what it left there. A key with no hold is nothing's.
    std::optional<ShowKey> shownKey;
    std::optional<simplaylist::ShowHold> hold;
    // Each source's rows' handles, beside the rows the session holds: by kind, in delivery order.
    struct Handles {
        uint64_t generation = 0;  // the search they came from; they go when the session's rows are another's
        std::array<std::vector<metadb_handle_ptr>, SearchSession::kKindCount> byKind;
    };
    std::vector<Handles> handles;

#if SIMPLAYLIST_PROBE
    std::vector<uint32_t> probeTask;  // each source's running search's record (ProbeLog), 0 for none
#endif

    Impl(std::function<void()> c, std::vector<size_t> providers, std::vector<LocalScope> scoped,
         std::vector<SearchSession::Source> sources, bool splitLocal)
        : changed(std::move(c)), providerOf(std::move(providers)), scopes(std::move(scoped)), split(splitLocal),
          session(std::move(sources)), tasks(providerOf.size()), states(providerOf.size(), jl_state_ready),
          reasons(providerOf.size()), handles(providerOf.size()) {
#if SIMPLAYLIST_PROBE
        probeTask.assign(providerOf.size(), 0);
#endif
    }

    Provider &provider(size_t source) { return registry().providers[providerOf[source]]; }

    void notifyChanged() {
        if (closed || registry().quitting || !changed) return;
        changed();
    }

    void cancelTask(size_t source) {
        jl_source_task::ptr task = std::move(tasks[source]);
        tasks[source].release();
#if SIMPLAYLIST_PROBE
        if (task.is_valid()) probeCancel(probeTask[source]);
        probeTask[source] = 0;
#endif
        if (task.is_valid()) guarded(provider(source), "cancel", [&] { task->cancel(); });
    }

    // A page's rows into the session, no more than it has room for, and their handles kept beside them. True when
    // what the source has changed.
    bool takePage(size_t source, uint64_t generation, jl_entity_kind kind, const jl_entity_view *items, size_t count,
                  uint32_t total) {
        const auto k = (SearchSession::EntityKind)kind;
        const size_t room = items ? std::min<size_t>(count, session.room(source, generation, k)) : 0;
        std::vector<SearchSession::RowData> rows;
        rows.reserve(room);
        for (size_t i = 0; i < room; i++) rows.push_back(rowDataOf(items[i], kind));
        const size_t before = session.heldRows(source, k).size();
        if (!session.page(source, generation, k, rows.data(), rows.size(), total)) return false;
        Handles &held = handles[source];
        if (held.generation != generation) {
            held = Handles{};
            held.generation = generation;
        }
        const size_t taken = session.heldRows(source, k).size() - before;
        if ((size_t)kind < SearchSession::kKindCount) {
            for (size_t i = 0; i < taken; i++) held.byKind[kind].push_back(metadb_handle_ptr(items[i].handle));
        }
        return true;
    }

    // Handles whose rows the session no longer holds: a new text, or a source turned ready, searches again.
    void dropOldHandles() {
        for (size_t i = 0; i < handles.size(); i++) {
            if (handles[i].generation != 0 && handles[i].generation != session.rowsGeneration(i)) handles[i] = Handles{};
        }
    }

    // A held row's handle: null for none, or for a row that has none (not a local track).
    metadb_handle_ptr handleOf(size_t source, SearchSession::SlotRef ref) const {
        if (source >= handles.size() || handles[source].generation != session.rowsGeneration(source) ||
            (size_t)ref.kind >= SearchSession::kKindCount) {
            return metadb_handle_ptr();
        }
        const std::vector<metadb_handle_ptr> &byKind = handles[source].byKind[(size_t)ref.kind];
        return ref.index < byKind.size() ? byKind[ref.index] : metadb_handle_ptr();
    }

    // Whether every held row of the kind has a handle (Local's do): a verb then needs no resolve.
    bool allHandles(size_t source, SearchSession::EntityKind kind) const {
        const size_t rows = session.heldRows(source, kind).size();
        if (rows == 0) return false;
        for (uint32_t i = 0; i < rows; i++) {
            if (!handleOf(source, SearchSession::SlotRef{kind, i}).is_valid()) return false;
        }
        return true;
    }

    // A verb on a result item, as things are now (core/simplaylist/SearchRowVerbs.h). The provider's natural context is read for a
    // row's kind; one that throws is hidden and the verb does nothing.
    SearchRowVerbs::Plan planFor(const SearchSession::LayoutItem &item, SearchRowVerbs::Verb verb) {
        using namespace SearchRowVerbs;
        if (closed || registry().quitting || item.source >= providerOf.size()) return Plan{};
        const bool on = simplaylist::browsingOn();
        const bool usable = session.stillUsable(item);
        if (item.type == SearchSession::ItemType::ShowAll) {
            return rowVerbPlan(Target::ShowAll, SearchSession::EntityKind::Query, 0, verb, Context::List, on, usable,
                               false);
        }
        const SearchSession::RowData *row = item.type == SearchSession::ItemType::Row ? session.rowOf(item) : nullptr;
        if (!row) return Plan{};
        const bool playable = !row->location.empty();
        Provider &p = provider(item.source);
        jl_context context = jl_context_list;
        if (!guarded(p, "natural_context", [&] { context = p.service->natural_context((jl_entity_kind)item.ref.kind); })) {
            hideBroken(item.source);
            return Plan{};
        }
        return rowVerbPlan(Target::Row, item.ref.kind, item.ref.index, verb,
                           context == jl_context_single ? Context::Single : Context::List, on, usable,
                           allHandles(item.source, item.ref.kind), playable);
    }

    // A Show's key (S43) but for what it shows: the source, its scope, the engine as stored now, the search, and for a
    // resolve of Local's its corpus as it is now and its sort pattern. Held rows are the search's own.
    ShowKey showKey(ShowKey::What what, size_t source, uint64_t generation) const {
        ShowKey key;
        key.what = what;
        key.source = source;
        key.scope = (int)scopes[source];
        key.engine = (int)simplaylist_config::getConfigInt(simplaylist_config::kSearchEngine,
                                                           simplaylist_config::kDefaultSearchEngine);
        key.generation = generation;
        if (what != ShowKey::What::Rows && isLocal(source)) {
            key.corpus = localCorpusId();
            key.sort = localSortPattern();
        }
        return key;
    }

    bool holdsLastShow() { return hold && simplaylist::browserHoldsShow(*hold); }

    // The tracks a Show or verb resolved or held, acted on through the router service: the outcome and its text. message
    // is the provider's (what it skipped), passed on with a success; set the tracks', when the resolve hashed them.
    std::pair<ShowOutcome, std::string> act(size_t source, const ResolveUse &use, metadb_handle_list_cref tracks,
                                            std::string message, const simplaylist::TrackSet *set) {
        const auto failed = [&] {
            return std::make_pair(ShowOutcome::Failed, message.empty() ? use.failText : std::move(message));
        };
        if (tracks.get_count() == 0) {
            if (use.query) return {ShowOutcome::NoMatches, session.noMatchesText(source)};
            return failed();
        }
        switch (use.then) {
            case ResolveUse::Then::Show:
                if (!simplaylist::showFound(tracks, use.show, set, hold)) return {ShowOutcome::Refused, std::string()};
                // A Show that left tracks out leaves no key, so asking again tries them again.
                shownKey = message.empty() ? std::optional<ShowKey>(use.key) : std::nullopt;
                return {ShowOutcome::Shown, std::move(message)};
            case ResolveUse::Then::Play: {
                size_t start = use.start;
                if (use.findStart) {
                    start = SIZE_MAX;
                    for (size_t i = 0; i < tracks.get_count(); i++) {
                        const playable_location &location = tracks[i]->get_location();
                        if (location.get_subsong() == use.startSubsong &&
                            use.startLocation == (location.get_path() ? location.get_path() : "")) {
                            start = i;
                            break;
                        }
                    }
                    if (start == SIZE_MAX && tracks.get_count() == use.refs) start = use.start;
                    if (start == SIZE_MAX) return failed();
                }
                if (!simplaylist::playFound(tracks, start, use.show, use.single)) {
                    return {ShowOutcome::Refused, std::string("Now Playing couldn't take the tracks")};
                }
                return {ShowOutcome::Played, std::move(message)};
            }
            case ResolveUse::Then::Queue:
                if (!simplaylist::queueFound(tracks)) return {ShowOutcome::Refused, std::string("The tracks couldn't be queued")};
                return {ShowOutcome::Queued, std::move(message)};
        }
        return failed();
    }

    void hideBroken(size_t source) {
        session.hide(source);
        handles[source] = Handles{};
        tasks[source].release();
#if SIMPLAYLIST_PROBE
        probeTask[source] = 0;
#endif
    }

    // Whether the running resolve is a settle's.
    bool settling() const { return showDone && showUse.mayWrite; }

    bool navigating() const { return showDone && showUse.navigation; }
    // The navigation's next step (core/simplaylist/SearchNavigation.h) with these tracks, and done: at the resolve's answer, and again
    // a turn after the shell was asked for the page. set: the tracks'.
    void navigationStep(metadb_handle_list_cref tracks, const std::optional<simplaylist::TrackSet> &set);
    void resolveAgain();
    // A navigation to a source other than Local (S50), its states just read; providerOf.size() for one not listed.
    void navigateToProvider(size_t source, const std::shared_ptr<Navigation> &nav,
                            std::function<void(ShowOutcome, std::string)> landed);
    void navigateToLocal(const std::shared_ptr<Navigation> &nav, std::function<void(ShowOutcome, std::string)> landed);
    // The running resolve ended with no answer: the Show fails with the text. A navigation to another source that isn't wanted
    // any more ends in silence instead, and a link's goes on to Local when that source was out of reach (S51).
    void resolveFailed(SearchSession::Status status, std::string text);
    // Local's source: the one, or Library, the first of the split's two; providerOf.size() for none.
    size_t localSource() const {
        size_t source = 0;
        while (source < providerOf.size() && !isLocal(source)) source++;
        return source;
    }

    bool isLocal(size_t source) const {
        return registry().providers[providerOf[source]].guid == localSourceGuidText();
    }

    // The marked source's track total as a settle reads it.
    InstantHits hitsOf(size_t source) const {
        const SearchSession::TrackTotal total = session.trackTotal(source);
        return instantHits(total.pending, total.exact);
    }

    // A source's full result for the text, shown: Return's, or with mayWrite a settle's. Held when the Browser holds the
    // same key's Show.
    void showResults(size_t target, ShowKey key, std::function<bool()> mayWrite,
                     std::function<void(ShowOutcome, std::string)> done);

    void cancelShow() {
        showGeneration++;
        showDone = nullptr;
        jl_source_task::ptr task = std::move(showTask);
        showTask.release();
        if (task.is_valid()) guarded(provider(showSource), "cancel", [&] { task->cancel(); });
    }

    // A Show's outcome without a resolve, one hop later as the header says: dropped if the session closed meanwhile.
    void showLater(std::function<void(ShowOutcome, std::string)> done, ShowOutcome outcome, std::string text) {
        std::weak_ptr<Impl> weak = weak_from_this();
        auto call = std::make_shared<std::function<void()>>([done = std::move(done), outcome, text = std::move(text)] {
            if (done) done(outcome, text);
        });
        dispatch_async(dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
            simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kHost);  // U3-2 P1
#endif
            std::shared_ptr<Impl> live = weak.lock();
            if (!live || live->closed || registry().quitting) return;
            (*call)();
        });
    }

    void finishShow(ShowOutcome outcome, std::string text) {
        auto done = std::move(showDone);
        showDone = nullptr;
        showTask.release();
        showGeneration++;
        if (done) done(outcome, std::move(text));
    }

    // Each source's state and debounce, as "read before each query" asks; notReady says whether any isn't ready.
    void readStates(int64_t now) {
        bool waiting = false;
        for (size_t i = 0; i < providerOf.size(); i++) {
            Provider &p = provider(i);
            if (p.broken) {
                hideBroken(i);
                continue;
            }
            jl_source_state state = jl_state_ready;
            uint32_t debounce = 0;
            pfc::string8 reason;
            if (!guarded(p, "get_state", [&] {
                    state = p.service->get_state(reason);
                    debounce = p.service->debounce_ms();
                })) {
                hideBroken(i);
                continue;
            }
            session.setDebounce(i, debounce);
#if SIMPLAYLIST_PROBE
            p.probeDebounce = debounce;
#endif
            session.setState(now, i, stateOf(state), reason.c_str());
            states[i] = state;
            reasons[i] = reason.c_str();
            if (state != jl_state_ready) waiting = true;
        }
        notReady = waiting;
        dropOldHandles();
    }

    // Starts what is due, cancels what expired, and sets the timer for the next of either.
    void pump() {
        if (closed || registry().quitting) return;
        const int64_t now = nowMs();
        for (size_t source : session.expire(now)) cancelTask(source);
        for (const SearchSession::Start &start : session.due(now)) startSearch(start);
        std::optional<int64_t> wake = session.nextWake(now);
        if (!text.empty() && notReady && (!wake || *wake > now + kStatePollMs)) wake = now + kStatePollMs;
        if (wake) setTimer(*wake);
    }

    void setTimer(int64_t at) {
        if (timerAt && *timerAt <= at) return;
        timerAt = at;
        std::weak_ptr<Impl> weak = weak_from_this();
        const int64_t delay = std::max<int64_t>(0, at - nowMs());
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
            simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kHost);  // U3-2 P1
#endif
            std::shared_ptr<Impl> impl = weak.lock();
            if (!impl || impl->closed || registry().quitting) return;
            if (impl->timerAt && *impl->timerAt == at) impl->timerAt.reset();
            impl->onTimer();
        });
    }

    // A timer: states read again while some source isn't ready, then what is due. Lines may read differently on their
    // own ("still searching…"), so the element hears of it.
    void onTimer() {
        if (!text.empty() && notReady) readStates(nowMs());
        pump();
        notifyChanged();
    }

    // Every state read again at the main queue's next chance, though all were ready when last read: a search said its
    // source is signed out (S47). A source that says so too is then polled, and searched again once it is ready; one that
    // still reads ready was ready before, so nothing starts and nothing is polled. Not at once: the provider is inside its
    // on_done.
    void rereadStates() {
        notReady = true;  // for onTimer; readStates settles it
        setTimer(nowMs());
    }

    void startSearch(const SearchSession::Start &start);
    // A resolve for a Show or verb: the running one cancelled, then the provider's resolve(refs) (the refs borrowed for
    // the call), its deadline armed: resolve_deadline_ms, past it the task is cancelled and done gets Failed, "<name>
    // isn't answering". done gets the outcome on main, a hop later at the soonest.
    void startResolve(size_t source, const jl_entity_ref *refs, size_t count, ResolveUse use,
                      std::function<void(ShowOutcome, std::string)> done);
};

namespace {

class HostSearchSink : public jl_search_sink {
public:
    HostSearchSink(std::weak_ptr<HostSession::Impl> impl, size_t source, uint64_t generation)
        : m_impl(std::move(impl)), m_source(source), m_generation(generation) {}

    void on_page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) override {
#if SIMPLAYLIST_PROBE
        const uint32_t rows = (uint32_t)std::min<size_t>(count, UINT32_MAX);
        HostProbeTask *record = probeTaskOf(m_probeTask);
        if (record) {
            record->pages++;
            if (record->cancelNs != 0) record->pagesAfterCancel++;
            record->rows += rows;
            if ((size_t)kind < SearchSession::kKindCount) record->totals[kind] = total;
            if (kind == jl_kind_track && record->trackPageNs == 0) record->trackPageNs = probeNow();
        }
        probeEvent(m_probeTask, jl_source_contract::EventType::Page, (uint32_t)kind, rows);
#endif
        if (registry().quitting) return;
        std::shared_ptr<HostSession::Impl> impl = m_impl.lock();
        if (!impl || impl->closed) return;
        if (impl->takePage(m_source, m_generation, kind, items, count, total)) {
#if SIMPLAYLIST_PROBE
            if (record) {
                record->pagesChanged++;
                if (record->cancelNs != 0) record->pagesChangedAfterCancel++;
            }
#endif
            impl->notifyChanged();
        }
    }

    void on_done(jl_source_status status, const char *message) override {
#if SIMPLAYLIST_PROBE
        HostProbeTask *record = probeTaskOf(m_probeTask);
        if (record) {
            if (record->dones++ == 0) {
                record->doneNs = probeNow();
                record->doneStatus = (uint32_t)status;
            }
        }
        probeEvent(m_probeTask, jl_source_contract::EventType::Done, 0, 0, (uint32_t)status);
#endif
        if (registry().quitting) return;
        std::shared_ptr<HostSession::Impl> impl = m_impl.lock();
        if (!impl || impl->closed) return;
        if (!impl->session.done(m_source, m_generation, statusOf(status), message ? message : "")) return;
        impl->tasks[m_source].release();
#if SIMPLAYLIST_PROBE
        if (record) record->doneTaken = true;
        if (impl->probeTask[m_source] == m_probeTask) impl->probeTask[m_source] = 0;
#endif
        if (status == jl_source_signed_out) impl->rereadStates();
        impl->notifyChanged();
    }

#if SIMPLAYLIST_PROBE
    uint32_t m_probeTask = 0;  // its ProbeLog record, 0 for none
#endif

private:
    std::weak_ptr<HostSession::Impl> m_impl;
    size_t m_source;
    uint64_t m_generation;
};

class HostResolveNotify : public jl_resolve_notify {
public:
    HostResolveNotify(std::weak_ptr<HostSession::Impl> impl, uint64_t generation)
        : m_impl(std::move(impl)), m_generation(generation) {}

    void on_resolved(jl_source_status status, metadb_handle_list_cref tracks, const char *message) override {
        if (registry().quitting) return;
        std::shared_ptr<HostSession::Impl> impl = m_impl.lock();
        if (!impl || impl->closed || impl->showGeneration != m_generation || !impl->showDone) return;
        const std::string name = impl->provider(impl->showSource).name;
        std::string text = message && *message ? std::string(message) : std::string();
        if (status != jl_source_ok) {
            if (text.empty()) text = status == jl_source_timeout ? name + " isn't answering" : impl->showUse.failText;
            // The sign-in went after the search: the source's line says so, as after a search that ended this way.
            if (status == jl_source_signed_out) impl->rereadStates();
            impl->resolveFailed(statusOf(status), std::move(text));
            return;
        }
        // A settle whose moment passed, or that found more than its search counted, writes nothing (S43).
        if (impl->showUse.mayWrite && (tracks.get_count() > kInstantMaxHits || !impl->showUse.mayWrite())) {
            impl->finishShow(ShowOutcome::Nothing, std::string());
            return;
        }
        // The corpus the resolve read, not the one at the ask: the first Return may come before there is one.
        if (const uint64_t corpus = localResolvedCorpus()) impl->showUse.key.corpus = corpus;
        if (impl->showUse.navigation) {
            if (!impl->showUse.navigation->ask.provider.empty()) impl->showUse.navigation->message = std::move(text);
            const simplaylist::TrackSet *set = localResolvedSet();
            impl->navigationStep(tracks, set ? std::optional<simplaylist::TrackSet>(*set) : std::nullopt);
            return;
        }
        // Every hit (W18b, D455): the 50k cap went once a 200k Show met its 16 ms target.
        auto [outcome, said] = impl->act(impl->showSource, impl->showUse, tracks, std::move(text), localResolvedSet());
        impl->finishShow(outcome, std::move(said));
    }

private:
    std::weak_ptr<HostSession::Impl> m_impl;
    uint64_t m_generation;
};

}  // namespace

void HostSession::Impl::startSearch(const SearchSession::Start &start) {
    Provider &p = provider(start.source);
    jl_search_query query;
    query.text = text.c_str();
    query.kinds = p.kinds;
    query.limit = SearchSession::kRowsPerKind;
    query.flags = enterFlag ? jl_query_enter : 0u;
    auto made = fb2k::service_new<HostSearchSink>(weak_from_this(), start.source, start.generation);
#if SIMPLAYLIST_PROBE
    const uint32_t record = probeStart(providerOf[start.source], start.source);
    made->m_probeTask = record;
    probeLog().inside = record;
#endif
    jl_search_sink::ptr sink = made;
    jl_source_task::ptr task;
    const LocalScope scope = scopes[start.source];
    const bool ok = guarded(p, "search", [&] {
        task = scope == LocalScope::All ? p.service->search(query, sink) : localSearch(query, sink, scope);
    });
#if SIMPLAYLIST_PROBE
    probeLog().inside = 0;
#endif
    if (!ok) {
        hideBroken(start.source);
        return;
    }
    tasks[start.source] = task;
#if SIMPLAYLIST_PROBE
    probeTask[start.source] = task.is_valid() ? record : 0;
#endif
}

bool TrackSource::answers(Relation relation) const { return std::find(has.begin(), has.end(), relation) != has.end(); }

std::optional<TrackSource> sourceOfTrack(const std::string &location, uint32_t subsong, const std::vector<Relation> &asked) {
    if (registry().quitting) return std::nullopt;
    enumerateProviders();
    for (Provider &p : registry().providers) {
        if (p.broken || (p.caps & jl_cap_resolve) == 0) continue;
        TrackSource found;
        for (Relation relation : asked) {
            if (relatedOf(p, location, subsong, relation)) found.has.push_back(relation);
        }
        if (found.has.empty()) continue;
        jl_source_state state = jl_state_ready;
        if (!guarded(p, "get_state", [&] {
                pfc::string8 reason;
                state = p.service->get_state(reason);
            })) {
            continue;
        }
        found.provider = p.guid;
        found.name = p.name;
        found.state = stateOf(state);
        return found;
    }
    return std::nullopt;
}

std::shared_ptr<HostSession> HostSession::open(std::function<void()> changed) {
    Registry &r = registry();
    enumerateProviders();
    // Local as one source, or as Library and Elsewhere (U3-1 P6, H7): read once, here; the element opens a new session
    // when the value changes.
    const bool split = simplaylist_config::getConfigBool(simplaylist_config::kSearchSplitLocal,
                                                         simplaylist_config::kDefaultSearchSplitLocal != 0);
    std::vector<size_t> providers;
    std::vector<LocalScope> scopes;
    std::vector<SearchSession::Source> sources;
    for (size_t i = 0; i < r.providers.size(); i++) {
        const Provider &p = r.providers[i];
        if (p.broken) continue;
        const bool local = p.guid == localSourceGuidText();
        for (LocalScope scope : local ? localScopes(split) : std::vector<LocalScope>{LocalScope::All}) {
            SearchSession::Source source;
            source.name = localScopeName(scope, p.name);
            source.enterOnly = (p.caps & jl_cap_enter_only) != 0;
            source.takesSyntax = (p.caps & jl_cap_query_syntax) != 0;
            source.hasSettings = (p.caps & jl_cap_settings) != 0;
            source.searchDeadlineMs = p.searchDeadline;
            source.kinds = p.kinds;  // jl_kind_bit()s, as SearchSession::kindBit()s
            // Syntax always runs on Local's core: under the own engine too it waits the core's debounce (S36).
            // Local's albums and artists are grouped from its first hits: an unknown total there means more (D24).
            if (local) {
                source.syntaxDebounceMs = kLocalCoreDebounceMs;
                source.unknownIsPartial = true;
            }
            providers.push_back(i);
            scopes.push_back(scope);
            sources.push_back(std::move(source));
        }
    }
    auto impl = std::make_shared<Impl>(std::move(changed), std::move(providers), std::move(scopes), std::move(sources),
                                       split);
    r.sessions++;
    r.live.push_back(impl);
    return std::shared_ptr<HostSession>(new HostSession(impl));
}

HostSession::HostSession(std::shared_ptr<Impl> impl) : m_impl(std::move(impl)) {}

HostSession::~HostSession() {
    Impl &impl = *m_impl;
    if (!impl.closed && !registry().quitting) {
        impl.cancelShow();
        for (size_t i = 0; i < impl.tasks.size(); i++) impl.cancelTask(i);
    }
    impl.closed = true;
    Registry &r = registry();
    r.live.erase(std::remove_if(r.live.begin(), r.live.end(),
                                [this](const std::weak_ptr<Impl> &w) {
                                    const std::shared_ptr<Impl> held = w.lock();
                                    return !held || held == m_impl;
                                }),
                 r.live.end());
    if (r.sessions > 0 && --r.sessions == 0 && !r.quitting) releaseLocalCorpus();
}

void HostSession::setText(const std::string &typed) {
    Impl &impl = *m_impl;
    if (impl.closed || registry().quitting) return;
    const int64_t now = nowMs();
    std::string text = LocalQuery::normalize(typed);
    const LocalQuery::Parsed parsed = LocalQuery::parse(text);
    if (text != impl.text) impl.cancelShow();
    impl.label = LocalQuery::searchLabel(typed);
    impl.text = text;
    if (!text.empty()) {
        impl.readStates(now);
    } else {
        impl.notReady = false;
    }
    for (size_t source : impl.session.typed(now, std::move(text), LocalQuery::localOnly(parsed),
                                             LocalQuery::needsCore(parsed))) {
        impl.cancelTask(source);
    }
    impl.dropOldHandles();
    impl.pump();
}

void HostSession::Impl::startResolve(size_t source, const jl_entity_ref *refs, size_t count, ResolveUse use,
                                     std::function<void(ShowOutcome, std::string)> done) {
    Provider &p = provider(source);
    cancelShow();
    showSource = source;
    showDone = std::move(done);
    showUse = std::move(use);
    const uint64_t generation = showGeneration;
    jl_resolve_notify::ptr notify = fb2k::service_new<HostResolveNotify>(weak_from_this(), generation);
    jl_source_task::ptr task;
    const LocalScope scope = showUse.scope.value_or(scopes[source]);
    const std::optional<TagValues::Ref> tag = showUse.navigation ? showUse.navigation->ask.tag : std::nullopt;
    if (!guarded(p, "resolve", [&] {
            if (tag) {
                task = localResolveTag(*tag, notify, scope, false);  // S48: no ref says it
                return;
            }
            task = scope == LocalScope::All ? p.service->resolve(refs, count, notify)
                                            : localResolve(refs, count, notify, scope);
        })) {
        hideBroken(source);
        auto finish = std::move(showDone);
        showDone = nullptr;
        showGeneration++;
        showLater(std::move(finish), ShowOutcome::Failed, showUse.failText);
        return;
    }
    showTask = task;
    // The resolve's deadline: past it the task is cancelled and the Show fails.
    std::weak_ptr<Impl> weak = weak_from_this();
    const int64_t deadline = SearchSession::resolveDeadlineMs(p.resolveDeadline);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, deadline * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
        simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kHost);  // U3-2 P1
#endif
        std::shared_ptr<Impl> live = weak.lock();
        if (!live || live->closed || registry().quitting) return;
        if (live->showGeneration != generation || !live->showDone) return;
        if (live->showUse.navigation && live->showUse.navigation->pageAsked) return;  // resolved: it lands next turn
        const std::string name = live->provider(live->showSource).name;
        jl_source_task::ptr running = std::move(live->showTask);
        live->showTask.release();
        if (running.is_valid()) guarded(live->provider(live->showSource), "cancel", [&] { running->cancel(); });
        live->resolveFailed(SearchSession::Status::Timeout, name + " isn't answering");
    });
}

void HostSession::returnPressed(std::function<void(ShowOutcome, std::string)> done) {
    Impl &impl = *m_impl;
    if (impl.closed || registry().quitting) return;
    // One resolve at a time: a running Show's or verb's gives way (U3-1 P4). A settle's may be this Return's own.
    if (!impl.settling()) impl.cancelShow();
    const int64_t now = nowMs();
    const std::optional<size_t> target = impl.session.returnPressed(now);
    impl.enterFlag = true;
    impl.pump();
    impl.enterFlag = false;
    if (!target) {
        impl.cancelShow();
        impl.showLater(std::move(done), ShowOutcome::Nothing, std::string());
        return;
    }
    ShowKey key = impl.showKey(ShowKey::What::Results, *target, impl.session.searchGeneration(*target));
    key.text = impl.text;
    if (impl.settling()) {
        if (sameShow(impl.showUse.key, key)) {
            // The settle running is this Show: it is Return's from here on, so nothing drops its write (S43).
            impl.showUse.mayWrite = nullptr;
            impl.showDone = std::move(done);
            return;
        }
        impl.cancelShow();
    }
    impl.showResults(*target, std::move(key), nullptr, std::move(done));
}

void HostSession::Impl::showResults(size_t target, ShowKey key, std::function<bool()> mayWrite,
                                    std::function<void(ShowOutcome, std::string)> done) {
    if (sameShow(shownKey, key) && holdsLastShow()) {
        showLater(std::move(done), ShowOutcome::Held, std::string());
        return;
    }
    if (session.knownEmpty(target)) {
        showLater(std::move(done), ShowOutcome::NoMatches, session.noMatchesText(target));
        return;
    }
    Provider &p = provider(target);
    // A source that can't resolve, or isn't ready (its line says why: Local's library still loading), shows nothing.
    if ((p.caps & jl_cap_resolve) == 0 || p.broken || states[target] != jl_state_ready) {
        showLater(std::move(done), ShowOutcome::Nothing, std::string());
        return;
    }
    ResolveUse use;
    use.show.label = label;
    use.show.query = text;
    use.show.entity = p.guid;
    use.query = true;
    use.key = std::move(key);
    use.mayWrite = std::move(mayWrite);
    use.failText = p.name + " couldn't show its results";
    const std::string query = text;  // the ref's id, borrowed for the call
    jl_entity_ref ref;
    ref.kind = jl_kind_query;
    ref.id = query.c_str();
    ref.location = "";
    ref.subsong = 0;
    startResolve(target, &ref, 1, std::move(use), std::move(done));
}

void HostSession::settle(std::function<bool()> mayWrite, std::function<void(ShowOutcome, std::string)> done) {
    Impl &impl = *m_impl;
    if (impl.closed || registry().quitting) return;
    const std::optional<size_t> target = impl.session.marked();
    if (impl.showDone || !target || !impl.isLocal(*target) || impl.hitsOf(*target) != InstantHits::Under) {
        impl.showLater(std::move(done), ShowOutcome::Nothing, std::string());
        return;
    }
    ShowKey key = impl.showKey(ShowKey::What::Results, *target, impl.session.searchGeneration(*target));
    key.text = impl.text;
    impl.showResults(*target, std::move(key), std::move(mayWrite), std::move(done));
}

void HostSession::cancelSettle() {
    if (m_impl->settling()) m_impl->cancelShow();
}

std::optional<size_t> HostSession::markedSource() const { return m_impl->session.marked(); }

bool HostSession::localMarked() const {
    const std::optional<size_t> marked = m_impl->session.marked();
    return marked && m_impl->isLocal(*marked);
}

InstantHits HostSession::markedHits() const {
    const std::optional<size_t> marked = m_impl->session.marked();
    return marked ? m_impl->hitsOf(*marked) : InstantHits::Pending;
}

bool HostSession::markedReady() const {
    const std::optional<size_t> marked = m_impl->session.marked();
    return marked && m_impl->states[*marked] == jl_state_ready;
}

SearchRowVerbs::Plan HostSession::verbPlan(const SearchSession::LayoutItem &item, SearchRowVerbs::Verb verb) {
    return m_impl->planFor(item, verb);
}

void HostSession::rowVerb(const SearchSession::LayoutItem &item, SearchRowVerbs::Verb verb,
                          std::function<void(ShowOutcome, std::string)> done) {
    using namespace SearchRowVerbs;
    using Then = Impl::ResolveUse::Then;
    Impl &impl = *m_impl;
    if (impl.closed || registry().quitting) return;
    const Plan plan = impl.planFor(item, verb);
    switch (plan.action) {
        case Action::None:
            impl.showLater(std::move(done), ShowOutcome::Nothing, std::string());
            return;
        case Action::Prompt:
            impl.showLater(std::move(done), ShowOutcome::Refused, std::string());
            return;
        case Action::ShowAll:
            impl.session.markSource(item.source, false);
            returnPressed(std::move(done));
            return;
        default:
            break;
    }
    impl.cancelShow();  // one resolve at a time: the next verb, Return or keystroke cancels it
    const size_t source = item.source;
    Provider &p = impl.provider(source);
    const SearchSession::RowData row = *impl.session.rowOf(item);  // planFor found it
    const SearchSession::EntityKind kind = item.ref.kind;
    const std::string noun = SearchSession::kindNoun(kind, false);
    Impl::ResolveUse use;
    use.show.label = impl.label;
    use.show.query = impl.text;
    use.show.entity = p.guid;
    // The held rows the verb takes: the section's of the row's kind, or the row alone.
    std::vector<uint32_t> taken;
    switch (plan.action) {
        case Action::PlayList:
        case Action::ShowTracks: {
            const size_t held = impl.session.heldRows(source, kind).size();
            for (uint32_t i = 0; i < held; i++) taken.push_back(i);
            break;
        }
        default:
            taken.push_back(item.ref.index);
            break;
    }
    switch (plan.action) {
        case Action::PlayList:
        case Action::PlaySingle:
            use.then = Then::Play;
            use.single = plan.action == Action::PlaySingle;
            use.start = use.single ? 0 : plan.start;
            use.failText = p.name + " couldn't play this " + noun;
            break;
        case Action::ShowTracks:
            use.then = Then::Show;
            use.key = impl.showKey(ShowKey::What::Rows, source, impl.session.rowsGeneration(source));
            use.key.kind = (uint32_t)kind;
            use.key.count = taken.size();
            use.key.text = impl.text;
            use.failText = p.name + " couldn't show these tracks";
            break;
        case Action::ShowContainer:
            use.then = Then::Show;
            use.key = impl.showKey(ShowKey::What::Container, source, impl.session.rowsGeneration(source));
            use.key.kind = (uint32_t)kind;
            use.key.id = row.id;
            use.show.label = row.title;  // "Browser · A Love Supreme" (U3-1 P4, decided)
            use.show.containerKind = jl_kind_name((jl_entity_kind)kind);
            use.show.containerId = row.id;
            use.failText = p.name + " couldn't show this " + noun;
            break;
        case Action::Queue:
            use.then = Then::Queue;
            use.failText = p.name + " couldn't queue this " + noun;
            break;
        default:
            break;
    }
    if (use.then == Then::Show && sameShow(impl.shownKey, use.key) && impl.holdsLastShow()) {
        impl.showLater(std::move(done), ShowOutcome::Held, std::string());
        return;
    }
    if (plan.resolve == Resolve::None) {
        metadb_handle_list tracks;
        for (uint32_t i : taken) tracks.add_item(impl.handleOf(source, SearchSession::SlotRef{kind, i}));
        auto [outcome, text] = impl.act(source, use, tracks, std::string(), nullptr);
        impl.showLater(std::move(done), outcome, std::move(text));
        return;
    }
    if ((p.caps & jl_cap_resolve) == 0 || p.broken || impl.states[source] != jl_state_ready) {
        impl.showLater(std::move(done), ShowOutcome::Failed, use.failText);
        return;
    }
    // The refs' strings, held for the call.
    std::vector<SearchSession::RowData> rows;
    std::vector<jl_entity_ref> refs;
    if (plan.resolve == Resolve::Container) {
        rows.push_back(row);
        refs.push_back(jl_entity_ref{(jl_entity_kind)kind, rows[0].id.c_str(), "", 0});
    } else {
        const std::vector<SearchSession::RowData> &held = impl.session.heldRows(source, kind);
        for (uint32_t i : taken) {
            if (i < held.size()) rows.push_back(held[i]);
        }
        for (const SearchSession::RowData &r : rows) {
            refs.push_back(jl_entity_ref{(jl_entity_kind)kind, r.id.c_str(), r.location.c_str(), r.subsong});
        }
        use.refs = refs.size();
        if (use.then == Then::Play) {
            use.findStart = true;
            use.startLocation = row.location;
            use.startSubsong = row.subsong;
        }
    }
    impl.startResolve(source, refs.data(), refs.size(), std::move(use), std::move(done));
}

void HostSession::navigate(HostNavigation navigation,
                           std::function<void(ShowOutcome, std::optional<size_t>, std::string)> done) {
    Impl &impl = *m_impl;
    if (impl.closed || registry().quitting) return;
    impl.cancelShow();
    auto nav = std::make_shared<Impl::Navigation>();
    nav->ask = std::move(navigation);
    const bool other = !nav->ask.provider.empty();  // than Local (S50)
    // The words are another source's alone, and one that went on to Local has none any more.
    auto landed = [nav, done = std::move(done)](ShowOutcome outcome, std::string text) {
        if (done) done(outcome, nav->place, nav->ask.provider.empty() ? std::string() : std::move(text));
    };
    size_t source = other ? 0 : impl.localSource();
    while (other && source < impl.providerOf.size() && impl.provider(source).guid != nav->ask.provider) source++;
    // Its state may never have been read: a navigation can be what opens the session.
    if (source < impl.providerOf.size()) impl.readStates(nowMs());
    // The poll alone, not pump(): no search starts or ends in a navigation's pass.
    if (!impl.text.empty() && impl.notReady) impl.setTimer(nowMs() + kStatePollMs);
    if (other) {
        impl.navigateToProvider(source, nav, std::move(landed));
    } else {
        impl.navigateToLocal(nav, std::move(landed));
    }
}

void HostSession::Impl::navigateToLocal(const std::shared_ptr<Navigation> &nav,
                                        std::function<void(ShowOutcome, std::string)> landed) {
    const size_t source = localSource();
    if (source == providerOf.size() || (nav->ask.tag ? nav->ask.tag->key : nav->ask.key).empty() ||
        (provider(source).caps & jl_cap_resolve) == 0 ||
        provider(source).broken || states[source] != jl_state_ready) {
        showLater(std::move(landed), ShowOutcome::Failed, std::string());
        return;
    }
    nav->findTrack();
    Provider &p = provider(source);
    ResolveUse use;
    use.show.label = nav->ask.label;
    use.show.query = text;
    use.show.entity = p.guid;
    const std::optional<TagValues::Ref> &tag = nav->ask.tag;
    const std::string &key = tag ? tag->key : nav->ask.key;
    use.show.containerKind = tag ? TagValues::kindName(tag->kind) : jl_kind_name((jl_entity_kind)nav->ask.kind);
    use.show.containerId = key;
    use.key = showKey(tag ? ShowKey::What::Tag : ShowKey::What::Container, source, 0);
    use.key.scope = (int)LocalScope::All;
    use.key.kind = tag ? (uint32_t)tag->kind : (uint32_t)nav->ask.kind;
    use.key.id = key;
    use.scope = LocalScope::All;
    use.navigation = nav;
    nav->corpusStale = localCorpusStale();
    // A tag has no jl_entity_kind, so no ref: startResolve asks Local by the navigation's tag.
    const jl_entity_ref ref{(jl_entity_kind)nav->ask.kind, nav->ask.key.c_str(), "", 0};
    startResolve(source, &ref, tag ? 0 : 1, std::move(use), std::move(landed));
}

void HostSession::Impl::resolveFailed(SearchSession::Status status, std::string text) {
    const std::shared_ptr<Navigation> nav = showUse.navigation;
    if (nav && !nav->ask.provider.empty()) {
        if (nav->ask.wanted && !nav->ask.wanted()) {
            finishShow(ShowOutcome::Nothing, std::string());
            return;
        }
        if (SearchNavigation::goesOnToLocal(status, nav->ask.key)) {
            nav->ask.provider.clear();
            auto landed = std::move(showDone);
            showDone = nullptr;
            showTask.release();
            showGeneration++;
            navigateToLocal(nav, std::move(landed));
            return;
        }
    }
    finishShow(ShowOutcome::Failed, std::move(text));
}

void HostSession::Impl::navigateToProvider(size_t source, const std::shared_ptr<Navigation> &nav,
                                           std::function<void(ShowOutcome, std::string)> landed) {
    const HostNavigation &ask = nav->ask;
    if (source == providerOf.size()) {
        showLater(std::move(landed), ShowOutcome::Failed, std::string());
        return;
    }
    Provider &p = provider(source);
    std::string failText = SourceRelations::failText(ask.relation, p.name);
    if ((p.caps & jl_cap_resolve) == 0 || p.broken) {
        showLater(std::move(landed), ShowOutcome::Failed, std::move(failText));
        return;
    }
    if (states[source] != jl_state_ready) {
        showLater(std::move(landed), ShowOutcome::Failed, SearchSession::notReadyText(p.name, stateOf(states[source]), reasons[source]));
        return;
    }
    const std::optional<RelatedRef> related = relatedOf(p, ask.location, ask.subsong, ask.relation);
    if (!related) {
        if (p.broken) hideBroken(source);
        showLater(std::move(landed), ShowOutcome::Failed, std::move(failText));
        return;
    }
    nav->findTrack();
    ResolveUse use;
    use.show.label = ask.label;
    use.show.query = text;
    use.show.entity = p.guid;
    use.show.containerKind = std::string(SourceRelations::relationKind(ask.relation));
    use.show.containerId = SourceRelations::relationSeed(ask.location);  // the id is resolve()'s alone
    use.key = showKey(ShowKey::What::Container, source, 0);
    use.key.kind = (uint32_t)related->kind;
    use.key.id = use.show.containerId;
    use.scope = LocalScope::All;
    use.navigation = nav;
    use.failText = std::move(failText);
    const jl_entity_ref ref{related->kind, related->id.c_str(), "", 0};
    startResolve(source, &ref, 1, std::move(use), std::move(landed));
}

void HostSession::Impl::navigationStep(metadb_handle_list_cref tracks, const std::optional<simplaylist::TrackSet> &set) {
    using SearchNavigation::Step;
    const std::shared_ptr<Navigation> nav = showUse.navigation;
    const std::optional<size_t> place = SearchNavigation::placeOf(
        tracks.get_count(), [&](size_t i) { return tracks[i] == nav->track; },
        [&](size_t i) { return tracks[i]->get_path(); }, [&](size_t i) { return tracks[i]->get_subsong_index(); },
        nav->ask.location.c_str(), nav->ask.subsong);
    SearchNavigation::Facts now;
    now.wanted = !nav->ask.wanted || nav->ask.wanted();
    now.tracks = tracks.get_count();
    now.hasSource = place.has_value();
    now.corpusStale = nav->corpusStale;
    now.resolvedAgain = nav->resolvedAgain;
    now.browserVisible = nav->ask.browserVisible && nav->ask.browserVisible();
    now.pageAsked = nav->pageAsked;
    now.provider = !nav->ask.provider.empty();
    now.held = now.browserVisible && !now.provider &&
               SearchNavigation::holdsTarget(shownKey, hold, showUse.key.what, showUse.key.kind, showUse.key.id, set) &&
               holdsLastShow();
    switch (SearchNavigation::nextStep(now)) {
        case Step::Drop:
            finishShow(ShowOutcome::Nothing, std::string());
            return;
        case Step::ResolveAgain:
            nav->resolvedAgain = true;
            resolveAgain();
            return;
        case Step::Nothing:
            finishShow(ShowOutcome::Failed, nav->message.empty() ? showUse.failText : nav->message);
            return;
        case Step::NoPanel:
            finishShow(ShowOutcome::NoPanel, std::string());
            return;
        case Step::AskForPage: {
            // The tracks are the resolve's for its call alone: a copy waits the turn, and the resolve itself is over. What
            // cancels a Show, the session's end and the quit still drop it.
            nav->pageAsked = true;
            showTask.release();
            auto held = std::make_shared<metadb_handle_list>(tracks);
            const std::optional<simplaylist::TrackSet> heldSet = set;
            const uint64_t generation = showGeneration;
            std::weak_ptr<Impl> weak = weak_from_this();
            if (nav->ask.askForPage) nav->ask.askForPage();
            dispatch_async(dispatch_get_main_queue(), ^{
#if SIMPLAYLIST_PROBE
                simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kHost);  // U3-2 P1
#endif
                std::shared_ptr<Impl> live = weak.lock();
                if (!live || live->closed || registry().quitting) return;
                if (live->showGeneration != generation || !live->showDone) return;
                live->navigationStep(*held, heldSet);
            });
            return;
        }
        case Step::Focus: {
            // The Browser may have been sorted since: the track's place is read there.
            const std::optional<size_t> browser = simplaylist::findRole(simplaylist::PanelRole::Browser);
            size_t at = 0;
            if (place && browser && playlist_manager::get()->playlist_find_item(*browser, tracks[*place], at)) nav->place = at;
            finishShow(ShowOutcome::Held, std::string());
            return;
        }
        case Step::Show: {
            auto [outcome, said] = act(showSource, showUse, tracks, nav->message, set ? &*set : nullptr);
            if (outcome == ShowOutcome::Shown) nav->place = place;
            finishShow(outcome, std::move(said));
            return;
        }
    }
}

// The navigation's resolve once more, under the same generation and so the same deadline, on a corpus that holds every
// change so far.
void HostSession::Impl::resolveAgain() {
    const std::string id = showUse.key.id;
    const jl_entity_ref ref{(jl_entity_kind)showUse.key.kind, id.c_str(), "", 0};
    jl_resolve_notify::ptr notify = fb2k::service_new<HostResolveNotify>(weak_from_this(), showGeneration);
    jl_source_task::ptr task;
    const std::optional<TagValues::Ref> &tag = showUse.navigation->ask.tag;
    if (!guarded(provider(showSource), "resolve", [&] {
            task = tag ? localResolveTag(*tag, notify, LocalScope::All, true)
                       : localResolveRebuilt(&ref, 1, notify, LocalScope::All);
        })) {
        hideBroken(showSource);
        finishShow(ShowOutcome::Failed, std::string());
        return;
    }
    showTask = task;
}

void HostSession::cancelNavigation() {
    if (m_impl->navigating()) m_impl->cancelShow();
}

bool HostSession::showing() const { return (bool)m_impl->showDone; }

bool HostSession::browserHoldsShow() { return !m_impl->closed && !registry().quitting && m_impl->holdsLastShow(); }

void HostSession::takeHold(HostSession &from) {
    m_impl->hold = std::exchange(from.m_impl->hold, std::nullopt);
    m_impl->shownKey.reset();
}

bool HostSession::moveMark(int delta) { return m_impl->session.moveMark(delta); }

void HostSession::markSource(size_t source, bool chosen) { m_impl->session.markSource(source, chosen); }

SearchSession::Mark HostSession::mark() const { return m_impl->session.mark(); }

void HostSession::putBackMark(SearchSession::Mark mark) { m_impl->session.putBackMark(std::move(mark)); }

void HostSession::openSettings(size_t source) {
    Impl &impl = *m_impl;
    if (source >= impl.providerOf.size() || registry().quitting) return;
    Provider &p = impl.provider(source);
    if ((p.caps & jl_cap_settings) == 0) return;
    if (!guarded(p, "open_settings", [&] { p.service->open_settings(); })) impl.hideBroken(source);
}

size_t HostSession::sourceCount() const { return m_impl->providerOf.size(); }

std::string HostSession::sourceNote(size_t source) const {
    if (source >= m_impl->providerOf.size() || m_impl->provider(source).guid != localSourceGuidText()) return std::string();
    return localScopeNote(m_impl->scopes[source]);
}

bool HostSession::splitLocal() const { return m_impl->split; }

#if SIMPLAYLIST_PROBE
size_t HostSession::probeProvider(size_t source) const {
    return source < m_impl->providerOf.size() ? m_impl->providerOf[source] : SIZE_MAX;
}
#endif

std::vector<SearchSession::LayoutItem> HostSession::layout() const { return m_impl->session.layout(); }

std::optional<SearchSession::RowData> HostSession::rowAt(const SearchSession::LayoutItem &item) const {
    const SearchSession::RowData *row = m_impl->session.rowOf(item);
    if (!row) return std::nullopt;
    return *row;
}

bool HostSession::hasSomethingToShow() const { return m_impl->session.hasSomethingToShow(); }

size_t HostSession::heldRows(size_t source, SearchSession::EntityKind kind) const {
    return m_impl->session.heldRows(source, kind).size();
}

std::optional<HostDragTrack> HostSession::dragTrack(const SearchSession::LayoutItem &item) const {
    const Impl &impl = *m_impl;
    if (impl.closed || item.type != SearchSession::ItemType::Row || !SearchSession::usable(item) ||
        item.source >= impl.providerOf.size()) {
        return std::nullopt;
    }
    const SearchSession::RowData *row = impl.session.rowOf(item);
    if (!row || !SearchRowVerbs::drags(row->kind, !row->location.empty())) return std::nullopt;
    HostDragTrack out;
    out.location = row->location;
    out.subsong = row->subsong;
    out.id = row->id;
    out.kind = jl_kind_name((jl_entity_kind)row->kind);
    out.providerGuid = registry().providers[impl.providerOf[item.source]].guid;
    const metadb_handle_ptr handle = impl.handleOf(item.source, item.ref);
    if (handle.is_valid()) {
        const t_filestats seen = handle->get_filestats();
        out.stats = HostFileStats{seen.m_size, seen.m_timestamp};
    }
    return out;
}

bool HostSession::stillUsable(const SearchSession::LayoutItem &focused) const {
    return m_impl->session.stillUsable(focused);
}

HostLine HostSession::line(size_t source, bool toShow) const {
    const SearchSession::Line line = m_impl->session.line(source, nowMs(), toShow);
    HostLine out;
    out.visible = line.visible;
    out.text = line.text;
    out.action = line.action;
    out.marked = line.marked;
    return out;
}

void stopSearchForQuit() {
    Registry &r = registry();
    if (r.quitting) return;
    for (const std::weak_ptr<HostSession::Impl> &weak : r.live) {
        std::shared_ptr<HostSession::Impl> impl = weak.lock();
        if (!impl || impl->closed) continue;
        impl->cancelShow();
        for (size_t i = 0; i < impl->tasks.size(); i++) impl->cancelTask(i);
    }
    r.quitting = true;
    stopLocalSearchForQuit();
}

#if SIMPLAYLIST_PROBE
bool providersEnumerated() { return registry().enumerated; }
size_t providerCount() { return registry().providers.size(); }

std::string providerName(size_t provider) {
    const Registry &r = registry();
    return provider < r.providers.size() ? r.providers[provider].name : std::string();
}

bool providerHidden(size_t provider) {
    const Registry &r = registry();
    return provider < r.providers.size() && r.providers[provider].broken;
}

size_t providerThrowLogs(size_t provider) {
    const Registry &r = registry();
    return provider < r.providers.size() ? r.providers[provider].throwLogs : 0;
}

void hostProbeRecord(bool on) {
    ProbeLog &log = probeLog();
    if (on) {
        log.base = log.nextId;
        log.tasks.clear();
        log.events.clear();
    }
    log.on = on;
}

const std::vector<HostProbeTask> &hostProbeTasks() { return probeLog().tasks; }

std::vector<std::pair<std::string, size_t>> hostProbeViolations(size_t provider) {
    std::vector<std::pair<std::string, size_t>> out;
    const ProbeLog &log = probeLog();
    const Registry &r = registry();
    if (provider >= log.events.size() || provider >= r.providers.size()) return out;
    jl_source_contract::Rules rules;
    rules.kinds = r.providers[provider].kinds;
    rules.limit = SearchSession::kRowsPerKind;
    constexpr uint8_t kRules = (uint8_t)jl_source_contract::Rule::KindNotDeclared + 1;
    size_t counts[kRules] = {};
    for (const jl_source_contract::Violation &v : jl_source_contract::violations(log.events[provider], rules)) {
        counts[(uint8_t)v.rule]++;
    }
    for (uint8_t i = 0; i < kRules; i++) {
        if (counts[i] > 0) out.emplace_back(jl_source_contract::ruleName((jl_source_contract::Rule)i), counts[i]);
    }
    return out;
}

HostProbeProvider hostProbeProvider(size_t provider) {
    HostProbeProvider out;
    Registry &r = registry();
    if (provider >= r.providers.size()) return out;
    Provider &p = r.providers[provider];
    out.kinds = p.kinds;
    out.enterOnly = (p.caps & jl_cap_enter_only) != 0;
    out.resolve = (p.caps & jl_cap_resolve) != 0;
    out.debounceMs = p.probeDebounce;
    guarded(p, "natural_context", [&] { out.single = p.service->natural_context(jl_kind_track) == jl_context_single; });
    return out;
}
#endif

}  // namespace simplaylist::search
