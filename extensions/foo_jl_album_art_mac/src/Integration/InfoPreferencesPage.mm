//
//  InfoPreferencesPage.mm
//  foo_jl_album_art_mac
//
//  The preferences page: where the settings are, the component details and
//  the suite's other components.
//

#include "../fb2k_sdk.h"
#include "JLDependencyPrefix.h"
#include "ComponentInfo.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE("Album Art", preferences_page::guid_display,
    (GUID{0x633efbcd, 0xcd2c, 0x43f6, {0x85, 0xab, 0xec, 0xbb, 0x21, 0xf8, 0x30, 0x89}}),
    "The panel's settings are in its right-click menu: Hero or Classic view, the slideshow, the artwork type, and fetching missing covers.")
