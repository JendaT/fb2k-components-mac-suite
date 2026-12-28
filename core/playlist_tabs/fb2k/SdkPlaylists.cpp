#include "playlist_tabs/fb2k/SdkPlaylists.h"
#include <SDK/foobar2000.h>
JL_COMPONENT_BEGIN(playlist_tabs)

ObserverList<>& playlistChanges() {
    static ObserverList<> observers;
    return observers;
}

namespace {

std::optional<size_t> indexOf(const std::string& id) {
    const size_t index = playlist_manager_v5::get()->find_playlist_by_guid(pfc::GUID_from_text(id.c_str()));
    return index == pfc_infinite ? std::nullopt : std::optional(index);
}

bool addTo(const std::string& id, metadb_handle_list_cref tracks) {
    const auto index = indexOf(id);
    if (!index || tracks.get_count() == 0) return false;
    const auto playlists = playlist_manager::get();
    playlists->playlist_undo_backup(*index);
    return playlists->playlist_add_items(*index, tracks, pfc::bit_array_false());
}

// The playlist is looked up when the tracks are there: until then playlists can be moved and deleted.
class AddWhenRead : public process_locations_notify {
public:
    explicit AddWhenRead(std::string id) : id_(std::move(id)) {}
    void on_completion(metadb_handle_list_cref tracks) override { addTo(id_, tracks); }
    void on_aborted() override {}

private:
    const std::string id_;
};

class SdkPlaylists final : public Playlists {
public:
    std::optional<TabList> list() override {
        if (core_api::is_shutting_down()) return std::nullopt;
        const auto playlists = playlist_manager_v5::get();
        const size_t count = playlists->get_playlist_count(), active = playlists->get_active_playlist();
        TabList out;
        for (size_t i = 0; i < count; i++) {
            pfc::string8 name;
            playlists->playlist_get_name(i, name);
            const t_uint32 locked = playlists->playlist_lock_get_filter_mask(i);
            out.tabs.push_back({pfc::print_guid(playlists->playlist_get_guid(i)).c_str(), name.c_str(),
                                !(locked & playlist_lock::filter_rename), !(locked & playlist_lock::filter_remove_playlist), client(i).is_valid(),
                                !(locked & playlist_lock::filter_add)});
        }
        if (active < count) out.active = out.tabs[active].id;
        const size_t playing = playback_control::get()->is_playing() ? playlists->get_playing_playlist() : pfc_infinite;
        if (playing < count) out.playing = out.tabs[playing].id;
        return out;
    }

    std::optional<std::size_t> trackCount(const std::string& id) override {
        const auto index = indexOf(id);
        return index ? std::optional(playlist_manager::get()->playlist_get_item_count(*index)) : std::nullopt;
    }

    void activate(const std::string& id) override {
        if (const auto index = indexOf(id)) playlist_manager::get()->set_active_playlist(*index);
    }

    void createAndActivate() override {
        const auto playlists = playlist_manager::get();
        const size_t index = playlists->create_playlist_autoname();
        if (index != pfc_infinite) playlists->set_active_playlist(index);
    }

    void rename(const std::string& id, const std::string& name) override {
        if (const auto index = indexOf(id)) playlist_manager::get()->playlist_rename(*index, name.c_str(), name.size());
    }

    void duplicate(const std::string& id, const std::string& name) override {
        const auto index = indexOf(id);
        if (!index) return;
        const auto playlists = playlist_manager::get();
        metadb_handle_list tracks;
        playlists->playlist_get_all_items(*index, tracks);
        const size_t copy = playlists->create_playlist(name.c_str(), name.size(), *index + 1);
        if (copy == pfc_infinite) return;
        playlists->playlist_add_items(copy, tracks, pfc::bit_array_false());
        playlists->set_active_playlist(copy);
    }

    bool addRows(const std::string& id, const DroppedRows& dropped) override {
        const auto playlists = playlist_manager::get();
        const std::uint64_t source = dropped.playlist.value_or(playlists->get_active_playlist());
        if (source >= playlists->get_playlist_count() || indexOf(id) == static_cast<size_t>(source)) return false;
        metadb_handle_list all, tracks;
        playlists->playlist_get_all_items(static_cast<size_t>(source), all);
        for (const std::uint64_t row : dropped.rows) {
            if (row < all.get_count()) tracks.add_item(all[static_cast<size_t>(row)]);
        }
        return addTo(id, tracks);
    }

    bool addTracks(const std::string& id, const std::vector<DroppedTrack>& dropped) override {
        metadb_handle_list tracks;
        for (const DroppedTrack& track : dropped) {
            metadb_handle_ptr handle;
            metadb::get()->handle_create(handle, make_playable_location(track.location.c_str(), track.subsong));
            if (handle.is_valid()) tracks.add_item(handle);
        }
        return addTo(id, tracks);
    }

    bool addPlaces(const std::string& id, const std::vector<std::string>& places) override {
        pfc::list_t<const char*> pointers;
        for (const std::string& place : places) pointers.add_item(place.c_str());
        playlist_incoming_item_filter_v2::get()->process_locations_async(pointers, playlist_incoming_item_filter_v2::op_flag_delay_ui, nullptr, nullptr,
                                                                         nullptr, fb2k::service_new<AddWhenRead>(id));
        return true;
    }

    void reorder(const std::vector<std::size_t>& order) override {
        const auto playlists = playlist_manager::get();
        if (order.size() == playlists->get_playlist_count()) playlists->reorder(order.data(), order.size());
    }

    void remove(const std::string& id) override {
        if (const auto index = indexOf(id)) playlist_manager::get()->remove_playlist_switch(*index);
    }

    Status createAutoplaylist(const AutoplaylistSpec& spec) override {
        const auto playlists = playlist_manager::get();
        size_t index = pfc_infinite;
        try {
            search_filter_manager::get()->create(spec.query.c_str());   // throws if the query is wrong, before there is a playlist
            index = playlists->create_playlist(spec.name.c_str(), spec.name.size(), pfc_infinite);
            if (index == pfc_infinite) return Error{ErrorKind::Failed, 0, "foobar2000 couldn't make a playlist."};
            autoplaylist_manager::get()->add_client_simple(spec.query.c_str(), spec.sort.c_str(), index, 0);
        } catch (const std::exception& e) {
            if (index != pfc_infinite) playlists->remove_playlist(index);
            return Error{ErrorKind::Failed, 0, e.what()};
        }
        playlists->set_active_playlist(index);
        return std::monostate{};
    }

    void showProperties(const std::string& id) override {
        const auto index = indexOf(id);
        if (!index) return;
        if (const auto properties = client(*index); properties.is_valid()) properties->show_ui(*index);
    }

    void load() override { standard_commands::main_load_playlist(); }

    // foobar2000's command saves the active playlist, so this one becomes it.
    void save(const std::string& id) override {
        const auto index = indexOf(id);
        if (!index) return;
        playlist_manager::get()->set_active_playlist(*index);
        standard_commands::main_save_playlist();
    }

    std::vector<DeletedPlaylist> deleted() override {
        const auto playlists = playlist_manager_v3::get();
        std::vector<DeletedPlaylist> out;
        for (size_t i = 0; i < playlists->recycler_get_count(); i++) {
            pfc::string8 name;
            playlists->recycler_get_name(i, name);
            out.push_back({playlists->recycler_get_id(i), name.c_str()});
        }
        return out;
    }

    void restore(std::uint32_t id) override { playlist_manager_v3::get()->recycler_restore_by_id(id); }

private:
    // Of an autoplaylist whose properties can be shown; else none.
    static autoplaylist_client_v2::ptr client(size_t index) {
        autoplaylist_client_v2::ptr out;
        const auto manager = autoplaylist_manager::get();
        try {
            if (manager->is_client_present(index) && manager->query_client(index)->service_query_t(out) && !out->show_ui_available()) out.release();
        } catch (const exception_autoplaylist&) {
            out.release();
        }
        return out;
    }
};

// Static, so foobar2000 drops it by itself when it quits: a panel can outlive the playlist manager.
class playlist_tabs_callback : public playlist_callback_static {
public:
    unsigned get_flags() override { return flag_playlist_ops; }

    void on_playlist_activate(t_size, t_size) override { playlistChanges().notify(); }
    void on_playlist_created(t_size, const char*, t_size) override { playlistChanges().notify(); }
    void on_playlists_reorder(const t_size*, t_size) override { playlistChanges().notify(); }
    void on_playlists_removed(const bit_array&, t_size, t_size) override { playlistChanges().notify(); }
    void on_playlist_renamed(t_size, const char*, t_size) override { playlistChanges().notify(); }
    void on_playlist_locked(t_size, bool) override { playlistChanges().notify(); }

    void on_playlists_removing(const bit_array&, t_size, t_size) override {}
    void on_items_added(t_size, t_size, metadb_handle_list_cref, const bit_array&) override {}
    void on_items_reordered(t_size, const t_size*, t_size) override {}
    void on_items_removing(t_size, const bit_array&, t_size, t_size) override {}
    void on_items_removed(t_size, const bit_array&, t_size, t_size) override {}
    void on_items_selection_change(t_size, const bit_array&, const bit_array&) override {}
    void on_item_focus_change(t_size, t_size, t_size) override {}
    void on_items_modified(t_size, const bit_array&) override {}
    void on_items_modified_fromplayback(t_size, const bit_array&, play_control::t_display_level) override {}
    void on_items_replaced(t_size, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override {}
    void on_item_ensure_visible(t_size, t_size) override {}
    void on_default_format_changed() override {}
    void on_playback_order_changed(t_size) override {}
};
FB2K_SERVICE_FACTORY(playlist_tabs_callback);

class playlist_tabs_play_callback : public play_callback_static {
public:
    unsigned get_flags() override { return flag_on_playback_new_track | flag_on_playback_stop; }

    void on_playback_new_track(metadb_handle_ptr) override { playlistChanges().notify(); }
    void on_playback_stop(play_control::t_stop_reason) override { playlistChanges().notify(); }

    void on_playback_starting(play_control::t_track_command, bool) override {}
    void on_playback_seek(double) override {}
    void on_playback_pause(bool) override {}
    void on_playback_edited(metadb_handle_ptr) override {}
    void on_playback_dynamic_info(const file_info&) override {}
    void on_playback_dynamic_info_track(const file_info&) override {}
    void on_playback_time(double) override {}
    void on_volume_change(float) override {}
};
FB2K_SERVICE_FACTORY(playlist_tabs_play_callback);

}  // namespace

std::shared_ptr<Playlists> makeSdkPlaylists() { return std::make_shared<SdkPlaylists>(); }

JL_COMPONENT_END
