//
//  PlaybackCallbacks.mm
//  foo_jl_playback_controls_ext
//
//  Playback event callbacks implementation
//

#include "PlaybackCallbacks.h"
#import "../UI/PlaybackControlsController.h"

namespace {

class PlaybackControlsCallback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_new_track |
               flag_on_playback_stop |
               flag_on_playback_pause |
               flag_on_playback_seek |
               flag_on_playback_time |
               flag_on_volume_change |
               flag_on_playback_edited |
               flag_on_playback_dynamic_info_track;
    }

    void on_playback_new_track(metadb_handle_ptr track) override {
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updatePlaybackState];
            [controller updateTrackInfo];
        });
    }

    void on_playback_stop(play_control::t_stop_reason reason) override {
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updatePlaybackState];
            [controller updateTrackInfo];
        });
    }

    void on_playback_pause(bool state) override {
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updatePlaybackState];
        });
    }

    void on_playback_seek(double time) override {
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updateTrackInfo];
        });
    }

    void on_playback_time(double time) override {
        // Called every second - update time display
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updateTrackInfo];
        });
    }

    void on_volume_change(float newVolume) override {
        // With custom volume (a UPnP renderer, for one) newVolume means
        // nothing, and the mode itself may have changed: read both afresh.
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller refreshVolume];
        });
    }

    void on_playback_edited(metadb_handle_ptr track) override {
        // Track metadata was edited while playing
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updateTrackInfo];
        });
    }

    void on_playback_dynamic_info_track(const file_info& info) override {
        // Stream title changed or similar
        dispatch_async(dispatch_get_main_queue(), ^{
            PlaybackControlsController *controller = [PlaybackControlsController activeController];
            [controller updateTrackInfo];
        });
    }

    // Required but unused callbacks
    void on_playback_starting(play_control::t_track_command cmd, bool paused) override {}
    void on_playback_dynamic_info(const file_info& info) override {}
};

FB2K_SERVICE_FACTORY(PlaybackControlsCallback);

// The user picked another output device or changed the output settings:
// custom volume may have come or gone, so the volume control may need to
// swap between the slider and the steps.
void refreshVolumeOnMain() {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[PlaybackControlsController activeController] refreshVolume];
    });
    // In case the core opens the new output only after telling us: once more.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (core_api::is_shutting_down()) return;
        [[PlaybackControlsController activeController] refreshVolume];
    });
}

class OutputConfigWatch : public initquit {
public:
    void on_init() override {
        output_manager_v2::ptr manager;
        if (output_manager_v2::tryGet(manager)) {
            m_callback = manager->addCallback([] { refreshVolumeOnMain(); });
        }
    }

    void on_quit() override {
        m_callback.release();  // removes the callback
    }

private:
    service_ptr m_callback;
};

FB2K_SERVICE_FACTORY(OutputConfigWatch);

} // anonymous namespace
