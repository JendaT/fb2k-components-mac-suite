//
//  CloudSourceProvider.mm
//  foo_jl_cloud_streamer_mac
//
//  Registers Mixcloud and SoundCloud as search sources
//  (shared/jl_source_api.h). The work is in core/cloud_streamer.
//

#include "../fb2k_sdk.h"
#include "CloudParts.h"
#include "ComponentInfo.h"
#include "cloud_streamer/fb2k/CloudSources.h"
#include "../../../../shared/jl_source_api.h"

namespace {

using namespace cloud_streamer;

class CloudSourceTask : public jl_source_task {
public:
    CloudSourceTask(CloudSourceEngine* engine, uint64_t id) : m_engine(engine), m_id(id) {}
    void cancel() override { m_engine->cancel(m_id); }

private:
    CloudSourceEngine* const m_engine;
    const uint64_t m_id;
};

struct HostSearchSink final : SearchSink {
    explicit HostSearchSink(jl_search_sink::ptr to) : host(std::move(to)) {}
    void onPage(jl_entity_kind kind, const jl_entity_view* items, size_t count, uint32_t total) override {
        host->on_page(kind, items, count, total);
    }
    void onDone(jl_source_status status, const std::string& message) override { host->on_done(status, message.c_str()); }
    const jl_search_sink::ptr host;
};

struct HostResolveSink final : ResolveSink {
    explicit HostResolveSink(jl_resolve_notify::ptr to) : host(std::move(to)) {}
    void onResolved(jl_source_status status, const TrackHandles& tracks, const std::string& message) override {
        host->on_resolved(status, handlesOf(tracks), message.c_str());
    }
    const jl_resolve_notify::ptr host;
};

class CloudSourceProvider : public jl_source_provider {
public:
    CloudSourceProvider(CloudService service, const GUID& guid) : m_service(service), m_guid(guid) {}

    GUID get_guid() override { return m_guid; }
    void get_name(pfc::string_base& out) override { out = identityFor(m_service).name; }
    uint32_t get_capabilities() override { return identityFor(m_service).caps; }
    uint32_t get_kinds() override { return identityFor(m_service).kinds; }
    jl_context natural_context(jl_entity_kind kind) override { return naturalContext(m_service, kind); }
    uint32_t debounce_ms() override { return identityFor(m_service).debounceMs; }
    uint32_t search_deadline_ms() override { return identityFor(m_service).searchDeadlineMs; }
    uint32_t resolve_deadline_ms() override { return identityFor(m_service).resolveDeadlineMs; }

    jl_source_state get_state(pfc::string_base& reason) override {
        const CloudSourceState state = sourceState(m_service);
        reason = state.reason.c_str();
        return state.state;
    }

    void open_settings() override {
        if ((identityFor(m_service).caps & jl_cap_settings) == 0) return;
        try {
            ui_control::get()->show_preferences(guid_cloud_streamer_preferences);
        } catch (...) {
            console::error("[Cloud Streamer] Could not open the preferences page");
        }
    }

    jl_source_task::ptr search(const jl_search_query& query, jl_search_sink::ptr sink) override {
        CloudSourceEngine& engine = engineFor(m_service);
        const uint64_t id = engine.search(query, sink.is_valid() ? std::make_shared<HostSearchSink>(sink) : nullptr);
        return fb2k::service_new<CloudSourceTask>(&engine, id);
    }

    jl_source_task::ptr resolve(const jl_entity_ref* refs, size_t count, jl_resolve_notify::ptr notify) override {
        CloudSourceEngine& engine = engineFor(m_service);
        const uint64_t id = engine.resolve(refs, count, notify.is_valid() ? std::make_shared<HostResolveSink>(notify) : nullptr);
        return fb2k::service_new<CloudSourceTask>(&engine, id);
    }

private:
    const CloudService m_service;
    const GUID m_guid;
};

class MixcloudSource : public CloudSourceProvider {
public:
    MixcloudSource() : CloudSourceProvider(CloudService::Mixcloud, guid_source_mixcloud) {}
};

class SoundCloudSource : public CloudSourceProvider {
public:
    SoundCloudSource() : CloudSourceProvider(CloudService::SoundCloud, guid_source_soundcloud) {}
};

FB2K_SERVICE_FACTORY(MixcloudSource);
FB2K_SERVICE_FACTORY(SoundCloudSource);

} // anonymous namespace
