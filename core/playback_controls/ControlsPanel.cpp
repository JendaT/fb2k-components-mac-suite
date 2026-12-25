#include "playback_controls/ControlsPanel.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
std::optional<std::string> instanceOf(const HostParameters& parameters) {
    const auto found = parameters.find("instance_id");
    if (found == parameters.end()) return std::nullopt;
    return found->second;
}
}

ControlsPanel::ControlsPanel(const HostParameters& parameters, std::shared_ptr<SettingsStore> store, std::shared_ptr<Log> log,
                             std::unique_ptr<Player> player, PlayerUpdates& updates, VolumeMemory& memory,
                             ControlsDisplay& display)
    : layout_(layoutFor(hostSlot(parameters))), settings_(std::move(store), instanceOf(parameters)), log_(std::move(log)),
      player_(std::move(player)), updates_(updates), memory_(memory), display_(display) {
    player_->setFormats(settings_.topRowFormat(), settings_.bottomRowFormat());
}

ControlsPanel::~ControlsPanel() { updates_.leave(*this); }

void ControlsPanel::open() {
    if (layout_ == Layout::Stacked) {
        log_->line("JL Shell: stacked layout");
        return;
    }
    order_ = std::make_shared<ButtonOrder>(settings_.displayMode() == DisplayMode::Compact);
    order_->read(settings_.buttonOrder());
}

void ControlsPanel::refresh() {
    playbackChanged();
    trackChanged();
}

void ControlsPanel::shown() {
    updates_.follow(*this);
    refresh();
}

void ControlsPanel::hidden() { updates_.leave(*this); }

template <class F> bool ControlsPanel::display(const char* what, F show) {
    try {
        show();
        return true;
    } catch (...) {
        player_->failed(what);
        return false;
    }
}

void ControlsPanel::playbackChanged() {
    const auto now = player_->state();
    if (!now) return;
    state_.playing = now->playing;
    state_.paused = now->paused;
    state_.opening = updates_.opening();
    if (display("update playback state", [&] { display_.showPlayback(state_); })) volumeChanged();
}

void ControlsPanel::trackChanged() {
    if (updates_.opening()) {
        state_.showOpening();
        showsOpening_ = true;
    } else {
        const auto now = player_->track();
        if (!now) return;
        if (std::exchange(showsOpening_, false) || (!now->playing && !updates_.waiting())) state_.clearTrack();
        if (now->playing) {
            if (now->topRow) state_.topRow = *now->topRow;
            if (now->bottomRow) state_.bottomRow = *now->bottomRow;
            state_.time = now->time;
            if (now->length) state_.length = *now->length;
        }
    }
    display("update track info", [&] { display_.showTrack(state_); });
}

void ControlsPanel::volumeChanged() {
    const auto now = player_->volume();
    if (!now) return;
    if (now->db) {
        state_.volume = *now->db;
        memory_.heard(*now->db);
    }
    const VolumeDisplay shown = displayFor(now->custom, state_.volume, now->value, now->lowest, now->highest, now->muted);
    if (!display("read the volume", [&] { display_.showVolume(shown); })) return;
    if (const auto line = volumeModeLog_.line(shown, now->lowest, now->highest)) log_->line(*line);
}

void ControlsPanel::setVolume(float db) {
    // A slider left over from before the output changed: never jump the device's volume, show its steps instead.
    if (!player_->setVolume(db)) volumeChanged();
}

void ControlsPanel::stepVolume(int direction) {
    player_->stepVolume(direction);
    volumeChanged();                                           // foobar2000 reports it too; this shows it even if not
}

void ControlsPanel::toggleDeviceMute() {
    player_->toggleDeviceMute();
    volumeChanged();
}

void ControlsPanel::toggleEditing() {
    if (layout_ != Layout::Classic) return;
    editing_ = !editing_;
    display_.showEditing(editing_);
    if (!editing_) saveOrder();
}

void ControlsPanel::saveOrder() {
    if (order_) settings_.setButtonOrder(order_->json());
}

std::vector<MenuItem> ControlsPanel::menu() const { return controlsMenu(editing_, settings_.displayMode()); }

void ControlsPanel::choose(int command) {
    switch (command) {
        case MenuToggleEditing: toggleEditing(); break;
        case MenuFull: settings_.setDisplayMode(DisplayMode::Full); break;
        case MenuCompact: settings_.setDisplayMode(DisplayMode::Compact); break;
    }
}

JL_COMPONENT_END
