//
//  MeterHost.cpp
//  core/levelmeter
//

#include "levelmeter/fb2k/MeterHost.h"
#include "fb2k/SdkServices.h"
#include "levelmeter/fb2k/MeterIds.h"

JL_COMPONENT_BEGIN(levelmeter)

SettingsStore &settings() {
    static const std::shared_ptr<SettingsStore> store = fb2kx::makeSettingsStore();
    return *store;
}

SettingsChanged &settingsChanged() {
    static SettingsChanged changed;
    return changed;
}

ObserverList<> &newTrack() {
    static ObserverList<> list;
    return list;
}

ObserverList<> &quitting() {
    static ObserverList<> list;
    return list;
}

static bool g_quitting = false;
bool isQuitting() { return g_quitting; }

void showPreferences() {
    try {
        auto control = ui_control::get();
        if (control.is_valid()) control->show_preferences(kPreferencesPageId);
    } catch (...) {
        console::error("[Level Meter] Failed to open preferences");
    }
}

namespace {

class levelmeter_initquit : public initquit {
public:
    void on_quit() override {
        g_quitting = true;
        fb2kx::guarded("[Level Meter] Quit", [] { quitting().notify(); });
    }
};
FB2K_SERVICE_FACTORY(levelmeter_initquit);

class levelmeter_play_callback : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_new_track; }
    void on_playback_new_track(metadb_handle_ptr) override {
        fb2kx::guarded("[Level Meter] New track", [] { newTrack().notify(); });
    }
    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_stop(play_control::t_stop_reason) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info &) override {}
    void on_playback_dynamic_info_track(const file_info &) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};
FB2K_SERVICE_FACTORY(levelmeter_play_callback);

} // namespace

JL_COMPONENT_END
