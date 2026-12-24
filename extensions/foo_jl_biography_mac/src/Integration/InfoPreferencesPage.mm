//
//  InfoPreferencesPage.mm
//  foo_jl_biography_mac
//
//  The preferences page: where the settings are, the component details and
//  the suite's other components.
//

#include "../fb2k_sdk.h"
#include "JLDependencyPrefix.h"
#include "ComponentInfo.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE("Biography", preferences_page::guid_display,
    (GUID{0x9226d907, 0x5c35, 0x4388, {0xa1, 0x31, 0xdd, 0x22, 0x54, 0x1f, 0xf7, 0xbb}}),
    "The panel has no settings. It follows the selected track, or the playing one when nothing is selected.")
