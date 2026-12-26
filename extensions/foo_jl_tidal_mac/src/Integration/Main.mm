//
//  Main.mm
//  foo_jl_tidal_mac
//
//  Component registration, and the parts of tidal/TidalComponent.h on the Mac
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalLookupService.h"
#include "tidal/fb2k/TidalPrefsGuid.h"
#include "tidal/fb2k/TidalSaver.h"
#include "../Core/TidalConvert.h"
#include "../Core/TidalNamespace.h"
#include "DecomposedNames.h"
#include "LookupCacheArchive.h"
#include "SharedDashCache.h"
#include "SyncMapArchive.h"
#include "../API/SharedRateLimiter.h"
#include "../API/TidalAPI.h"
#include "../API/TidalHttpClient.h"
#include "../Services/TidalAuthService.h"
#include "../Services/TidalSharedServices.h"
#import "../UI/TidalPreferencesController.h"
#import "../UI/TidalBrowserController.h"
#import "../UI/TidalDownloadPanel.h"
#import "../../../../shared/mac/Services.h"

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

namespace tidal {

static std::shared_ptr<jl::HttpClient> coverHttp() {
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = std::chrono::duration<double>(kCoverIdleTimeout).count();
    configuration.timeoutIntervalForResource = std::chrono::duration<double>(kCoverTotalTimeout).count();
    return std::make_shared<SessionHttpClient>(configuration);
}

// For the audio and covers of saved tracks.
static std::shared_ptr<jl::HttpClient> downloadHttp() {
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration defaultSessionConfiguration];
    configuration.timeoutIntervalForRequest = std::chrono::duration<double>(kDownloadIdleTimeout).count();
    configuration.timeoutIntervalForResource = std::chrono::duration<double>(kDownloadTotalTimeout).count();
    return std::make_shared<SessionHttpClient>(configuration);
}

static RefreshOutcome lastRefresh() {
    JLTidalAuthService *auth = [JLTidalAuthService shared];
    RefreshOutcome out;
    if (auth.lastRefreshError) out.error = jl::str(auth.lastRefreshError);
    out.wasTerminal = auth.lastRefreshWasTerminal;
    return out;
}

} // namespace tidal

JL_COMPONENT_BEGIN(tidal)

TidalPlatform tidalPlatform() {
    using namespace ::tidal;
    return {.api = [JLTidalAPI shared].core,
            .services = sharedServices(),
            .dash = sharedDashCache(),
            .coverHttp = coverHttp(),
            .executor = jl::makeExecutor(),
            .clock = jl::makeClock(),
            .syncMapFile = ::tidal::syncMapFile(),
            .lookupCacheFile = ::tidal::lookupCacheFile(),
            .downloadHttp = downloadHttp(),
            .files = decomposing(jl::makeFiles()),
            .processes = decomposing(jl::makeProcesses()),
            .temporaryFolder = jl::str(NSTemporaryDirectory()),
            .comesBefore = ::tidal::comesBefore,
            .hasSession = [] { return static_cast<bool>([JLTidalAuthService shared].hasSession); },
            .isAuthenticated = [] { return static_cast<bool>([JLTidalAuthService shared].isAuthenticated); },
            .lastRefresh = lastRefresh,
            .rateLimitDelay = rateLimitDelay,
            .loadStoredSession = [] { [[JLTidalAuthService shared] loadStoredSession]; },
            .openDownloads = [] { [JLTidalDownloadPanel install]; },
            .endLookups = [] { lookupEngine().shutdown(); },
            .closeClient = [] { [[JLTidalAPI shared] cancelAllRequests]; },
            .endDownloads = [] { librarySaver().shutdown(); }};
}

JL_COMPONENT_END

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
