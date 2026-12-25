#include "vectorscope/fb2k/ScopePanel.h"

JL_COMPONENT_BEGIN(vectorscope)
using Changed = ScopeEngine::Changed;

namespace { enum Command : int { ShowPreferences = 1 }; }

ScopePanel::ScopePanel(std::shared_ptr<const Clock> clock, Window window)
    : window_(std::move(window)), source_(std::move(clock), ScopeHost::shared().log()) {}

void ScopePanel::open() {
    applySettings();
    settingsToken_ = ScopeHost::shared().settingsChanged().add([this](const SettingsChange&) { applySettings(); });
    quitToken_ = ScopeHost::shared().quit().add([this] {
        window_.stopTimer();
        source_.release();
    });
}

void ScopePanel::applySettings() {
    engine_->applySettings(loadSettings(ScopeHost::shared().settings()));
    window_.settingsChanged();
}

bool ScopePanel::start(double now) {
    if (quitting()) return false;
    timing_.start(now);
    return true;
}

Changed ScopePanel::tick(double now, bool visible) {
    if (quitting()) { window_.stopTimer(); return {}; }
    if (!visible) { timing_.stop(); return {}; }
    const FrameTiming::Frame frame = timing_.frame(now);
    if (frame.first) timing_.shown(ScopeHost::shared().playbackRunning());

    double sampleRate = 0;
    if (source_.pull(lr_, sampleRate)) {
        if (const auto ms = timing_.live(now)) ScopeHost::shared().log()->line("first live frame " + std::to_string(*ms) + " ms after shown");
    } else {
        lr_.clear();
    }
    return engine_->step(lr_, sampleRate, frame.dt);
}

Changed ScopePanel::leavesWindow() {
    if (quitting()) return {};                                     // the stream is gone already
    source_.release();
    return engine_->clear();
}

Changed ScopePanel::hides() {
    source_.restart();                                             // goes on at the present when shown again
    return engine_->clear();
}

std::vector<MenuItem> ScopePanel::menu() { return {{.id = ShowPreferences, .title = "Preferences..."}}; }
void ScopePanel::choose(int id) const {
    if (id == ShowPreferences) ScopeHost::shared().showPreferences();
}

JL_COMPONENT_END
