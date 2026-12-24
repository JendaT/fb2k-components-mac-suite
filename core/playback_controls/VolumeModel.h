#pragma once
#include "playback_controls/StepVolume.h"

JL_COMPONENT_BEGIN(playback_controls)

// How many waves the speaker on the mute button has.
enum class Speaker { Muted, NoWaves, OneWave, TwoWaves, ThreeWaves };

// The volume control: a dB slider from 0 to 100 with a mute button, or the steps of StepVolume.h. 0 dB is the
// loudest, -100 dB is silence, which is also how it mutes. Main thread.
class VolumeModel {
public:
    static double sliderFromDb(float db);
    static float dbFromSlider(double slider);

    // From the player. The first shows the slider, the second the steps.
    void setDb(float db);
    void setSteps(int value, bool canStepDown, bool canStepUp);

    // From the user. Both return the dB to send to the player.
    float drag(double slider);
    // Unmuting goes back to the volume of the last mute with this button, whatever silenced the player since. Without
    // one that is 0 dB, the full volume.
    float toggleMute();

    const VolumeDisplay& display() const { return display_; }   // db stays as it was while it shows steps
    bool muted() const { return display_.db <= -100.0f; }
    double slider() const { return sliderFromDb(display_.db); }
    Speaker speaker() const;
    std::string tooltip() const;                                // "-12.5 dB" or "Muted"

private:
    VolumeDisplay display_;
    float beforeMute_ = 0;
};

JL_COMPONENT_END
