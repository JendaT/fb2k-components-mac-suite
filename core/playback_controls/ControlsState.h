#pragma once
#include "playback_controls/StepVolume.h"

JL_COMPONENT_BEGIN(playback_controls)

constexpr const char* kNotPlaying = "Not Playing";
constexpr const char* kOpening = "Opening...";

// What the panel shows of the player.
struct ControlsState {
    bool playing = false, paused = false;                      // paused only counts while playing
    bool opening = false;                                      // a track that takes its time
    float volume = 0;
    std::string topRow = kNotPlaying, bottomRow;
    double time = 0, length = 0;                               // seconds

    bool showsPause() const { return opening || (playing && !paused); }   // the symbol on the button; paused shows play
    bool dimsTrack() const { return !playing && !opening; }    // the stacked view's track name in the secondary colour
    void clearTrack();                                         // nothing plays
    void showOpening();                                        // the track before is gone
};

// The console's line when the volume control changes between slider and steps.
class VolumeModeLog {
public:
    // Nothing if the mode is as before, or if the first one is the slider.
    std::optional<std::string> line(const VolumeDisplay& shown, int lowest, int highest);
private:
    std::optional<bool> stepped_;
};

JL_COMPONENT_END
