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
#include "biography/fb2k/BiographyIds.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE(JL_PREFERENCES_TITLE, preferences_page::guid_display, jl::biography::kPreferencesPageGuid,
    JL_PREFERENCES_TEXT)
