//
//  PlaylistCallbacks.cpp
//  foo_plorg
//

#include "plorg/fb2k/PlaylistCallbacks.h"

#include "fb2k/SdkServices.h"

#include <cstring>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::string textOf(const char *text, t_size length) {
    return {text, strnlen(text, length)};
}

class plorg_play_callback : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_new_track | flag_on_playback_stop; }

    void on_playback_new_track(metadb_handle_ptr) override {
        fb2kx::guarded("[Plorg] Exception in on_playback_new_track", [] { playlistListeners().watch.trackStarted(); });
    }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        // Changing tracks and quitting also send a stop; the mark stays for those.
        if (reason == play_control::stop_reason_starting_another || reason == play_control::stop_reason_shutting_down) return;
        fb2kx::guarded("[Plorg] Exception in on_playback_stop", [] { playlistListeners().watch.playbackStopped(); });
    }

    // Not asked for.
    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info &) override {}
    void on_playback_dynamic_info_track(const file_info &) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};

FB2K_SERVICE_FACTORY(plorg_play_callback);

class plorg_playlist_callback : public playlist_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playlist_activate | flag_on_playlist_created | flag_on_playlist_renamed | flag_on_playlists_removed | flag_on_items_added |
               flag_on_items_reordered | flag_on_items_removed | flag_on_items_replaced;
    }

    void on_playlist_activate(t_size, t_size now) override {
        if (now == pfc::infinite_size) return;
        fb2kx::guarded("[Plorg] Exception in on_playlist_activate", [&] { playlistListeners().watch.playlistActivated(now); });
    }
    void on_playlist_created(t_size index, const char *name, t_size length) override {
        fb2kx::guarded("[Plorg] Exception in on_playlist_created", [&] { playlistListeners().watch.playlistCreated(index, textOf(name, length)); });
    }
    void on_playlist_renamed(t_size index, const char *name, t_size length) override {
        fb2kx::guarded("[Plorg] Exception in on_playlist_renamed", [&] {
            const std::string text = textOf(name, length);
            PlaylistListeners &listeners = playlistListeners();
            listeners.renamed(index, text);
            listeners.watch.playlistRenamed(index, text);
        });
    }
    void on_playlists_removed(const pfc::bit_array &, t_size before, t_size after) override {
        fb2kx::guarded("[Plorg] Exception in on_playlists_removed", [&] {
            playlistListeners().removed();
            playlistListeners().watch.playlistsRemoved(before, after);
        });
    }

    void on_items_added(t_size playlist, t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const pfc::bit_array &) override { edited(playlist); }
    void on_items_reordered(t_size playlist, const t_size *, t_size) override { edited(playlist); }
    void on_items_removed(t_size playlist, const pfc::bit_array &, t_size, t_size) override { edited(playlist); }
    void on_items_replaced(t_size playlist, const pfc::bit_array &, const ReplacedItems &items) override {
        fb2kx::guarded("[Plorg] Exception in on_items_replaced", [&] { playlistListeners().replaced(playlist, items); });
    }

    // Not asked for.
    void on_items_removing(t_size, const pfc::bit_array &, t_size, t_size) override {}
    void on_items_selection_change(t_size, const pfc::bit_array &, const pfc::bit_array &) override {}
    void on_item_focus_change(t_size, t_size, t_size) override {}
    void on_items_modified(t_size, const pfc::bit_array &) override {}
    void on_items_modified_fromplayback(t_size, const pfc::bit_array &, play_control::t_display_level) override {}
    void on_item_ensure_visible(t_size, t_size) override {}
    void on_playlist_locked(t_size, bool) override {}
    void on_default_format_changed() override {}
    void on_playlists_removing(const pfc::bit_array &, t_size, t_size) override {}
    void on_playlists_reorder(const t_size *, t_size) override {}
    void on_playback_order_changed(t_size) override {}

private:
    static void edited(size_t playlist) {
        fb2kx::guarded("[Plorg] Exception in on_items_changed", [&] { playlistListeners().edited(playlist); });
    }
};

FB2K_SERVICE_FACTORY(plorg_playlist_callback);

} // namespace

RoleKeysWatch::RoleKeysWatch(PlaylistRoles &roles, Log &log) {
    try {
        const auto store = fb2k::configStore::get();
        for (const std::string &key : PlaylistRoles::keys()) notifies_.push_back(store->addNotify(key.c_str(), roles.keyChanged()));
    } catch (...) {
        log.line("Can't watch SimPlaylist's Browser and Now Playing playlists");
    }
}

JL_COMPONENT_END
