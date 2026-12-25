#include "playback_controls/PlayerUpdates.h"

JL_COMPONENT_BEGIN(playback_controls)

PlayerUpdates::PlayerUpdates(std::shared_ptr<Executor> executor, std::function<bool()> closing)
    : executor_(std::move(executor)), closing_(std::move(closing)) {}

void PlayerUpdates::post(bool playback, bool track) {
    executor_->postMain(life_.guard([this, playback, track] {
        if (playback && panel_) panel_->playbackChanged();
        if (track && panel_) panel_->trackChanged();
    }));
}

void PlayerUpdates::volumeChanged() {
    executor_->postMain(life_.guard([this] { tellVolume(); }));
}

void PlayerUpdates::outputChanged() {
    executor_->postMain(life_.guard([this] {
        tellVolume();
        const auto place = later_.emplace(later_.end());
        *place = executor_->after(Millis(500), [this, place] {
            if (!closing_()) tellVolume();
            later_.erase(place);
        });
    }));
}

JL_COMPONENT_END
