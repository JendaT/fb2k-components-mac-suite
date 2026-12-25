#pragma once
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(vectorscope)

// Saved layouts and foobar2000's own settings refer to these. Never change them.
// {D468544C-F42E-4413-82BA-A38819BDD8AB}
inline constexpr GUID kElementGuid = { 0xD468544C, 0xF42E, 0x4413, { 0x82, 0xBA, 0xA3, 0x88, 0x19, 0xBD, 0xD8, 0xAB } };
// {24282F1C-E338-43FA-BCAA-310DCBC5DDA4}
inline constexpr GUID kPreferencesGuid = { 0x24282F1C, 0xE338, 0x43FA, {0xBC, 0xAA, 0x31, 0x0D, 0xCB, 0xC5, 0xDD, 0xA4} };

// What all panels and the preferences page share. Main thread.
class ScopeHost {
public:
    static ScopeHost& shared();

    SettingsStore& settings() { return *settings_; }
    SettingsChanged& settingsChanged() { return settingsChanged_; }   // told by whoever writes
    std::shared_ptr<Log> log() const { return log_; }

    // Panels let go of their streams here, before foobar2000 takes its services down: a stream still open then ends in
    // exception_service_not_found, and so does making a new one. quitting() is already true.
    ObserverList<>& quit() { return quit_; }
    bool quitting() const { return quitting_; }
    void startQuitting() { quitting_ = true; quit_.notify(); }

    bool playbackRunning() const;                                  // playing and not paused
    void showPreferences() const;

private:
    ScopeHost();
    const std::shared_ptr<SettingsStore> settings_;
    const std::shared_ptr<Log> log_;
    SettingsChanged settingsChanged_;
    ObserverList<> quit_;
    bool quitting_ = false;
};

JL_COMPONENT_END
