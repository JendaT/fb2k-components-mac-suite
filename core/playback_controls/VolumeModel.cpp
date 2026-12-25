#include "playback_controls/VolumeModel.h"
#include "common/Numbers.h"

JL_COMPONENT_BEGIN(playback_controls)

const char* speakerSymbol(Speaker speaker) {
    switch (speaker) {
        case Speaker::Muted: return "speaker.slash.fill";
        case Speaker::NoWaves: return "speaker.fill";
        case Speaker::OneWave: return "speaker.wave.1.fill";
        case Speaker::TwoWaves: return "speaker.wave.2.fill";
        case Speaker::ThreeWaves: break;
    }
    return "speaker.wave.3.fill";
}

double VolumeModel::sliderFromDb(float db) {
    if (db <= -100.0f) return 0;
    if (db >= 0.0f) return 100;
    return 100.0 + db;
}

float VolumeModel::dbFromSlider(double slider) {
    if (slider <= 0) return -100.0f;
    if (slider >= 100) return 0.0f;
    return static_cast<float>(slider - 100.0);
}

void VolumeModel::setDb(float db) {
    display_.db = db;
    display_.stepped = false;
}

void VolumeModel::setSteps(int value, bool canStepDown, bool canStepUp, std::optional<bool> deviceMuted) {
    display_.stepped = true;
    display_.value = value;
    display_.canStepDown = canStepDown;
    display_.canStepUp = canStepUp;
    display_.deviceMuted = deviceMuted;
}

float VolumeModel::drag(double slider) {
    setDb(dbFromSlider(slider));
    return display_.db;
}

float VolumeModel::toggleMute(VolumeMemory& memory) {
    if (muted()) {
        setDb(memory.audible());
    } else {
        memory.save();
        setDb(kSilentDb);
    }
    return display_.db;
}

Speaker VolumeModel::speaker() const {
    if (muted()) return Speaker::Muted;
    if (display_.stepped) return Speaker::TwoWaves;            // the units say nothing about how loud it is
    if (display_.db < -50.0f) return Speaker::NoWaves;
    if (display_.db < -20.0f) return Speaker::OneWave;
    if (display_.db < -5.0f) return Speaker::TwoWaves;
    return Speaker::ThreeWaves;
}

std::string VolumeModel::tooltip() const {
    if (muted()) return "Muted";
    return num::fixed(display_.db, 1) + " dB";
}

JL_COMPONENT_END
