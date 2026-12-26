//
//  Main.mm
//  foo_jl_spectrum_mac
//
//  Component registration and SDK integration.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"
#include "spectrum/fb2k/SpectrumIds.h"

#import "../UI/SpectrumController.h"

JL_COMPONENT_ABOUT_BY(
    JL_SPECTRUM_NAME,
    SPECTRUM_VERSION,
    "Scannou",
    "Real-time spectrum analyzer for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    JL_SPECTRUM_FEATURES
);

VALIDATE_COMPONENT_FILENAME("foo_jl_spectrum.component");

// UI Element service registration (embeddable view)
namespace {
    class spectrum_ui_element : public ui_element_mac {
    public:
        // arg wraps the layout parameters (JL Shell's jl_host and jl_slot);
        // the controller parses them (core/spectrum/HostPresentation.h).
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                NSDictionary* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) params = (NSDictionary*)obj;
                }
                SpectrumController* controller = [[SpectrumController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString(JL_SPECTRUM_NAME);
        }

        GUID get_guid() override {
            return jl::spectrum::guid_layout_element;
        }
    };

    FB2K_SERVICE_FACTORY(spectrum_ui_element);
}
