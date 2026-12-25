//
//  Main.mm
//  foo_jl_shell
//
//  Component declaration and UI element registration for JL Shell
//  (docs/design/2026-10-30-jl-shell.md). The Preferences page registers
//  itself in UI/JLShellPreferences.mm.
//

#import "../UI/JLShellController.h"
#import "Bridge.h"
#include "Services.h"
#include <foobar2000/SDK/foobar2000.h>
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "fb2k/SdkServices.h"
#include "shell/fb2k/ShellContext.h"
#include "shell/fb2k/ShellGuids.h"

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
        return jl::shell::kShellElementGuid;
    }
};

FB2K_SERVICE_FACTORY(jl_shell_ui_element);

/// Objective-C exceptions stop at the SDK's callbacks as C++ ones do.
[[maybe_unused]] const bool g_foreignCatch = (jl::fb2kx::setForeignCatch(&jl::catchObjc), true);

[[maybe_unused]] const bool g_platform = (jl::shell::setPlatform({
    .executor = jl::makeExecutor(),
    .mouseButtonDown = [] { return NSEvent.pressedMouseButtons != 0; },
}), true);

} // namespace
