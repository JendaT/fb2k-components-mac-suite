#include "vectorscope/fb2k/ScopeHost.h"

JL_COMPONENT_BEGIN(vectorscope)

ScopeHost::ScopeHost() : settings_(fb2kx::makeSettingsStore()), log_(fb2kx::makeConsoleLog("[Vectorscope]")) {}
ScopeHost& ScopeHost::shared() {
    static ScopeHost one;
    return one;
}

bool ScopeHost::playbackRunning() const {
    try {
        const auto playback = playback_control::get();
        return playback.is_valid() && playback->is_playing() && !playback->is_paused();
    } catch (...) {
        return false;
    }
}

void ScopeHost::showPreferences() const {
    try {
        const auto ui = ui_control::get();
        if (ui.is_valid()) ui->show_preferences(kPreferencesGuid);
    } catch (...) {
        console::error("[Vectorscope] Failed to open preferences");
    }
}

namespace {
class vectorscope_initquit : public initquit {
public:
    void on_quit() override { ScopeHost::shared().startQuitting(); }
};
FB2K_SERVICE_FACTORY(vectorscope_initquit);
}

JL_COMPONENT_END
