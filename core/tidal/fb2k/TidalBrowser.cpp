//
//  TidalBrowser.cpp
//

#include "tidal/fb2k/TidalBrowser.h"

#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/fb2k/TidalPlaylistIdentity.h"
#include "tidal/fb2k/TidalSync.h"

JL_COMPONENT_BEGIN(tidal)

namespace {

class InsertNotify : public process_locations_notify {
public:
    PlaylistIdentity playlist;
    t_size position = 0;
    std::vector<std::string> urls;  // the import reads them until it is done
    BrowserPlaylists::Then then = BrowserPlaylists::Then::Nothing;

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0) return;
        const t_size index = playlist.find();
        if (index == SIZE_MAX) return logError("Import: target playlist no longer exists, tracks dropped");
        const auto manager = playlist_manager::get();
        manager->playlist_undo_backup(index);
        const t_size first = manager->playlist_insert_items(index, position, items, pfc::bit_array_val(true));
        // A lock may have come meanwhile. What stands at `position` then is
        // another track.
        if (first == SIZE_MAX) return logError("Playlist refused the insert (locked or autoplaylist); nothing was added");
        if (then == BrowserPlaylists::Then::Play) manager->playlist_execute_default_action(index, first);
        if (then == BrowserPlaylists::Then::Queue) {
            for (t_size i = 0; i < items.get_count(); ++i) manager->queue_add_item_playlist(index, first + i);
        }
    }
    void on_aborted() override {}
};

class SdkBrowserPlaylists final : public BrowserPlaylists {
public:
    void add(const std::vector<std::string> &urls, Then then) override {
        const t_size index = target();
        import(index, playlist_manager::get()->playlist_get_item_count(index), urls, then);
    }
    void addAsNew(const std::string &name, const std::vector<std::string> &urls) override {
        const auto manager = playlist_manager::get();
        const t_size index = manager->create_playlist(name.c_str(), name.size(), SIZE_MAX);
        manager->set_active_playlist(index);
        import(index, 0, urls, Then::Nothing);
    }

private:
    static bool takesTracks(t_size index) {
        return index != SIZE_MAX && !(playlist_manager::get()->playlist_lock_get_filter_mask(index) & playlist_lock::filter_add);
    }
    static t_size target() {
        static constexpr std::string_view kOwnName = "Tidal";
        const auto manager = playlist_manager::get();
        const t_size active = manager->get_active_playlist();
        if (takesTracks(active)) return active;
        // An autoplaylist drops what it is given without a word.
        if (active != SIZE_MAX) logInfo("Active playlist does not accept added items; using a Tidal playlist instead");
        t_size index = manager->find_playlist(kOwnName.data(), kOwnName.size());
        if (!takesTracks(index)) index = manager->create_playlist(kOwnName.data(), kOwnName.size(), SIZE_MAX);
        manager->set_active_playlist(index);
        return index;
    }
    static void import(t_size index, t_size position, const std::vector<std::string> &urls, Then then) {
        const service_ptr_t<service_impl_t<InsertNotify>> notify = new service_impl_t<InsertNotify>();
        notify->playlist = {playlistGuidOf(index), index};
        notify->position = position;
        notify->urls = urls;
        notify->then = then;
        pfc::list_t<const char *> paths;
        for (const std::string &url : notify->urls) paths.add_item(url.c_str());
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            paths, playlist_incoming_item_filter_v2::op_flag_no_filter | playlist_incoming_item_filter_v2::op_flag_delay_ui, nullptr, nullptr, nullptr, notify);
    }
};

}

std::shared_ptr<BrowserModel> makeBrowserModel(SearchMemory memory) {
    const TidalPlatform &platform = component().platform;
    return BrowserModel::make({.api = platform.api,
                               .executor = platform.executor,
                               .search = platform.services.search,
                               .streams = platform.services.streams,
                               .albumTracks = platform.services.albumTracks,
                               .sync = syncRunner(),
                               .playlists = std::make_shared<SdkBrowserPlaylists>(),
                               .hasSession = platform.hasSession,
                               .signInDisplay = TidalConfig::getSignInDisplay,
                               .copy = copyTextToClipboard,
                               .memory = std::move(memory)});
}

JL_COMPONENT_END
