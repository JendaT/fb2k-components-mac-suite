#pragma once
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(vectorscope)

// What all panels and the preferences page share. Main thread.
class ScopeHost {
public:
    static ScopeHost& shared();

    SettingsStore& settings() { return *settings_; }
    SettingsChanged& settingsChanged() { return settingsChanged_; }   // told by whoever writes

private:
    ScopeHost();
    const std::shared_ptr<SettingsStore> settings_;
    SettingsChanged settingsChanged_;
};

JL_COMPONENT_END
