#include "cloud_streamer/fb2k/CloudLinkResolver.h"
#include "cloud_streamer/URLUtils.h"
#include "cloud_streamer/fb2k/CloudHost.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// Main thread. Reads the info of an added link again, now that it is in the cache.
static void rereadLink(const std::string& internalURL) {
    try {
        metadb_handle_list items;
        items.add_item(metadb::get()->handle_create(make_playable_location(internalURL.c_str(), 0)));
        rereadInfo(items);
    } catch (...) {
        console::error("[Cloud Streamer] Could not read the info of an added link");
    }
}

bool CloudLinkResolver::is_our_path(const char* p_path, const char*) {
    if (!p_path || !*p_path) return false;

    std::string path(p_path);
    ParsedCloudURL parsed = URLUtils::parseURL(path);

    // Only accept track URLs from the supported services
    if (parsed.service == CloudService::Unknown) {
        return false;
    }

    // Reject profiles and playlists
    if (parsed.type == JLCloudURLType::Profile ||
        parsed.type == JLCloudURLType::Playlist) {
        cloud().debug->line("CloudLinkResolver: rejected non-track URL: " + path);
        return false;
    }

    // Accept tracks and DJ sets
    if (parsed.type == JLCloudURLType::Track ||
        parsed.type == JLCloudURLType::DJSet) {
        cloud().debug->line("CloudLinkResolver: accepting " + path);
        return true;
    }

    return false;
}

void CloudLinkResolver::resolve(service_ptr_t<file>,
                                 const char* p_path,
                                 pfc::string_base& p_out,
                                 abort_callback&) {
    if (!p_path || !*p_path) {
        pfc::throw_exception_with_message<exception_io_data>("Empty URL");
    }

    std::string path(p_path);
    ParsedCloudURL parsed = URLUtils::parseURL(path);

    if (parsed.service == CloudService::Unknown) {
        pfc::throw_exception_with_message<exception_io_data>("Unsupported URL");
    }

    // Convert web URL to internal scheme
    std::string internalURL;
    if (URLUtils::isInternalScheme(path)) {
        // Already internal scheme
        internalURL = path;
    } else {
        // Convert from web URL
        internalURL = URLUtils::webURLToInternalScheme(path);
    }

    if (internalURL.empty()) {
        pfc::throw_exception_with_message<exception_io_data>("Failed to convert URL to internal scheme");
    }

    p_out = internalURL.c_str();
    cloud().debug->line("CloudLinkResolver: resolved " + path + " -> " + internalURL);

    // Trigger prefetch in background. A YouTube address holds no title, so the
    // playlist shows the video's id until the prefetch brings one.
    std::function<void()> onResolved;
    if (parsed.service == CloudService::YouTube) onResolved = [internalURL] { rereadLink(internalURL); };
    cloud().resolver.prefetch(internalURL, onResolved);
}

// Service registration
static service_factory_single_t<CloudLinkResolver> g_cloudLinkResolver;

JL_COMPONENT_END
