//
//  SourceHost.mm
//  foo_simplaylist_mac
//
//  SearchHost's surroundings on the Mac (SourceHost.h).
//

#include "SourceHost.h"

#include "../../../../shared/jl_source_api_v2.h"
#include "../Core/CoreNames.h"
#include "HostServices.h"
#include "LocalSearch.h"
#include "PlayRouterService.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/fb2k/SearchTracksSdk.h"
#if SIMPLAYLIST_PROBE
#include "../../../../shared/jl_source_contract.h"
#include "../Core/ProbeMainTime.h"

#include <pthread.h>
#endif

#include <algorithm>

namespace simplaylist::search {

namespace {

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

void probePage(uint32_t id, jl_entity_kind kind, size_t count, uint32_t total) {
    const uint32_t rows = (uint32_t)std::min<size_t>(count, UINT32_MAX);
    if (HostProbeTask *record = probeTaskOf(id)) {
        record->pages++;
        if (record->cancelNs != 0) record->pagesAfterCancel++;
        record->rows += rows;
        if ((size_t)kind < SearchSession::kKindCount) record->totals[kind] = total;
        if (kind == jl_kind_track && record->trackPageNs == 0) record->trackPageNs = probeNow();
    }
    probeEvent(id, jl_source_contract::EventType::Page, (uint32_t)kind, rows);
}
void probePageTaken(uint32_t id) {
    HostProbeTask *record = probeTaskOf(id);
    if (!record) return;
    record->pagesChanged++;
    if (record->cancelNs != 0) record->pagesChangedAfterCancel++;
}

void probeDone(uint32_t id, jl_source_status status) {
    HostProbeTask *record = probeTaskOf(id);
    if (record && record->dones++ == 0) {
        record->doneNs = probeNow();
        record->doneStatus = (uint32_t)status;
    }
    probeEvent(id, jl_source_contract::EventType::Done, 0, 0, (uint32_t)status);
}

size_t providerIndex(const SearchProvider *service);
#endif

// --- A provider's services ---

class SinkService : public jl_search_sink {
public:
    explicit SinkService(std::shared_ptr<SearchSink> sink) : m_sink(std::move(sink)) {}

    void on_page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) override {
#if SIMPLAYLIST_PROBE
        probePage(m_probeTask, kind, count, total);
        if (m_sink->page(kind, items, count, total)) probePageTaken(m_probeTask);
#else
        m_sink->page(kind, items, count, total);
#endif
    }
    void on_done(jl_source_status status, const char *message) override {
#if SIMPLAYLIST_PROBE
        probeDone(m_probeTask, status);
        const bool taken = m_sink->done(status, message);
        HostProbeTask *record = probeTaskOf(m_probeTask);
        if (record && taken) record->doneTaken = true;
#else
        m_sink->done(status, message);
#endif
    }

#if SIMPLAYLIST_PROBE
    uint32_t m_probeTask = 0;  // its ProbeLog record, 0 for none
#endif

private:
    const std::shared_ptr<SearchSink> m_sink;
};

class NotifyService : public jl_resolve_notify {
public:
    explicit NotifyService(std::shared_ptr<ResolveSink> sink) : m_sink(std::move(sink)) {}

    void on_resolved(jl_source_status status, metadb_handle_list_cref tracks, const char *message) override {
        m_sink->resolved(status, HandleTracks(tracks), message, {localResolvedSet(), localResolvedCorpus()});
    }

private:
    const std::shared_ptr<ResolveSink> m_sink;
};

class TaskService final : public SearchTask {
public:
    explicit TaskService(jl_source_task::ptr task, uint32_t probeTask = 0) : m_task(std::move(task)), m_probeTask(probeTask) {}
    void cancel() override {
#if SIMPLAYLIST_PROBE
        probeCancel(m_probeTask);
#endif
        m_task->cancel();
    }

private:
    const jl_source_task::ptr m_task;
    [[maybe_unused]] const uint32_t m_probeTask;
};
std::shared_ptr<SearchTask> taskOf(const jl_source_task::ptr &task, uint32_t probeTask = 0) {
    return task.is_valid() ? std::make_shared<TaskService>(task, probeTask) : nullptr;
}

std::string textOfGuid(const GUID &guid) { return "{" + jl::fb2kx::fromGuid(guid).text(true) + "}"; }

class ProviderService final : public SearchProvider {
public:
    explicit ProviderService(jl_source_provider::ptr service) : m_service(std::move(service)) {}

    void read(Facts &out) override {
        pfc::string8 name;
        m_service->get_name(name);
        out.name = name.c_str();
        out.guid = textOfGuid(m_service->get_guid());
        out.caps = m_service->get_capabilities();
        out.kinds = m_service->get_kinds();
        out.searchDeadline = m_service->search_deadline_ms();
        out.resolveDeadline = m_service->resolve_deadline_ms();
    }
    jl_source_state state(std::string &reason) override {
        pfc::string8 said;
        const jl_source_state state = m_service->get_state(said);
        reason = said.c_str();
        return state;
    }
    uint32_t debounceMs() override { return m_service->debounce_ms(); }
    jl_context naturalContext(jl_entity_kind kind) override { return m_service->natural_context(kind); }
    void openSettings() override { m_service->open_settings(); }

    std::shared_ptr<SearchTask> search(const jl_search_query &query, LocalScope scope, [[maybe_unused]] size_t source,
                                       std::shared_ptr<SearchSink> sink) override {
        auto made = fb2k::service_new<SinkService>(std::move(sink));
        uint32_t record = 0;
#if SIMPLAYLIST_PROBE
        record = made->m_probeTask = probeStart(providerIndex(this), source);
        struct Inside {
            explicit Inside(uint32_t id) { probeLog().inside = id; }
            ~Inside() { probeLog().inside = 0; }
        } inside(record);
#endif
        jl_search_sink::ptr service = made;
        return taskOf(scope == LocalScope::All ? m_service->search(query, service) : localSearch(query, service, scope), record);
    }

    std::shared_ptr<SearchTask> resolve(const jl_entity_ref *refs, size_t count, const ResolveHow &how,
                                        std::shared_ptr<ResolveSink> sink) override {
        jl_resolve_notify::ptr notify = fb2k::service_new<NotifyService>(std::move(sink));
        if (how.tag) return taskOf(localResolveTag(*how.tag, notify, how.scope, how.rebuilt));
        if (how.rebuilt) return taskOf(localResolveRebuilt(refs, count, notify, how.scope));
        return taskOf(how.scope == LocalScope::All ? m_service->resolve(refs, count, notify)
                                                   : localResolve(refs, count, notify, how.scope));
    }

    bool related(const std::string &location, uint32_t subsong, jl_relation relation, jl_entity_kind &kind, std::string &id) override {
        if (!m_related) {
            m_related.emplace();
            m_service->service_query_t(*m_related);
        }
        if (m_related->is_empty()) return false;
        pfc::string8 found;
        if (!(*m_related)->related(location.c_str(), subsong, relation, kind, found)) return false;
        id = found.c_str();
        return true;
    }

private:
    const jl_source_provider::ptr m_service;
    std::optional<jl_source_provider_v2::ptr> m_related;  // S50: once asked for, null for one without it
};

// --- What is around the host ---

class Surroundings final : public SearchSurroundings {
public:
    void providers(const std::function<void(std::shared_ptr<SearchProvider>)> &each) override {
        for (auto service : jl_source_provider::enumerate()) each(std::make_shared<ProviderService>(service));
    }
    void say(const std::string &line) override { FB2K_console_formatter() << "[SimPlaylist] Search: " << line.c_str(); }

    TrackHandle keep(metadb_handle *track) override { return heldTrack(track); }
    TrackHandle trackAt(const std::string &location, uint32_t subsong) override { return trackHandleAt(location, subsong); }
    std::shared_ptr<const SearchTracks> tracksOf(const std::vector<TrackHandle> &tracks) override { return tracksOfHandles(tracks); }
    HostFileStats fileStats(const TrackHandle &track) override { return statsOfTrack(track); }

    std::string localGuid() override { return localSourceGuidText(); }
    uint64_t localCorpus() override { return localCorpusId(); }
    bool localStale() override { return localCorpusStale(); }
    std::string localSortPattern() override { return search::localSortPattern(); }
    void releaseLocal() override { releaseLocalCorpus(); }
    void stopLocal() override { stopLocalSearchForQuit(); }

#if SIMPLAYLIST_PROBE
    void turn(const std::function<void()> &body) override {
        simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kHost);  // U3-2 P1
        body();
    }
#endif
};

class Router final : public SearchRouter {
public:
    bool browsingOn() override { return simplaylist::browsingOn(); }
    bool show(const SearchTracks &tracks, const FoundShow &show, const TrackSet *set, ShowBy by,
              std::optional<ShowHold> &hold) override {
        return showFound(foundHandles(tracks), show, set, by, hold);
    }
    bool play(const SearchTracks &tracks, size_t start, const FoundShow &show, bool single) override {
        return playFound(foundHandles(tracks), start, show, single);
    }
    bool queue(const SearchTracks &tracks) override { return queueFound(foundHandles(tracks)); }
    bool holds(ShowHold &hold) override { return browserHoldsShow(hold); }
    std::optional<ShowHold> browserHold() override { return simplaylist::browserHold(); }
    std::optional<size_t> placeInBrowser(const SearchTracks &tracks, size_t i) override {
        const std::optional<size_t> browser = findRole(PanelRole::Browser);
        size_t at = 0;
        if (!browser || !playlist_manager::get()->playlist_find_item(*browser, foundHandles(tracks)[i], at)) return std::nullopt;
        return at;
    }
};

struct Host {
    Surroundings surroundings;
    Router router;
    const std::shared_ptr<jl::Clock> clock = jl::makeClock();
    SearchHost host{surroundings, router, hostExecutor(), *clock, hostSettings()};
};

SearchHost &host() {
    static Host *instance = new Host;  // main's, never destroyed
    return instance->host;
}

#if SIMPLAYLIST_PROBE
size_t providerIndex(const SearchProvider *service) {
    const auto &providers = host().providers();
    return (size_t)(std::find_if(providers.begin(), providers.end(), [&](const auto &p) { return p.service.get() == service; }) -
                    providers.begin());
}
#endif

}  // namespace

SearchHost *searchHost() { return &host(); }

std::shared_ptr<HostSession> openSearchSession(std::function<void()> changed) { return host().open(std::move(changed)); }

std::optional<TrackSource> sourceOfTrack(const std::string &location, uint32_t subsong,
                                         const std::vector<SourceRelations::Relation> &asked) {
    return host().sourceOfTrack(location, subsong, asked);
}

void stopSearchForQuit() { host().stopForQuit(); }

#if SIMPLAYLIST_PROBE
bool providersEnumerated() { return host().listed(); }
size_t providerCount() { return host().providers().size(); }

std::string providerName(size_t provider) {
    return provider < providerCount() ? host().providers()[provider].facts.name : std::string();
}

bool providerHidden(size_t provider) { return provider < providerCount() && host().providers()[provider].broken; }

size_t providerThrowLogs(size_t provider) { return provider < providerCount() ? host().providers()[provider].throws : 0; }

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
    if (provider >= log.events.size() || provider >= providerCount()) return out;
    jl_source_contract::Rules rules;
    rules.kinds = host().providers()[provider].facts.kinds;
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
    if (provider >= providerCount()) return out;
    const SearchHost::Provider &p = host().providers()[provider];
    out.kinds = p.facts.kinds;
    out.enterOnly = (p.facts.caps & jl_cap_enter_only) != 0;
    out.resolve = (p.facts.caps & jl_cap_resolve) != 0;
    out.debounceMs = p.lastDebounce;
    out.single = host().playsSingly(provider);
    return out;
}
#endif

}  // namespace simplaylist::search
