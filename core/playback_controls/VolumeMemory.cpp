#include "playback_controls/VolumeMemory.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
const std::string kKey = "foo_jl_playback_controls.last_audible_volume";
bool canBeHeard(float db) { return db > kSilentDb; }           // not so if it is no number
}

void VolumeMemory::heard(float db) {
    if (!dragging_ && canBeHeard(db)) heard_ = std::min(db, 0.0f);
}

void VolumeMemory::dragEnded(float db) {
    dragging_ = false;
    heard(db);
}

float VolumeMemory::audible() const {
    if (heard_) return *heard_;
    const float saved = static_cast<float>(store_->getFloat(kKey, kQuietDb));
    return canBeHeard(saved) ? std::min(saved, 0.0f) : kQuietDb;
}

void VolumeMemory::save() {
    if (heard_) store_->setFloat(kKey, *heard_);
}

JL_COMPONENT_END
