#pragma once
#include "common/Settings.h"

JL_COMPONENT_BEGIN(playback_controls)

constexpr float kSilentDb = -100;

// The last volume that could be heard, for unmuting. One per component, whatever muted the player. It takes only what an
// output with a dB volume reports: with a custom volume the player's dB mean nothing. Main thread.
class VolumeMemory {
public:
    static constexpr float kQuietDb = -20;                     // unmuting with nothing known

    explicit VolumeMemory(std::shared_ptr<SettingsStore> store) : store_(std::move(store)) {}

    void heard(float db);                                      // silence is ignored, and so is all while a drag lasts
    void dragBegan() { dragging_ = true; }
    void dragEnded(float db);                                  // one to silence keeps the volume from before it
    float audible() const;                                     // never 0 dB unless that was the last volume heard
    void save();                                               // when muting and at quit, not at every report

private:
    std::shared_ptr<SettingsStore> store_;
    std::optional<float> heard_;                               // nothing: what the last run saved
    bool dragging_ = false;
};

JL_COMPONENT_END
