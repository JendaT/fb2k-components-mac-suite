//
//  BackgroundLayoutBuilder.mm
//  foo_simplaylist_mac
//
//  See BackgroundLayoutBuilder.h.
//

#include "BackgroundLayoutBuilder.h"

#import "../UI/SimPlaylistController.h"
#import "../Core/AlbumArtCache.h"
#import "PlaylistCallbacks.h"
#include "../Core/BackgroundBuildClock.h"
#include "../Core/ShutdownGate.h"
#include "HostServices.h"
#include "LayoutCache.h"
#include "SdkPlaylistHost.h"
#include "Services.h"
#include "simplaylist/fb2k/BackgroundBuildHost.h"
#if SIMPLAYLIST_PROBE
#include "../Core/OpenPathTimers.h"
#endif

#include <time.h>

namespace simplaylist {

namespace {

// Never destroyed, as a worker may outlast on_quit's wait.
jl::Files &builderFiles() {
    static auto *const files = new std::shared_ptr<jl::Files>(jl::makeFiles());
    return **files;
}

class PanelBuildHost final : public BackgroundBuildHost {
public:
    PanelBuildHost() : BackgroundBuildHost(profileLayouts(), builderFiles()) {}

    bool enabled() override {
#if SIMPLAYLIST_PROBE
        if (SPL_PROBE_ARMED() && !probeEnabled) return false;
#endif
        return kBackgroundBuilderEnabled;
    }
    double now() override { return buildClockSeconds(); }
    BackgroundBuilder::Panels panels() override {
        BackgroundBuilder::Panels all = openPanels().forBuilder();
        for (SimPlaylistController *panel in SimPlaylistCallbackManager_controllers()) {
            all.specs.push_back([panel backgroundBuildSpec]);
            if (![panel isIdleForBackgroundBuild]) all.idle = false;
        }
        return all;
    }
    // It takes the cache's lock.
    bool isWaitingForArtInView() override { return [[AlbumArtCache sharedCache] isWaitingForArtInView]; }
    uint64_t threadMicroseconds() override { return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1000; }

#if SIMPLAYLIST_PROBE
    std::optional<PlaylistRef> first() override {
        if (probeFirst.empty()) return std::nullopt;
        return playlistRefAt(playlist_manager::get()->find_playlist(probeFirst.c_str()));
    }
    bool probeEnabled = false;
    std::string probeFirst;
#endif

protected:
    SdkPlaylists &host() override { return m_playlists; }
    bool isWatched(const PlaylistRef &ref) override { return SimPlaylistCallbackManager::instance().isWatched(ref); }

private:
    SdkPlaylistHost m_playlists;
};

struct Process {
    PanelBuildHost host;
    BackgroundBuilder builder{host, hostExecutor(), hostQuitGate(), backgroundBuildActivity()};
};

Process &process() {
    // Never destroyed: a worker that outlasts on_quit's wait still hands main its answer, which finds nothing to do.
    static auto *made = new Process();
    return *made;
}

}  // namespace

BackgroundBuilder *backgroundBuilder() { return &process().builder; }

void backgroundBuilderNoteOpen(const std::optional<PlaylistRef> &ref) { process().builder.noteOpen(ref); }

void backgroundBuilderNoteActivity() { backgroundBuildActivity().note(buildClockSeconds()); }

void backgroundBuilderNoteEdited(const PlaylistRef &ref) { process().builder.noteEdited(ref); }

void stopBackgroundBuilderForQuit() { process().builder.stopForQuit(); }

#if SIMPLAYLIST_PROBE

void probeEnableBackgroundBuilder(const std::string &firstName) {
    process().host.probeEnabled = true;
    process().host.probeFirst = firstName;
    process().builder.enabledNow();
}

BackgroundBuilderProbeState probeBackgroundBuilderState() {
    return {process().builder.progress(), process().host.enabled()};
}

#endif

}  // namespace simplaylist
