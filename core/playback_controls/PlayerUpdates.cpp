#include "playback_controls/PlayerUpdates.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

PlayerUpdates::PlayerUpdates(std::shared_ptr<Executor> executor, std::function<bool()> playing, std::function<bool()> closing)
    : executor_(std::move(executor)), playing_(std::move(playing)), closing_(std::move(closing)) {}

void PlayerUpdates::follow(PlayerListener& panel) {
    if (std::ranges::find(panels_, &panel) == panels_.end()) panels_.push_back(&panel);
}

void PlayerUpdates::quit() {
    later_.clear();
    info_.reset();
    playlists_.reset();
    settle();
}

template <class F> void PlayerUpdates::tell(F f) {
    const auto now = panels_;                                  // one that joins during the call has read the state itself
    for (PlayerListener* panel : now) {
        if (std::ranges::find(panels_, panel) != panels_.end()) f(*panel);
    }
}

void PlayerUpdates::tellAll(bool playback, bool track) {
    if (playback) tell([](PlayerListener& panel) { panel.playbackChanged(); });
    if (track) tell([](PlayerListener& panel) { panel.trackChanged(); });
}

void PlayerUpdates::tellVolume() {
    tell([](PlayerListener& panel) { panel.volumeChanged(); });
}

void PlayerUpdates::post(bool playback, bool track) {
    executor_->postMain(life_.guard([this, playback, track] { tellAll(playback, track); }));
}

void PlayerUpdates::settle() {
    opening_ = false;
    soon_.reset();
    look_.reset();
}

void PlayerUpdates::wait() {
    look_ = executor_->after(kLooks, [this] {
        if (closing_()) return settle();
        if (playing_()) return wait();
        settle();
        tellAll(true, true);
    });
}

void PlayerUpdates::starting() {
    executor_->postMain(life_.guard([this] {
        wait();
        if (opening_) return;                                  // the track before it was still being opened
        soon_ = executor_->after(kOpeningShows, [this] {
            soon_.reset();
            if (closing_()) return;
            opening_ = true;
            tellAll(true, true);
        });
    }));
}

void PlayerUpdates::trackStarted() {
    executor_->postMain(life_.guard([this] {
        track_++;
        settle();
        tellAll(true, true);
    }));
}

void PlayerUpdates::stopped(bool another) {
    executor_->postMain(life_.guard([this, another] {
        track_++;
        if (another) {
            wait();                                            // the panels go on showing what they show
            return;
        }
        settle();
        tellAll(true, true);
    }));
}

void PlayerUpdates::moved() {
    executor_->postMain(life_.guard([this] {
        info_.reset();                                         // what it was to tell is told now
        tellAll(false, true);
    }));
}

void PlayerUpdates::infoChanged() {
    executor_->postMain(life_.guard([this] {
        if (info_) return;
        info_ = executor_->after(kInfoWaits, [this] {
            info_.reset();
            if (!closing_()) tellAll(false, true);
        });
    }));
}

void PlayerUpdates::coverChanged() {
    executor_->postMain(life_.guard([this] { tell([](PlayerListener& panel) { panel.coverChanged(); }); }));
}

void PlayerUpdates::playlistsChanged() {
    if (playlists_) return;
    playlists_ = executor_->after(kPlaylistsWait, [this] {
        playlists_.reset();
        if (!closing_()) tellAll(false, true);
    });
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
