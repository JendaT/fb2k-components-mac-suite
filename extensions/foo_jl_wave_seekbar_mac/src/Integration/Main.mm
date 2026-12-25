//
//  Main.mm
//  foo_jl_wave_seekbar_mac
//
//  Component registration and SDK integration
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"
#include "wave_seekbar/fb2k/SeekbarGuids.h"

#import "../UI/WaveformSeekbarView.h"
#import "../UI/WaveformSeekbarController.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    JL_COMPONENT_TITLE,
    WAVEFORM_VERSION,
    "Waveform seekbar for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    JL_COMPONENT_FEATURES
);

VALIDATE_COMPONENT_FILENAME("foo_jl_wave_seekbar.component");

// UI Element service registration (embeddable view)
namespace {
    class waveform_seekbar_ui_element : public ui_element_mac {
    public:
        // arg wraps the layout parameters (JL Shell's jl_host and jl_slot);
        // the controller parses them.
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                NSDictionary* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) params = (NSDictionary*)obj;
                }
                WaveformSeekbarController* controller = [[WaveformSeekbarController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        // Layout editor recognizes components by name - support all variations
        // This ensures backward compatibility when renaming components
        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString(JL_COMPONENT_TITLE);
        }

        GUID get_guid() override {
            return jl::wave_seekbar::guid_waveform_seekbar;
        }
    };

    FB2K_SERVICE_FACTORY(waveform_seekbar_ui_element);
}
