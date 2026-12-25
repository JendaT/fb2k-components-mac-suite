//
//  InfoPreferencesPage.mm
//  foo_jl_bpm_mac
//
//  The preferences page: where the settings are, the component details and
//  the suite's other components.
//

#include "../fb2k_sdk.h"
#include "JLDependencyPrefix.h"
#include "ComponentInfo.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE("BPM Analyzer", preferences_page::guid_tools,
    (GUID{0xbe2b3e31, 0xaeaa, 0x4d94, {0x89, 0x5b, 0xad, 0xd6, 0xa0, 0x6e, 0xa5, 0xe0}}),
    "BPM Analyzer works from the track context menu: right-click tracks and choose BPM.")
