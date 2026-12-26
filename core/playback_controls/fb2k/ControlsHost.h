#pragma once
#include "common/Services.h"
#include "playback_controls/ArrangementStore.h"
#include "playback_controls/PanelModel.h"

JL_COMPONENT_BEGIN(playback_controls)

// Defined in the platform's Main, which makes them at the first call. That is on the main thread, in on_init or
// before.
const Services& services();

// What foobar2000's callbacks tell and the panels follow.
PlayerUpdates& playerUpdates();
VolumeMemory& volumeMemory();
ArrangementStore& arrangements();                              // which all panels share
Selectors& selectors();
CommandBoard& menuCommands();
PanelShared panelShared();                                     // all of these
bool shellInstalled();                                         // JL Shell is loaded

JL_COMPONENT_END
