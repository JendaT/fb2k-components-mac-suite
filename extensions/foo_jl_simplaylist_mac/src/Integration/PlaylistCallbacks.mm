//
//  PlaylistCallbacks.mm
//  foo_simplaylist_mac
//

#import "PlaylistCallbacks.h"
#import "../Core/AlbumArtCache.h"
#include "BackgroundLayoutBuilder.h"
#include "HostServices.h"
#include "PlaylistPolicies.h"
#include "LayoutCache.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/ShutdownGate.h"
#include "PlayRouterService.h"
#include "PlaylistKindsService.h"
#include "SdkPlaylistHost.h"
#include "SourceHost.h"
#import "StatusHost.h"
#import "WelcomeCoordinator.h"
#include "simplaylist/fb2k/PanelCallbacks.h"
#include "../Core/CoreNames.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

namespace {

class Parts final : public PanelCallbackParts {
public:
    void artMayHaveChanged(metadb_handle_list_cref tracks) override { [AlbumArtCache tracksDidChange:tracks]; }
    void browserMayHaveChanged() override { simplaylist::noteBrowserContent(); }
    void panelsMoved() override { simplaylistStatusQueuePanelsChanged(); }
    void playbackActivity() override { simplaylist::backgroundBuilderNoteActivity(); }

    void startPlayingGuard() override { simplaylist::startPlayingPlaylistGuard(); }
    void startLibrarySort() override { simplaylist::startLibrarySelectionSort(); }
    void startFinderOpen() override { simplaylist::startFinderOpenPolicy(); }
    void startRouter() override { simplaylist::startPlayRouter(); }
    void startKinds() override { simplaylist::startPlaylistKinds(); }

    void stopRouter() override { simplaylist::stopPlayRouter(); }
    void stopKinds() override { simplaylist::stopPlaylistKinds(); }
    void closeGate() override { simplaylist::hostShutdownGate().beginShutdown(); }
    void stopSorts() override { simplaylist::stopHeaderSortsForQuit(); }
    void stopSearch() override { simplaylist::search::stopSearchForQuit(); }
    void stopWelcome() override { simplaylist::stopWelcome(); }
    void stopStatus() override { simplaylistStopStatusForQuit(); }
    void stopArt() override { [AlbumArtCache stopLoadsForHostShutdown]; }
    void stopBuilder() override { simplaylist::stopBackgroundBuilderForQuit(); }
    void flushLayouts() override { simplaylist::flushLayoutCacheForQuit(); }
    void stopPlayingGuard() override { simplaylist::stopPlayingPlaylistGuard(); }
    void stopLibrarySort() override { simplaylist::stopLibrarySelectionSort(); }
    void stopFinderOpen() override { simplaylist::stopFinderOpenPolicy(); }
    size_t waitForWorkers(jl::Millis limit) override { return simplaylist::hostShutdownGate().waitForDrain(limit); }
};

// The probe's marks (OpenPathTimers.h).
class Trace final : public PanelCallbacksTrace {
public:
    void switchHeard() override { SPL_MARK(cb_switch); }
    void tagsBegin() override { SPL_BEGIN(metadb_cb); }
    void tagsEnd([[maybe_unused]] size_t tracks, [[maybe_unused]] bool fromHook, [[maybe_unused]] bool noted) override {
        SPL_END(metadb_cb, (int32_t)tracks, fromHook ? 1 : 0, noted ? 1 : 0);
    }
    void flushBegins() override { SPL_BEGIN(cb_flush); }
    void flushEnds() override { SPL_END(cb_flush); }
    // Each with how many notes it stands for. h_metadb's a is the tracks in all its notes, and b the notes. The h_* item
    // marks count the panels' own callback's notes, b_edits the watched playlists'.
    void flushed(const PlaylistChanges &changes, [[maybe_unused]] size_t tracks) override {
        [[maybe_unused]] const FlushMarkCounts marks = flushMarkCounts(changes);
        if (marks.added > 0) SPL_MARK(h_added, (int32_t)marks.added);
        if (marks.removed > 0) SPL_MARK(h_removed, (int32_t)marks.removed);
        if (marks.reordered > 0) SPL_MARK(h_reordered, (int32_t)marks.reordered);
        if (marks.modified > 0) SPL_MARK(h_modified, (int32_t)marks.modified);
        if (marks.boundEdits > 0) SPL_MARK(b_edits, (int32_t)marks.boundEdits);
        if (changes.trackChanges > 0) SPL_MARK(h_metadb, (int32_t)tracks, (int32_t)changes.trackChanges);
    }
    void gateClosed() override { SPL_MARK(gate_closed); }
    void waitBegins() override { SPL_BEGIN(quit_wait); }
    void waitEnded([[maybe_unused]] size_t stillRunning) override {
        SPL_END(quit_wait, (int32_t)stillRunning);
#if SIMPLAYLIST_PROBE
        // The probe's own on_quit writes its last events, and the host decides which of the two
        // comes first. This way the wait reaches the file either way.
        spl_probe::flush(nullptr);
#endif
    }
};

// Never destroyed, so a panel let go of at exit still finds its watch.
PanelCallbacks &callbacks() {
    static PanelCallbacks *held = new PanelCallbacks({
        simplaylist::hostExecutor(),
        simplaylist::hostQuitGate(),
        simplaylist::openPanels(),
        *new Parts(),
        *new Trace(),
        simplaylist::profileLayouts(),
        simplaylist::playlistNotes(),
    });
    return *held;
}

}  // namespace

simplaylist::PanelCallbacks &simplaylist::panelCallbacks() { return callbacks(); }

simplaylist::PlaylistNotesService &simplaylist::playlistNotes() {
    static auto *const notes = new PlaylistNotesService(   // never destroyed
        hostExecutor(), [](const PlaylistRef &ref) { return SdkPlaylistHost().roleOf(ref); });
    return *notes;
}

simplaylist::OpenPanels &simplaylist::openPanels() {
    static OpenPanels *const panels = new OpenPanels([] { return SdkPlaylistHost().activePlaylist(); });   // never destroyed
    return *panels;
}

SimPlaylistCallbackManager& SimPlaylistCallbackManager::instance() {
    static SimPlaylistCallbackManager manager;
    return manager;
}

bool SimPlaylistCallbackManager::isWatched(const simplaylist::PlaylistRef &ref) const {
    return callbacks().events().isWatched(ref);
}

void SimPlaylistCallbackManager::onSelectionChanged() { callbacks().selectionChanged(); }
void SimPlaylistCallbackManager::flushPendingNow() { callbacks().events().flush(); }
bool SimPlaylistCallbackManager::changesPending() const { return callbacks().events().pending(); }
void SimPlaylistCallbackManager::initCallbacks() { callbacks().start(); }
void SimPlaylistCallbackManager::shutdownCallbacks() { callbacks().quit(); }
void SimPlaylistCallbackManager::onShutdown() { callbacks().events().quitPanels(); }
