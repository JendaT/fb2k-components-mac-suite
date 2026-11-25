//
//  Main.mm
//  foo_jl_shell
//
//  Component declaration and UI element registration for the JL Shell
//  prototype (Phase 0 spike, docs/design/2026-10-30-jl-shell.md).
//

#import "../UI/JLShellController.h"
#import "../UI/JLShellHost.h"
#include <foobar2000/SDK/foobar2000.h>
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "ShellGuids.h"

// {F98B565F-C40A-4B98-9EA8-49D1DF21EE65}
const GUID g_guid_jl_shell_element = {
    0xf98b565f, 0xc40a, 0x4b98, { 0x9e, 0xa8, 0x49, 0xd1, 0xdf, 0x21, 0xee, 0x65 }
};

namespace {

JL_COMPONENT_ABOUT(
    "JL Shell (prototype)",
    SHELL_VERSION,
    "Prototype of a full-window interface that hosts JL components in a fixed, "
    "resizable layout: sidebar, pages, inspector and a transport bar.\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Parameters: " JL_LAYOUT_PARAMETERS "\n\n"
    "Spike build: logs live-resize frame cadence to the console as [JL Shell] lines."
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

// Spike instrument: once every component has registered, log which layout
// names a shell slot can host. Runs whether or not the shell is in the layout.
class jl_shell_initquit : public initquit {
public:
    void on_init() override {
        dispatch_async(dispatch_get_main_queue(), ^{
            JLShellLogElementCensus();
        });
    }
    void on_quit() override {}
};

FB2K_SERVICE_FACTORY(jl_shell_initquit);

} // namespace
