#pragma once
#include "fb2k/tests/FakeHost.h"
#include <algorithm>
#include <map>
#include <optional>
#include <stdexcept>
#include <string>
#include <vector>
// foobar2000's playlists, player and file reader in memory, for SdkPlaylistsTests.cpp.

// create_playlist_autoname needs this function of foobar2000's shared.dll to compare names.
static int __cdecl compareNames(const char* a, t_size aLength, const char* b, t_size bLength) noexcept {
    return std::string(a, strnlen(a, aLength)).compare(std::string(b, strnlen(b, bLength)));
}
extern "C" void* const __imp_stricmp_utf8_ex = reinterpret_cast<void*>(compareNames);

using Strings = std::vector<std::string>;

namespace {

struct Handle : metadb_handle {
    playable_location_impl location;
    const playable_location& get_location() const override { return location; }

    // Not used by SdkPlaylists.
    bool format_title(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&,
                      titleformat_text_filter*) override { return false; }
    void metadb_lock() override {}
    void metadb_unlock() override {}
    t_filestats get_filestats() const override { return filestats_invalid; }
    bool is_info_loaded() const override { return false; }
    bool get_info(file_info&) const override { return false; }
    bool get_info_locked(const file_info *&) const override { return false; }
    bool is_info_loaded_async() const override { return false; }
    bool get_info_async(file_info&) const override { return false; }
    bool get_info_async_locked(const file_info *&) const override { return false; }
    void format_title_from_external_info(const file_info&, titleformat_hook*, pfc::string_base&,
                            const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override {}
    bool format_title_nonlocking(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&,
                            titleformat_text_filter*) override { return false; }
    void format_title_from_external_info_nonlocking(const file_info&, titleformat_hook*, pfc::string_base&,
                            const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override {}
    bool get_browse_info(file_info&, t_filetimestamp&) const override { return false; }
    bool get_browse_info_locked(const file_info *&, t_filetimestamp&) const override { return false; }
    bool get_info_ref(metadb_info_container::ptr&) const override { return false; }
    bool get_async_info_ref(metadb_info_container::ptr&) const override { return false; }
    void get_browse_info_ref(metadb_info_container::ptr&, metadb_info_container::ptr&) const override {}
    metadb_info_container::ptr get_info_ref() const override { return {}; }
    metadb_info_container::ptr get_async_info_ref() const override { return {}; }
};
metadb_handle_ptr handle(const playable_location& at) {
    static std::map<std::pair<std::string, unsigned>, service_ptr_t<service_impl_t<Handle>>> all;
    auto& out = all[{at.get_path(), at.get_subsong()}];
    if (out.is_empty()) {
        out = new service_impl_t<Handle>();
        out->location = at;
    }
    return out;
}
metadb_handle_ptr handle(const std::string& path) { return handle(make_playable_location(path.c_str(), 0)); }

struct Database : metadb {
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr& out, const playable_location& at) override { out = handle(at); }
};

GUID newId() {
    static unsigned made = 0;
    GUID id{};
    id.Data1 = ++made;
    return id;
}

struct Playlist {
    std::string name;
    Strings tracks;
    GUID id = newId();
    t_uint32 lock = 0;
};

struct Manager : playlist_manager_v5 {
    std::vector<Playlist> all, bin;
    t_size active = pfc::infinite_size, playing = pfc::infinite_size;
    bool refusesPlaylists = false, refusesTracks = false;
    Strings undo;               // names of the playlists that were backed up

    GUID playlist_get_guid(size_t i) override { return all.at(i).id; }
    size_t find_playlist_by_guid(const GUID& id) override {
        const auto found = std::find_if(all.begin(), all.end(), [&](const Playlist& p) { return p.id == id; });
        return found == all.end() ? pfc::infinite_size : static_cast<size_t>(found - all.begin());
    }
    t_size get_playlist_count() override { return all.size(); }
    t_size get_active_playlist() override { return active; }
    void set_active_playlist(t_size i) override { active = i; }
    t_size get_playing_playlist() override { return playing; }
    bool remove_playlists(const bit_array& mask) override {
        for (size_t i = all.size(); i-- > 0;) {
            if (!mask.get(i)) continue;
            bin.push_back(all[i]);
            all.erase(all.begin() + static_cast<std::ptrdiff_t>(i));
            if (active == i) active = pfc::infinite_size;
            else if (active != pfc::infinite_size && active > i) active--;
        }
        return true;
    }
    t_size create_playlist(const char* name, t_size length, t_size at) override {
        if (refusesPlaylists) return pfc::infinite_size;
        const size_t index = std::min(at, all.size());
        all.insert(all.begin() + static_cast<std::ptrdiff_t>(index), Playlist{{name, strnlen(name, length)}});
        return index;
    }
    bool reorder(const t_size* order, t_size count) override {
        const auto before = all;
        for (size_t i = 0; i < count; i++) all[i] = before.at(order[i]);
        return true;
    }
    t_size playlist_get_item_count(t_size i) override { return all.at(i).tracks.size(); }
    void playlist_enum_items(t_size i, enum_items_callback& callback, const bit_array& mask) override {
        for (size_t row = 0; row < all.at(i).tracks.size(); row++) {
            if (mask.get(row)) (void)callback.on_item(row, handle(all[i].tracks[row]), false);
        }
    }
    bool playlist_get_name(t_size i, pfc::string_base& out) override {
        out = all.at(i).name.c_str();
        return true;
    }
    // Only adding to the end is needed.
    t_size playlist_insert_items(t_size i, t_size, const pfc::list_base_const_t<metadb_handle_ptr>& items, const bit_array&) override {
        if (refusesTracks) return pfc::infinite_size;
        const size_t first = all.at(i).tracks.size();
        for (size_t n = 0; n < items.get_count(); n++) {
            const std::string subsong = items[n]->get_subsong_index() ? "#" + std::to_string(items[n]->get_subsong_index()) : "";
            all[i].tracks.push_back(items[n]->get_path() + subsong);
        }
        return first;
    }
    bool playlist_rename(t_size i, const char* name, t_size length) override {
        all.at(i).name.assign(name, strnlen(name, length));
        return true;
    }
    void playlist_undo_backup(t_size i) override { undo.push_back(all.at(i).name); }
    bool playlist_lock_is_present(t_size i) override { return all.at(i).lock != 0; }
    t_uint32 playlist_lock_get_filter_mask(t_size i) override { return all.at(i).lock; }
    t_size recycler_get_count() override { return bin.size(); }
    void recycler_get_name(t_size i, pfc::string_base& out) override { out = bin.at(i).name.c_str(); }
    t_uint32 recycler_get_id(t_size i) override { return static_cast<t_uint32>(100 + i); }
    void recycler_restore(t_size i) override {
        all.push_back(bin.at(i));
        bin.erase(bin.begin() + static_cast<std::ptrdiff_t>(i));
    }

    // Not used by SdkPlaylists.
    void set_playing_playlist(t_size) override {}
    t_size playlist_get_focus_item(t_size) override { return pfc::infinite_size; }
    void playlist_set_selection(t_size, const bit_array&, const bit_array&) override {}
    bool playlist_replace_item(t_size, t_size, const metadb_handle_ptr&) override { return false; }
    void playlist_set_focus_item(t_size, t_size) override {}
    void playlist_ensure_visible(t_size, t_size) override {}
    bool playlist_undo_restore(t_size) override { return false; }
    bool playlist_redo_restore(t_size) override { return false; }
    bool playlist_is_undo_available(t_size) override { return false; }
    bool playlist_is_redo_available(t_size) override { return false; }
    void playlist_item_format_title(t_size, t_size, titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&,
                            titleformat_text_filter*,
                                    playback_control::t_display_level) override {}
    bool get_playing_item_location(t_size*, t_size*) override { return false; }
    bool playlist_sort_by_format(t_size, const char*, bool) override { return false; }
    void on_files_deleted_sorted(const pfc::list_base_const_t<const char *>&) override {}
    void on_files_moved_sorted(const pfc::list_base_const_t<const char *>&, const pfc::list_base_const_t<const char *>&) override {}
    bool playlist_lock_install(t_size, const service_ptr_t<playlist_lock>&) override { return false; }
    bool playlist_lock_uninstall(t_size, const service_ptr_t<playlist_lock>&) override { return false; }
    bool playlist_lock_query_name(t_size, pfc::string_base&) override { return false; }
    bool playlist_lock_show_ui(t_size) override { return false; }
    t_size playback_order_get_count() override { return 0; }
    const char* playback_order_get_name(t_size) override { return ""; }
    GUID playback_order_get_guid(t_size) override { return pfc::guid_null; }
    t_size playback_order_get_active() override { return 0; }
    void playback_order_set_active(t_size) override {}
    void queue_remove_mask(bit_array const&) override {}
    void queue_add_item_playlist(t_size, t_size) override {}
    void queue_add_item(metadb_handle_ptr) override {}
    t_size queue_get_count() override { return 0; }
    void queue_get_contents(pfc::list_base_t<t_playback_queue_item>&) override {}
    t_size queue_find_index(t_playback_queue_item const&) override { return pfc::infinite_size; }
    void register_callback(playlist_callback*, unsigned) override {}
    void register_callback(playlist_callback_single*, unsigned) override {}
    void unregister_callback(playlist_callback*) override {}
    void unregister_callback(playlist_callback_single*) override {}
    void modify_callback(playlist_callback*, unsigned) override {}
    void modify_callback(playlist_callback_single*, unsigned) override {}
    bool playlist_execute_default_action(t_size, t_size) override { return false; }
    void playlist_set_property(t_size, const GUID&, stream_reader*, t_size, abort_callback&) override {}
    bool playlist_get_property(t_size, const GUID&, stream_writer*, abort_callback&) override { return false; }
    bool playlist_have_property(t_size, const GUID&) override { return false; }
    bool playlist_remove_property(t_size, const GUID&) override { return false; }
    void playlist_set_runtime_property(t_size, const GUID&, service_ptr_t<service_base>) override {}
    bool playlist_get_runtime_property(t_size, const GUID&, service_ptr_t<service_base>&) override { return false; }
    bool playlist_have_runtime_property(t_size, const GUID&) override { return false; }
    bool playlist_remove_runtime_property(t_size, const GUID&) override { return false; }
    bool playlist_remove_items(t_size, const bit_array&) override { return false; }
    bool playlist_reorder_items(t_size, const t_size*, t_size) override { return false; }
    void recycler_get_content(t_size, metadb_handle_list_ref) override {}
    void recycler_purge(const bit_array&) override {}
    void playlist_get_sideinfo(t_size, stream_writer*, abort_callback&) override {}
    t_size create_playlist_ex(const char*, t_size, t_size, metadb_handle_list_cref, stream_reader*,
                            abort_callback&) override { return pfc::infinite_size; }
};

struct Playback : playback_control {
    bool playing = false;
    bool is_playing() override { return playing; }

    // Not used by SdkPlaylists.
    bool get_now_playing(metadb_handle_ptr&) override { return false; }
    void start(t_track_command, bool) override {}
    void stop() override {}
    bool is_paused() override { return false; }
    void pause(bool) override {}
    bool get_stop_after_current() override { return false; }
    void set_stop_after_current(bool) override {}
    void set_volume(float) override {}
    float get_volume() override { return 0; }
    void volume_up() override {}
    void volume_down() override {}
    void volume_mute_toggle() override {}
    void playback_seek(double) override {}
    void playback_seek_delta(double) override {}
    bool playback_can_seek() override { return false; }
    double playback_get_position() override { return 0; }
    bool playback_format_title(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&,
                            titleformat_text_filter*, t_display_level) override {
        return false;
    }
};

struct AutoplaylistClient : autoplaylist_client_v2 {
    bool hasDialog = true;
    int shown = 0;
    bool show_ui_available() override { return hasDialog; }
    void show_ui(t_size) override { shown++; }

    // Not used by SdkPlaylists.
    GUID get_guid() override { return pfc::guid_null; }
    void filter(metadb_handle_list_cref, bool*) override {}
    bool sort(metadb_handle_list_cref, t_size*) override { return false; }
    void get_configuration(stream_writer*, abort_callback&) override {}
    void set_full_refresh_notify(completion_notify::ptr) override {}
    void get_display_name(pfc::string_base&) override {}
};
struct Autoplaylists : autoplaylist_manager {
    std::map<t_size, service_ptr_t<service_impl_t<AutoplaylistClient>>> clients;   // by playlist index
    Strings added;              // "<query>|<sort>"
    bool broken = false;
    bool is_client_present(t_size playlist) override { return broken || clients.contains(playlist); }
    autoplaylist_client_ptr query_client(t_size playlist) override {
        if (broken) throw exception_autoplaylist();
        return clients.at(playlist);
    }
    void add_client_simple(const char* query, const char* sort, t_size, t_uint32) override {
        if (broken) throw exception_autoplaylist();
        added.push_back(std::string(query) + "|" + sort);
    }

    // Not used by SdkPlaylists.
    void add_client(autoplaylist_client_ptr, t_size, t_uint32) override {}
    void remove_client(t_size) override {}
};
struct Queries : search_filter_manager {
    search_filter::ptr create(const char* query) override {
        if (std::string(query) == "wrong") throw std::runtime_error("Bad query");
        return {};
    }
    void get_manual(pfc::string_base&) override {}
};

// Reads files when the test says so.
struct FileReader : playlist_incoming_item_filter_v2 {
    Strings asked;
    process_locations_notify_ptr notify;
    void process_locations_async(const pfc::list_base_const_t<const char*>& urls, t_uint32, const char*, const char*, fb2k::hwnd_t,
                                 process_locations_notify_ptr n) override {
        for (size_t i = 0; i < urls.get_count(); i++) asked.emplace_back(urls[i]);
        notify = std::move(n);
    }
    void finish(const Strings& tracks) {
        metadb_handle_list items;
        for (const std::string& track : tracks) items.add_item(handle(track));
        notify->on_completion(items);
    }

    // Not used by SdkPlaylists.
    bool filter_items(metadb_handle_list_cref, metadb_handle_list_ref) override { return false; }
    bool process_locations(const pfc::list_base_const_t<const char*>&, pfc::list_base_t<metadb_handle_ptr>&, bool, const char*, const char*,
                           fb2k::hwnd_t) override {
        return false;
    }
    bool process_dropped_files(IDataObject*, pfc::list_base_t<metadb_handle_ptr>&, bool, HWND) override { return false; }
    bool process_dropped_files_check(IDataObject*) override { return false; }
    bool process_dropped_files_check_if_native(IDataObject*) override { return false; }
    IDataObject* create_dataobject(const pfc::list_base_const_t<metadb_handle_ptr>&) override { return nullptr; }
    bool process_dropped_files_check_ex(IDataObject*, DWORD*) override { return false; }
    bool process_dropped_files_delayed(dropped_files_data&, IDataObject*) override { return false; }
    void process_dropped_files_async(IDataObject*, t_uint32, HWND, process_locations_notify_ptr) override {}
};

// The fake service of this kind. foobar2000's own functions find it under the id of Api.
template <class T, class Api>
T& service() {
    static const service_ptr_t<service_impl_t<T>> only = [] {
        const service_ptr_t<service_impl_t<T>> made = new service_impl_t<T>();
        host().services.emplace_back(Api::class_guid, made);
        return made;
    }();
    return *only;
}

// The callback of this kind that the component registers.
template <class T>
service_ptr_t<T> registered() {
    service_ptr_t<T> found;
    for (auto* factory = foobar2000_get_interface(&host(), nullptr)->get_service_list(); factory; factory = factory->__internal__next) {
        if (factory->get_class_guid() != T::class_guid) continue;
        service_ptr made;
        factory->instance_create(made);
        found = static_cast<T*>(made.get_ptr());
    }
    return found;
}

}  // namespace
