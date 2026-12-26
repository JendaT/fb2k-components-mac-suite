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
#include "PreferencesPage.h"
#include "../../../../shared/jl_dependency/JLInfoPreferencesPage.h"

JL_INFO_PREFERENCES_PAGE("Playback Controls", preferences_page::guid_display,
    kPlaybackControlsPreferencesPage,
    "Right-click a panel to choose which arrangement of controls it shows.")
