//
//  SeekbarServices.h
//  foo_wave_seekbar_mac
//

#pragma once

#include "common/Services.h"

JL_COMPONENT_BEGIN(wave_seekbar)

// The platform's clock, threads, settings and console, made on the first call. The platform defines it.
const Services& services();
inline SettingsStore& settingsStore() { return *services().settings; }

JL_COMPONENT_END
