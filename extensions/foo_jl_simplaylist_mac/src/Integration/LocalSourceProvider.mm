//
//  LocalSourceProvider.mm
//  foo_simplaylist_mac
//
//  The Local search source (core/simplaylist/fb2k/LocalSource.h) as the suite's service, and LocalSearch.h's hooks. A search
//  or resolve through either lands in the same LocalSource, whose answers go to the caller's sink or notify; what a resolve
//  says beyond jl_resolve_notify is there to read while its on_resolved runs (localResolvedSet, localResolvedCorpus).
//

#include "LocalSearch.h"

#include "../../../../shared/jl_source_api.h"
#include "../Core/ShutdownGate.h"
#if SIMPLAYLIST_PROBE
#include "../Core/ProbeMainTime.h"
#endif
#include "simplaylist/fb2k/LocalSource.h"
#include "simplaylist/fb2k/SearchTracksSdk.h"
#include "../Core/CoreNames.h"
#include "HostServices.h"
#include "PlayRouterService.h"
#include "Services.h"

namespace {

using namespace simplaylist::search;

#if SIMPLAYLIST_PROBE
// Unified-search U3-2 P1: main's time in the abort's making, cancel and destruction, where the core's abort registry and the
// task's mutex are taken, is timed (ProbeMainTime.h). The span is a base before the task's, so it is built before the abort
// and destroyed after it.
struct AbortSpan {
    simplaylist::probe_time::MemberSpan span{simplaylist::probe_time::kAbort};
};
class TimedTask final : private AbortSpan, public LocalTask {
public:
    TimedTask() { span.built(); }
    ~TimedTask() override { span.dying(); }
    void cancel() override {
        simplaylist::probe_time::Span timed(simplaylist::probe_time::kAbort);
        LocalTask::cancel();
    }
};
#endif

class Surroundings final : public LocalSurroundings {
public:
    bool browsingOn() override { return simplaylist::browsingOn(); }
    std::optional<size_t> rolePlaylist(simplaylist::PanelRole role) override { return simplaylist::findRole(role); }
    bool isRolePlaylist(size_t playlist) override {
        return simplaylist::playlistRoleOfIndex(playlist) != simplaylist::PlaylistRole::None;
    }
    simplaylist::TrackSet setOf(const metadb_handle_list &tracks) override { return simplaylist::trackSetOf(tracks); }
#if SIMPLAYLIST_PROBE
    void turn(const std::function<void()> &body) override {
        simplaylist::probe_time::Span probeSpan(simplaylist::probe_time::kLocal);  // U3-2 P1
        body();
    }
    std::shared_ptr<LocalTask> makeTask() override { return std::make_shared<TimedTask>(); }
#endif
};

struct Local {
    Surroundings around;
    const std::shared_ptr<jl::Clock> clock = jl::makeClock();
    LocalSource source{around, simplaylist::hostExecutor(), simplaylist::hostQuitGate(), *clock};
};
LocalSource &local() {
    static Local *made = new Local;  // main's, never destroyed: quit order is the shutdown callbacks'
    return made->source;
}

// localResolvedSet's and localResolvedCorpus's answers while an on_resolved runs. Main's.
LocalResolved g_resolved;

class TaskService : public jl_source_task {
public:
    explicit TaskService(std::shared_ptr<LocalTask> task) : m_task(std::move(task)) {}
    void cancel() override { m_task->cancel(); }

private:
    const std::shared_ptr<LocalTask> m_task;
};
jl_source_task::ptr serviceOf(std::shared_ptr<LocalTask> task) { return fb2k::service_new<TaskService>(std::move(task)); }

class SinkOfService final : public SearchSink {
public:
    explicit SinkOfService(jl_search_sink::ptr sink) : m_sink(std::move(sink)) {}
    bool page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) override {
        m_sink->on_page(kind, items, count, total);
        return true;
    }
    bool done(jl_source_status status, const char *message) override {
        m_sink->on_done(status, message);
        return true;
    }

private:
    const jl_search_sink::ptr m_sink;
};

class NotifyOfService final : public ResolveSink {
public:
    explicit NotifyOfService(jl_resolve_notify::ptr notify) : m_notify(std::move(notify)) {}
    void resolved(jl_source_status status, const SearchTracks &tracks, const char *message, const LocalResolved &said) override {
        struct Scope {
            explicit Scope(const LocalResolved &now) { g_resolved = now; }
            ~Scope() { g_resolved = {}; }
        } scope(said);
        m_notify->on_resolved(status, foundHandles(tracks), message);
    }

private:
    const jl_resolve_notify::ptr m_notify;
};

jl_source_task::ptr searchIn(const jl_search_query &query, jl_search_sink::ptr sink, simplaylist::LocalScope scope) {
    return serviceOf(local().search(query, scope, std::make_shared<SinkOfService>(std::move(sink))));
}
jl_source_task::ptr resolveIn(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify, const ResolveHow &how) {
    return serviceOf(local().resolve(refs, count, how, std::make_shared<NotifyOfService>(std::move(notify))));
}

class LocalSourceProvider : public jl_source_provider {
public:
    GUID get_guid() override { return kLocalGuid; }
    void get_name(pfc::string_base &out) override { out = kLocalName; }
    uint32_t get_capabilities() override { return kLocalCaps; }
    uint32_t get_kinds() override { return kLocalKinds; }
    jl_context natural_context(jl_entity_kind) override { return jl_context_list; }
    uint32_t debounce_ms() override { return local().debounceMs(); }
    uint32_t search_deadline_ms() override { return 0; }
    uint32_t resolve_deadline_ms() override { return 0; }
    jl_source_state get_state(pfc::string_base &reason) override {
        std::string why;
        const jl_source_state state = local().state(why);
        reason = why.c_str();
        return state;
    }
    void open_settings() override { local().openSettings(); }
    jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) override {
        return searchIn(query, std::move(sink), simplaylist::LocalScope::All);
    }
    jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) override {
        return resolveIn(refs, count, std::move(notify), {});
    }
};

FB2K_SERVICE_FACTORY(LocalSourceProvider);

}  // namespace

namespace simplaylist::search {

const TrackSet *localResolvedSet() { return g_resolved.set; }
uint64_t localResolvedCorpus() { return g_resolved.corpus; }
uint64_t localCorpusId() { return local().corpusId(); }
std::string localSortPattern() { return sortPatternSetting(); }
const char *localSourceGuidText() { return kLocalGuidText; }
bool localCorpusStale() { return local().stale(); }

jl_source_task::ptr localSearch(const jl_search_query &query, jl_search_sink::ptr sink, LocalScope scope) {
    return searchIn(query, std::move(sink), scope);
}
jl_source_task::ptr localResolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify, LocalScope scope) {
    return resolveIn(refs, count, std::move(notify), {scope, std::nullopt, false});
}
jl_source_task::ptr localResolveRebuilt(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify, LocalScope scope) {
    return resolveIn(refs, count, std::move(notify), {scope, std::nullopt, true});
}
jl_source_task::ptr localResolveTag(const TagValues::Ref &tag, jl_resolve_notify::ptr notify, LocalScope scope, bool rebuilt) {
    return resolveIn(nullptr, 0, std::move(notify), {scope, tag, rebuilt});
}

void releaseLocalCorpus() { local().release(); }
void stopLocalSearchForQuit() { local().stopForQuit(); }

#if SIMPLAYLIST_PROBE
LocalSearchStats localSearchStats() { return local().stats(); }
void resetLocalDeliverMax() { local().resetDeliverMax(); }
uint64_t localDeliverTotalNs() { return local().deliverTotalNs(); }
void probeRebuildLocalCorpus() { local().rebuild(); }
#endif

}  // namespace simplaylist::search
