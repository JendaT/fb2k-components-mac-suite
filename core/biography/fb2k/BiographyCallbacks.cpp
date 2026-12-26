#include "biography/fb2k/ArtistWatch.h"
#include "fb2k/SdkServices.h"
JL_COMPONENT_BEGIN(biography)
namespace {
class biography_play_callback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_new_track | flag_on_playback_stop | flag_on_playback_edited | flag_on_playback_dynamic_info_track;
    }

    void on_playback_new_track(metadb_handle_ptr track) override {
        fb2kx::guarded("[Biography] Exception in on_playback_new_track", [&] { artistWatch().playing(track); });
    }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        fb2kx::guarded("[Biography] Exception in on_playback_stop", [&] {
            artistWatch().stopped(reason == play_control::stop_reason_starting_another || reason == play_control::stop_reason_shutting_down);
        });
    }
    void on_playback_edited(metadb_handle_ptr track) override {
        fb2kx::guarded("[Biography] Exception in on_playback_edited", [&] { artistWatch().edited(pfc::list_single(track)); });
    }
    void on_playback_dynamic_info_track(const file_info& info) override {
        fb2kx::guarded("[Biography] Exception in on_playback_dynamic_info_track", [&] { artistWatch().streamSays(info); });
    }

    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};
FB2K_SERVICE_FACTORY(biography_play_callback);

class SelectionCallback : public ui_selection_callback_impl_base_ex<ui_selection_manager_v2::flag_no_now_playing> {
public:
    void on_selection_changed(metadb_handle_list_cref tracks) override {
        fb2kx::guarded("[Biography] Exception in on_selection_changed", [&] { artistWatch().selected(tracks); });
    }
};

class TagCallback : public metadb_io_callback_dynamic_impl_base {
public:
    void on_changed_sorted(metadb_handle_list_cref tracks, bool fromHook) override {
        if (fromHook) return;                                      // the tags are as they were
        fb2kx::guarded("[Biography] Exception in on_changed_sorted", [&] { artistWatch().edited(tracks); });
    }
};

struct Callbacks {
    SelectionCallback selection;
    TagCallback tags;
};

class biography_init : public initquit {
public:
    void on_init() override {
        fb2kx::guarded("[Biography] Exception in on_init", [&] { callbacks_ = std::make_unique<Callbacks>(); });
        console::info("[Biography] Artist Biography component initialized");
    }
    void on_quit() override {
        fb2kx::guarded("[Biography] Exception in on_quit", [&] {
            callbacks_.reset();
            artistWatch().quit();
        });
    }
private:
    std::unique_ptr<Callbacks> callbacks_;
};
FB2K_SERVICE_FACTORY(biography_init);
}
JL_COMPONENT_END
