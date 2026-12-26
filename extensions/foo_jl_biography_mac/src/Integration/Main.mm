//
//  Main.mm
//  foo_jl_biography_mac
//
//  The component and its layout element. The callbacks are in core/biography/fb2k
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "biography/fb2k/ArtistWatch.h"
#include "biography/fb2k/BiographyIds.h"
#include "fb2k/SdkServices.h"

#import "../Core/BiographyServices.h"
#import "../UI/BiographyController.h"
#import "../UI/BiographyPreferences.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    JL_COMPONENT_TITLE,
    JL_COMPONENT_VERSION,
    "Artist biography viewer for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    JL_COMPONENT_FEATURES
);

VALIDATE_COMPONENT_FILENAME("foo_jl_biography.component");

std::shared_ptr<jl::Executor> jl::biography::hostExecutor() { return services().executor; }

jl::SettingsStore &jl::biography::settings() {
    static jl::SettingsStore &store = **new std::shared_ptr<jl::SettingsStore>(fb2kx::makeSettingsStore());
    return store;
}

void jl::biography::openPreferences() { ui_control::get()->show_preferences(kPreferencesPageGuid); }

// UI Element service registration (embeddable view)
namespace {
    class biography_ui_element : public ui_element_mac {
    public:
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                // Unwrap layout parameters if provided
                NSDictionary<NSString*, NSString*>* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) {
                        params = (NSDictionary<NSString*, NSString*>*)obj;
                    }
                }

                BiographyController* controller = [[BiographyController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        // Layout editor recognizes components by name - support all variations
        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString(JL_COMPONENT_TITLE);
        }

        GUID get_guid() override {
            return jl::biography::kElementGuid;
        }
    };

    FB2K_SERVICE_FACTORY(biography_ui_element);

    class biography_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            @autoreleasepool {
                return fb2k::wrapNSObject([[BiographyPreferences alloc] init]);
            }
        }
        const char* get_name() override { return JL_PREFERENCES_TITLE; }
        GUID get_guid() override { return jl::biography::kPreferencesPageGuid; }
        GUID get_parent_guid() override { return guid_display; }
    };

    FB2K_SERVICE_FACTORY(biography_preferences_page);
}
