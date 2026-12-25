//
//  PlaybackWatch.cpp
//  foo_jl_shell
//

#include "fb2k/SdkServices.h"
#include "shell/fb2k/ShellContext.h"

JL_COMPONENT_BEGIN(shell)

namespace {

/// Track boundaries only. Who is told reads the player's state once this
/// callback has returned, so a track change never collapses the waveform.
class ShellPlaybackCallback : public play_callback_static {
    static void changed() {
        postUnlessQuitting([] { playbackChanged().notify(); });
    }

public:
    unsigned get_flags() override { return flag_on_playback_new_track | flag_on_playback_stop; }
    void on_playback_new_track(metadb_handle_ptr) override { changed(); }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        if (reason != play_control::stop_reason_starting_another && reason != play_control::stop_reason_shutting_down) changed();
    }
    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_dynamic_info_track(const file_info&) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};

FB2K_SERVICE_FACTORY(ShellPlaybackCallback);

}  // namespace

JL_COMPONENT_END
