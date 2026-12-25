//
//  Main.mm
//  foo_jl_plorg_mac
//
//  Component registration and SDK integration
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"
#include "fb2k/SdkServices.h"

#import "../UI/PlaylistOrganizerController.h"
#import "../UI/OrganizerPreferencesController.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    JL_PLORG_NAME,
    PLORG_VERSION,
    JL_PLORG_NAME " for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    JL_PLORG_FEATURES
);

VALIDATE_COMPONENT_FILENAME(JL_COMPONENT_FILE ".component");

// UI Element service registration
namespace {
    class playlist_organizer_ui_element : public ui_element_mac {
    public:
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                console::info("[Plorg] UI element instantiate called");
                PlaylistOrganizerController* controller = [[PlaylistOrganizerController alloc] init];
                if (controller) {
                    console::info("[Plorg] Controller created successfully");
                } else {
                    console::error("[Plorg] Failed to create controller");
                }
                return fb2k::wrapNSObject(controller);
            }
        }

        // Layout editor recognizes components by name - support all variations
        // This ensures backward compatibility when renaming components
        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString(JL_PLORG_NAME);
        }

        GUID get_guid() override {
            return jl::fb2kx::toGuid(jl::plorg::kElementId);
        }
    };

    FB2K_SERVICE_FACTORY(playlist_organizer_ui_element);

    class plorg_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            @autoreleasepool {
                OrganizerPreferencesController* controller = [[OrganizerPreferencesController alloc] init];
                return fb2k::wrapNSObject(controller);
            }
        }

        const char* get_name() override {
            return JL_PLORG_NAME;
        }

        GUID get_guid() override {
            return jl::fb2kx::toGuid(jl::plorg::kPreferencesId);
        }

        GUID get_parent_guid() override {
            return preferences_page::guid_display;
        }
    };

    preferences_page_factory_t<plorg_preferences_page> g_prefs_factory;
}
