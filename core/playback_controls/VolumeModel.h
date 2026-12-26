#pragma once
#include "common/Input.h"
#include "playback_controls/StepVolume.h"
#include "playback_controls/VolumeMemory.h"

JL_COMPONENT_BEGIN(playback_controls)

// How many waves the speaker on the mute button has.
enum class Speaker { Muted, NoWaves, OneWave, TwoWaves, ThreeWaves };

const char* speakerSymbol(Speaker speaker);                     // SF Symbols

// The volume control: a slider from 0 to 100 with a mute button, or the steps of StepVolume.h. The slider follows how loud
// things sound: the gain is the cube of its position, so 50 is -18 dB and 25 is -36 dB (the curve is Scannou's, pull request
// 67). Its left end is silence, -100 dB, which is also how it mutes. Main thread.
class VolumeModel {
public:
    VolumeModel() = default;
    explicit VolumeModel(const VolumeDisplay& display) : display_(display) {}

    static constexpr float kLeastDb = -60;                     // for the wheel

    static double sliderFromDb(float db);
    static float dbFromSlider(double slider);
    static float stepped(float db, int direction, float step);  // by the wheel. Below the least one is silence

    // From the player. The first shows the slider, the second the steps.
    void setDb(float db);
    void setSteps(int value, bool canStepDown, bool canStepUp, std::optional<bool> deviceMuted = std::nullopt);

    // From the user, for the slider only. Both return the dB to send to the player.
    float drag(double slider);
    float toggleMute(VolumeMemory& memory);                    // unmuting goes back to the last volume that could be heard
    // The mouse let go of the slider. If the steps have taken its place by then, its volume counts for nothing.
    void endDrag(VolumeMemory& memory) const { memory.dragEnded(display_.stepped ? kSilentDb : display_.db); }

    const VolumeDisplay& display() const { return display_; }   // db stays as it was while it shows steps
    bool muted() const { return display_.stepped ? display_.deviceMuted.value_or(false) : display_.db <= kSilentDb; }
    double slider() const { return sliderFromDb(display_.db); }
    Speaker speaker() const;
    std::string tooltip() const;                                // of the slider: "-12.5 dB" or "Muted"
    const char* muteLabel() const { return muted() ? "Unmute" : "Mute"; }

private:
    VolumeDisplay display_;
};

// The steps that a mouse wheel or two fingers on a trackpad make over the volume.
class WheelSteps {
public:
    static constexpr double kApart = 0.05;                     // seconds, at least
    static constexpr double kPoints = 10;                      // of the trackpad for a step

    // 1: louder, -1: quieter, 0: no step. dy is positive away from the user. now: seconds of any clock.
    int take(const WheelInput& wheel, double now);

private:
    double points_ = 0;
    std::optional<double> last_;
};

JL_COMPONENT_END
