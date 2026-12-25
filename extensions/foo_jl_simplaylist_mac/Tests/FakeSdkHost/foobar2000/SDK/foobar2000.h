//
//  foobar2000.h
//  foo_simplaylist_mac
//
//  The few SDK names that the playlist host, detection, the layout cache, the background builder and imports use, for
//  Tests/HostQuitTests.mm: that test puts this folder first on the include path, so src/fb2k_sdk.h finds this file. The
//  playlists, the config and the tracks' texts are the test's, in fake_host. Every call goes through fake_host::called,
//  which the test defines, on the thread that makes it.
//

#pragma once

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <exception>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <thread>
#include <utility>
#include <vector>

using t_size = size_t;
using t_ssize = ptrdiff_t;
inline constexpr t_size pfc_infinite = SIZE_MAX;

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};
inline bool operator==(const GUID &a, const GUID &b) { return std::memcmp(&a, &b, sizeof(GUID)) == 0; }

namespace foobar2000_io {
struct exception_aborted : std::exception {};
struct exception_io : std::exception {};
class abort_callback {
public:
    virtual ~abort_callback() = default;
    virtual bool is_aborting() const = 0;
    void check() const {
        if (is_aborting()) throw exception_aborted();
    }
};
class abort_callback_impl : public abort_callback {
public:
    void abort() { m_aborting = true; }
    bool is_aborting() const override { return m_aborting; }

private:
    std::atomic<bool> m_aborting{false};
};
}  // namespace foobar2000_io
using namespace foobar2000_io;

template <class T>
struct FakeServicePtr : std::shared_ptr<T> {
    using std::shared_ptr<T>::shared_ptr;
    FakeServicePtr(std::shared_ptr<T> p) : std::shared_ptr<T>(std::move(p)) {}
    bool is_valid() const { return this->get() != nullptr; }
    bool is_empty() const { return !is_valid(); }
    T *get_ptr() const { return this->get(); }
    template <class U>
    bool operator&=(const FakeServicePtr<U> &other) {
        static_cast<std::shared_ptr<T> &>(*this) = std::dynamic_pointer_cast<T>(other);
        return is_valid();
    }
};
template <class T>
using service_ptr_t = FakeServicePtr<T>;

namespace pfc {
class string_base {
public:
    const char *get_ptr() const { return m_text.c_str(); }
    const char *c_str() const { return m_text.c_str(); }
    size_t length() const { return m_text.size(); }
    bool is_empty() const { return m_text.empty(); }
    void prealloc(size_t size) { m_text.reserve(size); }
    void set_string(const std::string &text) { m_text = text; }

protected:
    std::string m_text;
};
class string8 : public string_base {
public:
    string8() = default;
    string8(const char *text) { m_text = text; }
};
template <class T>
class list_base_const_t {
public:
    virtual ~list_base_const_t() = default;
    virtual size_t get_count() const = 0;
    virtual const T &operator[](size_t i) const = 0;
};
template <class T>
class list_t : public list_base_const_t<T> {
public:
    void add_item(const T &item) { m_items.push_back(item); }
    void prealloc(size_t count) { m_items.reserve(count); }
    void set_size(size_t count) { m_items.resize(count); }
    size_t get_count() const override { return m_items.size(); }
    const T &operator[](size_t i) const override { return m_items[i]; }
    T &operator[](size_t i) { return m_items[i]; }
    T get_item(size_t i) const { return m_items[i]; }
    void remove_all() { m_items.clear(); }

private:
    std::vector<T> m_items;
};
template <class T>
class list_partial_ref_t : public list_base_const_t<T> {
public:
    list_partial_ref_t(const list_t<T> &list, size_t base, size_t count) : m_list(list), m_base(base), m_count(count) {}
    size_t get_count() const override { return m_count; }
    const T &operator[](size_t i) const override { return m_list[m_base + i]; }

private:
    const list_t<T> &m_list;
    size_t m_base, m_count;
};
class string_list_impl {
public:
    void add_item(const char *text) { m_items.push_back(text); }
    size_t get_count() const { return m_items.size(); }
    const char *operator[](size_t i) const { return m_items[i].c_str(); }

private:
    std::vector<std::string> m_items;
};

class bit_array {
public:
    virtual ~bit_array() = default;
    virtual bool get(t_size n) const = 0;
    virtual t_size find(bool val, t_size start, t_ssize count) const {
        const t_ssize step = count < 0 ? -1 : 1;
        t_size at = start;
        for (t_ssize left = count < 0 ? -count : count; left > 0 && get(at) != val; left--) at += step;
        return at;
    }
    t_size find_first(bool val, t_size start, t_size max) const {
        while (start < max && get(start) != val) start++;
        return start;
    }
};
class bit_array_val : public bit_array {
public:
    explicit bit_array_val(bool value) : m_value(value) {}
    bool get(t_size) const override { return m_value; }

private:
    bool m_value;
};
struct bit_array_true : bit_array_val {
    bit_array_true() : bit_array_val(true) {}
};
struct bit_array_false : bit_array_val {
    bit_array_false() : bit_array_val(false) {}
};
class bit_array_bittable : public bit_array {
public:
    explicit bit_array_bittable(t_size count) : m_bits(count, false) {}
    bool get(t_size n) const override { return n < m_bits.size() && m_bits[n]; }
    void set(t_size n, bool value) { m_bits.at(n) = value; }

private:
    std::vector<bool> m_bits;
};

inline constexpr GUID guid_null = {};
inline GUID GUID_from_text(const char *) { return {}; }
inline string8 print_guid(const GUID &) { return {}; }
}  // namespace pfc
using pfc::bit_array;

namespace fake_host {

struct Track {
    std::string path;
    uint32_t subsong = 0;
    double length = 0;
    std::map<std::string, std::string> texts;  // by pattern; one that isn't there gives "?"
};

// The test's: one host call, by the SDK's name for it. It may block, throw and look at the thread it's on.
void called(const char *what);
void console(const std::string &line);

inline std::atomic<int> tracksAlive{0};

}  // namespace fake_host

struct FB2K_console_formatter {
    std::ostringstream text;
    ~FB2K_console_formatter() { fake_host::console(text.str()); }
    template <class T>
    FB2K_console_formatter &operator<<(const T &value) {
        text << value;
        return *this;
    }
};

namespace console {
inline void error(const char *line) { fake_host::console(line); }
}  // namespace console

// --- Services others register ---

#define NOVTABLE
struct service_base {
    virtual ~service_base() = default;
};
namespace fake_host {
template <class T>
inline std::vector<FakeServicePtr<T>> services;
}  // namespace fake_host
#define FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(T)                                     \
public:                                                                               \
    using ptr = FakeServicePtr<T>;                                                    \
    static const GUID class_guid;                                                     \
    static std::vector<ptr> enumerate() { return fake_host::services<T>; }

// --- Files ---

struct t_filestats {
    uint64_t m_size = UINT64_MAX;
    uint64_t m_timestamp = 0;
};
namespace fake_host {
inline std::map<std::string, t_filestats> stats;       // by the host's path
inline std::map<std::string, std::string> displayPaths, nativePaths;   // of a mac-volume path; one that isn't there has none
}  // namespace fake_host
namespace foobar2000_io {
inline bool extract_native_path(const char *path, pfc::string_base &out) {
    const std::string text = path;
    if (!text.starts_with("file://")) return false;
    out.set_string(text.substr(7));
    return true;
}
struct filesystem {
    using ptr = FakeServicePtr<filesystem>;
    static void g_get_display_path(const char *path, pfc::string_base &out, ptr &) {
        fake_host::called("g_get_display_path");
        const auto found = fake_host::displayPaths.find(path);
        if (found == fake_host::displayPaths.end()) throw exception_io();
        out.set_string(found->second);
    }
    static bool g_get_native_path(const char *path, pfc::string_base &out) {
        fake_host::called("g_get_native_path");
        const auto found = fake_host::nativePaths.find(path);
        if (found == fake_host::nativePaths.end()) return false;
        out.set_string(found->second);
        return true;
    }
};
}  // namespace foobar2000_io

// --- Title formatting and the metadb ---

struct titleformat_hook {};
struct titleformat_text_filter {};
struct titleformat_object {
    using ptr = FakeServicePtr<titleformat_object>;
    std::string pattern;
    explicit titleformat_object(std::string text) : pattern(std::move(text)) {}
};
// A pattern with "$bad(" in it doesn't compile.
struct titleformat_compiler {
    static FakeServicePtr<titleformat_compiler> get() { return std::make_shared<titleformat_compiler>(); }
    void compile_safe_ex(titleformat_object::ptr &out, const char *pattern, const char *fallback) {
        fake_host::called("compile_safe_ex");
        const bool bad = std::strstr(pattern, "$bad(") != nullptr;
        out = bad && !fallback ? titleformat_object::ptr()
                               : titleformat_object::ptr(std::make_shared<titleformat_object>(bad ? fallback : pattern));
    }
};

struct playable_location {
    const fake_host::Track &track;
    const char *get_path() const { return track.path.c_str(); }
    uint32_t get_subsong() const { return track.subsong; }
};
struct file_info {
    double length;
    double get_length() const { return length; }
};
struct metadb_info_container {
    using ptr = FakeServicePtr<metadb_info_container>;
    file_info fields;
    const file_info &info() const { return fields; }
};
struct metadb_v2_rec_t {
    metadb_info_container::ptr info;
};
struct metadb_handle {
    const fake_host::Track track;
    const playable_location location{track};

    explicit metadb_handle(fake_host::Track t) : track(std::move(t)) { fake_host::tracksAlive++; }
    ~metadb_handle() { fake_host::tracksAlive--; }
    const playable_location &get_location() const { return location; }
    const char *get_path() const { return track.path.c_str(); }
    uint32_t get_subsong_index() const { return track.subsong; }
    t_filestats get_filestats() const {
        const auto found = fake_host::stats.find(track.path);
        return found == fake_host::stats.end() ? t_filestats() : found->second;
    }
    double get_length() const { return track.length; }
    bool format_title(titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script, titleformat_text_filter *) const {
        fake_host::called("format_title");
        out.set_string(textOf(script));
        return true;
    }
    void formatTitle_v2_(const metadb_v2_rec_t &, titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script,
                         titleformat_text_filter *) const {
        out.set_string(textOf(script));
    }
    std::string textOf(const titleformat_object::ptr &script) const {
        const auto found = track.texts.find(script->pattern);
        return found == track.texts.end() ? "?" : found->second;
    }
};
using metadb_handle_ptr = FakeServicePtr<metadb_handle>;
using metadb_handle_list = pfc::list_t<metadb_handle_ptr>;
using metadb_handle_list_cref = const metadb_handle_list &;

struct metadb {
    static FakeServicePtr<metadb> get() { return std::make_shared<metadb>(); }
    metadb_handle_ptr handle_create(const char *path, uint32_t subsong) {
        fake_host::called("handle_create");
        return std::make_shared<metadb_handle>(fake_host::Track{path, subsong, 0, {}});
    }
};
// Both kinds of query run on the calling thread and answer track by track, each after a call of its own.
struct metadb_v2 {
    using ptr = FakeServicePtr<metadb_v2>;
    using rec_t = metadb_v2_rec_t;
    static bool tryGet(ptr &out) {
        out = std::make_shared<metadb_v2>();
        return true;
    }
    template <class F>
    void queryMulti_(const pfc::list_base_const_t<metadb_handle_ptr> &tracks, F answer) {
        fake_host::called("queryMulti");
        for (size_t i = 0; i < tracks.get_count(); i++) answer(i, record(tracks[i]));
    }
    template <class Thread, class F>
    void queryMultiParallelEx_(const pfc::list_base_const_t<metadb_handle_ptr> &tracks, F answer) {
        fake_host::called("queryMultiParallel");
        Thread thread;
        for (size_t i = 0; i < tracks.get_count(); i++) answer(i, record(tracks[i]), thread);
    }
    static rec_t record(const metadb_handle_ptr &track) {
        return {std::make_shared<metadb_info_container>(metadb_info_container{{track->track.length}})};
    }
};
namespace metadb_handle_list_helper {
// By the pattern's text, with the abort looked at before each track, as the host's does.
inline void sort_by_format_get_order_v2(metadb_handle_list_cref tracks, size_t *order, const titleformat_object::ptr &script,
                                        titleformat_hook *, int direction, abort_callback &abort) {
    fake_host::called("sort_by_format");
    std::vector<std::string> texts;
    for (size_t i = 0; i < tracks.get_count(); i++) {
        abort.check();
        fake_host::called("sort_by_format track");
        texts.push_back(tracks[i]->textOf(script));
    }
    abort.check();
    for (size_t i = 0; i < texts.size(); i++) order[i] = i;
    std::stable_sort(order, order + texts.size(), [&](size_t a, size_t b) {
        const int c = texts[a].compare(texts[b]) * direction;
        return c < 0;
    });
}
}  // namespace metadb_handle_list_helper

// --- Playlists ---

struct playlist_lock {
    enum : uint32_t { filter_add = 1 << 0, filter_remove = 1 << 1, filter_reorder = 1 << 2 };
};
struct t_playback_queue_item {
    metadb_handle_ptr m_handle;
    t_size m_playlist = pfc_infinite, m_item = pfc_infinite;
};

namespace fake_host {

struct Playlist {
    GUID guid{};
    std::string name;
    std::vector<metadb_handle_ptr> items;
    std::vector<bool> selected;
    size_t focus = SIZE_MAX;
    uint32_t lock = 0;
};
struct State {
    std::vector<Playlist> playlists;
    size_t active = SIZE_MAX;
    size_t playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
    std::vector<t_playback_queue_item> queue;
    std::vector<std::string> log;  // what changed something, in order
    std::map<std::string, std::string> config;  // texts by full key
    std::map<std::string, int64_t> numbers;
    bool playing = false, paused = false;
    std::string profile;  // a file:// URL, as the host's
    std::vector<std::string> imported;  // the last import's paths, in order
    std::shared_ptr<void> import;       // its notify
};
// Main thread.
inline State &state() {
    static auto *state = new State();
    return *state;
}

}  // namespace fake_host

struct playback_control {
    enum t_display_level { display_level_all };
    static FakeServicePtr<playback_control> get() { return std::make_shared<playback_control>(); }
    bool is_playing() { return fake_host::state().playing; }
    bool is_paused() { return fake_host::state().paused; }
    void toggle_pause() { fake_host::state().log.push_back("toggle pause"); }
    void play_or_unpause() { fake_host::state().log.push_back("play"); }
};

struct playlist_manager {
    using ptr = FakeServicePtr<playlist_manager>;
    static ptr get() { return std::make_shared<playlist_manager>(); }
    static bool tryGet(ptr &out) {
        out = get();
        return true;
    }

    static fake_host::Playlist &at(t_size i) { return fake_host::state().playlists.at(i); }
    static void log(const std::string &what) { fake_host::state().log.push_back(what); }

    t_size get_playlist_count() { return in("get_playlist_count").playlists.size(); }
    t_size get_active_playlist() { return in("get_active_playlist").active; }
    GUID playlist_get_guid(t_size i) { return in("playlist_get_guid").playlists.at(i).guid; }
    t_size find_playlist_by_guid(const GUID &guid) {
        const auto &all = in("find_playlist_by_guid").playlists;
        for (t_size i = 0; i < all.size(); i++) {
            if (all[i].guid == guid) return i;
        }
        return pfc_infinite;
    }
    void playlist_get_name(t_size i, pfc::string_base &out) { out.set_string(in("playlist_get_name").playlists.at(i).name); }
    t_size playlist_get_item_count(t_size i) { return i < in("playlist_get_item_count").playlists.size() ? at(i).items.size() : 0; }
    void playlist_get_all_items(t_size i, metadb_handle_list &out) {
        in("playlist_get_all_items");
        out.remove_all();
        if (i >= fake_host::state().playlists.size()) return;
        for (const metadb_handle_ptr &item : at(i).items) out.add_item(item);
    }
    bool playlist_get_item_handle(metadb_handle_ptr &out, t_size i, t_size item) {
        in("playlist_get_item_handle");
        if (item >= at(i).items.size()) return false;
        out = at(i).items[item];
        return true;
    }
    void playlist_enum_items(t_size i, std::function<bool(t_size, const metadb_handle_ptr &, bool)> item, const bit_array &mask) {
        in("playlist_enum_items");
        const t_size count = at(i).items.size();
        for (t_size n = mask.find(true, 0, (t_ssize)count); n < count; n = mask.find(true, n + 1, (t_ssize)(count - n - 1))) {
            if (!item(n, at(i).items[n], at(i).selected[n])) return;
        }
    }
    void playlist_item_format_title(t_size i, t_size item, titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script,
                                    titleformat_text_filter *, playback_control::t_display_level) {
        in("playlist_item_format_title");
        out.set_string(at(i).items.at(item)->textOf(script));
    }
    t_size playlist_get_focus_item(t_size i) { return in("playlist_get_focus_item").playlists.at(i).focus; }
    void playlist_set_focus_item(t_size i, t_size item) {
        in("playlist_set_focus_item");
        at(i).focus = item;
        log("focus " + std::to_string((long long)item));
    }
    void playlist_get_selection_mask(t_size i, pfc::bit_array_bittable &out) {
        in("playlist_get_selection_mask");
        for (t_size n = 0; n < at(i).items.size(); n++) out.set(n, at(i).selected[n]);
    }
    void playlist_set_selection(t_size i, const bit_array &affected, const bit_array &on) {
        in("playlist_set_selection");
        std::string now;
        for (t_size n = 0; n < at(i).items.size(); n++) {
            if (affected.get(n)) at(i).selected[n] = on.get(n);
            now += at(i).selected[n] ? '1' : '0';
        }
        log("select " + now);
    }
    bool playlist_lock_is_present(t_size i) { return i < in("playlist_lock_is_present").playlists.size() && at(i).lock != 0; }
    uint32_t playlist_lock_get_filter_mask(t_size i) { return in("playlist_lock_get_filter_mask").playlists.at(i).lock; }
    void playlist_undo_backup(t_size) { in("playlist_undo_backup"), log("undo point"); }
    bool playlist_undo_restore(t_size) { return in("playlist_undo_restore"), log("undo"), true; }
    bool playlist_redo_restore(t_size) { return in("playlist_redo_restore"), log("redo"), true; }
    bool playlist_remove_items(t_size i, const bit_array &mask) {
        in("playlist_remove_items");
        if (at(i).lock & playlist_lock::filter_remove) return false;
        std::vector<metadb_handle_ptr> left;
        std::vector<bool> selected;
        for (t_size n = 0; n < at(i).items.size(); n++) {
            if (mask.get(n)) continue;
            left.push_back(at(i).items[n]);
            selected.push_back(at(i).selected[n]);
        }
        log("remove " + std::to_string(at(i).items.size() - left.size()));
        at(i).items = std::move(left);
        at(i).selected = std::move(selected);
        return true;
    }
    bool playlist_reorder_items(t_size i, const t_size *order, t_size count) {
        in("playlist_reorder_items");
        std::vector<metadb_handle_ptr> items;
        std::string said;
        for (t_size n = 0; n < count; n++) {
            items.push_back(at(i).items.at(order[n]));
            said += " " + std::to_string(order[n]);
        }
        at(i).items = std::move(items);
        log("reorder" + said);
        return true;
    }
    t_size playlist_insert_items(t_size i, t_size base, metadb_handle_list_cref items, const bit_array &selection) {
        in("playlist_insert_items");
        if (at(i).lock & playlist_lock::filter_add) return pfc_infinite;
        base = std::min(base, at(i).items.size());
        for (t_size n = 0; n < items.get_count(); n++) {
            at(i).items.insert(at(i).items.begin() + (ptrdiff_t)(base + n), items[n]);
            at(i).selected.insert(at(i).selected.begin() + (ptrdiff_t)(base + n), selection.get(n));
        }
        log("insert " + std::to_string(items.get_count()) + " at " + std::to_string(base));
        return base;
    }
    bool playlist_sort_by_format(t_size, const char *pattern, bool selection) {
        in("playlist_sort_by_format");
        log(std::string("sort ") + (pattern ? pattern : "(random)") + (selection ? " selection" : ""));
        return true;
    }
    bool get_playing_item_location(t_size *playlist, t_size *item) {
        const auto &s = in("get_playing_item_location");
        *playlist = s.playingPlaylist;
        *item = s.playingItem;
        return s.playingPlaylist != pfc_infinite;
    }
    void playlist_execute_default_action(t_size i, t_size item) {
        in("playlist_execute_default_action"), log("play " + std::to_string(i) + ":" + std::to_string(item));
    }
    t_size queue_get_count() { return in("queue_get_count").queue.size(); }
    void queue_get_contents(pfc::list_t<t_playback_queue_item> &out) {
        for (const auto &item : in("queue_get_contents").queue) out.add_item(item);
    }
    void queue_add_item_playlist(t_size i, t_size item) {
        in("queue_add_item_playlist"), log("queue " + std::to_string(i) + ":" + std::to_string(item));
    }
    void queue_add_item(const metadb_handle_ptr &track) { in("queue_add_item"), log("queue " + track->track.path); }

private:
    static fake_host::State &in(const char *what) {
        fake_host::called(what);
        return fake_host::state();
    }
};
using playlist_manager_v5 = playlist_manager;

// --- The profile, the config and imports ---

namespace core_api {
inline const char *get_profile_path() { return fake_host::state().profile.c_str(); }
}  // namespace core_api

namespace fb2k {
struct object {
    virtual ~object() = default;
};
using objRef = FakeServicePtr<object>;
struct string : object {
    std::string text;
    explicit string(std::string t) : text(std::move(t)) {}
    const char *c_str() const { return text.c_str(); }
};
using stringRef = FakeServicePtr<string>;
struct array {
    std::vector<objRef> items;
    size_t count() const { return items.size(); }
    objRef itemAt(size_t i) const { return items[i]; }
};
using arrayRef = FakeServicePtr<array>;
struct configStore {
    struct Scope : object {
        Scope() { fake_host::state().log.push_back("transaction"); }
        ~Scope() override { fake_host::state().log.push_back("transaction ends"); }
    };
    static FakeServicePtr<configStore> get() { return std::make_shared<configStore>(); }
    objRef acquireTransactionScope() { return std::make_shared<Scope>(); }
    int64_t getConfigInt(const char *key, int64_t value) {
        fake_host::called("getConfigInt");
        const auto &all = fake_host::state().numbers;
        const auto found = all.find(key);
        return found == all.end() ? value : found->second;
    }
    void setConfigInt(const char *key, int64_t value) { fake_host::called("setConfigInt"), fake_host::state().numbers[key] = value; }
    stringRef getConfigString(const char *key, const char *) {
        fake_host::called("getConfigString");
        const auto &all = fake_host::state().config;
        const auto found = all.find(key);
        return found == all.end() ? stringRef() : stringRef(std::make_shared<string>(found->second));
    }
    void setConfigString(const char *key, const char *value) {
        fake_host::called("setConfigString"), fake_host::state().config[key] = value;
    }
    void deleteConfigString(const char *key) {
        fake_host::called("deleteConfigString");
        fake_host::state().config.erase(key);
        fake_host::state().log.push_back(std::string("erase ") + key);
    }
    arrayRef listDomainValues(const char *domain, bool) {
        fake_host::called("listDomainValues");
        auto listed = std::make_shared<array>();
        for (const auto &[key, value] : fake_host::state().config) {
            if (key.compare(0, std::strlen(domain) + 1, std::string(domain) + ".") == 0) listed->items.push_back(std::make_shared<string>(key));
        }
        return listed;
    }
};
template <class T, class... Args>
FakeServicePtr<T> service_new(Args &&...args) {
    return std::make_shared<T>(std::forward<Args>(args)...);
}
}  // namespace fb2k

struct process_locations_notify : std::enable_shared_from_this<process_locations_notify> {
    virtual ~process_locations_notify() = default;
    virtual void on_completion(metadb_handle_list_cref items) = 0;
    virtual void on_aborted() = 0;
};
// The import waits: the test calls its notify's on_completion.
struct playlist_incoming_item_filter_v2 {
    enum : uint32_t { op_flag_no_filter = 1, op_flag_background = 2, op_flag_delay_ui = 4 };
    static FakeServicePtr<playlist_incoming_item_filter_v2> get() { return std::make_shared<playlist_incoming_item_filter_v2>(); }
    void process_locations_async(const pfc::list_t<const char *> &paths, uint32_t flags, const char *, const char *, void *,
                                 process_locations_notify *notify) {
        fake_host::called("process_locations_async");
        auto &state = fake_host::state();
        state.imported.clear();
        for (size_t i = 0; i < paths.get_count(); i++) state.imported.push_back(paths[i]);
        state.log.push_back("import flags " + std::to_string(flags));
        state.import = notify->shared_from_this();
    }
};

// Named by core/fb2k/SdkServices.h, and used by nothing here.
struct visualisation_stream_v2 {};
struct audio_chunk {};
