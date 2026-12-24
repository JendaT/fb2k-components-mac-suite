//
//  Main.mm
//  foo_jl_tidal_mac
//
//  Component registration and initialization
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"
#include "tidal/fb2k/TidalConfig.h"
#include "../Core/KeychainHelper.h"
#include "../Core/StreamCache.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalQuit.h"
#include "TidalDashCache.h"
#include "TidalLibrarySaver.h"
#include "TidalLookupService.h"
#include "TidalPrefsGuid.h"
#include "TidalSourceProvider.h"
#include "../API/TidalAPI.h"
#include "../Services/TidalAlbumArtistStore.h"
#include "../Services/TidalAuthService.h"
#include "../Services/TidalStreamResolver.h"
#import "../UI/TidalPreferencesController.h"
#import "../UI/TidalBrowserController.h"
#import "../UI/TidalDownloadPanel.h"

#ifdef DEBUG
// Early static initialization check (runs when dylib loads)
namespace {
    struct EarlyInit {
        EarlyInit() {
            fprintf(stderr, "[Tidal] Binary loaded\n");
        }
    };
    static EarlyInit g_earlyInit;
}
#endif

// Component registration
JL_COMPONENT_ABOUT(
    "Tidal Integration",
    TIDAL_VERSION,
    "Stream Tidal tracks in your playlists and browse the Tidal catalog.\n"
    "Requires a Tidal account; quality depends on your subscription.\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Sign in with a device code; tokens stored in Keychain\n"
    "- Plays tidal:// and tidal.com track links\n"
    "- Quality from 96 kbps AAC up to 24-bit/192 kHz FLAC\n"
    "- Steps down in quality on DRM or subscription limits\n"
    "- Hi-res tracks start while they download\n"
    "- Prefetches the next track to cut start delay\n"
    "- Search tracks, albums and artists\n"
    "- Browse favorite tracks, albums and playlists\n"
    "- Drag tracks or whole albums into playlists\n"
    "- Pin a quality per playlist entry\n"
    "- Playlist import and pull/push sync with Tidal, including its folders\n"
    "- Track tags (album artist, ISRC, BPM, date, copyright, ReplayGain) and cover art\n"
    "- BPM and key lookup for other components"
);

// Validate bundle filename
VALIDATE_COMPONENT_FILENAME("foo_jl_tidal.component");

namespace {

// Initialization handler
class TidalInit : public initquit {
public:
    void on_init() override {
        using namespace tidal;

        // Route the Foundation-only logging funnel to the fb2k console and
        // sync the debug-flag cache from the stored pref. Before this point
        // logging is a no-op (TidalLog has no SDK dependency by design).
        setLogBackend([](LogLevel level, const char* message) {
            if (level == LogLevel::Error) {
                console::error(message);
            } else {
                console::info(message);
            }
        });
        refreshDebugLoggingCache();

        // Album artists, from every album record TIDAL sends.
        [JLTidalAPI shared].albumNoter = ^(NSArray<JLTidalAlbum *> *albums) {
            [[JLTidalAlbumArtistStore shared] noteAlbums:albums];
        };

        // Load stored session from Keychain
        [[JLTidalAuthService shared] loadStoredSession];

        // The downloads window follows the saver from here on.
        [JLTidalDownloadPanel install];

        if ([[JLTidalAuthService shared] isAuthenticated]) {
            logInfo("Component loaded (authenticated)");
        } else {
            logInfo("Component loaded (not authenticated - configure in Preferences)");
        }
    }

    void on_quit() override {
        using namespace tidal;
        // First: from here on the search and resolve services deliver nothing.
        setQuitting();
        // SimPlaylist's searches: waits for the worker that touches metadb.
        shutdownSourceProvider();
        logInfo("Component unloading");

        // Shut down services while fb2k infrastructure is still alive.
        // If deferred to static destructors, configStore will already be
        // torn down and any logDebug/configStore access will uBugCheck.
        // Cancel in-flight requests first: their completions read config and
        // log, and a response landing after teardown would re-enter services
        // that are already gone.
        // Lookups first: their answers land through the API's completions.
        shutdownLookupService();
        [[JLTidalAPI shared] cancelAllRequests];
        [[JLTidalStreamResolver shared] shutdown];
        [[JLTidalDashCache shared] shutdown];
        [[JLTidalLibrarySaver shared] shutdown];

        // Drop the console backend so logging from static destructors
        // becomes a no-op instead of touching torn-down fb2k services.
        setLogBackend(nullptr);
    }
};

FB2K_SERVICE_FACTORY(TidalInit);

} // anonymous namespace

// Preferences page registration
namespace {

class tidal_preferences_page : public preferences_page {
public:
    service_ptr instantiate() override {
        @autoreleasepool {
            return fb2k::wrapNSObject(
                [[JLTidalPreferencesController alloc] init]
            );
        }
    }

    const char* get_name() override {
        return "Tidal";
    }

    GUID get_guid() override {
        return tidal::kTidalPrefsGuid;
    }

    GUID get_parent_guid() override {
        return preferences_page::guid_tools;
    }
};

preferences_page_factory_t<tidal_preferences_page> g_tidal_prefs_factory;

} // anonymous namespace

// UI Element service registration (Tidal Browser panel)
namespace {

// {B3A4D5E6-F789-4A5B-8C1D-2E3F4A5B6C7D}
static const GUID g_guid_tidal_browser = {
    0xB3A4D5E6, 0xF789, 0x4A5B,
    {0x8C, 0x1D, 0x2E, 0x3F, 0x4A, 0x5B, 0x6C, 0x7D}
};

class tidal_browser_ui_element : public ui_element_mac {
public:
    service_ptr instantiate(service_ptr arg) override {
        @autoreleasepool {
            JLTidalBrowserController *controller = [[JLTidalBrowserController alloc] init];
            return fb2k::wrapNSObject(controller);
        }
    }

    bool match_name(const char* name) override {
        return JLMatchesLayoutName(name);
    }

    fb2k::stringRef get_name() override {
        return fb2k::makeString("Tidal Browser");
    }

    GUID get_guid() override {
        return g_guid_tidal_browser;
    }
};

FB2K_SERVICE_FACTORY(tidal_browser_ui_element);

} // anonymous namespace
