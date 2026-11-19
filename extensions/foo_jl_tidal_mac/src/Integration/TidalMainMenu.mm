//
//  TidalMainMenu.mm
//  foo_jl_tidal_mac
//
//  Library > TIDAL > "Pull from TIDAL…" and "Push to TIDAL…": the browser
//  panel's Pull and Push buttons as main-menu commands, so they work
//  without the panel in the layout and can take a keyboard shortcut
//  (Preferences > Keyboard Shortcuts). Same flow as the buttons (preview,
//  Apply/Cancel, result) through JLTidalSyncRunner; the result shows in an
//  alert. Greyed when not signed in or while a sync runs.
//

#include "../fb2k_sdk.h"
#import <AppKit/AppKit.h>
#import "../Services/TidalAuthService.h"
#import "../UI/TidalSyncRunner.h"

namespace {

// {192D6F61-102A-42AA-855F-3BC1D10D4E22}
static const GUID g_guid_tidal_menu_group =
    { 0x192d6f61, 0x102a, 0x42aa, { 0x85, 0x5f, 0x3b, 0xc1, 0xd1, 0x0d, 0x4e, 0x22 } };
// {107E5EF9-CA5F-471D-B94B-5297F1F35F48}
static const GUID g_guid_cmd_pull =
    { 0x107e5ef9, 0xca5f, 0x471d, { 0xb9, 0x4b, 0x52, 0x97, 0xf1, 0xf3, 0x5f, 0x48 } };
// {4AC237A7-BF1B-4FEA-B809-9354A43F01DA}
static const GUID g_guid_cmd_push =
    { 0x4ac237a7, 0xbf1b, 0x4fea, { 0xb8, 0x09, 0x93, 0x54, 0xa4, 0x3f, 0x01, 0xda } };

static mainmenu_group_popup_factory g_tidal_menu_group(
    g_guid_tidal_menu_group, mainmenu_groups::library, mainmenu_commands::sort_priority_dontcare, "TIDAL");

enum : t_uint32 { kCmdPull = 0, kCmdPush = 1, kCmdCount = 2 };

class tidal_mainmenu_commands : public mainmenu_commands {
public:
    t_uint32 get_command_count() override { return kCmdCount; }

    GUID get_command(t_uint32 p_index) override {
        return p_index == kCmdPush ? g_guid_cmd_push : g_guid_cmd_pull;
    }

    void get_name(t_uint32 p_index, pfc::string_base &p_out) override {
        p_out = p_index == kCmdPush ? "Push to TIDAL\xE2\x80\xA6" : "Pull from TIDAL\xE2\x80\xA6";
    }

    bool get_description(t_uint32 p_index, pfc::string_base &p_out) override {
        p_out = p_index == kCmdPush
            ? "Sends the local TIDAL playlists to your TIDAL account (new playlists and added tracks), after a preview."
            : "Updates the TIDAL playlists in foobar2000 from your TIDAL account, after a preview.";
        return true;
    }

    GUID get_parent() override { return g_guid_tidal_menu_group; }

    bool get_display(t_uint32 p_index, pfc::string_base &p_text, t_uint32 &p_flags) override {
        bool shown = mainmenu_commands::get_display(p_index, p_text, p_flags);
        @autoreleasepool {
            if (![[JLTidalAuthService shared] hasSession] || [JLTidalSyncRunner shared].running) {
                p_flags |= flag_disabled;
            }
        }
        return shown;
    }

    void execute(t_uint32 p_index, service_ptr_t<service_base> p_callback) override {
        (void)p_callback;
        @autoreleasepool {
            JLTidalSyncDirection direction =
                p_index == kCmdPush ? JLTidalSyncDirectionPush : JLTidalSyncDirectionPull;
            NSString *refusal = [[JLTidalSyncRunner shared] startDirection:direction origin:nil];
            if (refusal) {
                // A keyboard shortcut can reach a greyed command.
                NSAlert *alert = [[NSAlert alloc] init];
                alert.messageText = direction == JLTidalSyncDirectionPush ? @"Push to TIDAL" : @"Pull from TIDAL";
                alert.informativeText = refusal;
                alert.alertStyle = NSAlertStyleInformational;
                [alert addButtonWithTitle:@"OK"];
                [alert runModal];
            }
        }
    }
};

static mainmenu_commands_factory_t<tidal_mainmenu_commands> g_tidal_mainmenu_commands;

} // anonymous namespace
