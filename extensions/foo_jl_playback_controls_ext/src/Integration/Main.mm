//
//  Main.mm
//  foo_jl_playback_controls_ext
//
//  Component registration and entry point
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "PreferencesPage.h"
#include "../../../../shared/version.h"
#import "../UI/PlaybackControlsController.h"
#import "../UI/PlaybackControlsPreferences.h"
#include "playback_controls/fb2k/ControlsHost.h"
#include "playback_controls/fb2k/SdkPlayer.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    "Playback Controls",
    PLAYBACK_CONTROLS_VERSION,
    "Playback controls that you arrange yourself.\n\n"
    "Layout element: " JL_LAYOUT_NAME " (parameter: " JL_LAYOUT_PARAMETERS ")\n"
    "(playback-controls with a hyphen is the built-in element)\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Buttons, volume, seek slider, times, track text and cover, in up to three rows\n"
    "- Playback order, output, DSP and ReplayGain lists\n"
    "- Any menu command as a button\n"
    "- Add, move and group the controls by dragging or by keyboard, with undo\n"
    "- Several arrangements, one for each panel, also in JL Shell\n"
    "- Controls that don't fit move into a \"...\" menu"
);

// Validate bundle filename
VALIDATE_COMPONENT_FILENAME("foo_jl_playback_controls.component");

// UI Element registration
namespace {

// UI Element GUID. Up to 0.2.0 it was Playlist Organizer's, and JL Shell, which tells elements apart by it, could leave
// one of the two out. Layouts name the element and don't hold this.
// {BBCB8D76-D963-40A7-9976-FD9043AEFFFF}
static const GUID g_guid_playback_controls =
    {0xbbcb8d76, 0xd963, 0x40a7, {0x99, 0x76, 0xfd, 0x90, 0x43, 0xae, 0xff, 0xff}};

class playback_controls_ui_element : public ui_element_mac {
public:
    service_ptr instantiate(service_ptr arg) override {
        @autoreleasepool {
            NSDictionary<NSString*, NSString*>* params = nil;

            if (arg.is_valid()) {
                id obj = fb2k::unwrapNSObject(arg);
                if ([obj isKindOfClass:[NSDictionary class]]) {
                    params = (NSDictionary<NSString*, NSString*>*)obj;
                }
            }

            PlaybackControlsController* controller =
                [[PlaybackControlsController alloc] initWithParameters:params];
            return fb2k::wrapNSObject(controller);
        }
    }

    bool match_name(const char* name) override {
        return JLMatchesLayoutName(name);
    }

    fb2k::stringRef get_name() override {
        return fb2k::makeString("Playback Controls");
    }

    GUID get_guid() override {
        return g_guid_playback_controls;
    }
};

FB2K_SERVICE_FACTORY(playback_controls_ui_element);

} // anonymous namespace

// Preferences page registration
namespace {

class playback_controls_preferences_page : public preferences_page {
public:
    service_ptr instantiate() override {
        @autoreleasepool {
            namespace controls = jl::playback_controls;
            return fb2k::wrapNSObject([[PlaybackControlsPreferences alloc] initWithShared:controls::panelShared()
                                                                                    player:std::make_unique<controls::SdkPlayer>()
                                                                            shellInstalled:controls::shellInstalled()]);
        }
    }

    const char* get_name() override {
        return "Playback Controls";
    }

    GUID get_guid() override {
        return kPlaybackControlsPreferencesPage;
    }

    GUID get_parent_guid() override {
        return preferences_page::guid_display;
    }
};

preferences_page_factory_t<playback_controls_preferences_page> g_preferences_page;

} // anonymous namespace
