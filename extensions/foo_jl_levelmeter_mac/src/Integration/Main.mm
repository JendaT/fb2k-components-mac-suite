//
//  Main.mm
//  foo_jl_levelmeter_mac
//
//  Component registration and SDK integration.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"

#import "../UI/LevelMeterController.h"
#import "../UI/LevelMeterPreferences.h"
#include "Bridge.h"
#include "fb2k/SdkServices.h"
#include "levelmeter/fb2k/MeterIds.h"

JL_COMPONENT_ABOUT_BY(
    JL_LEVELMETER_NAME,
    LEVELMETER_VERSION,
    "Scannou",
    "Peak, RMS, loudness and VU meter for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    JL_LEVELMETER_FEATURES
    "- Shared color themes, light/dark colors, glass background"
);

VALIDATE_COMPONENT_FILENAME("foo_jl_levelmeter.component");

// UI Element service registration (embeddable view)
namespace {
    class levelmeter_ui_element : public ui_element_mac {
    public:
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                LevelMeterController* controller = [[LevelMeterController alloc] init];
                return fb2k::wrapNSObject(controller);
            }
        }

        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString(JL_LEVELMETER_NAME);
        }

        GUID get_guid() override {
            return jl::levelmeter::kElementId;
        }
    };

    FB2K_SERVICE_FACTORY(levelmeter_ui_element);
}

// Preferences page registration
namespace {
    class levelmeter_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[LevelMeterPreferences alloc] init]);
        }
        const char* get_name() override { return JL_LEVELMETER_NAME; }
        GUID get_guid() override { return jl::levelmeter::kPreferencesPageId; }
        GUID get_parent_guid() override { return preferences_page::guid_display; }
    };
    FB2K_SERVICE_FACTORY(levelmeter_preferences_page);

    // Before foobar2000 calls the component.
    [[maybe_unused]] const bool g_catchesObjc = (jl::fb2kx::setForeignCatch(jl::catchObjc), true);
}
