//
//  FoobarPlaylistsTests.cpp
//  foo_plorg
//
//  What foobar2000 is asked for: names, places, selection, filters, and where the tracks of an import go.
//

#include "plorg/fb2k/FoobarPlaylists.h"

#include "common/tests/Check.h"
#include "fb2k/tests/FakeHost.h"

#include <algorithm>
#include <cstdint>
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

using namespace jl::plorg;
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

metadb_handle_ptr handle(const playable_location &at) {
    const service_ptr_t<service_impl_t<Handle>> out = new service_impl_t<Handle>();
    out->location = at;
    return out;
}

struct Database : metadb {
    void database_lock() override {}
    void database_unlock() override {}
    void handle_create(metadb_handle_ptr &out, const playable_location &at) override { out = handle(at); }
};

struct Playlist {
    std::string name;
    Strings tracks;
    std::vector<bool> selected;
};

struct Manager : playlist_manager {
    std::vector<Playlist> all;
    t_size activeOne = pfc_infinite, playingOne = pfc_infinite;
    bool refuses = false;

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
        all.insert(all.begin() + static_cast<std::ptrdiff_t>(index), Playlist{{name, strnlen(name, length)}, {}, {}});
        return index;
    }
    t_size playlist_get_item_count(t_size i) override { return all.at(i).tracks.size(); }
    void playlist_enum_items(t_size i, enum_items_callback &callback, const bit_array &mask) override {
        for (size_t row = 0; row < all.at(i).tracks.size(); row++) {
            if (mask.get(row)) (void)callback.on_item(row, handle(make_playable_location(all[i].tracks[row].c_str(), 0)), false);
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
};

struct Playback : playback_control {
    bool playing = false;
    bool is_playing() override { return playing; }
    bool get_now_playing(metadb_handle_ptr &) override { return false; }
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

// An import ends when the test says so.
struct Filter : playlist_incoming_item_filter_v2 {
    Strings paths;
    t_uint32 flags = 0;
    process_locations_notify_ptr notify;
    void process_locations_async(const pfc::list_base_const_t<const char *> &urls, t_uint32 f, const char *, const char *, fb2k::hwnd_t,
                                 process_locations_notify_ptr n) override {
        paths.clear();
        for (size_t i = 0; i < urls.get_count(); i++) paths.emplace_back(urls[i]);
        flags = f;
        notify = std::move(n);
    }
    void arrive(const Strings &tracks) {
        metadb_handle_list items;
        for (const std::string &t : tracks) items.add_item(handle(make_playable_location(t.c_str(), 0)));
        notify->on_completion(items);
    }

    // Not asked for.
    bool filter_items(metadb_handle_list_cref, metadb_handle_list_ref) override { return false; }
    bool process_locations(const pfc::list_base_const_t<const char *> &, pfc::list_base_t<metadb_handle_ptr> &, bool, const char *, const char *, fb2k::hwnd_t) override {
        return false;
    }
    bool process_dropped_files(IDataObject *, pfc::list_base_t<metadb_handle_ptr> &, bool, HWND) override { return false; }
    bool process_dropped_files_check(IDataObject *) override { return false; }
    bool process_dropped_files_check_if_native(IDataObject *) override { return false; }
    IDataObject *create_dataobject(const pfc::list_base_const_t<metadb_handle_ptr> &) override { return nullptr; }
    bool process_dropped_files_check_ex(IDataObject *, DWORD *) override { return false; }
    bool process_dropped_files_delayed(dropped_files_data &, IDataObject *) override { return false; }
    void process_dropped_files_async(IDataObject *, t_uint32, HWND, process_locations_notify_ptr) override {}
};

struct Lines final : jl::Log {
    void line(std::string_view text) override { all.emplace_back(text); }
    Strings all;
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

struct Fixture {
    explicit Fixture(std::vector<Playlist> playlists) {
        (void)service<Database, metadb>();
        manager.all = std::move(playlists);
        manager.activeOne = manager.playingOne = pfc_infinite;
        manager.refuses = playback.playing = false;
        filter.paths.clear();
    }
    const Playlist &at(size_t index) const { return manager.all.at(index); }

    Manager &manager = service<Manager, playlist_manager>();
    Playback &playback = service<Playback, playback_control>();
    Filter &filter = service<Filter, playlist_incoming_item_filter>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    Strings arrived;
    std::shared_ptr<OrganizerHost> playlists = makeFoobarPlaylists({
        .log = log,
        .stored = [](const Strings &paths) {
            Strings out = paths;
            for (std::string &p : out) {
                if (p.starts_with("N:")) p = "L:" + p.substr(2);
                else if (p == "refused") p.clear();
            }
            return out;
        },
        .dropArrived = [this](const std::string &name) { arrived.push_back(name); },
    });
};

constexpr t_uint32 kNoFilter = playlist_incoming_item_filter_v2::op_flag_no_filter, kDelayUi = playlist_incoming_item_filter_v2::op_flag_delay_ui;

} // namespace

TEST(playlistsByNameAndPlace) {
    Fixture f({{"A", {"x"}, {false}}, {"B", {}, {}}});
    CHECK_EQ(f.playlists->count(), 2u);
    CHECK_EQ(f.playlists->name(1), "B");
    CHECK(f.playlists->find("B") == 1u);
    CHECK(f.playlists->find("b") == 1u);
    CHECK(!f.playlists->find("C"));
    CHECK(f.playlists->create("C") == 2u);
    CHECK(f.playlists->rename(2, std::string("D\0E", 3)));
    CHECK_EQ(f.at(2).name, "D");
    CHECK_EQ(f.playlists->trackCount(0), 1u);
    f.playlists->remove(0);
    CHECK_EQ(f.at(0).name, "B");
    f.manager.refuses = true;
    CHECK(!f.playlists->create("E"));
}

TEST(activeAndPlaying) {
    Fixture f({{"A", {}, {}}, {"B", {}, {}}});
    CHECK(!f.playlists->active());
    f.playlists->activate(1);
    CHECK(f.playlists->active() == 1u);
    f.manager.playingOne = 0;
    CHECK(!f.playlists->playing());  // foobar2000 keeps the last one while stopped
    f.playback.playing = true;
    CHECK(f.playlists->playing() == 0u);
}

TEST(addedTracks) {
    Fixture f({{"A", {"old"}, {false}}});
    CHECK_EQ(f.playlists->addTracks(0, 0, {{"file://C:\\one.flac", 0}, {"file://C:\\two.flac", 3}}, false), 2u);
    CHECK_EQ(f.playlists->addTracks(0, 3, {{"file://C:\\three.flac", 0}}, true), 1u);
    CHECK(f.at(0).tracks == (Strings{"file://C:\\one.flac", "file://C:\\two.flac#3", "old", "file://C:\\three.flac"}));
    CHECK(f.at(0).selected == (std::vector<bool>{false, false, false, true}));
}

TEST(copiedTracks) {
    Fixture f({{"A", {"a", "b", "c"}, {false, false, false}}, {"B", {"d"}, {false}}});
    CHECK_EQ(f.playlists->copyTracks(0, {0, 2}, 1), 2u);
    CHECK(f.at(1).tracks == (Strings{"d", "a", "c"}));
    CHECK(f.at(1).selected == (std::vector<bool>{false, true, true}));
}

TEST(importToTheStartWithoutFilter) {
    Fixture f({{"A", {"old"}, {false}}});
    f.playlists->importTracks(0, "A", {"N:\\one.flac", "C:\\two.flac"});
    CHECK(f.filter.paths == (Strings{"L:\\one.flac", "C:\\two.flac"}));
    CHECK_EQ(f.filter.flags, kNoFilter | kDelayUi);
    CHECK_EQ(f.at(0).tracks.size(), 1u);
    f.filter.arrive({"one", "two"});
    CHECK(f.at(0).tracks == (Strings{"one", "two", "old"}));
    CHECK(f.at(0).selected == (std::vector<bool>{false, false, false}));
    CHECK(f.log->all == Strings{"Added 2 tracks to playlist: A"});
    f.filter.arrive({});
    CHECK_EQ(f.log->all.size(), 1u);
    f.filter.notify->on_aborted();
    CHECK_EQ(f.log->all.back(), "Track import aborted for playlist: A");
}

TEST(dropToTheEndByName) {
    Fixture f({{"A", {"old"}, {false}}, {"B", {}, {}}});
    CHECK(f.playlists->importDropped("A", {"C:\\one.flac", "refused"}));
    CHECK(f.filter.paths == Strings{"C:\\one.flac"});
    CHECK_EQ(f.filter.flags, kDelayUi);
    // The playlist gets another place before the tracks arrive.
    std::swap(f.manager.all[0], f.manager.all[1]);
    f.filter.arrive({"one"});
    CHECK(f.at(0).tracks.empty());
    CHECK(f.at(1).tracks == (Strings{"old", "one"}));
    CHECK(f.at(1).selected == (std::vector<bool>{false, true}));
    CHECK(f.arrived == Strings{"A"});
    CHECK(f.log->all == Strings{"Added 1 dropped tracks to playlist: A"});

    f.filter.arrive({});
    CHECK_EQ(f.log->all.back(), "Drop contained no playable tracks for playlist: A");
    f.manager.all.pop_back();
    f.filter.arrive({"one"});
    CHECK_EQ(f.log->all.back(), "Drop target playlist no longer exists: A");
    f.filter.notify->on_aborted();
    CHECK_EQ(f.log->all.back(), "Drop import aborted for playlist: A");
    CHECK_EQ(f.arrived.size(), 1u);
}

TEST(dropsWithNothingToImport) {
    Fixture f({{"A", {}, {}}});
    CHECK(!f.playlists->importDropped("A", {"refused"}));
    CHECK(!f.playlists->importDropped("", {"C:\\one.flac"}));
    CHECK(f.filter.paths.empty());
}
