//
//  CloudSources.cpp
//  cloud_streamer
//
//  Wiring only: the decisions are in CloudSourcePolicy, the work in
//  CloudSourceEngine.
//

#include "cloud_streamer/fb2k/CloudSources.h"
#include "cloud_streamer/CloudTrackSeeder.h"
#include "cloud_streamer/fb2k/CloudHost.h"

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

TrackHandle makeHandle(const std::string& location, uint32_t subsong) {
    try {
        const metadb_handle_ptr handle = metadb::get()->handle_create(make_playable_location(location.c_str(), subsong));
        return handle.is_valid() ? std::make_shared<metadb_handle_ptr>(handle) : nullptr;
    } catch (...) {
        return nullptr;
    }
}

// The read goes to CloudInfoReader, which only looks in the metadata cache. Info
// with no length is what it makes from the address alone: those are read again,
// now that the search has filled the cache.
void loadInfo(const TrackHandles& tracks) {
    try {
        const metadb_handle_list handles = handlesOf(tracks);
        metadb_handle_list unread;
        for (size_t i = 0; i < handles.get_count(); ++i) {
            metadb_info_container::ptr info;
            if (!handles[i]->get_info_ref(info) || info->info().get_length() <= 0) unread.add_item(handles[i]);
        }
        if (unread.get_count() > 0) rereadInfo(unread);
    } catch (...) {
        console::error("[Cloud Streamer] Could not read the info of search results");
    }
}

CloudSourceEngine* makeEngine(CloudService service) {
    CloudSourceHooks hooks;
    hooks.start = [site = service == CloudService::Mixcloud ? SearchSite::Mixcloud : SearchSite::SoundCloud](
                      const std::string& query, int maxResults, int timeoutSeconds, SearchCompletion completion) {
        return cloud().searches.start(query, site, SearchClient::Provider, maxResults, timeoutSeconds, std::move(completion));
    };
    hooks.networkDown = [] { return !cloud().reachability->online(); };
    hooks.seed = [](const CloudTrack& track) { seedMetadata(*cloud().metadata, *cloud().thumbnails, track, false); };
    hooks.makeHandle = makeHandle;
    hooks.loadInfo = loadInfo;
    hooks.log = [](const std::string& line) { cloud().console->line(line); };
    return new CloudSourceEngine(service, cloud().executor, std::move(hooks));
}

} // anonymous namespace

CloudSourceEngine& engineFor(CloudService service) {
    static CloudSourceEngine* const mixcloud = makeEngine(CloudService::Mixcloud);
    static CloudSourceEngine* const soundcloud = makeEngine(CloudService::SoundCloud);
    return service == CloudService::Mixcloud ? *mixcloud : *soundcloud;
}

CloudSourceState sourceState(CloudService service) {
    // Mixcloud searches without yt-dlp.
    const bool ytDlpUsable =
        service != CloudService::SoundCloud || cloud().ytDlp.isValidBinary(cloud().config->getYtDlpPath());
    return stateFor(service, ytDlpUsable, !cloud().reachability->online());
}

metadb_handle_list handlesOf(const TrackHandles& tracks) {
    metadb_handle_list out;
    for (const TrackHandle& track : tracks) out.add_item(*static_cast<const metadb_handle_ptr*>(track.get()));
    return out;
}

void shutdownCloudSources() {
    // Makes the engines if nothing was searched, so a late search is silent too.
    engineFor(CloudService::Mixcloud).shutdown();
    engineFor(CloudService::SoundCloud).shutdown();
}

JL_COMPONENT_END
