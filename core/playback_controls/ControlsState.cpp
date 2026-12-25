#include "playback_controls/ControlsState.h"

JL_COMPONENT_BEGIN(playback_controls)

void ControlsState::clearTrack() {
    topRow = headline = kNotPlaying;
    texts.clear();
    bottomRow.clear();
    time = 0;
    length = 0;
}

void ControlsState::showOpening() {
    clearTrack();
    topRow = headline = kOpening;
}

std::optional<std::string> VolumeModeLog::line(const VolumeDisplay& shown, int lowest, int highest) {
    if (stepped_ == shown.stepped) return std::nullopt;
    const bool first = !stepped_;
    stepped_ = shown.stepped;
    if (shown.stepped) {
        return "Output device volume: steps, " + std::to_string(shown.value) + " (" + std::to_string(lowest) + " to "
            + std::to_string(highest) + ")";
    }
    if (first) return std::nullopt;
    return "Volume: dB slider";
}

JL_COMPONENT_END
