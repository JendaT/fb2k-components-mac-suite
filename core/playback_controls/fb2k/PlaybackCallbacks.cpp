#include <SDK/foobar2000.h>
#include "playback_controls/fb2k/ControlsHost.h"
#include "playback_controls/fb2k/SdkPlayer.h"

JL_COMPONENT_BEGIN(playback_controls)

PlayerUpdates& playerUpdates() {
    static PlayerUpdates updates(services().executor, [] { return playback_control::get()->is_playing(); },
                                 [] { return core_api::is_shutting_down(); });
    return updates;
}

VolumeMemory& volumeMemory() {
    static VolumeMemory memory(services().settings);
    return memory;
}

ArrangementStore& arrangements() {
    static ArrangementStore store(services().settings, [] { return Uuid::random().text(false); });
    return store;
}

namespace {

// The memory follows the player also while no panel is shown. One turn later, as PlayerUpdates does.
void hearVolume() {
    services().executor->postMain([] {
        if (core_api::is_shutting_down()) return;
        if (const auto now = SdkPlayer().volume(); now && now->db) volumeMemory().heard(*now->db);
    });
}

class PlaybackControlsCallback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_starting |
               flag_on_playback_new_track |
               flag_on_playback_stop |
               flag_on_playback_pause |
               flag_on_playback_seek |
               flag_on_playback_time |
               flag_on_volume_change |
               flag_on_playback_edited |
               flag_on_playback_dynamic_info_track;
    }

    void on_playback_starting(play_control::t_track_command, bool) override { playerUpdates().starting(); }
    void on_playback_new_track(metadb_handle_ptr) override { playerUpdates().trackStarted(); }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        playerUpdates().stopped(reason == play_control::stop_reason_starting_another);
    }
    void on_playback_pause(bool) override { playerUpdates().paused(); }
    void on_playback_seek(double) override { playerUpdates().moved(); }
    void on_playback_time(double) override { playerUpdates().moved(); }   // every second
    void on_volume_change(float) override {
        playerUpdates().volumeChanged();
        hearVolume();
    }
    void on_playback_edited(metadb_handle_ptr) override { playerUpdates().moved(); }
    void on_playback_dynamic_info_track(const file_info&) override { playerUpdates().moved(); }

    // Required but unused callback
    void on_playback_dynamic_info(const file_info&) override {}
};

FB2K_SERVICE_FACTORY(PlaybackControlsCallback);

// The user picked another output device or changed the output settings:
// custom volume may have come or gone, so the volume control may need to
// swap between the slider and the steps.
class OutputConfigWatch : public initquit {
public:
    void on_init() override {
        output_manager_v2::ptr manager;
        if (output_manager_v2::tryGet(manager)) {
            m_callback = manager->addCallback([] { playerUpdates().outputChanged(); });
        }
        hearVolume();
    }

    void on_quit() override {
        m_callback.release();  // removes the callback
        playerUpdates().quit();
    }

private:
    service_ptr m_callback;
};

FB2K_SERVICE_FACTORY(OutputConfigWatch);

}

JL_COMPONENT_END
