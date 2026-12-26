#include "album_art/HostGate.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/SuiteTidal.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

class album_art_play_callback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_new_track | flag_on_playback_stop | flag_on_playback_dynamic_info_track | flag_on_playback_edited;
    }
    void on_playback_new_track(metadb_handle_ptr track) override { ArtPanels::instance().playingTrack(track); }
    void on_playback_stop(play_control::t_stop_reason reason) override { ArtPanels::instance().stopped(reason); }

    // The Hero's text: a radio stream's new title, or the playing track edited
    void on_playback_dynamic_info_track(const file_info&) override { ArtPanels::instance().playingTrackInfoChanged(); }
    void on_playback_edited(metadb_handle_ptr) override { ArtPanels::instance().playingTrackInfoChanged(); }

    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};
FB2K_SERVICE_FACTORY(album_art_play_callback);

// Tag edits: the Hero's text again, no new fetch
class album_art_metadb_callback : public metadb_io_callback {
public:
    void on_changed_sorted(metadb_handle_list_cref tracks, bool) override { ArtPanels::instance().tracksChanged(tracks); }
};
FB2K_SERVICE_FACTORY(album_art_metadb_callback);

class album_art_playlist_callback : public playlist_callback_static {
public:
    unsigned get_flags() override { return flag_on_items_selection_change | flag_on_playlist_activate; }

    void on_items_selection_change(t_size playlist, const bit_array&, const bit_array&) override {
        auto playlists = playlist_manager::get();
        if (playlists.is_valid() && playlists->get_active_playlist() == playlist) ArtPanels::instance().selectionChanged();
    }
    void on_playlist_activate(t_size, t_size) override { ArtPanels::instance().selectionChanged(); }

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
FB2K_SERVICE_FACTORY(album_art_playlist_callback);

class album_art_init : public initquit {
public:
    void on_init() override {
        console::info("[AlbumArt] Album Art (Extended) initialized");
        startCovers();
    }

    // Nothing here reaches the host from a worker once this begins: the gate refuses new fetches, the panels let go of their
    // tracks, every fetch that is out is aborted, and the wait gives them up to a second to leave. A fetch that outlasts it
    // leaks its track (GateHeld) instead of releasing it into exit().
    void on_quit() override {
        auto& gate = hostShutdownGate();
        gate.beginShutdown();
        ArtPanels::instance().shutdownForQuit();
        autoCovers().quit();
        artTickets().stopAll();
        SuiteTidal::quit();
        if (const std::size_t left = gate.waitForDrain(Millis(1000))) {
            FB2K_console_formatter() << "[AlbumArt] " << static_cast<unsigned>(left) << " art fetch(es) still running at quit";
        }
        artWrites().close();                                       // a file that is being written is finished first, without a limit
    }
};
FB2K_SERVICE_FACTORY(album_art_init);

}  // namespace

JL_COMPONENT_END
