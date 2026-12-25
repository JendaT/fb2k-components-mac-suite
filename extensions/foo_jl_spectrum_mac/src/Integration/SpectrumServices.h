//
//  SpectrumServices.h
//  foo_jl_spectrum_mac
//
//  What the panels and the preferences page share. Main thread.
//

#pragma once

#include "common/DateTime.h"
#include "common/Settings.h"

struct JL_HIDDEN SpectrumServices {
    std::shared_ptr<jl::SettingsStore> settings;
    std::shared_ptr<jl::Clock> clock;
    jl::SettingsChanged settingsChanged;   // told by the preferences page after it has written
};

JL_HIDDEN SpectrumServices& spectrumServices();
