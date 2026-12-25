#include "biography/fb2k/ArtistWatch.h"
#include "fb2k/SdkServices.h"
JL_COMPONENT_BEGIN(biography)
namespace {
class biography_play_callback : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_new_track | flag_on_playback_stop; }

    void on_playback_new_track(metadb_handle_ptr track) override {
        fb2kx::guarded("[Biography] Exception in on_playback_new_track", [&] { artistWatch().playing(track); });
    }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        fb2kx::guarded("[Biography] Exception in on_playback_stop", [&] {
            artistWatch().stopped(reason == play_control::stop_reason_starting_another || reason == play_control::stop_reason_shutting_down);
        });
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
FB2K_SERVICE_FACTORY(biography_play_callback);

class biography_playlist_callback : public playlist_callback_static {
public:
    unsigned get_flags() override { return flag_on_items_selection_change | flag_on_playlist_activate; }

    void on_items_selection_change(t_size playlist, const bit_array&, const bit_array&) override {
        fb2kx::guarded("[Biography] Exception in on_items_selection_change", [&] {
            if (playlist_manager::get()->get_active_playlist() == playlist) artistWatch().selectionChanged();
        });
    }
    void on_playlist_activate(t_size, t_size) override {
        fb2kx::guarded("[Biography] Exception in on_playlist_activate", [] { artistWatch().selectionChanged(); });
    }

    void on_items_added(t_size, t_size, const pfc::list_base_const_t<metadb_handle_ptr>&, const bit_array&) override {}
    void on_items_reordered(t_size, const t_size*, t_size) override {}
    void on_items_removing(t_size, const bit_array&, t_size, t_size) override {}
    void on_items_removed(t_size, const bit_array&, t_size, t_size) override {}
    void on_item_focus_change(t_size, t_size, t_size) override {}
    void on_items_modified(t_size, const bit_array&) override {}
    void on_items_modified_fromplayback(t_size, const bit_array&, play_control::t_display_level) override {}
    void on_items_replaced(t_size, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override {}
    void on_item_ensure_visible(t_size, t_size) override {}
    void on_playlist_created(t_size, const char*, t_size) override {}
    void on_playlists_reorder(const t_size*, t_size) override {}
    void on_playlists_removing(const bit_array&, t_size, t_size) override {}
    void on_playlists_removed(const bit_array&, t_size, t_size) override {}
    void on_playlist_renamed(t_size, const char*, t_size) override {}
    void on_default_format_changed() override {}
    void on_playback_order_changed(t_size) override {}
    void on_playlist_locked(t_size, bool) override {}
};
FB2K_SERVICE_FACTORY(biography_playlist_callback);

class biography_init : public initquit {
public:
    void on_init() override { console::info("[Biography] Artist Biography component initialized"); }
};
FB2K_SERVICE_FACTORY(biography_init);
}
JL_COMPONENT_END
