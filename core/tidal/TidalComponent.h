//
//  TidalComponent.h
//
//  The parts of the component as foobar2000 uses them, and the order in which
//  they start and end
//

#pragma once

#include "common/Process.h"
#include "tidal/AuthFlow.h"
#include "tidal/CoverStore.h"
#include "tidal/DashCache.h"
#include "tidal/LibraryLayout.h"
#include "tidal/LookupCache.h"
#include "tidal/SourceEngine.h"
#include "tidal/SyncMapStore.h"
#include "tidal/TidalServices.h"

JL_COMPONENT_BEGIN(tidal)

/// What the platform puts together. All of it has to work until the program
/// ends: requests may end while it does.
struct TidalPlatform {
    ApiClient api;
    const TidalServices &services;  // on `api`
    DashCache &dash;
    std::shared_ptr<HttpClient> coverHttp;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Clock> clock;
    SyncMapFile syncMapFile;
    LookupCacheFile lookupCacheFile;
    std::shared_ptr<HttpClient> downloadHttp;  // for tracks that are saved, and their covers
    std::shared_ptr<Files> files;
    std::shared_ptr<Processes> processes;
    std::string temporaryFolder;
    NameOrder comesBefore;  // names in the user's language

    // Any thread.
    SessionCheck hasSession;
    std::function<bool()> isAuthenticated;
    std::function<RefreshOutcome()> lastRefresh;
    std::function<double()> rateLimitDelay;  // seconds until TIDAL may be asked again; 0 = now

    // Main thread.
    Task loadStoredSession;
    Task openDownloads;   // the window of downloads follows them from here on
    Task endLookups;      // BPM and key for other components
    Task closeClient;     // the API client's close(), and the sign-in with it, see AuthFlow.h
    Task endDownloads;
};

/// Never destroyed: a static destructor would run after foobar2000's services
/// are gone.
class TidalComponent {
public:
    explicit TidalComponent(TidalPlatform platform);
    TidalComponent(const TidalComponent &) = delete;
    TidalComponent &operator=(const TidalComponent &) = delete;

    const TidalPlatform platform;
    CoverStore covers;

    /// SimPlaylist's searches and resolves. Main thread.
    SourceEngine &sourceEngine();

    /// Once foobar2000 is there, and when it quits, both with the console and
    /// the settings at work. Main thread.
    void start();
    void quit();

private:
    std::unique_ptr<SourceEngine> sourceEngine_;
};

JL_COMPONENT_END
