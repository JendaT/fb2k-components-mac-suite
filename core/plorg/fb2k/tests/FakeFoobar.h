//
//  FakeFoobar.h
//
//  foobar2000's playlists, tracks and player in memory, for the tests of core/plorg/fb2k. Include it once in a program.
//

#pragma once

#include "fb2k/tests/FakeHost.h"
#include "plorg/fb2k/MirrorField.h"
#include "plorg/fb2k/PlaylistCallbacks.h"

#include <algorithm>
#include <cstddef>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

// Of foobar2000's shared.dll, for playlist_manager::find_playlist. Here only ASCII letters count as the same in either case.
static int __cdecl compareAnyCase(const char *a, t_size aLength, const char *b, t_size bLength) noexcept {
    std::string x(a, strnlen(a, aLength)), y(b, strnlen(b, bLength));
    for (std::string *s : {&x, &y}) std::ranges::transform(*s, s->begin(), [](char c) { return c >= 'A' && c <= 'Z' ? static_cast<char>(c + 32) : c; });
    return x.compare(y);
}
extern "C" void *const __imp_stricmp_utf8_ex = reinterpret_cast<void *>(compareAnyCase);

using Strings = std::vector<std::string>;

namespace {

struct Handle : metadb_handle {
    playable_location_impl location;
    const playable_location &get_location() const override { return location; }
    bool format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void metadb_lock() override {}
    void metadb_unlock() override {}
    t_filestats get_filestats() const override { return filestats_invalid; }
    bool is_info_loaded() const override { return false; }
    bool get_info(file_info &) const override { return false; }
    bool get_info_locked(const file_info *&) const override { return false; }
    bool is_info_loaded_async() const override { return false; }
    bool get_info_async(file_info &) const override { return false; }
    bool get_info_async_locked(const file_info *&) const override { return false; }
    void format_title_from_external_info(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool format_title_nonlocking(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void format_title_from_external_info_nonlocking(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool get_browse_info(file_info &, t_filetimestamp &) const override { return false; }
    bool get_browse_info_locked(const file_info *&, t_filetimestamp &) const override { return false; }
    bool get_info_ref(metadb_info_container::ptr &) const override { return false; }
    bool get_async_info_ref(metadb_info_container::ptr &) const override { return false; }
    void get_browse_info_ref(metadb_info_container::ptr &, metadb_info_container::ptr &) const override {}
    metadb_info_container::ptr get_info_ref() const override { return {}; }
    metadb_info_container::ptr get_async_info_ref() const override { return {}; }
};

// One for each location, as foobar2000 has it.
metadb_handle_ptr handle(const playable_location &at) {
    static std::map<std::pair<std::string, unsigned>, service_ptr_t<service_impl_t<Handle>>> all;
    auto &out = all[{at.get_path(), at.get_subsong()}];
    if (out.is_empty()) {
        out = new service_impl_t<Handle>();
        out->location = at;
    }
    return out;
}
metadb_handle_ptr handle(const std::string &path) { return handle(make_playable_location(path.c_str(), 0)); }

struct Database : metadb {
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr &out, const playable_location &at) override { out = handle(at); }
};

struct Playlist {
    std::string name;
    Strings tracks;
    std::vector<bool> selected;
    GUID id = pfc::guid_null;
};

struct Manager : playlist_manager_v5 {
    std::vector<Playlist> all;
    t_size activeOne = pfc_infinite, playingOne = pfc_infinite;
    bool refuses = false;
    bool withIds = true;  // false: a foobar2000 whose playlists have none

    template <class T> static bool handle_service_query(service_ptr &out, const GUID &id, T *in) {
        return (in->withIds || id != playlist_manager_v5::class_guid) && service_base::handle_service_query(out, id, in);
    }
    GUID playlist_get_guid(size_t i) override { return all.at(i).id; }
    size_t find_playlist_by_guid(const GUID &id) override {
        const auto found = std::ranges::find(all, id, &Playlist::id);
        return found == all.end() ? pfc_infinite : static_cast<size_t>(found - all.begin());
    }

    t_size get_playlist_count() override { return all.size(); }
    t_size get_active_playlist() override { return activeOne; }
    void set_active_playlist(t_size i) override { activeOne = i; }
    t_size get_playing_playlist() override { return playingOne; }
    bool remove_playlists(const bit_array &mask) override {
        for (size_t i = all.size(); i-- > 0;) {
            if (mask.get(i)) all.erase(all.begin() + static_cast<std::ptrdiff_t>(i));
        }
        return true;
    }
    t_size create_playlist(const char *name, t_size length, t_size at) override {
        if (refuses) return pfc_infinite;
        const size_t index = std::min(at, all.size());
        all.insert(all.begin() + static_cast<std::ptrdiff_t>(index), Playlist{{name, strnlen(name, length)}, {}, {}, pfc::guid_null});
        return index;
    }
    t_size playlist_get_item_count(t_size i) override { return all.at(i).tracks.size(); }
    void playlist_enum_items(t_size i, enum_items_callback &callback, const bit_array &mask) override {
        for (size_t row = 0; row < all.at(i).tracks.size(); row++) {
            if (mask.get(row)) (void)callback.on_item(row, handle(all[i].tracks[row]), false);
        }
    }
    bool playlist_get_name(t_size i, pfc::string_base &out) override {
        if (i >= all.size()) return false;
        out = all[i].name.c_str();
        return true;
    }
    t_size playlist_insert_items(t_size i, t_size at, const pfc::list_base_const_t<metadb_handle_ptr> &items, const bit_array &selection) override {
        for (size_t n = 0; n < items.get_count(); n++) {
            const auto &track = items[n]->get_location();
            std::string text = track.get_path();
            if (track.get_subsong() > 0) text += '#' + std::to_string(track.get_subsong());
            all.at(i).tracks.insert(all[i].tracks.begin() + static_cast<std::ptrdiff_t>(at + n), text);
            all[i].selected.insert(all[i].selected.begin() + static_cast<std::ptrdiff_t>(at + n), selection.get(n));
        }
        return at;
    }
    bool playlist_rename(t_size i, const char *name, t_size length) override {
        if (i >= all.size()) return false;
        all[i].name.assign(name, strnlen(name, length));
        return true;
    }

    // Not asked for.
    void set_playing_playlist(t_size) override {}
    bool reorder(const t_size *, t_size) override { return false; }
    t_size playlist_get_focus_item(t_size) override { return pfc_infinite; }
    bool playlist_reorder_items(t_size, const t_size *, t_size) override { return false; }
    void playlist_set_selection(t_size, const bit_array &, const bit_array &) override {}
    bool playlist_remove_items(t_size, const bit_array &) override { return false; }
    bool playlist_replace_item(t_size, t_size, const metadb_handle_ptr &) override { return false; }
    void playlist_set_focus_item(t_size, t_size) override {}
    void playlist_ensure_visible(t_size, t_size) override {}
    void playlist_undo_backup(t_size) override {}
    bool playlist_undo_restore(t_size) override { return false; }
    bool playlist_redo_restore(t_size) override { return false; }
    bool playlist_is_undo_available(t_size) override { return false; }
    bool playlist_is_redo_available(t_size) override { return false; }
    void playlist_item_format_title(t_size, t_size, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *,
                                    playback_control::t_display_level) override {}
    bool get_playing_item_location(t_size *, t_size *) override { return false; }
    bool playlist_sort_by_format(t_size, const char *, bool) override { return false; }
    void on_files_deleted_sorted(const pfc::list_base_const_t<const char *> &) override {}
    void on_files_moved_sorted(const pfc::list_base_const_t<const char *> &, const pfc::list_base_const_t<const char *> &) override {}
    bool playlist_lock_install(t_size, const service_ptr_t<playlist_lock> &) override { return false; }
    bool playlist_lock_uninstall(t_size, const service_ptr_t<playlist_lock> &) override { return false; }
    bool playlist_lock_is_present(t_size) override { return false; }
    bool playlist_lock_query_name(t_size, pfc::string_base &) override { return false; }
    bool playlist_lock_show_ui(t_size) override { return false; }
    t_uint32 playlist_lock_get_filter_mask(t_size) override { return 0; }
    t_size playback_order_get_count() override { return 0; }
    const char *playback_order_get_name(t_size) override { return ""; }
    GUID playback_order_get_guid(t_size) override { return pfc::guid_null; }
    t_size playback_order_get_active() override { return 0; }
    void playback_order_set_active(t_size) override {}
    void queue_remove_mask(bit_array const &) override {}
    void queue_add_item_playlist(t_size, t_size) override {}
    void queue_add_item(metadb_handle_ptr) override {}
    t_size queue_get_count() override { return 0; }
    void queue_get_contents(pfc::list_base_t<t_playback_queue_item> &) override {}
    t_size queue_find_index(t_playback_queue_item const &) override { return pfc_infinite; }
    void register_callback(playlist_callback *, unsigned) override {}
    void register_callback(playlist_callback_single *, unsigned) override {}
    void unregister_callback(playlist_callback *) override {}
    void unregister_callback(playlist_callback_single *) override {}
    void modify_callback(playlist_callback *, unsigned) override {}
    void modify_callback(playlist_callback_single *, unsigned) override {}
    bool playlist_execute_default_action(t_size, t_size) override { return false; }
    void playlist_set_property(t_size, const GUID &, stream_reader *, t_size, abort_callback &) override {}
    bool playlist_get_property(t_size, const GUID &, stream_writer *, abort_callback &) override { return false; }
    bool playlist_have_property(t_size, const GUID &) override { return false; }
    bool playlist_remove_property(t_size, const GUID &) override { return false; }
    void playlist_set_runtime_property(t_size, const GUID &, service_ptr_t<service_base>) override {}
    bool playlist_get_runtime_property(t_size, const GUID &, service_ptr_t<service_base> &) override { return false; }
    bool playlist_have_runtime_property(t_size, const GUID &) override { return false; }
    bool playlist_remove_runtime_property(t_size, const GUID &) override { return false; }
    t_size recycler_get_count() override { return 0; }
    void recycler_get_content(t_size, metadb_handle_list_ref) override {}
    void recycler_get_name(t_size, pfc::string_base &) override {}
    t_uint32 recycler_get_id(t_size) override { return 0; }
    void recycler_purge(const bit_array &) override {}
    void recycler_restore(t_size) override {}
    void playlist_get_sideinfo(t_size, stream_writer *, abort_callback &) override {}
    t_size create_playlist_ex(const char *, t_size, t_size, metadb_handle_list_cref, stream_reader *, abort_callback &) override { return pfc_infinite; }
};

struct Playback : playback_control {
    bool playing = false;
    bool is_playing() override { return playing; }
    metadb_handle_ptr track;
    bool get_now_playing(metadb_handle_ptr &out) override {
        out = track;
        return track.is_valid();
    }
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
    bool playback_format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *, t_display_level) override {
        return false;
    }
};

template <typename T, typename Api>
T &service() {
    static const service_ptr_t<service_impl_t<T>> only = [] {
        const service_ptr_t<service_impl_t<T>> made = new service_impl_t<T>();
        host().services.emplace_back(Api::class_guid, made);
        return made;
    }();
    return *only;
}

// The callback of this kind that the component has registered.
template <typename T>
T &registered() {
    static const service_ptr_t<T> only = [] {
        service_ptr_t<T> found;
        for (auto *factory = foobar2000_get_interface(&host(), nullptr)->get_service_list(); factory; factory = factory->__internal__next) {
            if (factory->get_class_guid() != T::class_guid) continue;
            service_ptr made;
            factory->instance_create(made);
            found = static_cast<T *>(made.get_ptr());
        }
        return found;
    }();
    return *only;
}

} // namespace

// What each platform defines for the callbacks and the field.
static jl::plorg::PlaylistListeners *listeners = nullptr;
static std::shared_ptr<const jl::plorg::MirrorSnapshot> published;
jl::plorg::PlaylistListeners &jl::plorg::playlistListeners() {
    return *listeners;
}
std::shared_ptr<const jl::plorg::MirrorSnapshot> jl::plorg::currentMirrorSnapshot() {
    return published;
}
