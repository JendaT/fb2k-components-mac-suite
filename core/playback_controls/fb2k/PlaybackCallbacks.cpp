#include <SDK/foobar2000.h>
#include "playback_controls/fb2k/ControlsHost.h"
#include "playback_controls/fb2k/SdkPlayer.h"

JL_COMPONENT_BEGIN(playback_controls)

// None of these is destroyed: a report or a view may still come while the app exits.
PlayerUpdates& playerUpdates() {
    static PlayerUpdates& updates = *new PlayerUpdates(services().executor, [] { return playback_control::get()->is_playing(); },
                                                       [] { return core_api::is_shutting_down(); });
    return updates;
}

VolumeMemory& volumeMemory() {
    static VolumeMemory& memory = *new VolumeMemory(services().settings);
    return memory;
}

ArrangementStore& arrangements() {
    static ArrangementStore& store = *new ArrangementStore(services().settings, [] { return Uuid::random().text(false); });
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
               flag_on_playback_dynamic_info |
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
    void on_playback_dynamic_info(const file_info&) override { playerUpdates().infoChanged(); }
};

FB2K_SERVICE_FACTORY(PlaybackControlsCallback);

// The playback order, and whether the playing track is in a playlist, which nothing else tells while the player is paused
class PlaybackOrderWatch : public playlist_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_order_changed | flag_on_items_added | flag_on_items_removed | flag_on_items_replaced |
               flag_on_playlist_created | flag_on_playlists_removed;
    }
    void on_playback_order_changed(t_size) override { playerUpdates().modesChanged(); }
    void on_items_added(t_size, t_size, const pfc::list_base_const_t<metadb_handle_ptr>&, const bit_array&) override { playerUpdates().playlistsChanged(); }
    void on_items_removed(t_size, const bit_array&, t_size, t_size) override { playerUpdates().playlistsChanged(); }
    void on_items_replaced(t_size, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override { playerUpdates().playlistsChanged(); }
    void on_playlist_created(t_size, const char*, t_size) override { playerUpdates().playlistsChanged(); }
    void on_playlists_removed(const bit_array&, t_size, t_size) override { playerUpdates().playlistsChanged(); }

    void on_items_reordered(t_size, const t_size*, t_size) override {}
    void on_items_removing(t_size, const bit_array&, t_size, t_size) override {}
    void on_items_selection_change(t_size, const bit_array&, const bit_array&) override {}
    void on_item_focus_change(t_size, t_size, t_size) override {}
    void on_items_modified(t_size, const bit_array&) override {}
    void on_items_modified_fromplayback(t_size, const bit_array&, play_control::t_display_level) override {}
    void on_item_ensure_visible(t_size, t_size) override {}
    void on_playlist_activate(t_size, t_size) override {}
    void on_playlists_reorder(const t_size*, t_size) override {}
    void on_playlists_removing(const bit_array&, t_size, t_size) override {}
    void on_playlist_renamed(t_size, const char*, t_size) override {}
    void on_default_format_changed() override {}
    void on_playlist_locked(t_size, bool) override {}
};

FB2K_SERVICE_FACTORY(PlaybackOrderWatch);

// Comes at once, also while nothing plays
class StopAfterCurrentWatch : public config_object_notify {
public:
    t_size get_watched_object_count() override { return 1; }
    GUID get_watched_object(t_size) override { return standard_config_objects::bool_playlist_stop_after_current; }
    void on_watched_object_changed(const service_ptr_t<config_object>&) override { playerUpdates().modesChanged(); }
};

FB2K_SERVICE_FACTORY(StopAfterCurrentWatch);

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
