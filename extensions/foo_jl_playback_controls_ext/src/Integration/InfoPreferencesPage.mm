//
//  InfoPreferencesPage.mm
//  foo_jl_playback_controls_ext
//
//  The preferences page: where the settings are, the component details and
//  the suite's other components.
//

#include "../fb2k_sdk.h"
#include "JLDependencyPrefix.h"
#include "ComponentInfo.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE("Playback Controls", preferences_page::guid_display,
    (GUID{0xc1bb9a42, 0xf35b, 0x4f22, {0x9d, 0x68, 0x83, 0x6e, 0xcb, 0xea, 0xaf, 0xac}}),
    "The panel's settings are in its right-click menu: the display mode, the buttons and their order.")
