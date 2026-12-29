//
//  Main.mm
//  foo_jl_playlist_tabs
//
//  Component version and UI element registration
//

#include "../fb2k_sdk.h"
#import "../UI/PlaylistTabsController.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "playlist_tabs/AboutText.h"

JL_COMPONENT_ABOUT_BY(
    "Playlist Tabs",
    PLAYLIST_TABS_VERSION,
    "meegle84",
    "One tab for each playlist, to put above a playlist view.\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n\n"
    JL_PLAYLIST_TABS_FEATURES
);

VALIDATE_COMPONENT_FILENAME("foo_jl_playlist_tabs.component");

namespace {

// {6E0B3C52-8D1F-4B7A-9C35-2F4A71D8E6B9}
static const GUID g_guid_playlist_tabs = {
    0x6e0b3c52, 0x8d1f, 0x4b7a, { 0x9c, 0x35, 0x2f, 0x4a, 0x71, 0xd8, 0xe6, 0xb9 }
};

class playlist_tabs_ui_element : public ui_element_mac {
public:
    service_ptr instantiate(service_ptr arg) override {
        @autoreleasepool {
            return fb2k::wrapNSObject([[PlaylistTabsController alloc] init]);
        }
    }

    bool match_name(const char* name) override {
        return JLMatchesLayoutName(name);
    }

    fb2k::stringRef get_name() override {
        return fb2k::makeString(jl::playlist_tabs::kComponentName);
    }

    GUID get_guid() override {
        return g_guid_playlist_tabs;
    }
};

FB2K_SERVICE_FACTORY(playlist_tabs_ui_element);

} // namespace
