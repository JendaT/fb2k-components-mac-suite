//
//  PanelWorldHere.h
//  foo_simplaylist_mac
//
//  foobar2000 as a whole panel sees it, on Windows' SDK: playlists that change, titles, one track's tags, playback and the
//  selection holders, for PanelControllerCases.h. The Mac's Tests/PanelControllerTests.mm has the same names over its own
//  fake host. What changes something is in log(), in the same words on both.
//

#pragma once

#include "FakePlaylists.h"

#include <map>

// What opening a file notes for a crash report, from foobar2000's shared.dll, which no test has (FakeHost.h).
static void *__cdecl callNoted(void *self, const char *) { return self; }
static void __cdecl callLeft(void *) {}
extern "C" void *const callNotedImport __asm__("__imp_??0uCallStackTracker@@QEAA@PEBD@Z") = reinterpret_cast<void *>(callNoted);
extern "C" void *const callLeftImport __asm__("__imp_??1uCallStackTracker@@QEAA@XZ") = reinterpret_cast<void *>(callLeft);

namespace world {

using Lines = std::vector<std::string>;
struct Song {
    std::string path;                                        // the file's, with no scheme
    std::map<std::string, std::string> titles;               // by pattern; one that isn't there gives "?"
    std::map<std::string, std::vector<std::string>> tags;
    double seconds = 60;
    uint32_t subsong = 0;
};
struct Playlist {
    GUID guid{};
    std::string name;
    std::vector<metadb_handle_ptr> items;
    std::vector<bool> selected;
    size_t focus = SIZE_MAX;
    uint32_t lock = 0;
    std::map<std::string, std::string> properties;           // by print_guid's text
};
struct State {
    std::vector<Playlist> playlists;
    size_t active = SIZE_MAX, playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
    bool playing = false;
    Lines log;
    std::vector<t_playback_queue_item> queue;
    std::vector<std::pair<service_ptr_t<file_info_filter>, metadb_handle_ptr>> writes;
    uint32_t made = 0, subsongs = 1;    // subsongs: how many tracks a file says it has inside
    std::function<void()> changed;      // told of each change of a playlist, where foobar2000 tells its callbacks
};
inline State &state() {
    static State &all = *new State();
    return all;
}
inline void did(const std::string &what) { state().log.push_back(what); }

struct Script : titleformat_object_v2 {
    const std::string pattern;
    explicit Script(const char *text) : pattern(text) {}
    void run(titleformat_hook *, pfc::string_base &, titleformat_text_filter *) override { unasked(); }
    const char *enum_used_fields(size_t) override { unasked(); }
    const char *enum_used_functions(size_t) override { unasked(); }
    bool requires_metadb_info() override { return false; }
};
struct Info : metadb_info_container {
    file_info_impl fields;
    t_filestats seen = filestats_invalid;
    const file_info &info() override { return fields; }
    const t_filestats &stats() override { return seen; }
    bool isInfoPartial() override { return false; }
};
struct Track : FakeTrack {
    Song song;
    playable_location_impl place;
    explicit Track(Song s) : FakeTrack(""), song(std::move(s)), place(("file://" + song.path).c_str(), song.subsong) {}
    const playable_location &get_location() const override { return place; }
    std::string titleOf(const titleformat_object *script) const {
        const auto found = song.titles.find(static_cast<const Script *>(script)->pattern);
        return found == song.titles.end() ? "?" : found->second;
    }
    metadb_info_container::ptr get_info_ref() const override {
        auto *made = new service_impl_t<Info>();
        made->fields.set_length(song.seconds);
        for (const auto &[name, values] : song.tags) {
            for (const std::string &value : values) made->fields.meta_add(name.c_str(), value.c_str());
        }
        return made;
    }
    bool get_info_ref(metadb_info_container::ptr &out) const override { return out = get_info_ref(), true; }
    void get_browse_info_ref(metadb_info_container::ptr &info, metadb_info_container::ptr &browse) const override {
        info = get_info_ref();
        browse.release();
    }
    t_filestats get_filestats() const override { return filestats_invalid; }
    bool format_title(titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script, titleformat_text_filter *) override {
        return out = titleOf(script.get_ptr()).c_str(), true;
    }
    void format_title_from_external_info(const file_info &, titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script,
                                         titleformat_text_filter *) override {
        out = titleOf(script.get_ptr()).c_str();
    }
    void formatTitle_v2(const rec_t &, titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script,
                        titleformat_text_filter *) override {
        out = titleOf(script.get_ptr()).c_str();
    }
};
inline Track &songOf(const metadb_handle_ptr &track) { return *static_cast<Track *>(track.get_ptr()); }
inline metadb_handle_ptr makeTrack(const Song &song) { return new service_impl_t<Track>(song); }

struct Compiler : titleformat_compiler {
    bool compile(titleformat_object::ptr &out, const char *pattern) override {
        if (std::strstr(pattern, "$bad(")) return false;
        out = new service_impl_t<Script>(pattern);
        return true;
    }
};

struct Playlists : FakePlaylists {
    static void did(const std::string &what) {
        world::did(what);
        if (const auto changed = state().changed) changed();
    }
    static Playlist &at(size_t list) { return state().playlists.at(list); }
    Properties &propertiesOf(size_t list) override { return at(list).properties; }
    t_size get_playlist_count() override { return state().playlists.size(); }
    t_size get_active_playlist() override { return state().active; }
    void set_active_playlist(t_size list) override { state().active = list, did("activate " + std::to_string(list)); }
    t_size playlist_get_item_count(t_size list) override { return list < get_playlist_count() ? at(list).items.size() : 0; }
    void playlist_enum_items(t_size list, enum_items_callback &item, const bit_array &mask) override {
        for (size_t i = 0; i < playlist_get_item_count(list); i++) {
            if (mask.get(i) && !item.on_item(i, at(list).items[i], at(list).selected[i])) return;
        }
    }
    GUID playlist_get_guid(size_t list) override { return at(list).guid; }
    size_t find_playlist_by_guid(const GUID &guid) override {
        for (size_t i = 0; i < get_playlist_count(); i++) {
            if (at(i).guid == guid) return i;
        }
        return SIZE_MAX;
    }
    bool playlist_get_name(t_size list, pfc::string_base &out) override {
        if (list >= get_playlist_count()) return false;
        return out = at(list).name.c_str(), true;
    }
    t_size playlist_get_focus_item(t_size list) override { return at(list).focus; }
    void playlist_set_focus_item(t_size list, t_size item) override {
        at(list).focus = item;
        did("focus " + std::to_string((long long)item));
    }
    void playlist_set_selection(t_size list, const bit_array &affected, const bit_array &on) override {
        std::string now;
        for (size_t i = 0; i < at(list).items.size(); i++) {
            if (affected.get(i)) at(list).selected[i] = on.get(i);
            now += at(list).selected[i] ? '1' : '0';
        }
        did("select " + now);
    }
    bool playlist_lock_is_present(t_size list) override { return at(list).lock != 0; }
    t_uint32 playlist_lock_get_filter_mask(t_size list) override { return at(list).lock; }
    void playlist_undo_backup(t_size) override { did("undo point"); }
    bool playlist_undo_restore(t_size) override { return did("undo"), true; }
    bool playlist_redo_restore(t_size) override { return did("redo"), true; }
    bool playlist_remove_items(t_size list, const bit_array &mask) override {
        if (at(list).lock & playlist_lock::filter_remove) return false;
        std::vector<metadb_handle_ptr> left;
        std::vector<bool> selected;
        for (size_t i = 0; i < at(list).items.size(); i++) {
            if (mask.get(i)) continue;
            left.push_back(at(list).items[i]);
            selected.push_back(at(list).selected[i]);
        }
        const size_t gone = at(list).items.size() - left.size();
        at(list).items = std::move(left);
        at(list).selected = std::move(selected);
        did("remove " + std::to_string(gone));
        return true;
    }
    bool playlist_reorder_items(t_size list, const t_size *order, t_size count) override {
        std::vector<metadb_handle_ptr> items;
        std::string said;
        for (size_t i = 0; i < count; i++) items.push_back(at(list).items.at(order[i])), said += " " + std::to_string(order[i]);
        at(list).items = std::move(items);
        did("reorder" + said);
        return true;
    }
    t_size playlist_insert_items(t_size list, t_size base, const pfc::list_base_const_t<metadb_handle_ptr> &items, const bit_array &selection) override {
        if (at(list).lock & playlist_lock::filter_add) return SIZE_MAX;
        base = std::min<size_t>(base, at(list).items.size());
        for (size_t i = 0; i < items.get_count(); i++) {
            at(list).items.insert(at(list).items.begin() + (ptrdiff_t)(base + i), items[i]);
            at(list).selected.insert(at(list).selected.begin() + (ptrdiff_t)(base + i), selection.get(i));
        }
        did("insert " + std::to_string(items.get_count()) + " at " + std::to_string(base));
        return base;
    }
    void playlist_item_format_title(t_size list, t_size item, titleformat_hook *, pfc::string_base &out, const service_ptr_t<titleformat_object> &script,
                                    titleformat_text_filter *, playback_control::t_display_level) override {
        out = songOf(at(list).items.at(item)).titleOf(script.get_ptr()).c_str();
    }
    bool get_playing_item_location(t_size *list, t_size *item) override {
        *list = state().playingPlaylist;
        *item = state().playingItem;
        return *list != SIZE_MAX;
    }
    bool playlist_execute_default_action(t_size list, t_size item) override {
        return did("play " + std::to_string(list) + ":" + std::to_string(item)), true;
    }
    t_size queue_get_count() override { return state().queue.size(); }
    void queue_get_contents(pfc::list_base_t<t_playback_queue_item> &out) override {
        out.remove_all();
        for (const t_playback_queue_item &item : state().queue) out.add_item(item);
    }
    void queue_add_item_playlist(t_size list, t_size item) override { did("queue " + std::to_string(list) + ":" + std::to_string(item)); }
    void queue_add_item(metadb_handle_ptr track) override { did("queue " + songOf(track).song.path); }
    void queue_remove_mask(const bit_array &) override { did("queue flush"); }
};

// foobar2000's sort shares its work out over these. Here it is one.
struct Pool : fb2k::cpuThreadPool {
    void runSingle(fb2k::threadEntry::ptr) override { unasked(); }
    void runMulti(fb2k::threadEntry::ptr work, size_t runs, bool) override { for (size_t i = 0; i < runs; i++) work->run(); }
    size_t numRunsSanity(size_t) override { return 1; }
};

// For the pivots of its sort. Any numbers do.
struct Random : genrand_service {
    void seed(unsigned) override {}
    t_uint32 genrand(t_uint32) override { return 0; }
};

struct Playback : playback_control {
    bool get_now_playing(metadb_handle_ptr &) override { unasked(); }
    void start(t_track_command, bool) override { did("play"); }
    void stop() override { unasked(); }
    bool is_playing() override { return state().playing; }
    bool is_paused() override { return false; }
    void pause(bool) override { did("toggle pause"); }
    bool get_stop_after_current() override { unasked(); }
    void set_stop_after_current(bool) override { unasked(); }
    void set_volume(float) override { unasked(); }
    float get_volume() override { unasked(); }
    void volume_up() override { unasked(); }
    void volume_down() override { unasked(); }
    void volume_mute_toggle() override { unasked(); }
    void playback_seek(double) override { unasked(); }
    void playback_seek_delta(double) override { unasked(); }
    bool playback_can_seek() override { unasked(); }
    double playback_get_position() override { unasked(); }
    bool playback_format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *,
                               t_display_level) override { unasked(); }
};

struct Holder : ui_selection_holder {
    inline static int made = 0;
    const int number = ++made;
    ~Holder() { did("holder " + std::to_string(number) + " goes"); }
    void set_selection(metadb_handle_list_cref tracks) override {
        did("holder " + std::to_string(number) + " sets " + std::to_string(tracks.get_count()));
    }
    void set_playlist_selection_tracking() override { did("holder " + std::to_string(number) + " tracks"); }
    void set_playlist_tracking() override { unasked(); }
    void set_selection_ex(metadb_handle_list_cref, const GUID &) override { unasked(); }
};
struct Holders : ui_selection_manager {
    ui_selection_holder::ptr acquire() override { return new service_impl_t<Holder>(); }
    void get_selection(metadb_handle_list_ref) override { unasked(); }
    void register_callback(ui_selection_callback *) override { unasked(); }
    void unregister_callback(ui_selection_callback *) override { unasked(); }
    GUID get_selection_type() override { unasked(); }
};
struct Control : ui_control {
    bool is_visible() override { unasked(); }
    void activate() override { unasked(); }
    void hide() override { unasked(); }
    fb2k::hicon_t get_main_icon() override { unasked(); }
    fb2k::hicon_t load_main_icon(unsigned, unsigned) override { unasked(); }
    void show_preferences(const GUID &page) override { did(std::string("preferences ") + pfc::print_guid(page).get_ptr()); }
    bool override_status_text_create(service_ptr_t<ui_status_text_override> &) override { unasked(); }
};

struct Reader : input_info_reader {
    t_uint32 get_subsong_count() override { return state().subsongs; }
    t_uint32 get_subsong(t_uint32) override { return 0; }
    void get_info(t_uint32, file_info &, abort_callback &) override { unasked(); }
    t_filestats get_file_stats(abort_callback &) override { unasked(); }
};
struct Inputs : input_manager_v2 {
    service_ptr open(const GUID &, file::ptr, const char *, bool, abort_callback &, GUID *) override { unasked(); }
    service_ptr open_v2(const GUID &what, file::ptr, const char *, bool, event_logger::ptr, abort_callback &, GUID *) override {
        if (what != input_info_reader::class_guid) unasked();
        return new service_impl_t<Reader>();
    }
};
struct Tags : FakeMetadbIo {
    void update_info_async(metadb_handle_list_cref tracks, service_ptr_t<file_info_filter> filter, fb2k::hwnd_t, t_uint32,
                           completion_notify_ptr) override {
        did("write tags of " + songOf(tracks[0]).song.path);
        state().writes.emplace_back(filter, tracks[0]);
    }
};

// Nothing is there: no playlist, no setting.
inline bool &refusesProperties() { return Playlists::refusesProperties; }
inline void reset() {
    host();
    Playlists::refusesProperties = false;
    static const bool added = [] {
        const auto add = [](const GUID &guid, service_base *service) { host().services.emplace_back(guid, service); };
        add(playlist_manager::class_guid, new service_impl_t<Playlists>());
        add(metadb_io::class_guid, new service_impl_t<Tags>());
        add(titleformat_compiler::class_guid, new service_impl_t<Compiler>());
        add(fb2k::cpuThreadPool::class_guid, new service_impl_t<Pool>());
        add(genrand_service::class_guid, new service_impl_t<Random>());
        add(playback_control::class_guid, new service_impl_t<Playback>());
        add(ui_selection_manager::class_guid, new service_impl_t<Holders>());
        add(ui_control::class_guid, new service_impl_t<Control>());
        add(input_manager::class_guid, new service_impl_t<Inputs>());
        return true;
    }();
    (void)added;
    state() = {};
    Holder::made = 0;
    FakeConsole::lines.clear();
    host().store->ints.clear();
    host().store->strings.clear();
}
inline std::vector<Playlist> &playlists() { return state().playlists; }
inline size_t &active() { return state().active; }
inline Lines &log() { return state().log; }
inline std::function<void()> &changed() { return state().changed; }
inline std::string pathOf(const metadb_handle_ptr &track) { return songOf(track).song.path; }
inline int64_t holdersOf(const metadb_handle_ptr &track) { return track->service_add_ref(), track->service_release(); }
inline void setTitle(const metadb_handle_ptr &track, const std::string &pattern, const std::string &title) { songOf(track).song.titles[pattern] = title; }
inline void setPlaying(size_t playlist, size_t item) {
    state().playingPlaylist = playlist;
    state().playingItem = item;
    state().playing = playlist != SIZE_MAX;
}
inline std::vector<t_playback_queue_item> &queue() { return state().queue; }
inline uint32_t &subsongs() { return state().subsongs; }
inline size_t writes() { return state().writes.size(); }
// What the last write makes of the track's own tags.
inline std::vector<std::string> written(const std::string &field) {
    const auto &[filter, track] = state().writes.back();
    file_info_impl fields = static_cast<Info *>(track->get_info_ref().get_ptr())->fields;
    filter->apply_filter(track, filestats_invalid, fields);
    std::vector<std::string> values;
    for (size_t i = 0; i < fields.meta_get_count_by_name(field.c_str()); i++) values.push_back(fields.meta_get(field.c_str(), i));
    return values;
}

// Each callback that asked for the flag.
template <class F>
void eachSingle(unsigned flag, F call) {
    const auto now = FakePlaylists::single;
    for (const auto &one : now) if (one.flags & flag) call(*one.callback);
}
template <class F>
void eachPlaylist(unsigned flag, F call) {
    const auto now = FakePlaylists::every;
    for (const auto &one : now) if (one.flags & flag) call(*one.callback);
}
template <class F>
void eachTags(F call) {
    const auto now = FakeMetadbIo::heard;
    for (metadb_io_callback_dynamic *one : now) call(*one);
}

}  // namespace world
