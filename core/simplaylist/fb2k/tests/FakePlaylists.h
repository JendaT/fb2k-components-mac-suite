//
//  FakePlaylists.h
//  foo_simplaylist_mac
//
//  Tracks, playlists and the callbacks on them for the tests that run this folder on foobar2000's SDK: FakeHost.h knows none
//  of these. What a test has no answer for throws, so that nothing asks for more without being noticed.
//

#pragma once

#include "fb2k/tests/FakeHost.h"

#include <algorithm>
#include <functional>
#include <map>
#include <optional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace {

[[noreturn]] void unasked() { throw std::logic_error("the fake host has no answer for this"); }

struct FakeTrack : metadb_handle_v2 {   // the SDK takes a track of foobar2000's for one without asking
    inline static int alive = 0;
    const playable_location_impl location;

    explicit FakeTrack(const char *path) : location(path, 0) { alive++; }
    ~FakeTrack() { alive--; }
    const playable_location &get_location() const override { return location; }

    bool format_title(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { unasked(); }
    void metadb_lock() override { unasked(); }
    void metadb_unlock() override { unasked(); }
    t_filestats get_filestats() const override { unasked(); }
    bool is_info_loaded() const override { unasked(); }
    bool get_info(file_info&) const override { unasked(); }
    bool get_info_locked(const file_info*&) const override { unasked(); }
    bool is_info_loaded_async() const override { unasked(); }
    bool get_info_async(file_info&) const override { unasked(); }
    bool get_info_async_locked(const file_info*&) const override { unasked(); }
    void format_title_from_external_info(const file_info&, titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { unasked(); }
    bool format_title_nonlocking(titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { unasked(); }
    void format_title_from_external_info_nonlocking(const file_info&, titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { unasked(); }
    bool get_browse_info(file_info&, t_filetimestamp&) const override { unasked(); }
    bool get_browse_info_locked(const file_info*&, t_filetimestamp&) const override { unasked(); }
    bool get_info_ref(metadb_info_container::ptr&) const override { unasked(); }
    bool get_async_info_ref(metadb_info_container::ptr&) const override { unasked(); }
    void get_browse_info_ref(metadb_info_container::ptr&, metadb_info_container::ptr&) const override { unasked(); }
    metadb_info_container::ptr get_info_ref() const override { unasked(); }
    metadb_info_container::ptr get_async_info_ref() const override { unasked(); }
    rec_t query_v2() const override { unasked(); }
    t_filestats2 get_stats2() const override { unasked(); }
    void formatTitle_v2(const rec_t&, titleformat_hook*, pfc::string_base&, const service_ptr_t<titleformat_object>&, titleformat_text_filter*) override { unasked(); }
};
inline metadb_handle_ptr trackAt(const std::string &path) { return new service_impl_t<FakeTrack>(path.c_str()); }

template <class T>
struct Heard {
    T *callback;
    unsigned flags;
};

struct FakePlaylists : playlist_manager_v5 {
    using Properties = std::map<std::string, std::string>;  // by print_guid's text
    struct List {
        GUID guid{};
        std::vector<metadb_handle_ptr> items;
        std::vector<size_t> selected;
        Properties properties;
    };
    inline static std::vector<List> lists;
    inline static size_t active = 0;
    inline static std::vector<Heard<playlist_callback>> every;
    inline static std::vector<Heard<playlist_callback_single>> single;
    // Asked for only where a test sets them.
    inline static std::optional<std::vector<t_playback_queue_item>> queue;
    inline static std::function<std::string(size_t list, size_t item, const titleformat_object *script)> formatted;
    inline static std::optional<std::pair<size_t, size_t>> playing;  // its playlist and its place; SIZE_MAX: none plays
    inline static bool refusesProperties = false;                    // setting one throws
    inline static std::vector<std::string> *changes = nullptr;       // the focus and the selections set, in words

    t_size get_playlist_count() override { return lists.size(); }
    t_size get_active_playlist() override { return active; }
    t_size playlist_get_item_count(t_size list) override { return list < lists.size() ? lists[list].items.size() : 0; }
    void playlist_enum_items(t_size list, enum_items_callback &item, const bit_array &mask) override {
        for (size_t i = 0; i < playlist_get_item_count(list); i++) {
            const std::vector<size_t> &selected = lists[list].selected;
            const bool on = std::find(selected.begin(), selected.end(), i) != selected.end();
            if (mask.get(i) && !item.on_item(i, lists[list].items[i], on)) return;
        }
    }
    GUID playlist_get_guid(size_t list) override { return lists.at(list).guid; }
    size_t find_playlist_by_guid(const GUID &guid) override {
        const auto found = std::find_if(lists.begin(), lists.end(), [&](const List &list) { return list.guid == guid; });
        return found == lists.end() ? SIZE_MAX : (size_t)(found - lists.begin());
    }
    void register_callback(playlist_callback *callback, unsigned flags) override { every.push_back({callback, flags}); }
    void register_callback(playlist_callback_single *callback, unsigned flags) override { single.push_back({callback, flags}); }
    void unregister_callback(playlist_callback *callback) override {
        std::erase_if(every, [&](const auto &one) { return one.callback == callback; });
    }
    void unregister_callback(playlist_callback_single *callback) override {
        std::erase_if(single, [&](const auto &one) { return one.callback == callback; });
    }

    void set_active_playlist(t_size list) override {
        if (!changes) unasked();
        changes->push_back("activate " + std::to_string(list));
    }
    t_size get_playing_playlist() override { unasked(); }
    void set_playing_playlist(t_size) override { unasked(); }
    bool remove_playlists(const bit_array&) override { unasked(); }
    t_size create_playlist(const char*, t_size, t_size) override { unasked(); }
    bool reorder(const t_size*, t_size) override { unasked(); }
    t_size playlist_get_focus_item(t_size) override { unasked(); }
    bool playlist_get_name(t_size, pfc::string_base&) override { unasked(); }
    bool playlist_reorder_items(t_size, const t_size*, t_size) override { unasked(); }
    void playlist_set_selection(t_size list, const bit_array &affected, const bit_array &on) override {
        if (!changes) unasked();
        std::string said = "select";
        for (size_t i = 0; i < playlist_get_item_count(list); i++) said += !affected.get(i) ? " ." : on.get(i) ? " 1" : " 0";
        changes->push_back(said);
    }
    bool playlist_remove_items(t_size, const bit_array&) override { unasked(); }
    bool playlist_replace_item(t_size, t_size, const metadb_handle_ptr&) override { unasked(); }
    void playlist_set_focus_item(t_size list, t_size item) override {
        if (!changes) unasked();
        changes->push_back("focus " + std::to_string(list) + ":" + std::to_string(item));
    }
    t_size playlist_insert_items(t_size, t_size, const pfc::list_base_const_t<metadb_handle_ptr>&, const bit_array&) override { unasked(); }
    void playlist_ensure_visible(t_size, t_size) override { unasked(); }
    bool playlist_rename(t_size, const char*, t_size) override { unasked(); }
    void playlist_undo_backup(t_size) override { unasked(); }
    bool playlist_undo_restore(t_size) override { unasked(); }
    bool playlist_redo_restore(t_size) override { unasked(); }
    bool playlist_is_undo_available(t_size) override { unasked(); }
    bool playlist_is_redo_available(t_size) override { unasked(); }
    void playlist_item_format_title(t_size list, t_size item, titleformat_hook*, pfc::string_base &out, const service_ptr_t<titleformat_object> &script, titleformat_text_filter*, playback_control::t_display_level) override {
        if (!formatted) unasked();
        out = formatted(list, item, script.get_ptr()).c_str();
    }
    bool get_playing_item_location(t_size *list, t_size *item) override {
        if (!playing) unasked();
        *list = playing->first;
        *item = playing->second;
        return *list != SIZE_MAX;
    }
    bool playlist_sort_by_format(t_size, const char*, bool) override { unasked(); }
    void on_files_deleted_sorted(const pfc::list_base_const_t<const char*>&) override { unasked(); }
    void on_files_moved_sorted(const pfc::list_base_const_t<const char*>&, const pfc::list_base_const_t<const char*>&) override { unasked(); }
    bool playlist_lock_install(t_size, const service_ptr_t<playlist_lock>&) override { unasked(); }
    bool playlist_lock_uninstall(t_size, const service_ptr_t<playlist_lock>&) override { unasked(); }
    bool playlist_lock_is_present(t_size) override { unasked(); }
    bool playlist_lock_query_name(t_size, pfc::string_base&) override { unasked(); }
    bool playlist_lock_show_ui(t_size) override { unasked(); }
    t_uint32 playlist_lock_get_filter_mask(t_size) override { unasked(); }
    t_size playback_order_get_count() override { unasked(); }
    const char * playback_order_get_name(t_size) override { unasked(); }
    GUID playback_order_get_guid(t_size) override { unasked(); }
    t_size playback_order_get_active() override { unasked(); }
    void playback_order_set_active(t_size) override { unasked(); }
    void queue_remove_mask(bit_array const&) override { unasked(); }
    void queue_add_item_playlist(t_size, t_size) override { unasked(); }
    void queue_add_item(metadb_handle_ptr) override { unasked(); }
    t_size queue_get_count() override {
        if (!queue) unasked();
        return queue->size();
    }
    void queue_get_contents(pfc::list_base_t<t_playback_queue_item> &out) override {
        if (!queue) unasked();
        out.remove_all();
        for (const t_playback_queue_item &item : *queue) out.add_item(item);
    }
    t_size queue_find_index(t_playback_queue_item const&) override { unasked(); }
    void modify_callback(playlist_callback*, unsigned) override { unasked(); }
    void modify_callback(playlist_callback_single*, unsigned) override { unasked(); }
    bool playlist_execute_default_action(t_size, t_size) override { unasked(); }
    virtual Properties &propertiesOf(size_t list) { return lists.at(list).properties; }
    static std::string nameOf(const GUID &property) { return pfc::print_guid(property).get_ptr(); }
    void playlist_set_property(t_size list, const GUID &property, stream_reader *from, t_size size, abort_callback &abort) override {
        if (refusesProperties) throw exception_io();
        std::string bytes(size, '\0');
        from->read_object(bytes.data(), size, abort);
        propertiesOf(list)[nameOf(property)] = std::move(bytes);
    }
    bool playlist_get_property(t_size list, const GUID &property, stream_writer *to, abort_callback &abort) override {
        const Properties &all = propertiesOf(list);
        const auto found = all.find(nameOf(property));
        if (found == all.end()) return false;
        to->write_object(found->second.data(), found->second.size(), abort);
        return true;
    }
    bool playlist_have_property(t_size list, const GUID &property) override { return propertiesOf(list).count(nameOf(property)) > 0; }
    bool playlist_remove_property(t_size list, const GUID &property) override { return propertiesOf(list).erase(nameOf(property)) > 0; }
    void playlist_set_runtime_property(t_size, const GUID&, service_ptr_t<service_base>) override { unasked(); }
    bool playlist_get_runtime_property(t_size, const GUID&, service_ptr_t<service_base>&) override { unasked(); }
    bool playlist_have_runtime_property(t_size, const GUID&) override { unasked(); }
    bool playlist_remove_runtime_property(t_size, const GUID&) override { unasked(); }
    t_size recycler_get_count() override { unasked(); }
    void recycler_get_content(t_size, metadb_handle_list_ref) override { unasked(); }
    void recycler_get_name(t_size, pfc::string_base&) override { unasked(); }
    t_uint32 recycler_get_id(t_size) override { unasked(); }
    void recycler_purge(const bit_array&) override { unasked(); }
    void recycler_restore(t_size) override { unasked(); }
    void playlist_get_sideinfo(t_size, stream_writer*, abort_callback&) override { unasked(); }
    t_size create_playlist_ex(const char*, t_size, t_size, metadb_handle_list_cref, stream_reader*, abort_callback&) override { unasked(); }
};

struct FakeMetadbIo : metadb_io_v3 {
    inline static std::vector<metadb_io_callback_dynamic *> heard;
    struct Reload {
        size_t tracks;
        bool quietly;  // whatever is known of them, in the background
        completion_notify_ptr done;
    };
    inline static std::vector<Reload> reloads;

    void register_callback(metadb_io_callback_dynamic *callback) override { heard.push_back(callback); }
    void unregister_callback(metadb_io_callback_dynamic *callback) override { std::erase(heard, callback); }

    bool is_busy() override { unasked(); }
    bool is_updating_disabled() override { unasked(); }
    bool is_file_updating_blocked() override { unasked(); }
    void highlight_running_process() override { unasked(); }
    t_load_info_state load_info_multi(metadb_handle_list_cref, t_load_info_type, fb2k::hwnd_t, bool) override { unasked(); }
    t_update_info_state update_info_multi(metadb_handle_list_cref, const pfc::list_base_const_t<file_info*>&, fb2k::hwnd_t, bool) override { unasked(); }
    t_update_info_state rewrite_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { unasked(); }
    t_update_info_state remove_info_multi(metadb_handle_list_cref, fb2k::hwnd_t, bool) override { unasked(); }
    void hint_multi(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info*>&, const pfc::list_base_const_t<t_filestats>&, const bit_array&) override { unasked(); }
    void hint_multi_async(metadb_handle_list_cref, const pfc::list_base_const_t<const file_info*>&, const pfc::list_base_const_t<t_filestats>&, const bit_array&) override { unasked(); }
    void hint_reader(service_ptr_t<input_info_reader>, const char*, abort_callback&) override { unasked(); }
    void path_to_handles_simple(const char*, metadb_handle_list_ref) override { unasked(); }
    void dispatch_refresh(metadb_handle_list_cref) override { unasked(); }
    void load_info_async(metadb_handle_list_cref tracks, t_load_info_type type, fb2k::hwnd_t, t_uint32 flags, completion_notify_ptr done) override {
        reloads.push_back({tracks.get_count(), type == load_info_force && flags == (op_flag_background | op_flag_delay_ui), done});
    }
    void update_info_async(metadb_handle_list_cref, service_ptr_t<file_info_filter>, fb2k::hwnd_t, t_uint32, completion_notify_ptr) override { unasked(); }
    void rewrite_info_async(metadb_handle_list_cref, fb2k::hwnd_t, t_uint32, completion_notify_ptr) override { unasked(); }
    void remove_info_async(metadb_handle_list_cref, fb2k::hwnd_t, t_uint32, completion_notify_ptr) override { unasked(); }
    metadb_hint_list::ptr create_hint_list() override { unasked(); }
};

// host() with one playlist of these tracks.
inline Host &hostWithPlaylist(size_t tracks) {
    static const bool added = [] {
        host().services.emplace_back(playlist_manager::class_guid, new service_impl_t<FakePlaylists>());
        host().services.emplace_back(metadb_io::class_guid, new service_impl_t<FakeMetadbIo>());
        return true;
    }();
    (void)added;
    FakePlaylists::List list;
    list.guid.Data1 = 1;
    for (size_t i = 0; i < tracks; i++) list.items.push_back(trackAt("file://C:\\music\\t" + std::to_string(i)));
    FakePlaylists::lists = {std::move(list)};
    FakePlaylists::active = 0;
    return host();
}

}  // namespace
