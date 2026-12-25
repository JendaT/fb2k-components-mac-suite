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

// Playback moved to a new track.
ObserverList<> &newTrack();

// foobar2000 is quitting: every panel has to give its stream back now. One
// that is open while the visualisation backend goes ends the application.
ObserverList<> &quitting();
bool isQuitting();   // from then on; no new stream may be made

void showPreferences();

JL_COMPONENT_END
