//
//  Main.mm
//  foo_jl_cloud_streamer_mac
//
//  Component registration and initialization
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "CloudSourceProvider.h"
#include "../../../../shared/version.h"
#include "../Core/CloudConfig.h"
#include "../Core/StreamCache.h"
#include "../Core/MetadataCache.h"
#include "../Core/ThumbnailCache.h"
#include "../Services/StreamResolver.h"
#include "../Services/YtDlpProcess.h"
#import "../Services/CloudSearchService.h"
#import "../UI/CloudPreferencesController.h"
#import "../UI/CloudBrowserController.h"

// Early static initialization check (runs when dylib loads)
namespace {
    struct EarlyInit {
        EarlyInit() {
            // This prints when the dylib is loaded, before any services are registered
            fprintf(stderr, "[Cloud Streamer] Binary loaded\n");
        }
    };
    static EarlyInit g_earlyInit;
}

// Component registration
JL_COMPONENT_ABOUT(
    "Cloud Streamer",
    CLOUD_STREAMER_VERSION,
    "Stream Mixcloud, SoundCloud and YouTube content directly in your playlist.\n"
    "Requires yt-dlp (a Homebrew install is detected automatically).\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Plays Mixcloud, SoundCloud and YouTube links\n"
    "- Search panel for SoundCloud, Mixcloud and YouTube\n"
    "- Mixcloud and SoundCloud in SimPlaylist's search\n"
    "- Add results by double-click, Enter or drag to a playlist\n"
    "- Title, artist, date, genre and duration tags\n"
    "- Cover art from track thumbnails\n"
    "- Mixcloud tracklists and YouTube chapters stored as a CUE sheet\n"
    "- Cached stream URLs, metadata and thumbnails"
);

// Validate bundle filename
VALIDATE_COMPONENT_FILENAME("foo_jl_cloud_streamer.component");

namespace {

// Initialization handler
class CloudStreamerInit : public initquit {
public:
    void on_init() override {
        using namespace cloud_streamer;

        // Initialize caches
        MetadataCache::shared().initialize();
        ThumbnailCache::shared().initialize();

        // Initialize resolver
        StreamResolver::shared().initialize();

        // Detect yt-dlp if not configured
        std::string ytdlpPath = CloudConfig::getYtDlpPath();
        if (ytdlpPath.empty()) {
            std::string detected = CloudConfig::detectYtDlpPath();
            if (!detected.empty()) {
                CloudConfig::setYtDlpPath(detected);
                logDebug("Auto-detected yt-dlp at: " + detected);
            }
        }

        console::info("[Cloud Streamer] Component loaded");
    }

    void on_quit() override {
        using namespace cloud_streamer;

        // First, so no search source calls its host from here on
        shutdownCloudSources();

        // Aborts every search; none is delivered or started during the rest of quit
        [[CloudSearchService shared] shutdown];

        // Stops searches and stream lookups; a free function, so quit never waits on the wrapper
        terminateYtDlpProcessesForQuit();

        // Shutdown services
        StreamResolver::shared().shutdown();

        // Shutdown caches (saves metadata to disk)
        ThumbnailCache::shared().shutdown();
        MetadataCache::shared().shutdown();
        StreamCache::shared().shutdown();

        console::info("[Cloud Streamer] Component unloading");
    }
};

FB2K_SERVICE_FACTORY(CloudStreamerInit);

} // anonymous namespace

// Preferences page registration
namespace {

class cloud_streamer_preferences_page : public preferences_page {
public:
    service_ptr instantiate() override {
        @autoreleasepool {
            return fb2k::wrapNSObject(
                [[CloudPreferencesController alloc] init]
            );
        }
    }

    const char* get_name() override {
        return "Cloud Streamer";
    }

    GUID get_guid() override {
        return guid_cloud_streamer_preferences;
    }

    GUID get_parent_guid() override {
        return preferences_page::guid_tools;
    }
};

preferences_page_factory_t<cloud_streamer_preferences_page> g_prefs_factory;

} // anonymous namespace

// Cloud Browser UI Element registration
namespace {

// Cloud Browser GUID
// {86DBA3F9-AD73-47E7-829F-0D2C5B9E0D01}
static const GUID g_guid_cloud_browser = {
    0x86dba3f9, 0xad73, 0x47e7, { 0x82, 0x9f, 0x0d, 0x2c, 0x5b, 0x9e, 0x0d, 0x01 }
};

class cloud_browser_ui_element : public ui_element_mac {
public:
    // Create instance of the controller
    service_ptr instantiate(service_ptr arg) override {
        @autoreleasepool {
            CloudBrowserController* controller = [[CloudBrowserController alloc] init];
            return fb2k::wrapNSObject(controller);
        }
    }

    // Match by name for layout editor
    bool match_name(const char* name) override {
        return JLMatchesLayoutName(name);
    }

    // Display name in layout editor
    fb2k::stringRef get_name() override {
        return fb2k::makeString("Cloud Browser");
    }

    // Unique GUID
    GUID get_guid() override {
        return g_guid_cloud_browser;
    }
};

FB2K_SERVICE_FACTORY(cloud_browser_ui_element);

} // anonymous namespace
