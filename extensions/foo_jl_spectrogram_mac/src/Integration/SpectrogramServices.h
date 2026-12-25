//
//  SpectrogramServices.h
//  foo_jl_spectrogram_mac
//
//  What the panels and the preferences page share: the stored settings, and
//  who is told of a change. Main thread.
//

#pragma once

#include "common/Settings.h"

JL_HIDDEN jl::SettingsStore& spectrogramSettings();
JL_HIDDEN jl::SettingsChanged& spectrogramSettingsChanged();
