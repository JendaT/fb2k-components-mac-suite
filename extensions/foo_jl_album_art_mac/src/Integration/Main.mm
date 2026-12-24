//
//  Main.mm
//  foo_jl_album_art_mac
//
//  Component registration and SDK integration
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"

#import "../UI/AlbumArtController.h"
#import "../Core/AlbumArtFetcher.h"
#include "album_art/HostGate.h"

#include <chrono>

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    "Album Art (Extended)",
    ALBUMART_VERSION,
    "Extended album art viewer for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Layout parameters: " JL_LAYOUT_PARAMETERS "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Hero view (the default): the cover on a background made from it, with title, artist and album; "
    "Classic view is in the right-click menu. In JL Shell's Now Playing page it follows the playing track\n"
    "- Hero: arrows, dots, the arrow keys, a swipe or the menu switch between the track's images; "
    "Slideshow (on by default, 5 to 30 seconds) steps through them\n"
    "- Front, back, disc, icon and artist artwork\n"
    "- Shows the selected track, falls back to now playing\n"
    "- Classic: hover arrows cycle through the available types, the right-click menu switches type\n"
    "- Fetch missing artwork: Cover Art Archive, iTunes, Deezer\n"
    "- Preview results in a lightbox, pick several at once\n"
    "- Save to the album folder and/or embed in file tags"
);

VALIDATE_COMPONENT_FILENAME("foo_jl_album_art.component");

// UI Element service registration (embeddable view)
namespace {
    static const GUID g_guid_album_art_ext = {
        0x8B2F4A1E, 0x3C5D, 0x7E9F,
        {0xAB, 0xCD, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC}
    };

    class album_art_ext_ui_element : public ui_element_mac {
    public:
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                // Unwrap layout parameters
                NSDictionary<NSString*, NSString*>* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) {
                        params = (NSDictionary<NSString*, NSString*>*)obj;
                    }
                }

                AlbumArtController* controller = [[AlbumArtController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        // Layout editor recognizes components by name - use unique names to avoid clash with built-in
        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString("Album Art (Extended)");
        }

        GUID get_guid() override {
            return g_guid_album_art_ext;
        }
    };

    FB2K_SERVICE_FACTORY(album_art_ext_ui_element);
}

// play_callback_static implementation for album art updates
class album_art_play_callback : public play_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_playback_new_track |
               flag_on_playback_stop |
               flag_on_playback_dynamic_info_track |
               flag_on_playback_edited;
    }

    void on_playback_new_track(metadb_handle_ptr p_track) override {
        AlbumArtCallbackManager::instance().onPlaybackNewTrack(p_track);
    }

    void on_playback_stop(play_control::t_stop_reason p_reason) override {
        AlbumArtCallbackManager::instance().onPlaybackStop(p_reason);
    }

    // The Hero's text: a radio stream's new title, or the playing track edited
    void on_playback_dynamic_info_track(const file_info& p_info) override {
        AlbumArtCallbackManager::instance().onPlayingTrackInfoChanged();
    }

    void on_playback_edited(metadb_handle_ptr p_track) override {
        AlbumArtCallbackManager::instance().onPlayingTrackInfoChanged();
    }

    // Unused callbacks
    void on_playback_starting(play_control::t_track_command p_command, bool p_paused) override {}
    void on_playback_seek(double p_time) override {}
    void on_playback_pause(bool p_state) override {}
    void on_playback_dynamic_info(const file_info& p_info) override {}
    void on_playback_time(double p_time) override {}
    void on_volume_change(float p_new_val) override {}
};

FB2K_SERVICE_FACTORY(album_art_play_callback);

// Tag edits: Hero panels showing a changed track format their text again (no
// refetch). Main thread; nothing once shutdown has begun.
class album_art_metadb_callback : public metadb_io_callback {
public:
    void on_changed_sorted(metadb_handle_list_cref p_items_sorted, bool p_fromhook) override {
        if (jl::album_art::hostIsShuttingDown()) return;
        AlbumArtCallbackManager::instance().onTracksChanged(p_items_sorted);
    }
};

FB2K_SERVICE_FACTORY(album_art_metadb_callback);

// playlist_callback_static implementation for selection changes
class album_art_playlist_callback : public playlist_callback_static {
public:
    unsigned get_flags() override {
        return flag_on_items_selection_change |
               flag_on_playlist_activate;
    }

    void on_items_added(t_size p_playlist, t_size p_start, const pfc::list_base_const_t<metadb_handle_ptr>& p_data, const bit_array& p_selection) override {}
    void on_items_reordered(t_size p_playlist, const t_size* p_order, t_size p_count) override {}
    void on_items_removing(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {}
    void on_items_removed(t_size p_playlist, const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {}

    void on_items_selection_change(t_size p_playlist, const bit_array& p_affected, const bit_array& p_state) override {
        // Only react to changes in the active playlist
        auto pm = playlist_manager::get();
        if (pm.is_valid() && pm->get_active_playlist() == p_playlist) {
            AlbumArtCallbackManager::instance().onSelectionChanged();
        }
    }

    void on_item_focus_change(t_size p_playlist, t_size p_from, t_size p_to) override {}
    void on_items_modified(t_size p_playlist, const bit_array& p_mask) override {}
    void on_items_modified_fromplayback(t_size p_playlist, const bit_array& p_mask, play_control::t_display_level p_level) override {}
    void on_items_replaced(t_size p_playlist, const bit_array& p_mask, const pfc::list_base_const_t<t_on_items_replaced_entry>& p_data) override {}
    void on_item_ensure_visible(t_size p_playlist, t_size p_idx) override {}

    void on_playlist_activate(t_size p_old, t_size p_new) override {
        // When switching playlists, update artwork based on new playlist's selection
        AlbumArtCallbackManager::instance().onSelectionChanged();
    }

    void on_playlist_created(t_size p_index, const char* p_name, t_size p_name_len) override {}
    void on_playlists_reorder(const t_size* p_order, t_size p_count) override {}
    void on_playlists_removing(const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {}
    void on_playlists_removed(const bit_array& p_mask, t_size p_old_count, t_size p_new_count) override {}
    void on_playlist_renamed(t_size p_index, const char* p_new_name, t_size p_new_name_len) override {}
    void on_default_format_changed() override {}
    void on_playback_order_changed(t_size p_new_index) override {}
    void on_playlist_locked(t_size p_playlist, bool p_locked) override {}
};

FB2K_SERVICE_FACTORY(album_art_playlist_callback);

// Initialize component on startup
class album_art_init : public initquit {
public:
    void on_init() override {
        console::info("[AlbumArt] Album Art (Extended) initialized");
    }

    // Nothing in Album Art reaches the host from a worker once this begins:
    // the gate refuses new fetches, the panels let go of their tracks, every
    // fetch still out or queued is aborted, and the wait gives them up to a
    // second to leave. A wait with nothing out returns at once. A fetch that
    // outlasts it leaks its track (GateHeld) instead of releasing it into exit().
    void on_quit() override {
        auto& gate = jl::album_art::hostShutdownGate();
        gate.beginShutdown();
        AlbumArtCallbackManager::instance().shutdownForQuit();
        albumArtAbortFetchesForQuit();
        const size_t left = gate.waitForDrain(std::chrono::milliseconds(1000));
        if (left > 0) {
            FB2K_console_formatter() << "[AlbumArt] " << (unsigned)left << " art fetch(es) still running at quit";
        }
    }
};

FB2K_SERVICE_FACTORY(album_art_init);
