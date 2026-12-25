//
//  MeterHost.h
//  core/levelmeter
//
//  What the panels and the preferences page share. Main thread. Free of SDK
//  types, so that the page can be tested over another store.
//

#pragma once

#include "common/Settings.h"

JL_COMPONENT_BEGIN(levelmeter)

SettingsStore &settings();

// Told after a change of any setting, at once. The sender is the page that
// made it, or none.
SettingsChanged &settingsChanged();

JL_COMPONENT_END
