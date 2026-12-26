//
//  SearchHost.cpp
//  foo_simplaylist_mac
//
//  See SearchHost.h. The source's calls are guarded with catch (...), which on the Mac also catches an Objective-C
//  exception.
//

#include "SearchHost.h"

#include "ConfigDefaults.h"
#include "ConfigKeys.h"
#include "LocalQuery.h"
#include "SearchNavigation.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>

JL_COMPONENT_BEGIN(simplaylist)
namespace search {

using SearchSession::EntityKind;
using SearchSession::SourceState;
using SearchSession::Status;
using SourceRelations::Relation;

namespace {

constexpr int64_t kStatePollMs = 1000;  // a source not ready is asked again this often while text is typed

// SearchSession's enums mirror the sources', so a value passes by a cast.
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
static_assert((uint32_t)Relation::Radio == jl_relation_radio && (uint32_t)Relation::Album == jl_relation_album &&
              (uint32_t)Relation::Artist == jl_relation_artist);

Status statusOf(jl_source_status status) { return status <= jl_source_timeout ? (Status)status : Status::Failed; }

SourceState stateOf(jl_source_state state) { return state <= jl_state_loading ? (SourceState)state : SourceState::Ready; }

// A view's fields the session keeps, copied (the view is borrowed for the call); the page's kind is the row's.
SearchSession::RowData rowDataOf(const jl_entity_view &view, jl_entity_kind kind) {
    const auto copied = [](const char *value) { return std::string(value ? value : ""); };
    SearchSession::RowData row;
    row.kind = (EntityKind)kind;
    row.flags = view.flags;
    row.id = copied(view.id);
    row.location = copied(view.location);
    row.subsong = view.subsong;
    row.title = copied(view.title);
    row.subtitle = copied(view.subtitle);
    row.detail = copied(view.detail);
    row.duration = std::isfinite(view.duration) && view.duration > 0 ? view.duration : 0;
    row.badge = copied(view.badge);
    row.badgeNote = copied(view.badge_note);
    return row;
}

struct RelatedRef {
    jl_entity_kind kind = jl_kind_mix;
    std::string id;
};

using Provider = SearchHost::Provider;

}  // namespace

struct SearchHost::State {
    SearchSurroundings &surroundings;
    SearchRouter &router;
    Executor &executor;
    const Clock &clock;
    SettingsStore &settings;

    bool enumerated = false;
    std::vector<Provider> providers;
    size_t sessions = 0;
    std::vector<std::weak_ptr<HostSession::Impl>> live;
    bool quitting = false;

    int64_t nowMs() const { return std::chrono::duration_cast<Millis>(clock.awake()).count(); }

    // A call of a source's. On a throw the source is broken for the process, said once, and false comes back.
    // So it does once foobar2000 quits: the services are let go of then.
    template <typename F>
    bool guarded(Provider &provider, const char *what, F &&call) {
        if (provider.broken || quitting) return false;
        const auto say = [&](const std::string &how) {
            surroundings.say(provider.facts.name + " " + what + " threw" + how + "; hidden until foobar2000 restarts");
        };
        try {
            call();
            return true;
        } catch (const std::exception &e) {
            say(std::string(": ") + e.what());
        } catch (...) {
            say("");
        }
        provider.throws++;
        provider.broken = true;
        return false;
    }

    // Every provider, once, in SearchSession::sourceBefore's order.
    void enumerate() {
        if (enumerated) return;
        enumerated = true;
        try {
            surroundings.providers([this](std::shared_ptr<SearchProvider> service) {
                Provider provider;
                provider.service = std::move(service);
                provider.facts.name = "?";
                const bool ok = guarded(provider, "get_name", [&] {
                    provider.service->read(provider.facts);
                    provider.facts.kinds &= ~jl_kind_bit(jl_kind_query);
                });
                if (!ok || provider.facts.name.empty() || provider.facts.kinds == 0) return;
                providers.push_back(std::move(provider));
            });
        } catch (...) {
            surroundings.say("the search sources couldn't be listed");
        }
        const std::string local = surroundings.localGuid();
        std::stable_sort(providers.begin(), providers.end(), [&local](const Provider &a, const Provider &b) {
            return SearchSession::sourceBefore(a.facts.guid, a.facts.name, b.facts.guid, b.facts.name, local);
        });
    }

    // What a provider says is related to the track (S50), for its own resolve(); nothing for a track that isn't its own, a
    // relation it doesn't have, and one that threw.
    std::optional<RelatedRef> relatedOf(Provider &p, const std::string &location, uint32_t subsong, Relation relation) {
        std::optional<RelatedRef> out;
        guarded(p, "related", [&] {
            RelatedRef found;
            if (p.service->related(location, subsong, (jl_relation)relation, found.kind, found.id)) out = std::move(found);
        });
        return out;
    }
};

struct HostSession::Impl : std::enable_shared_from_this<HostSession::Impl> {
    SearchHost::State &host;
    std::function<void()> changed;
    std::vector<size_t> providerOf;  // session source -> the host's provider
    std::vector<LocalScope> scopes;  // session source -> its scope: All but for Local split (U3-1 P6)
    bool split = false;              // search_split_local as open() read it
    SearchSession::Session session;
    std::vector<std::shared_ptr<SearchTask>> tasks;
    std::vector<jl_source_state> states;  // as last read
    std::vector<std::string> reasons;     // the providers' own words for them
    std::string typed;  // normalized, as the sources get it
    std::string label;
    bool enterFlag = false;
    // Some source wasn't ready at the last read: its state is read again every kStatePollMs. rereadStates sets it too.
    bool notReady = false;
    std::optional<int64_t> timerAt;
    std::map<uint64_t, TimerToken> timers;  // out now: one asked for sooner doesn't call off the last
    uint64_t lastTimer = 0;
    bool closed = false;
    // The Show: one resolve at a time, Enter's or a row verb's (U3-1 P4).
    std::shared_ptr<SearchTask> showTask;
    TimerToken showDeadline;
    uint64_t showGeneration = 0;
    std::function<void(ShowOutcome, std::string)> showDone;
    size_t showSource = 0;
    // A navigation under way (K6), held by its resolve's use and by the turn it waits for the shell's page.
    struct Navigation {
        HostNavigation ask;
        TrackHandle track;            // the one it comes from; none is found by its path, or not at all
        bool corpusStale = false;     // SearchNavigation::Facts'
        bool resolvedAgain = false;
        bool pageAsked = false;
        std::string message;          // what another source said with its tracks (S50)
        std::optional<size_t> place;  // the track's, in the Browser, once the navigation landed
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
    std::optional<ShowHold> hold;
    // Each source's rows' handles, beside the rows the session holds: by kind, in delivery order.
    struct Handles {
        uint64_t generation = 0;  // the search they came from; they go when the session's rows are another's
        std::array<std::vector<TrackHandle>, SearchSession::kKindCount> byKind;
    };
    std::vector<Handles> handles;

    Impl(SearchHost::State &h, std::function<void()> c, std::vector<size_t> providers, std::vector<LocalScope> scoped,
         std::vector<SearchSession::Source> sources, bool splitLocal)
        : host(h), changed(std::move(c)), providerOf(std::move(providers)), scopes(std::move(scoped)), split(splitLocal),
          session(std::move(sources)), tasks(providerOf.size()), states(providerOf.size(), jl_state_ready),
          reasons(providerOf.size()), handles(providerOf.size()) {}

    Provider &provider(size_t source) { return host.providers[providerOf[source]]; }
    const std::string &nameOf(size_t source) { return provider(source).facts.name; }
    bool canResolve(size_t source) { return (provider(source).facts.caps & jl_cap_resolve) != 0 && !provider(source).broken; }
    // Nothing more is done or said: the session is closed, or the process quits.
    bool over() const { return closed || host.quitting; }

    // body in a turn of main later, unless it's over by then.
    template <typename F>
    Task later(F body) {
        return [weak = weak_from_this(), &host = host, body = std::move(body)]() mutable {
            host.surroundings.turn([&] {
                const std::shared_ptr<Impl> live = weak.lock();
                if (live && !live->over()) body(*live);
            });
        };
    }

    void notifyChanged() {
        if (over() || !changed) return;
        changed();
    }

    void cancelTask(size_t source) {
        if (const auto task = std::exchange(tasks[source], nullptr)) {
            host.guarded(provider(source), "cancel", [&] { task->cancel(); });
        }
    }

    // A page's rows into the session, no more than it has room for, and their handles kept beside them. True when
    // what the source has changed.
    bool takePage(size_t source, uint64_t generation, jl_entity_kind kind, const jl_entity_view *items, size_t count,
                  uint32_t total) {
        const auto k = (EntityKind)kind;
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
        for (size_t i = 0; i < taken; i++) held.byKind[kind].push_back(host.surroundings.keep(items[i].handle));
        return true;
    }

    // Handles whose rows the session no longer holds: a new text, or a source turned ready, searches again.
    void dropOldHandles() {
        for (size_t i = 0; i < handles.size(); i++) {
            if (handles[i].generation != 0 && handles[i].generation != session.rowsGeneration(i)) handles[i] = Handles{};
        }
    }

    // A held row's handle: null for none, or for a row that has none (not a local track).
    TrackHandle handleOf(size_t source, SearchSession::SlotRef ref) const {
        if (source >= handles.size() || handles[source].generation != session.rowsGeneration(source) ||
            (size_t)ref.kind >= SearchSession::kKindCount) {
            return nullptr;
        }
        const std::vector<TrackHandle> &byKind = handles[source].byKind[(size_t)ref.kind];
        return ref.index < byKind.size() ? byKind[ref.index] : nullptr;
    }

    // Whether every held row of the kind has a handle (Local's do): a verb then needs no resolve.
    bool allHandles(size_t source, EntityKind kind) const {
        const size_t rows = session.heldRows(source, kind).size();
        if (rows == 0) return false;
        for (uint32_t i = 0; i < rows; i++) {
            if (!handleOf(source, SearchSession::SlotRef{kind, i})) return false;
        }
        return true;
    }

    // A verb on a result item, as things are now (SearchRowVerbs.h). The provider's natural context is read for a row's kind;
    // one that throws is hidden and the verb does nothing.
    SearchRowVerbs::Plan planFor(const SearchSession::LayoutItem &item, SearchRowVerbs::Verb verb) {
        using namespace SearchRowVerbs;
        if (over() || item.source >= providerOf.size()) return Plan{};
        const bool on = host.router.browsingOn();
        const bool usable = session.stillUsable(item);
        if (item.type == SearchSession::ItemType::ShowAll) {
            return rowVerbPlan(Target::ShowAll, EntityKind::Query, 0, verb, Context::List, on, usable, false);
        }
        const SearchSession::RowData *row = item.type == SearchSession::ItemType::Row ? session.rowOf(item) : nullptr;
        if (!row) return Plan{};
        const bool playable = !row->location.empty();
        Provider &p = provider(item.source);
        jl_context context = jl_context_list;
        if (!host.guarded(p, "natural_context", [&] { context = p.service->naturalContext((jl_entity_kind)item.ref.kind); })) {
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
        key.engine = (int)host.settings.getInt(simplaylist_config::getFullKey(simplaylist_config::kSearchEngine),
                                               simplaylist_config::kDefaultSearchEngine);
        key.generation = generation;
        if (what != ShowKey::What::Rows && isLocal(source)) {
            key.corpus = host.surroundings.localCorpus();
            key.sort = host.surroundings.localSortPattern();
        }
        return key;
    }

    bool holdsLastShow() { return hold && host.router.holds(*hold); }

    // The tracks a Show or verb resolved or held, acted on through the router: the outcome and its text. message is the
    // provider's (what it skipped), passed on with a success; set the tracks', when the resolve hashed them.
    std::pair<ShowOutcome, std::string> act(size_t source, const ResolveUse &use, const SearchTracks &tracks,
                                            std::string message, const TrackSet *set) {
        const auto failed = [&] {
            return std::make_pair(ShowOutcome::Failed, message.empty() ? use.failText : std::move(message));
        };
        if (tracks.count() == 0) {
            if (use.query) return {ShowOutcome::NoMatches, session.noMatchesText(source)};
            return failed();
        }
        switch (use.then) {
            case ResolveUse::Then::Show:
                if (!host.router.show(tracks, use.show, set, use.mayWrite ? ShowBy::Typing : ShowBy::Asked, hold)) {
                    return {ShowOutcome::Refused, std::string()};
                }
                // A Show that left tracks out leaves no key, so asking again tries them again.
                shownKey = message.empty() ? std::optional<ShowKey>(use.key) : std::nullopt;
                return {ShowOutcome::Shown, std::move(message)};
            case ResolveUse::Then::Play: {
                size_t start = use.start;
                if (use.findStart) {
                    start = SIZE_MAX;
                    for (size_t i = 0; i < tracks.count(); i++) {
                        const char *path = tracks.path(i);
                        if (tracks.subsong(i) == use.startSubsong && use.startLocation == (path ? path : "")) {
                            start = i;
                            break;
                        }
                    }
                    if (start == SIZE_MAX && tracks.count() == use.refs) start = use.start;
                    if (start == SIZE_MAX) return failed();
                }
                if (!host.router.play(tracks, start, use.show, use.single)) {
                    return {ShowOutcome::Refused, std::string("Now Playing couldn't take the tracks")};
                }
                return {ShowOutcome::Played, std::move(message)};
            }
            case ResolveUse::Then::Queue:
                if (!host.router.queue(tracks)) return {ShowOutcome::Refused, std::string("The tracks couldn't be queued")};
                return {ShowOutcome::Queued, std::move(message)};
        }
        return failed();
    }

    void hideBroken(size_t source) {
        session.hide(source);
        handles[source] = Handles{};
        tasks[source].reset();
    }

    // Whether the running resolve is a settle's.
    bool settling() const { return showDone && showUse.mayWrite; }

    bool navigating() const { return showDone && showUse.navigation; }
    // The navigation's next step (SearchNavigation.h) with these tracks, and done: at the resolve's answer, and again a turn
    // after the shell was asked for the page. set: the tracks'.
    void navigationStep(const SearchTracks &tracks, const std::optional<TrackSet> &set);
    void resolveAgain();
    // A navigation to a source other than Local (S50), its states just read; providerOf.size() for one not listed.
    void navigateToProvider(size_t source, const std::shared_ptr<Navigation> &nav,
                            std::function<void(ShowOutcome, std::string)> landed);
    void navigateToLocal(const std::shared_ptr<Navigation> &nav, std::function<void(ShowOutcome, std::string)> landed);
    // The running resolve ended with no answer: the Show fails with the text. A navigation to another source that isn't wanted
    // any more ends in silence instead, and a link's goes on to Local when that source was out of reach (S51).
    void resolveFailed(Status status, std::string said);
    // Local's source: the one, or Library, the first of the split's two; providerOf.size() for none.
    size_t localSource() const {
        size_t source = 0;
        while (source < providerOf.size() && !isLocal(source)) source++;
        return source;
    }

    bool isLocal(size_t source) const {
        return host.providers[providerOf[source]].facts.guid == host.surroundings.localGuid();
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

    // The Show that ran is over, with nothing said yet: what was to be said to.
    std::function<void(ShowOutcome, std::string)> endShow() {
        showGeneration++;
        showTask.reset();
        return std::exchange(showDone, nullptr);
    }

    void cancelShow() {
        const std::shared_ptr<SearchTask> task = showTask;
        endShow();
        if (task) host.guarded(provider(showSource), "cancel", [&] { task->cancel(); });
    }

    // A Show's outcome without a resolve, one hop later as the header says: dropped if the session closed meanwhile.
    void showLater(std::function<void(ShowOutcome, std::string)> done, ShowOutcome outcome, std::string said) {
        host.executor.postMain(later([done = std::move(done), outcome, said = std::move(said)](Impl &) {
            if (done) done(outcome, said);
        }));
    }

    void finishShow(ShowOutcome outcome, std::string said) {
        if (const auto done = endShow()) done(outcome, std::move(said));
    }

    // Each source's state and debounce, as "read before each query" asks; notReady says whether any isn't ready.
    // True when a source's state or reason reads differently than at the last read, or a source was hidden just now.
    bool readStates(int64_t now) {
        bool waiting = false;
        bool differs = false;
        for (size_t i = 0; i < providerOf.size(); i++) {
            Provider &p = provider(i);
            if (p.broken) {
                differs |= !session.hidden(i);
                hideBroken(i);
                continue;
            }
            jl_source_state state = jl_state_ready;
            uint32_t debounce = 0;
            std::string reason;
            if (!host.guarded(p, "get_state", [&] {
                    state = p.service->state(reason);
                    debounce = p.service->debounceMs();
                })) {
                differs |= !session.hidden(i);
                hideBroken(i);
                continue;
            }
            session.setDebounce(i, debounce);
            p.lastDebounce = debounce;
            session.setState(now, i, stateOf(state), reason);
            differs |= states[i] != state || reasons[i] != reason;
            states[i] = state;
            reasons[i] = std::move(reason);
            if (state != jl_state_ready) waiting = true;
        }
        notReady = waiting;
        dropOldHandles();
        return differs;
    }

    // Starts what is due, cancels what expired, and sets the timer for the next of either. True when a search was started
    // or cancelled.
    bool pump() {
        if (over()) return false;
        const int64_t now = host.nowMs();
        bool acted = false;
        for (size_t source : session.expire(now)) {
            cancelTask(source);
            acted = true;
        }
        for (const SearchSession::Start &start : session.due(now)) {
            startSearch(start);
            acted = true;
        }
        std::optional<int64_t> wake = session.nextWake(now);
        if (!typed.empty() && notReady && (!wake || *wake > now + kStatePollMs)) wake = now + kStatePollMs;
        if (wake) setTimer(*wake);
        return acted;
    }

    void setTimer(int64_t at) {
        if (timerAt && *timerAt <= at) return;
        timerAt = at;
        const uint64_t id = ++lastTimer;
        timers[id] = host.executor.after(Millis(std::max<int64_t>(0, at - host.nowMs())), later([at, id](Impl &impl) {
            impl.timers.erase(id);
            if (impl.timerAt && *impl.timerAt == at) impl.timerAt.reset();
            impl.onTimer();
        }));
    }

    // A timer: states read again while some source isn't ready, then what is due. The element hears of it when a state
    // reads differently, a search started or ended, or a source waits or searches: its line may read differently on its own
    // ("still searching…"). A poll that found nothing new is silent, so a source that stays not ready doesn't redraw the
    // element every kStatePollMs.
    void onTimer() {
        const int64_t now = host.nowMs();
        const bool lineDue = session.nextWake(now).has_value();
        const bool differs = !typed.empty() && notReady && readStates(now);
        const bool acted = pump();
        if (differs || acted || lineDue) notifyChanged();
    }

    // Every state read again at the main queue's next chance, though all were ready when last read: a search said its
    // source is signed out (S47). A source that says so too is then polled, and searched again once it is ready; one that
    // still reads ready was ready before, so nothing starts and nothing is polled. Not at once: the provider is inside its
    // on_done.
    void rereadStates() {
        notReady = true;  // for onTimer; readStates settles it
        setTimer(host.nowMs());
    }

    void startSearch(const SearchSession::Start &start);
    // A resolve for a Show or verb: the running one cancelled, then the provider's resolve(refs) (the refs borrowed for
    // the call), its deadline armed: resolve_deadline_ms, past it the task is cancelled and done gets Failed, "<name>
    // isn't answering". done gets the outcome on main, a hop later at the soonest.
    void startResolve(size_t source, const jl_entity_ref *refs, size_t count, ResolveUse use,
                      std::function<void(ShowOutcome, std::string)> done);
    void resolveExpired();
    void resolved(jl_source_status status, const SearchTracks &tracks, const char *message, const LocalResolved &local);
};

namespace {

class SessionSearchSink final : public SearchSink {
public:
    SessionSearchSink(std::weak_ptr<HostSession::Impl> impl, size_t source, uint64_t generation)
        : m_impl(std::move(impl)), m_source(source), m_generation(generation) {}

    bool page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) override {
        const std::shared_ptr<HostSession::Impl> impl = m_impl.lock();
        if (!impl || impl->over() || !impl->takePage(m_source, m_generation, kind, items, count, total)) return false;
        impl->notifyChanged();
        return true;
    }

    bool done(jl_source_status status, const char *message) override {
        const std::shared_ptr<HostSession::Impl> impl = m_impl.lock();
        if (!impl || impl->over()) return false;
        if (!impl->session.done(m_source, m_generation, statusOf(status), message ? message : "")) return false;
        impl->tasks[m_source].reset();
        if (status == jl_source_signed_out) impl->rereadStates();
        impl->notifyChanged();
        return true;
    }

private:
    const std::weak_ptr<HostSession::Impl> m_impl;
    const size_t m_source;
    const uint64_t m_generation;
};

class SessionResolveSink final : public ResolveSink {
public:
    SessionResolveSink(std::weak_ptr<HostSession::Impl> impl, uint64_t generation)
        : m_impl(std::move(impl)), m_generation(generation) {}

    void resolved(jl_source_status status, const SearchTracks &tracks, const char *message, const LocalResolved &local) override {
        const std::shared_ptr<HostSession::Impl> impl = m_impl.lock();
        if (!impl || impl->over() || impl->showGeneration != m_generation || !impl->showDone) return;
        impl->resolved(status, tracks, message, local);
    }

private:
    const std::weak_ptr<HostSession::Impl> m_impl;
    const uint64_t m_generation;
};

}  // namespace

void HostSession::Impl::resolved(jl_source_status status, const SearchTracks &given, const char *message, const LocalResolved &local) {
    std::string said = message ? message : "";
    if (status != jl_source_ok) {
        if (said.empty()) said = status == jl_source_timeout ? nameOf(showSource) + " isn't answering" : showUse.failText;
        // The sign-in went after the search: the source's line says so, as after a search that ended this way.
        if (status == jl_source_signed_out) rereadStates();
        resolveFailed(statusOf(status), std::move(said));
        return;
    }
    // A provider skips a track it can't resolve (jl_source_api); one that leaves an empty handle in its place gets it skipped
    // here, as every use below reads each track. Play's start follows the tracks before it that went. Local never leaves one,
    // so its set goes only with its list.
    const std::shared_ptr<const SearchTracks> filtered = given.withoutGaps(showUse.start);
    const SearchTracks &tracks = filtered ? *filtered : given;
    const TrackSet *const set = filtered ? nullptr : local.set;
    // A settle whose moment passed, or that found more than its search counted, writes nothing (S43).
    if (showUse.mayWrite && (tracks.count() > kInstantMaxHits || !showUse.mayWrite())) {
        finishShow(ShowOutcome::Nothing, std::string());
        return;
    }
    // The corpus the resolve read, not the one at the ask: the first Return may come before there is one.
    if (local.corpus) showUse.key.corpus = local.corpus;
    if (showUse.navigation) {
        if (!showUse.navigation->ask.provider.empty()) showUse.navigation->message = std::move(said);
        navigationStep(tracks, set ? std::optional<TrackSet>(*set) : std::nullopt);
        return;
    }
    // Every hit (W18b, D455): the 50k cap went once a 200k Show met its 16 ms target.
    auto [outcome, words] = act(showSource, showUse, tracks, std::move(said), set);
    finishShow(outcome, std::move(words));
}

void HostSession::Impl::startSearch(const SearchSession::Start &start) {
    Provider &p = provider(start.source);
    jl_search_query query;
    query.text = typed.c_str();
    query.kinds = p.facts.kinds;
    query.limit = SearchSession::kRowsPerKind;
    query.flags = enterFlag ? jl_query_enter : 0u;
    const auto sink = std::make_shared<SessionSearchSink>(weak_from_this(), start.source, start.generation);
    std::shared_ptr<SearchTask> task;
    if (!host.guarded(p, "search", [&] { task = p.service->search(query, scopes[start.source], start.source, sink); })) {
        hideBroken(start.source);
        return;
    }
    tasks[start.source] = std::move(task);
}

bool TrackSource::answers(Relation relation) const { return std::find(has.begin(), has.end(), relation) != has.end(); }

HostSession::HostSession(std::shared_ptr<Impl> impl) : m_impl(std::move(impl)) {}

HostSession::~HostSession() {
    Impl &impl = *m_impl;
    SearchHost::State &host = impl.host;
    if (!impl.over()) {
        impl.cancelShow();
        for (size_t i = 0; i < impl.tasks.size(); i++) impl.cancelTask(i);
    }
    impl.closed = true;
    host.live.erase(std::remove_if(host.live.begin(), host.live.end(),
                                   [this](const std::weak_ptr<Impl> &w) {
                                       const std::shared_ptr<Impl> held = w.lock();
                                       return !held || held == m_impl;
                                   }),
                    host.live.end());
    if (host.sessions > 0 && --host.sessions == 0 && !host.quitting) host.surroundings.releaseLocal();
}

void HostSession::setText(const std::string &field) {
    Impl &impl = *m_impl;
    if (impl.over()) return;
    const int64_t now = impl.host.nowMs();
    std::string typed = LocalQuery::normalize(field);
    const LocalQuery::Parsed parsed = LocalQuery::parse(typed);
    if (typed != impl.typed) impl.cancelShow();
    impl.label = LocalQuery::searchLabel(field);
    impl.typed = typed;
    if (!typed.empty()) {
        impl.readStates(now);
    } else {
        impl.notReady = false;
    }
    for (size_t source : impl.session.typed(now, std::move(typed), LocalQuery::localOnly(parsed), LocalQuery::needsCore(parsed))) {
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
    ResolveHow how;
    how.scope = showUse.scope.value_or(scopes[source]);
    if (showUse.navigation) how.tag = showUse.navigation->ask.tag;
    std::shared_ptr<SearchTask> task;
    if (!host.guarded(p, "resolve", [&] {
            task = p.service->resolve(refs, count, how, std::make_shared<SessionResolveSink>(weak_from_this(), generation));
        })) {
        hideBroken(source);
        showLater(endShow(), ShowOutcome::Failed, showUse.failText);
        return;
    }
    showTask = std::move(task);
    // The resolve's deadline: past it the task is cancelled and the Show fails.
    showDeadline = host.executor.after(Millis(SearchSession::resolveDeadlineMs(p.facts.resolveDeadline)), later([generation](Impl &impl) {
        if (impl.showGeneration == generation && impl.showDone) impl.resolveExpired();
    }));
}

void HostSession::Impl::resolveExpired() {
    if (showUse.navigation && showUse.navigation->pageAsked) return;  // resolved: it lands next turn
    if (const auto running = std::exchange(showTask, nullptr)) {
        host.guarded(provider(showSource), "cancel", [&] { running->cancel(); });
    }
    resolveFailed(Status::Timeout, nameOf(showSource) + " isn't answering");
}

void HostSession::returnPressed(std::function<void(ShowOutcome, std::string)> done) {
    Impl &impl = *m_impl;
    if (impl.over()) return;
    // One resolve at a time: a running Show's or verb's gives way (U3-1 P4). A settle's may be this Return's own.
    if (!impl.settling()) impl.cancelShow();
    const std::optional<size_t> target = impl.session.returnPressed(impl.host.nowMs());
    impl.enterFlag = true;
    impl.pump();
    impl.enterFlag = false;
    if (!target) {
        impl.cancelShow();
        impl.showLater(std::move(done), ShowOutcome::Nothing, std::string());
        return;
    }
    ShowKey key = impl.showKey(ShowKey::What::Results, *target, impl.session.searchGeneration(*target));
    key.text = impl.typed;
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
    // A source that can't resolve, or isn't ready (its line says why: Local's library still loading), shows nothing.
    if (!canResolve(target) || states[target] != jl_state_ready) {
        showLater(std::move(done), ShowOutcome::Nothing, std::string());
        return;
    }
    ResolveUse use;
    use.show.label = label;
    use.show.query = typed;
    use.show.entity = provider(target).facts.guid;
    use.query = true;
    use.key = std::move(key);
    use.mayWrite = std::move(mayWrite);
    use.failText = nameOf(target) + " couldn't show its results";
    const std::string query = typed;  // the ref's id, borrowed for the call
    const jl_entity_ref ref{jl_kind_query, query.c_str(), "", 0};
    startResolve(target, &ref, 1, std::move(use), std::move(done));
}

void HostSession::settle(std::function<bool()> mayWrite, std::function<void(ShowOutcome, std::string)> done) {
    Impl &impl = *m_impl;
    if (impl.over()) return;
    const std::optional<size_t> target = impl.session.marked();
    if (impl.showDone || !target || !impl.isLocal(*target) || impl.hitsOf(*target) != InstantHits::Under) {
        impl.showLater(std::move(done), ShowOutcome::Nothing, std::string());
        return;
    }
    ShowKey key = impl.showKey(ShowKey::What::Results, *target, impl.session.searchGeneration(*target));
    key.text = impl.typed;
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
    if (impl.over()) return;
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
    const std::string &name = impl.nameOf(source);
    const SearchSession::RowData row = *impl.session.rowOf(item);  // planFor found it
    const EntityKind kind = item.ref.kind;
    const std::string noun = SearchSession::kindNoun(kind, false);
    Impl::ResolveUse use;
    use.show.label = impl.label;
    use.show.query = impl.typed;
    use.show.entity = impl.provider(source).facts.guid;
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
            use.failText = name + " couldn't play this " + noun;
            break;
        case Action::ShowTracks:
            use.then = Then::Show;
            use.key = impl.showKey(ShowKey::What::Rows, source, impl.session.rowsGeneration(source));
            use.key.kind = (uint32_t)kind;
            use.key.count = taken.size();
            use.key.text = impl.typed;
            use.failText = name + " couldn't show these tracks";
            break;
        case Action::ShowContainer:
            use.then = Then::Show;
            use.key = impl.showKey(ShowKey::What::Container, source, impl.session.rowsGeneration(source));
            use.key.kind = (uint32_t)kind;
            use.key.id = row.id;
            use.show.label = row.title;  // "Browser · A Love Supreme" (U3-1 P4, decided)
            use.show.containerKind = jl_kind_name((jl_entity_kind)kind);
            use.show.containerId = row.id;
            use.failText = name + " couldn't show this " + noun;
            break;
        case Action::Queue:
            use.then = Then::Queue;
            use.failText = name + " couldn't queue this " + noun;
            break;
        default:
            break;
    }
    if (use.then == Then::Show && sameShow(impl.shownKey, use.key) && impl.holdsLastShow()) {
        impl.showLater(std::move(done), ShowOutcome::Held, std::string());
        return;
    }
    if (plan.resolve == Resolve::None) {
        std::vector<TrackHandle> tracks;
        for (uint32_t i : taken) tracks.push_back(impl.handleOf(source, SearchSession::SlotRef{kind, i}));
        auto [outcome, said] = impl.act(source, use, *impl.host.surroundings.tracksOf(tracks), std::string(), nullptr);
        impl.showLater(std::move(done), outcome, std::move(said));
        return;
    }
    if (!impl.canResolve(source) || impl.states[source] != jl_state_ready) {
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
    if (impl.over()) return;
    impl.cancelShow();
    auto nav = std::make_shared<Impl::Navigation>();
    nav->ask = std::move(navigation);
    const bool other = !nav->ask.provider.empty();  // than Local (S50)
    // The words are another source's alone, and one that went on to Local has none any more.
    auto landed = [nav, done = std::move(done)](ShowOutcome outcome, std::string said) {
        if (done) done(outcome, nav->place, nav->ask.provider.empty() ? std::string() : std::move(said));
    };
    size_t source = other ? 0 : impl.localSource();
    while (other && source < impl.providerOf.size() && impl.provider(source).facts.guid != nav->ask.provider) source++;
    // Its state may never have been read: a navigation can be what opens the session.
    if (source < impl.providerOf.size() && impl.readStates(impl.host.nowMs())) impl.notifyChanged();
    // The poll alone, not pump(): no search starts or ends in a navigation's pass.
    if (!impl.typed.empty() && impl.notReady) impl.setTimer(impl.host.nowMs() + kStatePollMs);
    if (other) {
        impl.navigateToProvider(source, nav, std::move(landed));
    } else {
        impl.navigateToLocal(nav, std::move(landed));
    }
}

void HostSession::Impl::navigateToLocal(const std::shared_ptr<Navigation> &nav,
                                        std::function<void(ShowOutcome, std::string)> landed) {
    const size_t source = localSource();
    const std::optional<TagValues::Ref> &tag = nav->ask.tag;
    const std::string &key = tag ? tag->key : nav->ask.key;
    if (source == providerOf.size() || key.empty() || !canResolve(source) || states[source] != jl_state_ready) {
        showLater(std::move(landed), ShowOutcome::Failed, std::string());
        return;
    }
    nav->track = host.surroundings.trackAt(nav->ask.location, nav->ask.subsong);
    ResolveUse use;
    use.show.label = nav->ask.label;
    use.show.query = typed;
    use.show.entity = provider(source).facts.guid;
    use.show.containerKind = tag ? TagValues::kindName(tag->kind) : jl_kind_name((jl_entity_kind)nav->ask.kind);
    use.show.containerId = key;
    use.key = showKey(tag ? ShowKey::What::Tag : ShowKey::What::Container, source, 0);
    use.key.scope = (int)LocalScope::All;
    use.key.kind = tag ? (uint32_t)tag->kind : (uint32_t)nav->ask.kind;
    use.key.id = key;
    use.scope = LocalScope::All;
    use.navigation = nav;
    nav->corpusStale = host.surroundings.localStale();
    // A tag has no jl_entity_kind, so no ref: startResolve asks Local by the navigation's tag.
    const jl_entity_ref ref{(jl_entity_kind)nav->ask.kind, nav->ask.key.c_str(), "", 0};
    startResolve(source, &ref, tag ? 0 : 1, std::move(use), std::move(landed));
}

void HostSession::Impl::resolveFailed(Status status, std::string said) {
    const std::shared_ptr<Navigation> nav = showUse.navigation;
    if (nav && !nav->ask.provider.empty()) {
        if (nav->ask.wanted && !nav->ask.wanted()) {
            finishShow(ShowOutcome::Nothing, std::string());
            return;
        }
        if (SearchNavigation::goesOnToLocal(status, nav->ask.key)) {
            nav->ask.provider.clear();
            navigateToLocal(nav, endShow());
            return;
        }
    }
    finishShow(ShowOutcome::Failed, std::move(said));
}

void HostSession::Impl::navigateToProvider(size_t source, const std::shared_ptr<Navigation> &nav,
                                           std::function<void(ShowOutcome, std::string)> landed) {
    const HostNavigation &ask = nav->ask;
    if (source == providerOf.size()) {
        showLater(std::move(landed), ShowOutcome::Failed, std::string());
        return;
    }
    Provider &p = provider(source);
    std::string failText = SourceRelations::failText(ask.relation, p.facts.name);
    if (!canResolve(source)) {
        showLater(std::move(landed), ShowOutcome::Failed, std::move(failText));
        return;
    }
    if (states[source] != jl_state_ready) {
        showLater(std::move(landed), ShowOutcome::Failed,
                  SearchSession::notReadyText(p.facts.name, stateOf(states[source]), reasons[source]));
        return;
    }
    const std::optional<RelatedRef> related = host.relatedOf(p, ask.location, ask.subsong, ask.relation);
    if (!related) {
        if (p.broken) hideBroken(source);
        showLater(std::move(landed), ShowOutcome::Failed, std::move(failText));
        return;
    }
    nav->track = host.surroundings.trackAt(ask.location, ask.subsong);
    ResolveUse use;
    use.show.label = ask.label;
    use.show.query = typed;
    use.show.entity = p.facts.guid;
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

void HostSession::Impl::navigationStep(const SearchTracks &tracks, const std::optional<TrackSet> &set) {
    using SearchNavigation::Step;
    const std::shared_ptr<Navigation> nav = showUse.navigation;
    const std::optional<size_t> place = SearchNavigation::placeOf(
        tracks.count(), [&](size_t i) { return tracks.is(i, nav->track); }, [&](size_t i) { return tracks.path(i); },
        [&](size_t i) { return tracks.subsong(i); }, nav->ask.location.c_str(), nav->ask.subsong);
    SearchNavigation::Facts now;
    now.wanted = !nav->ask.wanted || nav->ask.wanted();
    now.tracks = tracks.count();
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
            showTask.reset();
            Task landing = later([held = tracks.kept(), set, generation = showGeneration](Impl &impl) {
                if (impl.showGeneration == generation && impl.showDone) impl.navigationStep(*held, set);
            });
            if (nav->ask.askForPage) nav->ask.askForPage();
            host.executor.postMain(std::move(landing));
            return;
        }
        case Step::Focus:
            // The Browser may have been sorted since: the track's place is read there.
            if (place) nav->place = host.router.placeInBrowser(tracks, *place);
            finishShow(ShowOutcome::Held, std::string());
            return;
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
    const ResolveHow how{LocalScope::All, showUse.navigation->ask.tag, true};
    std::shared_ptr<SearchTask> task;
    Provider &p = provider(showSource);
    if (!host.guarded(p, "resolve", [&] {
            task = p.service->resolve(&ref, how.tag ? 0 : 1, how, std::make_shared<SessionResolveSink>(weak_from_this(), showGeneration));
        })) {
        hideBroken(showSource);
        finishShow(ShowOutcome::Failed, std::string());
        return;
    }
    showTask = std::move(task);
}

void HostSession::cancelNavigation() {
    if (m_impl->navigating()) m_impl->cancelShow();
}

bool HostSession::showing() const { return (bool)m_impl->showDone; }

bool HostSession::browserHoldsShow() { return !m_impl->over() && m_impl->holdsLastShow(); }

void HostSession::takeHold(HostSession &from) {
    m_impl->hold = std::exchange(from.m_impl->hold, std::nullopt);
    m_impl->shownKey.reset();
}

uint64_t HostSession::heldGeneration() const { return m_impl->hold ? m_impl->hold->generation : 0; }

uint64_t HostSession::browserGeneration() const {
    const std::optional<ShowHold> hold = m_impl->host.router.browserHold();
    return hold ? hold->generation : 0;
}

void HostSession::takeBrowserHold() {
    m_impl->hold = m_impl->host.router.browserHold();
    m_impl->shownKey.reset();
}

void HostSession::dropShow() {
    if (m_impl->showDone && m_impl->showUse.then == Impl::ResolveUse::Then::Show) m_impl->cancelShow();
}

bool HostSession::moveMark(int delta) { return m_impl->session.moveMark(delta); }

void HostSession::markSource(size_t source, bool chosen) { m_impl->session.markSource(source, chosen); }

SearchSession::Mark HostSession::mark() const { return m_impl->session.mark(); }

void HostSession::putBackMark(SearchSession::Mark mark) { m_impl->session.putBackMark(std::move(mark)); }

void HostSession::openSettings(size_t source) {
    Impl &impl = *m_impl;
    if (source >= impl.providerOf.size() || impl.host.quitting) return;
    Provider &p = impl.provider(source);
    if ((p.facts.caps & jl_cap_settings) == 0) return;
    if (!impl.host.guarded(p, "open_settings", [&] { p.service->openSettings(); })) impl.hideBroken(source);
}

size_t HostSession::sourceCount() const { return m_impl->providerOf.size(); }

std::string HostSession::sourceNote(size_t source) const {
    if (source >= m_impl->providerOf.size() || !m_impl->isLocal(source)) return std::string();
    return localScopeNote(m_impl->scopes[source]);
}

bool HostSession::splitLocal() const { return m_impl->split; }

size_t HostSession::providerOf(size_t source) const {
    return source < m_impl->providerOf.size() ? m_impl->providerOf[source] : SIZE_MAX;
}

std::vector<SearchSession::LayoutItem> HostSession::layout() const { return m_impl->session.layout(); }

std::optional<SearchSession::RowData> HostSession::rowAt(const SearchSession::LayoutItem &item) const {
    const SearchSession::RowData *row = m_impl->session.rowOf(item);
    if (!row) return std::nullopt;
    return *row;
}

bool HostSession::hasSomethingToShow() const { return m_impl->session.hasSomethingToShow(); }

size_t HostSession::heldRows(size_t source, EntityKind kind) const { return m_impl->session.heldRows(source, kind).size(); }

std::optional<HostDragTrack> HostSession::dragTrack(const SearchSession::LayoutItem &item) const {
    Impl &impl = *m_impl;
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
    out.providerGuid = impl.provider(item.source).facts.guid;
    if (const TrackHandle handle = impl.handleOf(item.source, item.ref)) out.stats = impl.host.surroundings.fileStats(handle);
    return out;
}

bool HostSession::stillUsable(const SearchSession::LayoutItem &focused) const { return m_impl->session.stillUsable(focused); }

HostLine HostSession::line(size_t source, bool toShow) const {
    const SearchSession::Line line = m_impl->session.line(source, m_impl->host.nowMs(), toShow);
    HostLine out;
    out.visible = line.visible;
    out.text = line.text;
    out.action = line.action;
    out.marked = line.marked;
    return out;
}

// --- The host ---

SearchHost::SearchHost(SearchSurroundings &surroundings, SearchRouter &router, Executor &executor, const Clock &clock,
                       SettingsStore &settings)
    : m_state(new State{surroundings, router, executor, clock, settings}) {}
SearchHost::~SearchHost() = default;

std::shared_ptr<HostSession> SearchHost::open(std::function<void()> changed) {
    State &host = *m_state;
    host.enumerate();
    // Local as one source, or as Library and Elsewhere (U3-1 P6, H7): read once, here; the element opens a new session
    // when the value changes.
    const bool split = host.settings.getBool(simplaylist_config::getFullKey(simplaylist_config::kSearchSplitLocal),
                                             simplaylist_config::kDefaultSearchSplitLocal != 0);
    std::vector<size_t> providers;
    std::vector<LocalScope> scopes;
    std::vector<SearchSession::Source> sources;
    for (size_t i = 0; i < host.providers.size(); i++) {
        if (host.providers[i].broken) continue;
        const SearchProvider::Facts &p = host.providers[i].facts;
        const bool local = p.guid == host.surroundings.localGuid();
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
    auto impl = std::make_shared<HostSession::Impl>(host, std::move(changed), std::move(providers), std::move(scopes),
                                                    std::move(sources), split);
    host.sessions++;
    host.live.push_back(impl);
    return std::shared_ptr<HostSession>(new HostSession(impl));
}

std::optional<TrackSource> SearchHost::sourceOfTrack(const std::string &location, uint32_t subsong, const std::vector<Relation> &asked) {
    State &host = *m_state;
    if (host.quitting) return std::nullopt;
    host.enumerate();
    for (Provider &p : host.providers) {
        if (p.broken || (p.facts.caps & jl_cap_resolve) == 0) continue;
        TrackSource found;
        for (Relation relation : asked) {
            if (host.relatedOf(p, location, subsong, relation)) found.has.push_back(relation);
        }
        if (found.has.empty()) continue;
        jl_source_state state = jl_state_ready;
        if (!host.guarded(p, "get_state", [&] {
                std::string reason;
                state = p.service->state(reason);
            })) {
            continue;
        }
        found.provider = p.facts.guid;
        found.name = p.facts.name;
        found.state = stateOf(state);
        return found;
    }
    return std::nullopt;
}

void SearchHost::stopForQuit() {
    State &host = *m_state;
    if (host.quitting) return;
    for (const std::weak_ptr<HostSession::Impl> &weak : host.live) {
        const std::shared_ptr<HostSession::Impl> impl = weak.lock();
        if (!impl || impl->closed) continue;
        impl->cancelShow();
        for (size_t i = 0; i < impl->tasks.size(); i++) impl->cancelTask(i);
        // The element can outlive on_quit; the core's handles must not.
        impl->handles.assign(impl->handles.size(), {});
        if (impl->showUse.navigation) impl->showUse.navigation->track.reset();
    }
    host.quitting = true;
    // Other components' services, and this host stays until exit(). The sessions go by the places in the list.
    for (Provider &p : host.providers) p.service.reset();
    host.surroundings.stopLocal();
}

bool SearchHost::listed() const { return m_state->enumerated; }
const std::vector<SearchHost::Provider> &SearchHost::providers() const { return m_state->providers; }

bool SearchHost::playsSingly(size_t provider) {
    if (provider >= m_state->providers.size()) return false;
    Provider &p = m_state->providers[provider];
    bool single = false;
    m_state->guarded(p, "natural_context", [&] { single = p.service->naturalContext(jl_kind_track) == jl_context_single; });
    return single;
}

}  // namespace search
JL_COMPONENT_END
