//
//  PanelPartsService.mm
//  foo_simplaylist_mac
//

#include "PanelPartsService.h"

#import "../Core/AlbumArtCache.h"
#include "../Core/BackgroundBuildClock.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/ShutdownGate.h"
#include "BackgroundLayoutBuilder.h"
#include "HostServices.h"
#include "LayoutCache.h"
#if SIMPLAYLIST_PROBE
#include "../Core/OpenPathTimers.h"
#import "OpenPathProbe.h"
#endif
#import "PlaylistCallbacks.h"
#include "PlaylistKindsService.h"
#include "PlayRouterService.h"
#include "SdkPlaylistHost.h"
#include "Services.h"
#include "SourceHost.h"
#import "StatusHost.h"
#include "SimPlaylistSettingsLoader.h"
#import "../UI/SimPlaylistNoteDialogs.h"
#include "simplaylist/ComponentNames.h"
#include "simplaylist/SettingsReader.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/fb2k/LocalCorpus.h"

#include <unistd.h>

namespace simplaylist {

namespace {

// UI/SimPlaylistPreferences.mm's, SimPlaylistBehaviorPreferences.mm's and SimPlaylistCustomColumnsPreferences.mm's.
constexpr GUID kMainPage = {0x8a9e2c41, 0x3b7d, 0x4f52, {0x9e, 0x1a, 0x5c, 0x8b, 0x3d, 0x6f, 0x4e, 0x2a}};
constexpr GUID kBehaviorPage = {0x9279f7a9, 0x2f15, 0x46e0, {0xa7, 0x8b, 0xc5, 0xf7, 0x9d, 0x1d, 0x5b, 0x79}};
constexpr GUID kCustomColumnsPage = {0x7b8e1c32, 0x4a6d, 0x5e43, {0x8f, 0x2b, 0x6d, 0x9a, 0x4e, 0x7f, 0x5c, 0x3b}};

// One that is never destroyed, shared by those who hold it.
template <class T>
std::shared_ptr<T> held(T &lasting) {
    return std::shared_ptr<T>(std::shared_ptr<void>(), &lasting);
}

jl::Services services() {
    jl::Services made;
    made.clock = jl::makeClock();
    made.calendar = jl::makeCalendar();
    made.executor = held(hostExecutor());
    made.files = jl::makeFiles();
    made.settings = held(hostSettings());
    made.text = jl::makeTextMeasurer();
    made.prompts = jl::makePrompts();
    made.log = jl::fb2kx::makeConsoleLog("[SimPlaylist]");
    return made;
}

}  // namespace

std::shared_ptr<const jl::simplaylist::PanelParts> panelParts() {
    // Never destroyed: a panel let go of at exit still has it.
    static const auto *const parts = [] {
        auto made = std::make_shared<jl::simplaylist::PanelParts>();
        made->services = services();
        made->times = jl::makeCalendar({jl::DateStyle::None, jl::DateStyle::Short});
        made->datedTimes = jl::makeCalendar({jl::DateStyle::Short, jl::DateStyle::Short});
        made->closing = &hostQuitGate();
        made->notices = &simplaylistNotices();
        made->columns = &columnStore();
        made->covers = &coverSource();
        made->callbacks = &panelCallbacks();
        made->panels = &openPanels();
        made->status = statusFlow();
        made->builder = backgroundBuilder();
        made->search = search::searchHost();
        made->browsing = &browsingVerbs();
        made->kinds = &playlistKindsReader();
        made->noteDialogs = &noteDialogs();
        made->layouts = &profileLayouts();
        made->host = [] { return std::make_shared<SdkPlaylistHost>(); };
        made->activity = &backgroundBuildActivity();
        made->buildClock = buildClockSeconds;
        made->grouping = activeGroupingPatterns;
        made->findText = search::ownSearchText;
        made->mayWrite = [](const std::string &path) { return access(path.c_str(), W_OK) == 0; };
        made->mainPage = kMainPage;
        made->behaviorPage = kBehaviorPage;
        made->customColumnsPage = kCustomColumnsPage;
        made->component = componentGuidText();
#if SIMPLAYLIST_PROBE
        made->beforeRead = [](const jl::simplaylist::Cancelled &cancelled) {
            if (SPL_PROBE_ARMED()) spl_probe::holdDetectionWorker(cancelled);
        };
        made->styleAsked = notePlaylistKindsAdopt;
#endif
        return new std::shared_ptr<const jl::simplaylist::PanelParts>(std::move(made));
    }();
    return *parts;
}

}  // namespace simplaylist
