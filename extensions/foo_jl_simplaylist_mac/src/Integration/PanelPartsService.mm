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
#include "HostServices.h"
#include "LayoutCache.h"
#import "PlaylistCallbacks.h"
#include "PlaylistKindsService.h"
#include "PlayRouterService.h"
#include "SdkPlaylistHost.h"
#include "Services.h"
#include "SimPlaylistSettingsLoader.h"
#include "simplaylist/ComponentNames.h"
#include "simplaylist/SettingsReader.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/fb2k/LocalCorpus.h"

#include <unistd.h>

namespace simplaylist {

namespace {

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
        made->closing = &hostQuitGate();
        made->notices = &simplaylistNotices();
        made->columns = &columnStore();
        made->covers = &coverSource();
        made->callbacks = &panelCallbacks();
        made->panels = &openPanels();
        made->browsing = &browsingVerbs();
        made->kinds = &playlistKindsReader();
        made->layouts = &profileLayouts();
        made->host = [] { return std::make_shared<SdkPlaylistHost>(); };
        made->activity = &backgroundBuildActivity();
        made->buildClock = buildClockSeconds;
        made->grouping = activeGroupingPatterns;
        made->findText = search::ownSearchText;
        made->mayWrite = [](const std::string &path) { return access(path.c_str(), W_OK) == 0; };
        made->component = componentGuidText();
        return new std::shared_ptr<const jl::simplaylist::PanelParts>(std::move(made));
    }();
    return *parts;
}

}  // namespace simplaylist
