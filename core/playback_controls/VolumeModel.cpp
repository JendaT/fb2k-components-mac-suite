#include "playback_controls/VolumeModel.h"
#include "common/Numbers.h"
#include <algorithm>
#include <cmath>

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

namespace { constexpr double kCurveDb = 60; }                  // 20 dB for each tenfold of the gain, which is a cube

double VolumeModel::sliderFromDb(float db) {
    if (db >= 0.0f) return 100;
    return db > kSilentDb ? 100 * std::pow(10.0, db / kCurveDb) : 0;
}

float VolumeModel::dbFromSlider(double slider) {
    if (slider <= 0) return kSilentDb;
    if (slider >= 100) return 0.0f;
    return std::max(kSilentDb, static_cast<float>(kCurveDb * std::log10(slider / 100)));
}

float VolumeModel::stepped(float db, int direction, float step) {
    if (direction > 0) return std::min(std::max(db, kLeastDb - step) + step, 0.0f);
    return db - step < kLeastDb ? kSilentDb : db - step;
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

int WheelSteps::take(const WheelInput& wheel, double now) {
    if (wheel.momentum) points_ = 0;
    if (wheel.momentum || wheel.dy == 0 || std::abs(wheel.dx) > std::abs(wheel.dy)) return 0;
    if (wheel.precise) {
        points_ = std::clamp((points_ * wheel.dy < 0 ? 0 : points_) + wheel.dy, -kPoints, kPoints);
        if (std::abs(points_) < kPoints) return 0;
    }
    if (last_ && now - *last_ < kApart) return 0;
    points_ = 0;
    last_ = now;
    return wheel.dy > 0 ? 1 : -1;
}

JL_COMPONENT_END
