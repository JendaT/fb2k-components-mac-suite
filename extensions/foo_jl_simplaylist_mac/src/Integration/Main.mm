//
//  Main.mm
//  foo_jl_simplaylist_mac
//
//  Component registration and SDK integration
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"
#include "../Core/OpenPathTimers.h"

#import "../UI/SimPlaylistView.h"
#import "../UI/SimPlaylistController.h"
#import "PlaylistCallbacks.h"
#include "simplaylist/fb2k/FileInfoReader.h"
#import "SearchPageShortcut.h"
#import "ShellDependency.h"
#import "../Core/GroupPresetStore.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    "SimPlaylist",
    SIMPLAYLIST_VERSION,
    "Simple playlist view for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Album grouping with cover art, configurable patterns\n"
    "- Three display styles: List, Rows and Grid, with a live preview\n"
    "- Four header display styles, disc subgroups\n"
    "- Panels bound to one playlist through their layout line\n"
    "- Built-in, component-provided and custom columns\n"
    "- Queue column; Q queues the selected tracks\n"
    "- Drag & drop reordering, drops from Finder and album list\n"
    "- Sort and Remove in the context menu, undo/redo\n"
    "- Remembers the scroll position of each playlist\n"
    "- Now playing highlight and Focus Playing Now\n"
    "- Keeps playback in its playlist while browsing the library\n"
    "- Keeps the library selection sorted, albums by date"
);

VALIDATE_COMPONENT_FILENAME("foo_jl_simplaylist.component");

// UI Element service registration (embeddable view)
namespace {
    // {8FE5C4B4-619D-4D89-8567-1D96C32E2162}
    static const GUID g_guid_simplaylist = {
        0x8FE5C4B4, 0x619D, 0x4D89,
        {0x85, 0x67, 0x1D, 0x96, 0xC3, 0x2E, 0x21, 0x62}
    };

    class simplaylist_ui_element : public ui_element_mac {
    public:
        service_ptr instantiate(service_ptr arg) override {
            SPL_MARK(instantiate);
            @autoreleasepool {
                // The layout parameters, as album art unwraps them. The controller parses them (PanelHostParams.h).
                NSDictionary* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) {
                        params = (NSDictionary*)obj;
                    }
                }

                SimPlaylistController* controller = [[SimPlaylistController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        // Layout editor recognizes components by name - support all variations
        // This ensures backward compatibility when renaming components
        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString("SimPlaylist");
        }

        GUID get_guid() override {
            return g_guid_simplaylist;
        }
    };

    FB2K_SERVICE_FACTORY(simplaylist_ui_element);
}

std::string simplaylist::componentGuidText() {
    return std::string(pfc::print_guid(g_guid_simplaylist).c_str());
}

// Initialization handler
namespace {

class simplaylist_init : public initquit {
public:
    void on_init() override {
        SPL_MARK(on_init);
        // The preset "Album artist - album / cover" goes into a stored preset list once (D356, P11-2), before a panel
        // reads the list; the active preset stays.
        [GroupPreset addAlbumArtistPresetOnce];
        SimPlaylistCallbackManager::instance().initCallbacks();
        // Try JL Shell's install (p9-design P9-10): jl_dependency's resume note, read once; acted on only after an
        // install from SimPlaylist's page. Nothing of the shell trial runs at launch (P9-D17).
        simplaylistResumeShellDependency();
        console::info("[SimPlaylist] Component initialized");
    }

    void on_quit() override {
        simplaylist::stopSearchPageShortcut();
        // The File Info panels' callbacks, while the host's services are there (FileInfoReader.h).
        simplaylist::fileInfoQuit();
        SimPlaylistCallbackManager::instance().shutdownCallbacks();
        console::info("[SimPlaylist] Component shutting down");
    }
};

FB2K_SERVICE_FACTORY(simplaylist_init);

}  // namespace
