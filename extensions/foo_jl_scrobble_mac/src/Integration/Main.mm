//
//  Main.mm
//  foo_jl_scrobble_mac
//
//  About text, preferences page and layout element. The init handler and the
//  playback callback are in core/scrobble/fb2k.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "fb2k/SdkServices.h"
#import "../UI/ScrobblePreferencesController.h"
#import "../UI/ScrobbleWidgetController.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    JL_COMPONENT_TITLE,
    JL_COMPONENT_VERSION,
    JL_COMPONENT_SUMMARY "\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    JL_COMPONENT_FEATURES
);

// Validate bundle filename
VALIDATE_COMPONENT_FILENAME(JL_COMPONENT_FILE ".component");

// Preferences page registration
namespace {
    class scrobble_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            @autoreleasepool {
                return fb2k::wrapNSObject(
                    [[ScrobblePreferencesController alloc] init]
                );
            }
        }

        const char* get_name() override {
            return JL_COMPONENT_TITLE;
        }

        GUID get_guid() override {
            return jl::fb2kx::toGuid(jl::scrobble::kPreferencesId);
        }

        GUID get_parent_guid() override {
            return preferences_page::guid_tools;
        }
    };

    preferences_page_factory_t<scrobble_preferences_page> g_prefs_factory;
}

// UI Element registration for Last.fm widget
namespace {
    class lastfm_scrobbler_ui_element : public ui_element_mac {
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

                ScrobbleWidgetController* controller = [[ScrobbleWidgetController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString(JL_COMPONENT_TITLE);
        }

        GUID get_guid() override {
            return jl::fb2kx::toGuid(jl::scrobble::kElementId);
        }
    };

    FB2K_SERVICE_FACTORY(lastfm_scrobbler_ui_element);
}
