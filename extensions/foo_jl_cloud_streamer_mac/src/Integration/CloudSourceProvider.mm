//
//  CloudSourceProvider.mm
//  foo_jl_cloud_streamer_mac
//
//  Registers Mixcloud and SoundCloud as search sources. Wiring only: the
//  decisions are in CloudSourcePolicy, the work in CloudSourceEngine.
//

#include "CloudSourceProvider.h"
#include "ComponentInfo.h"
#include "../../../../shared/jl_source_api.h"
#import "../../../../shared/NetworkReachability.h"
#include "../Core/CloudConfig.h"
#include "../Core/CloudSourcePolicy.h"
#import "../Services/CloudSearchService.h"
#import "../Services/CloudSourceEngine.h"
#import "../Services/CloudTrackSeeder.h"
#include "../Services/YtDlpWrapper.h"

namespace cloud_streamer {

namespace {

bool networkDown() {
    return !JLNetworkReachability.sharedInstance.isReachable;
}

metadb_handle_ptr makeHandle(const char* location, uint32_t subsong) {
    try {
        return metadb::get()->handle_create(make_playable_location(location, subsong));
    } catch (...) {
        return nullptr;
    }
}

// The read goes to CloudInfoReader, which only looks in the metadata cache. Info
// with no length is what it makes from the address alone: those are read again,
// now that the search has filled the cache.
void loadInfo(metadb_handle_list_cref handles) {
    try {
        metadb_handle_list unread;
        for (size_t i = 0; i < handles.get_count(); ++i) {
            metadb_info_container::ptr info;
            if (!handles[i]->get_info_ref(info) || info->info().get_length() <= 0) unread.add_item(handles[i]);
        }
        if (unread.get_count() == 0) return;
        metadb_io_v2::get()->load_info_async(
            unread, metadb_io::load_info_force, core_api::get_main_window(),
            metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors |
                metadb_io_v2::op_flag_silent,
            nullptr);
    } catch (...) {
        console::error("[Cloud Streamer] Could not read the info of search results");
    }
}

CloudSourceHooks hooksFor(CloudServiceType service) {
    CloudSourceHooks hooks;
    hooks.start = [service](NSString* query, int maxResults, int timeoutSeconds, CloudSearchCompletion completion) {
        return [[CloudSearchService shared] startSearch:query
                                                service:service
                                                 client:CloudSearchClientProvider
                                             maxResults:maxResults
                                         timeoutSeconds:timeoutSeconds
                                             completion:completion];
    };
    hooks.networkDown = networkDown;
    hooks.seed = [](CloudTrack* track) { seedMetadata(track, false); };
    hooks.makeHandle = makeHandle;
    hooks.loadInfo = loadInfo;
    hooks.log = [](const std::string& line) { console::info(("[Cloud Streamer] " + line).c_str()); };
    return hooks;
}

// Main thread. Never destroyed, see CloudSourceEngine.
CloudSourceEngine& engineFor(CloudService service) {
    static CloudSourceEngine* mixcloud =
        new CloudSourceEngine(CloudService::Mixcloud, hooksFor(CloudServiceTypeMixcloud));
    static CloudSourceEngine* soundcloud =
        new CloudSourceEngine(CloudService::SoundCloud, hooksFor(CloudServiceTypeSoundCloud));
    return service == CloudService::Mixcloud ? *mixcloud : *soundcloud;
}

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
        // A setting and a few file checks; Mixcloud searches without yt-dlp.
        const bool ytDlpUsable = m_service != CloudService::SoundCloud ||
                                 YtDlpWrapper::isValidYtDlpBinary(CloudConfig::getYtDlpPath());
        const CloudSourceState state = stateFor(m_service, ytDlpUsable, networkDown());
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
        return engineFor(m_service).search(query, sink);
    }

    jl_source_task::ptr resolve(const jl_entity_ref* refs, size_t count, jl_resolve_notify::ptr notify) override {
        return engineFor(m_service).resolve(refs, count, notify);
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

void shutdownCloudSources() {
    // Makes the engines if nothing was searched, so a late search is silent too.
    engineFor(CloudService::Mixcloud).shutdown();
    engineFor(CloudService::SoundCloud).shutdown();
}

} // namespace cloud_streamer
