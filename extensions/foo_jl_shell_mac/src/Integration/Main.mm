//
//  Main.mm
//  foo_jl_shell
//
//  Component declaration and UI element registration for JL Shell
//  (docs/design/2026-10-30-jl-shell.md). The Preferences page registers
//  itself in UI/JLShellPreferences.mm.
//

#import "ActivePlaylistWatch.h"
#import "../UI/JLShellController.h"
#import "../UI/JLShellHost.h"
#import "../UI/JLShellWindowChrome.h"
#include <foobar2000/SDK/foobar2000.h>
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "ShellGuids.h"

// {F98B565F-C40A-4B98-9EA8-49D1DF21EE65}
const GUID g_guid_jl_shell_element = {
    0xf98b565f, 0xc40a, 0x4b98, { 0x9e, 0xa8, 0x49, 0xd1, 0xdf, 0x21, 0xee, 0x65 }
};

// {8127E20B-9CD2-4762-B9E3-0974AF3208F4}
const GUID g_guid_jl_shell_prefs_page = {
    0x8127e20b, 0x9cd2, 0x4762, { 0xb9, 0xe3, 0x09, 0x74, 0xaf, 0x32, 0x08, 0xf4 }
};

namespace {

JL_COMPONENT_ABOUT(
    "JL Shell (preview)",
    SHELL_VERSION,
    "A full-window interface that hosts JL components in a fixed, resizable "
    "layout: sidebar, pages, inspector and a player bar.\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Parameters: " JL_LAYOUT_PARAMETERS "\n"
    "Preferences: " JL_PREFERENCES_PATH
);

class jl_shell_ui_element : public ui_element_mac {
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
            JLShellController* controller = [[JLShellController alloc] initWithParameters:params];
            return fb2k::wrapNSObject(controller);
        }
    }

    bool match_name(const char* name) override {
        return JLMatchesLayoutName(name);
    }

    fb2k::stringRef get_name() override {
        return fb2k::makeString("JL Shell");
    }

    GUID get_guid() override {
        return g_guid_jl_shell_element;
    }
};

FB2K_SERVICE_FACTORY(jl_shell_ui_element);

/// On quit, the toolbars Compact hid are shown again before foobar2000
/// saves its window state, and shells drop their service callbacks, the
/// active playlist's (S5) included.
class jl_shell_initquit : public initquit {
public:
    void on_init() override {}
    void on_quit() override {
        @autoreleasepool {
            JLShellBeginQuit();
            JLShellStopFollowingActivePlaylist();
        }
    }
};

FB2K_SERVICE_FACTORY(jl_shell_initquit);

} // namespace
