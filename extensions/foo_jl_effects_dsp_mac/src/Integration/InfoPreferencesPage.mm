//
//  InfoPreferencesPage.mm
//  foo_jl_effects_dsp_mac
//
//  The preferences page: where the settings are, the component details and
//  the suite's other components.
//

#include "../fb2k_sdk.h"
#include "JLDependencyPrefix.h"
#include "ComponentInfo.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE("Effects DSP", preferences_page::guid_tools,
    (GUID{0x22b22080, 0xbac5, 0x4798, {0x9a, 0x96, 0x55, 0x2c, 0xa1, 0xdf, 0xf0, 0x2b}}),
    "Add the effects and open their settings in Playback > DSP Manager.")
