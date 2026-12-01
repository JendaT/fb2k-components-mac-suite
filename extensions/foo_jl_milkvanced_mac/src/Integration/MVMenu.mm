//
//  MVMenu.mm
//  foo_jl_milkvanced_mac
//
//  View > "Visualizer Window": toggles the standalone window. No key equivalent here;
//  ⇧⌥⌘V comes from ShellVanced's fb2k.toggleVisualizerWindow notification (a menu
//  shortcut would toggle twice).
//

#include "../fb2k_sdk.h"
#import "../UI/MVWindowController.h"

namespace {
    // {B17AAF49-80F0-49AC-9BBF-8FA333793B33}
    static const GUID kMVGuidMenuVisualizerWindow = {
        0xb17aaf49, 0x80f0, 0x49ac,
        {0x9b, 0xbf, 0x8f, 0xa3, 0x33, 0x79, 0x3b, 0x33}
    };

    class milkvanced_mainmenu : public mainmenu_commands {
    public:
        t_uint32 get_command_count() override { return 1; }

        GUID get_command(t_uint32 p_index) override {
            return p_index == 0 ? kMVGuidMenuVisualizerWindow : pfc::guid_null;
        }

        void get_name(t_uint32 p_index, pfc::string_base &p_out) override {
            if (p_index == 0) p_out = "Visualizer Window";
        }

        bool get_description(t_uint32 p_index, pfc::string_base &p_out) override {
            if (p_index != 0) return false;
            p_out = "Opens or closes the MilkVanced visualizer window.";
            return true;
        }

        GUID get_parent() override { return mainmenu_groups::view; }

        t_uint32 get_sort_priority() override { return sort_priority_base; }

        bool get_display(t_uint32 p_index, pfc::string_base &p_text, t_uint32 &p_flags) override {
            if (p_index != 0) return false;
            get_name(p_index, p_text);
            p_flags = [MVWindowController shared].isOpen ? flag_checked : 0;
            return true;
        }

        void execute(t_uint32 p_index, ctx_t) override {
            if (p_index != 0) return;
            @autoreleasepool {
                [[MVWindowController shared] toggleWindow];
            }
        }
    };

    static mainmenu_commands_factory_t<milkvanced_mainmenu> g_mvMainMenuFactory;
}
