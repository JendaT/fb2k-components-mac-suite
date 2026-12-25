//
//  Main.mm
//  foo_jl_spectrogram_mac
//
//  Component registration and SDK integration.
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "spectrogram/fb2k/SpectrogramIds.h"
#include "../../../../shared/version.h"

#import "../UI/SpectrogramController.h"

JL_COMPONENT_ABOUT_BY(
    "Spectrogram",
    SPECTROGRAM_VERSION,
    "Scannou",
    "Scrolling spectrogram for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Frequency content over time from the playback stream\n"
    "- Reassigned analysis: thin tonal lines and sharp transients together\n"
    "- Logarithmic, mel, or linear frequency scale\n"
    "- Colormaps, including ramps matching the Spectrum Analyzer themes, with a dB color scale\n"
    "- Adjustable level range, slope, and scroll speed\n"
    "- Mid, left, right, or side channel\n"
    "- Horizontal or vertical, either scroll direction\n"
    "- Full-screen view via double-click or context menu\n"
    "- Click-and-hold frequency and note readout"
);

VALIDATE_COMPONENT_FILENAME("foo_jl_spectrogram.component");

// UI Element service registration (embeddable view)
namespace {
    class spectrogram_ui_element : public ui_element_mac {
    public:
        // arg wraps the layout parameters (JL Shell's jl_host and jl_slot);
        // the controller parses them (Core/ShellHostParams.h).
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                NSDictionary* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) params = (NSDictionary*)obj;
                }
                SpectrogramController* controller = [[SpectrogramController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString("Spectrogram");
        }

        GUID get_guid() override {
            return jl::spectrogram::kElementGuid;
        }
    };

    FB2K_SERVICE_FACTORY(spectrogram_ui_element);
}
