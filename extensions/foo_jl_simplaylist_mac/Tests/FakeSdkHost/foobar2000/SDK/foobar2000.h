//
//  foobar2000.h
//  foo_simplaylist_mac
//
//  The few SDK names that the playlist host, detection, the layout cache, the background builder, imports, the panels'
//  callbacks and the play router use, for the tests that put this folder first on the include path, so that
//  src/fb2k_sdk.h finds this file. The playlists, the config and the tracks' texts are the test's, in fake_host. Every call
//  goes through fake_host::called, which the test defines, on the thread that makes it. No change sets off a callback or a
//  notify: the test calls those in fake_host itself.
//

#pragma once

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <exception>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <pthread.h>
#include <sstream>
#include <stdexcept>
#include <string>
#include <strings.h>
#include <thread>
#include <type_traits>
#include <utility>
#include <vector>

using t_size = size_t;
using t_ssize = ptrdiff_t;
using t_uint32 = uint32_t;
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
    // A bare pointer to what another pointer owns already shares it, as the SDK's counts do.
    FakeServicePtr(T *p) : std::shared_ptr<T>(ownerOf(p)) {}
    bool is_valid() const { return this->get() != nullptr; }
    bool is_empty() const { return !is_valid(); }
    T *get_ptr() const { return this->get(); }
    void release() { this->reset(); }
    T *detach() {  // for good, as a reference nobody lets go of
        return (new std::shared_ptr<T>(std::move(*this)))->get();
    }
    template <class U>
    bool operator&=(const FakeServicePtr<U> &other) {
        static_cast<std::shared_ptr<T> &>(*this) = std::dynamic_pointer_cast<T>(other);
        return is_valid();
    }

private:
    static std::shared_ptr<T> ownerOf(T *p) {
        if constexpr (requires { p->weak_from_this(); }) {
            if (p) {
                if (auto owner = p->weak_from_this().lock()) return std::static_pointer_cast<T>(std::move(owner));
            }
        }
        return std::shared_ptr<T>(p);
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
    void reset() { m_text.clear(); }
    string_base &operator=(const char *text) { return m_text = text, *this; }

protected:
    std::string m_text;
};
class string8 : public string_base {
public:
    string8() = default;
    string8(const char *text) { m_text = text; }
    using string_base::operator=;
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
    list_t() = default;
    list_t(const list_base_const_t<T> &items) { add_items(items); }  // a copy, made without a word, as the SDK's
    void add_item(const T &item) { m_items.push_back(item); }
    void prealloc(size_t count) { m_items.reserve(count); }
    void set_size(size_t count) { m_items.resize(count); }
    void add_items(const list_base_const_t<T> &items) {
        for (size_t i = 0, count = items.get_count(); i < count; i++) m_items.push_back(T(items[i]));
    }
    size_t get_count() const override { return m_items.size(); }
    const T &operator[](size_t i) const override { return m_items[i]; }
    T &operator[](size_t i) { return m_items[i]; }
    T get_item(size_t i) const { return m_items[i]; }
    void remove_all() { m_items.clear(); }
    void sort_by_pointer_remove_duplicates() {   // metadb_handle_list's
        std::sort(m_items.begin(), m_items.end(), [](const T &a, const T &b) { return std::less<>()(a.get_ptr(), b.get_ptr()); });
        m_items.erase(std::unique(m_items.begin(), m_items.end(), [](const T &a, const T &b) { return a.get_ptr() == b.get_ptr(); }), m_items.end());
    }

private:
    std::vector<T> m_items;
};
template <class T>
class list_partial_ref_t : public list_base_const_t<T> {
public:
    list_partial_ref_t(const list_base_const_t<T> &list, size_t base, size_t count) : m_list(list), m_base(base), m_count(count) {}
    size_t get_count() const override { return m_count; }
    const T &operator[](size_t i) const override { return m_list[m_base + i]; }

private:
    const list_base_const_t<T> &m_list;
    size_t m_base, m_count;
};
template <class T>
class array_t {
public:
    void set_size(size_t count) { m_items.resize(count); }
    size_t get_size() const { return m_items.size(); }
    const T *get_ptr() const { return m_items.data(); }
    T *get_ptr() { return m_items.data(); }
    T &operator[](size_t i) { return m_items[i]; }

private:
    std::vector<T> m_items;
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
class bit_array_range : public bit_array {
public:
    bit_array_range(t_size first, t_size count) : m_first(first), m_count(count) {}
    bool get(t_size n) const override { return n >= m_first && n - m_first < m_count; }

private:
    t_size m_first, m_count;
};
class bit_array_bittable : public bit_array {
public:
    explicit bit_array_bittable(t_size count) : m_bits(count, false) {}
    bool get(t_size n) const override { return n < m_bits.size() && m_bits[n]; }
    void set(t_size n, bool value) { m_bits.at(n) = value; }

private:
    std::vector<bool> m_bits;
};

class bit_array_one : public bit_array {
public:
    explicit bit_array_one(t_size at) : m_at(at) {}
    bool get(t_size n) const override { return n == m_at; }

private:
    t_size m_at;
};

inline int stringCompareCaseInsensitive(const char *a, const char *b) { return strcasecmp(a, b); }
inline constexpr GUID guid_null = {};
inline GUID GUID_from_text(const char *text) {
    unsigned a = 0, b = 0, c = 0, d[8] = {};
    if (std::sscanf(text, "%8x-%4x-%4x-%2x%2x-%2x%2x%2x%2x%2x%2x", &a, &b, &c, &d[0], &d[1], &d[2], &d[3], &d[4], &d[5], &d[6], &d[7]) != 11) {
        return {};
    }
    GUID guid{a, (uint16_t)b, (uint16_t)c, {}};
    for (size_t i = 0; i < 8; i++) guid.Data4[i] = (uint8_t)d[i];
    return guid;
}
// The same few bytes and a number, so that each is another one.
inline GUID createGUID() {
    static uint32_t made = 0;
    return GUID{0x5150, 1, 1, {(uint8_t)++made, 0, 0, 0, 0, 0, 0, 1}};
}
inline string8 print_guid(const GUID &guid) {
    const uint8_t *d = guid.Data4;
    char text[40];
    std::snprintf(text, sizeof text, "%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X", guid.Data1, guid.Data2, guid.Data3, d[0], d[1], d[2],
                  d[3], d[4], d[5], d[6], d[7]);
    return text;
}
}  // namespace pfc
using pfc::bit_array;
using pfc::bit_array_bittable;

namespace fake_host {

struct Track {
    std::string path;
    uint32_t subsong = 0;
    double length = 0;
    std::map<std::string, std::string> texts;  // by pattern; one that isn't there gives "?"
};

// A suite's own text of a track, in the place of its texts.
inline std::function<std::optional<std::string>(const Track &, const std::string &)> textOf;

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
        if constexpr (std::is_base_of_v<pfc::string_base, T>) text << value.c_str();
        else text << value;
        return *this;
    }
};

namespace console {
inline void error(const char *line) { fake_host::console(line); }
inline void info(const char *line) { fake_host::console(line); }
}  // namespace console

// --- Services others register ---

#define NOVTABLE
struct service_base : std::enable_shared_from_this<service_base> {
    virtual ~service_base() = default;
    template <class T>
    bool service_query_t(FakeServicePtr<T> &out) {
        fake_host::called("service_query_t");
        out = FakeServicePtr<T>(std::dynamic_pointer_cast<T>(weak_from_this().lock()));
        return out.is_valid();
    }
};
namespace fake_host {
template <class T>
inline std::vector<FakeServicePtr<T>> services;
}  // namespace fake_host
#define FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(T)                                     \
public:                                                                               \
    using ptr = FakeServicePtr<T>;                                                    \
    using FakeEntryPoint = T;                                                         \
    static const GUID class_guid;                                                     \
    static std::vector<ptr> enumerate() { return fake_host::services<T>; }

#define FB2K_MAKE_SERVICE_INTERFACE(T, Parent) \
public:                                        \
    using ptr = FakeServicePtr<T>;             \
    static const GUID class_guid;

#define FB2K_SERVICE_FACTORY(T) \
    static const bool fakeFactory_##T = (fake_host::services<T::FakeEntryPoint>.push_back(std::shared_ptr<T::FakeEntryPoint>(std::make_shared<T>())), true)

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
    static bool g_get_native_path(const char *path, pfc::string_base &out, abort_callback &abort) {
        abort.check();
        return extract_native_path(path, out) || g_get_native_path(path, out);
    }
};
}  // namespace foobar2000_io

// --- Title formatting and the metadb ---

struct titleformat_hook {};
struct titleformat_text_filter {};
struct titleformat_object {
    using ptr = FakeServicePtr<titleformat_object>;
    std::string pattern;
    inline static std::atomic<int> alive{0};
    explicit titleformat_object(std::string text) : pattern(std::move(text)) { alive++; }
    titleformat_object(const titleformat_object &) = delete;
    ~titleformat_object() { alive--; }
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
    void compile_safe(titleformat_object::ptr &out, const char *pattern) { compile_safe_ex(out, pattern, "%filename%"); }
    bool compile(titleformat_object::ptr &out, const char *pattern) { return compile_safe_ex(out, pattern, nullptr), out.is_valid(); }
};

struct playable_location {
    const fake_host::Track &track;
    const char *get_path() const { return track.path.c_str(); }
    uint32_t get_subsong() const { return track.subsong; }
};
namespace fake_host {
using Tags = std::map<std::string, std::vector<std::string>>;
inline std::map<std::string, Tags> tags;   // by path; the info of a track that has none here has no field. Changed while no worker is out
}  // namespace fake_host
struct file_info {
    double length;
    fake_host::Tags tags = {};
    double get_length() const { return length; }
    t_size meta_get_count_by_name(const char *name) const {
        const auto found = tags.find(name);
        return found == tags.end() ? 0 : found->second.size();
    }
    const char *meta_get(const char *name, t_size i) const { return tags.at(name).at(i).c_str(); }
    t_size meta_get_count() const { return tags.size(); }
    const char *meta_enum_name(t_size i) const { return std::next(tags.begin(), (ptrdiff_t)i)->first.c_str(); }
    t_size meta_enum_value_count(t_size i) const { return std::next(tags.begin(), (ptrdiff_t)i)->second.size(); }
    const char *meta_enum_value(t_size i, t_size v) const { return std::next(tags.begin(), (ptrdiff_t)i)->second.at(v).c_str(); }
    void meta_add(const char *name, const char *value) { tags[name].push_back(value); }
    template <class F>
    void meta_remove_if(F which) {
        std::erase_if(tags, [&](const auto &tag) { return which(tag.first.c_str()); });
    }
};
struct metadb_info_container {
    using ptr = FakeServicePtr<metadb_info_container>;
    file_info fields;
    const file_info &info() const { return fields; }
};
struct metadb_v2_rec_t {
    metadb_info_container::ptr info;
};
class metadb_handle : public std::enable_shared_from_this<metadb_handle> {
public:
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
    bool get_info_ref(metadb_info_container::ptr &out) const {
        fake_host::called("get_info_ref");
        const auto found = fake_host::tags.find(track.path);
        out = std::make_shared<metadb_info_container>(
            metadb_info_container{{track.length, found == fake_host::tags.end() ? fake_host::Tags() : found->second}});
        return true;
    }
    metadb_info_container::ptr get_full_info_ref(abort_callback &abort) const {
        abort.check();
        metadb_info_container::ptr info;
        get_info_ref(info);
        return info;
    }
    void format_title_from_external_info(const file_info &, titleformat_hook *, pfc::string_base &out, const titleformat_object::ptr &script,
                                         titleformat_text_filter *) const {
        out.set_string(textOf(script));
    }
    void get_browse_info_ref(metadb_info_container::ptr &info, metadb_info_container::ptr &browse) const {
        get_info_ref(info);
        browse.release();
    }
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
        if (fake_host::textOf) {
            if (std::optional<std::string> given = fake_host::textOf(track, script->pattern)) return *given;
        }
        const auto found = track.texts.find(script->pattern);
        return found == track.texts.end() ? "?" : found->second;
    }
};
using metadb_handle_ptr = FakeServicePtr<metadb_handle>;
using metadb_handle_list = pfc::list_t<metadb_handle_ptr>;
using metadb_handle_list_cref = const pfc::list_base_const_t<metadb_handle_ptr> &;

struct FakeLocation {
    std::string path;
    uint32_t subsong;
};
struct make_playable_location : FakeLocation {
    make_playable_location(const char *path, uint32_t subsong) : FakeLocation{path, subsong} {}
};

struct metadb {
    static FakeServicePtr<metadb> get() { return std::make_shared<metadb>(); }
    metadb_handle_ptr handle_create(const char *path, uint32_t subsong) {
        fake_host::called("handle_create");
        return std::make_shared<metadb_handle>(fake_host::Track{path, subsong, 0, {}});
    }
    metadb_handle_ptr handle_create(const FakeLocation &location) { return handle_create(location.path.c_str(), location.subsong); }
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
inline void sort_by_format_v2(metadb_handle_list &tracks, const titleformat_object::ptr &script, titleformat_hook *hook, int direction,
                              abort_callback &abort) {
    std::vector<size_t> order(tracks.get_count());
    sort_by_format_get_order_v2(tracks, order.data(), script, hook, direction, abort);
    metadb_handle_list sorted;
    for (size_t i : order) sorted.add_item(tracks[i]);
    tracks = sorted;
}
}  // namespace metadb_handle_list_helper

// --- Playlists ---

struct playlist_lock : service_base {
    enum : uint32_t { filter_add = 1 << 0, filter_remove = 1 << 1, filter_reorder = 1 << 2, filter_default_action = 1 << 6 };
    virtual bool query_items_add(t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const bit_array &) = 0;
    virtual bool query_items_reorder(const t_size *, t_size) = 0;
    virtual bool query_items_remove(const bit_array &, bool) = 0;
    virtual bool query_item_replace(t_size, const metadb_handle_ptr &, const metadb_handle_ptr &) = 0;
    virtual bool query_playlist_rename(const char *, t_size) = 0;
    virtual bool query_playlist_remove() = 0;
    virtual bool execute_default_action(t_size) = 0;
    virtual void on_playlist_index_change(t_size) = 0;
    virtual void on_playlist_remove() = 0;
    virtual void get_lock_name(pfc::string_base &) = 0;
    virtual void show_ui() = 0;
    virtual t_uint32 get_filter_mask() = 0;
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
    uint32_t lock = 0;                             // another component's
    FakeServicePtr<playlist_lock> installed;       // by playlist_lock_install
    std::map<std::string, std::string> properties;  // by print_guid's text
};
struct State {
    std::vector<Playlist> playlists;
    size_t active = SIZE_MAX;
    size_t playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
    std::vector<t_playback_queue_item> queue;
    std::vector<std::string> log;  // what changed something, in order
    std::map<std::string, std::string> config;  // texts by full key
    std::map<std::string, int64_t> numbers;
    uint32_t made = 0;  // playlists ever created, each with an identity of its own
    bool playing = false, paused = false;
    uint32_t subsongs = 1;  // how many tracks a file says it has inside
    bool refusesProperties = false;     // setting a playlist's throws
    std::string profile;  // a file:// URL, as the host's
    std::vector<std::string> imported;  // the last import's paths, in order
    std::shared_ptr<void> import;       // its notify
    std::function<void()> changed;      // told of each change of a playlist, where foobar2000 tells its callbacks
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
    static void log(const std::string &what) {
        fake_host::state().log.push_back(what);
        if (const auto changed = fake_host::state().changed) changed();
    }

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
    bool playlist_get_name(t_size i, pfc::string_base &out) {
        if (i >= in("playlist_get_name").playlists.size()) return false;
        out.set_string(at(i).name);
        return true;
    }
    t_size activeplaylist_get_item_count() {
        const auto &s = in("activeplaylist_get_item_count");
        return s.active < s.playlists.size() ? s.playlists[s.active].items.size() : 0;
    }
    t_size playlist_get_item_count(t_size i) { return i < in("playlist_get_item_count").playlists.size() ? at(i).items.size() : 0; }
    void playlist_get_all_items(t_size i, metadb_handle_list &out) {
        in("playlist_get_all_items");
        out.remove_all();
        if (i >= fake_host::state().playlists.size()) return;
        for (const metadb_handle_ptr &item : at(i).items) out.add_item(item);
    }
    void playlist_get_items(t_size i, metadb_handle_list &out, const bit_array &mask) {
        in("playlist_get_items");
        out.remove_all();
        for (t_size n = 0; n < at(i).items.size(); n++) {
            if (mask.get(n)) out.add_item(at(i).items[n]);
        }
    }
    bool playlist_get_item_handle(metadb_handle_ptr &out, t_size i, t_size item) {
        in("playlist_get_item_handle");
        if (item >= at(i).items.size()) return false;
        out = at(i).items[item];
        return true;
    }
    metadb_handle_ptr playlist_get_item_handle(t_size i, t_size item) {
        metadb_handle_ptr out;
        playlist_get_item_handle(out, i, item);
        return out;
    }
    bool playlist_get_focus_item_handle(metadb_handle_ptr &out, t_size i) {
        const t_size item = playlist_get_focus_item(i);
        return item != SIZE_MAX && playlist_get_item_handle(out, i, item);
    }
    bool playlist_find_item(t_size i, const metadb_handle_ptr &track, t_size &out) {
        in("playlist_find_item");
        const auto &items = at(i).items;
        const auto found = std::find(items.begin(), items.end(), track);
        if (found == items.end()) return false;
        out = (t_size)(found - items.begin());
        return true;
    }
    void playlist_get_selected_items(t_size i, metadb_handle_list &out) {
        in("playlist_get_selected_items");
        out.remove_all();
        for (t_size n = 0; n < at(i).items.size(); n++) {
            if (at(i).selected[n]) out.add_item(at(i).items[n]);
        }
    }
    void set_active_playlist(t_size i) {
        in("set_active_playlist").active = i;
        log("activate " + std::to_string(i));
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
    bool playlist_lock_is_present(t_size i) {
        return i < in("playlist_lock_is_present").playlists.size() && (at(i).lock != 0 || at(i).installed.is_valid());
    }
    uint32_t playlist_lock_get_filter_mask(t_size i) {
        in("playlist_lock_get_filter_mask");
        return at(i).installed.is_valid() ? at(i).installed->get_filter_mask() : at(i).lock;
    }
    bool playlist_lock_install(t_size i, const service_ptr_t<playlist_lock> &lock) {
        if (playlist_lock_is_present(i)) return false;
        at(i).installed = lock;
        log("lock " + std::to_string(i));
        return true;
    }
    bool playlist_lock_uninstall(t_size i, const service_ptr_t<playlist_lock> &lock) {
        if (at(i).installed != lock) return false;
        at(i).installed.release();
        log("unlock " + std::to_string(i));
        return true;
    }
    bool playlist_lock_query_name(t_size i, pfc::string_base &out) {
        out.set_string("another lock");
        return at(i).lock != 0;
    }
    bool playlist_get_property(t_size i, const GUID &which, pfc::array_t<uint8_t> &out) {
        const auto &all = in("playlist_get_property").playlists.at(i).properties;
        const auto found = all.find(pfc::print_guid(which).c_str());
        if (found == all.end()) return false;
        out.set_size(found->second.size());
        for (size_t n = 0; n < found->second.size(); n++) out[n] = (uint8_t)found->second[n];
        return true;
    }
    void playlist_set_property(t_size i, const GUID &which, const pfc::array_t<uint8_t> &value) {
        in("playlist_set_property");
        if (fake_host::state().refusesProperties) throw std::runtime_error("refused");
        at(i).properties[pfc::print_guid(which).c_str()] = std::string((const char *)value.get_ptr(), value.get_size());
    }
    bool playlist_have_property(t_size i, const GUID &which) {
        return in("playlist_have_property").playlists.at(i).properties.count(pfc::print_guid(which).c_str()) > 0;
    }
    bool playlist_remove_property(t_size i, const GUID &which) {
        in("playlist_remove_property");
        return at(i).properties.erase(pfc::print_guid(which).c_str()) > 0;
    }
    t_size create_playlist(const char *name, t_size, t_size) {
        auto &all = in("create_playlist").playlists;
        fake_host::Playlist made;
        made.guid = GUID{++fake_host::state().made, 9, 9, {1, 2, 3, 4, 5, 6, 7, 8}};
        made.name = name;
        all.push_back(std::move(made));
        log(std::string("create ") + name);
        return all.size() - 1;
    }
    void playlist_clear(t_size i) {
        in("playlist_clear");
        at(i).items.clear();
        at(i).selected.clear();
        log("clear " + std::to_string(i));
    }
    bool playlist_add_items(t_size i, metadb_handle_list_cref items, const bit_array &selection) {
        return playlist_insert_items(i, SIZE_MAX, items, selection) != pfc_infinite;
    }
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
        const size_t gone = at(i).items.size() - left.size();
        at(i).items = std::move(left);
        at(i).selected = std::move(selected);
        log("remove " + std::to_string(gone));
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
    void queue_flush() { in("queue_flush"), log("queue flush"); }
    void queue_add_item(const metadb_handle_ptr &track) { in("queue_add_item"), log("queue " + track->track.path); }

private:
    static fake_host::State &in(const char *what) {
        fake_host::called(what);
        return fake_host::state();
    }
};
using playlist_manager_v2 = playlist_manager;
using playlist_manager_v5 = playlist_manager;

// --- Callbacks: each is in fake_host's list from its constructor to its destructor, as the bases of the SDK register ---

struct playlist_callback {
    enum : unsigned {
        flag_on_items_added = 1 << 0,
        flag_on_items_reordered = 1 << 1,
        flag_on_items_removing = 1 << 2,
        flag_on_items_removed = 1 << 3,
        flag_on_items_selection_change = 1 << 4,
        flag_on_item_focus_change = 1 << 5,
        flag_on_items_modified = 1 << 6,
        flag_on_items_modified_fromplayback = 1 << 7,
        flag_on_items_replaced = 1 << 8,
        flag_on_item_ensure_visible = 1 << 9,
        flag_on_playlist_activate = 1 << 10,
        flag_on_playlist_created = 1 << 11,
        flag_on_playlists_reorder = 1 << 12,
        flag_on_playlists_removing = 1 << 13,
        flag_on_playlists_removed = 1 << 14,
        flag_on_playlist_renamed = 1 << 15,
    };
    struct t_on_items_replaced_entry {
        t_size m_index;
        metadb_handle_ptr m_old, m_new;
    };
    using Replaced = pfc::list_base_const_t<t_on_items_replaced_entry>;
    virtual ~playlist_callback() = default;
    virtual void on_items_added(t_size, t_size, metadb_handle_list_cref, const bit_array &) {}
    virtual void on_items_reordered(t_size, const t_size *, t_size) {}
    virtual void on_items_removing(t_size, const bit_array &, t_size, t_size) {}
    virtual void on_items_removed(t_size, const bit_array &, t_size, t_size) {}
    virtual void on_items_selection_change(t_size, const bit_array &, const bit_array &) {}
    virtual void on_item_focus_change(t_size, t_size, t_size) {}
    virtual void on_items_modified(t_size, const bit_array &) {}
    virtual void on_items_replaced(t_size, const bit_array &, const Replaced &) {}
    virtual void on_playlist_created(t_size, const char *, t_size) {}
    virtual void on_playlists_reorder(const t_size *, t_size) {}
    virtual void on_playlists_removing(const bit_array &, t_size, t_size) {}
    virtual void on_playlists_removed(const bit_array &, t_size, t_size) {}
    virtual void on_playlist_renamed(t_size, const char *, t_size) {}
};
struct playlist_callback_single {
    enum : unsigned {
        flag_on_items_added = 1 << 0,
        flag_on_items_reordered = 1 << 1,
        flag_on_items_removing = 1 << 2,
        flag_on_items_removed = 1 << 3,
        flag_on_items_selection_change = 1 << 4,
        flag_on_item_focus_change = 1 << 5,
        flag_on_items_modified = 1 << 6,
        flag_on_items_modified_fromplayback = 1 << 7,
        flag_on_items_replaced = 1 << 8,
        flag_on_item_ensure_visible = 1 << 9,
        flag_on_playlist_switch = 1 << 10,
    };
    virtual ~playlist_callback_single() = default;
    virtual void on_items_added(t_size, metadb_handle_list_cref, const bit_array &) {}
    virtual void on_items_reordered(const t_size *, t_size) {}
    virtual void on_items_removed(const bit_array &, t_size, t_size) {}
    virtual void on_items_selection_change(const bit_array &, const bit_array &) {}
    virtual void on_item_focus_change(t_size, t_size) {}
    virtual void on_items_modified(const bit_array &) {}
    virtual void on_items_replaced(const bit_array &, const playlist_callback::Replaced &) {}
    virtual void on_playlist_switch() {}
};
struct metadb_io_callback_dynamic {
    virtual ~metadb_io_callback_dynamic() = default;
    virtual void on_changed_sorted(metadb_handle_list_cref, bool) = 0;
};
namespace fake_host {
template <class T>
struct Registered {
    T *callback;
    unsigned flags;
};
// In the order they were registered.
template <class T>
inline std::vector<Registered<T>> callbacks;
// Calls each one that asked for flag, as the host would.
template <class T, class F>
void tell(unsigned flag, F call) {
    const auto now = callbacks<T>;
    for (const Registered<T> &one : now) {
        if (one.flags & flag) call(*one.callback);
    }
}
template <class T>
struct Registration : T {
    explicit Registration(unsigned flags) { callbacks<T>.push_back({this, flags}); }
    ~Registration() override {
        std::erase_if(callbacks<T>, [this](const Registered<T> &one) { return one.callback == this; });
    }
    Registration(const Registration &) = delete;
    Registration &operator=(const Registration &) = delete;
};
}  // namespace fake_host
struct playlist_callback_impl_base : fake_host::Registration<playlist_callback> {
    explicit playlist_callback_impl_base(t_uint32 flags = 0) : Registration(flags) {}
};
struct playlist_callback_single_impl_base : fake_host::Registration<playlist_callback_single> {
    explicit playlist_callback_single_impl_base(t_uint32 flags = 0) : Registration(flags) {}
};
struct metadb_io_callback_dynamic_impl_base : fake_host::Registration<metadb_io_callback_dynamic> {
    metadb_io_callback_dynamic_impl_base() : Registration(~0u) {}
};

struct play_control {
    enum t_track_command { track_command_default, track_command_play, track_command_next };
    enum t_stop_reason { stop_reason_user, stop_reason_eof, stop_reason_starting_another, stop_reason_shutting_down };
};
struct play_callback_static : service_base {
    using FakeEntryPoint = play_callback_static;
    enum : unsigned {
        flag_on_playback_starting = 1 << 0,
        flag_on_playback_new_track = 1 << 1,
        flag_on_playback_stop = 1 << 2,
        flag_on_playback_seek = 1 << 3,
    };
    virtual unsigned get_flags() = 0;
    virtual void on_playback_starting(play_control::t_track_command, bool) = 0;
    virtual void on_playback_new_track(metadb_handle_ptr) = 0;
    virtual void on_playback_stop(play_control::t_stop_reason) = 0;
    virtual void on_playback_seek(double) = 0;
    virtual void on_playback_pause(bool) = 0;
    virtual void on_playback_edited(metadb_handle_ptr) = 0;
    virtual void on_playback_dynamic_info(const file_info &) = 0;
    virtual void on_playback_dynamic_info_track(const file_info &) = 0;
    virtual void on_playback_time(double) = 0;
    virtual void on_volume_change(float) = 0;
};
struct playback_queue_callback : service_base {
    using FakeEntryPoint = playback_queue_callback;
    enum t_change_origin { changed_user_added, changed_user_removed, changed_playback_advance };
    virtual void on_changed(t_change_origin) = 0;
};

// --- The profile, the config and imports ---

namespace core_api {
inline const char *get_profile_path() { return fake_host::state().profile.c_str(); }
inline bool is_main_thread() { return pthread_main_np() != 0; }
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
    metadb_handle_list tracks;   // of a search
    template <class T>
    const metadb_handle_list &as_list_of() const { return tracks; }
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
    // Until the object goes.
    objRef addNotify(const char *key, std::function<void()> changed);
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
}  // namespace fb2k
namespace fake_host {
struct Notify : fb2k::object {
    std::string key;
    std::function<void()> changed;
    inline static std::vector<Notify *> all;
    Notify(std::string k, std::function<void()> f) : key(std::move(k)), changed(std::move(f)) { all.push_back(this); }
    ~Notify() override { std::erase(all, this); }
};
// As the host does for a write.
inline void notify(const std::string &key) {
    const auto now = Notify::all;
    for (Notify *one : now) {
        if (one->key == key) one->changed();
    }
}
}  // namespace fake_host
namespace fb2k {
inline objRef configStore::addNotify(const char *key, std::function<void()> changed) {
    fake_host::called("addNotify");
    return std::make_shared<fake_host::Notify>(key, std::move(changed));
}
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

// --- The media library, the search and the callbacks ---

struct metadb_io_callback_v2_data {};

namespace fake_host {
struct Library {
    bool initialized = true;
    std::vector<metadb_handle_ptr> items;
};
inline Library library;
struct Search {
    bool index = true, filters = true;    // whether the services are there
    std::string indexThrows, filterThrows;
    // The tracks of an index that a query finds. A search's worker calls it.
    std::function<std::vector<metadb_handle_ptr>(const std::string &query, const std::vector<metadb_handle_ptr> &all, bool sorted)> answer;
};
inline Search search;
}  // namespace fake_host

struct library_manager : service_base {
    using ptr = FakeServicePtr<library_manager>;
    static ptr get() { return std::make_shared<library_manager>(); }
    void show_preferences() { fake_host::state().log.push_back("library preferences"); }
};
struct library_manager_v4 : library_manager {
    using ptr = FakeServicePtr<library_manager_v4>;
    static bool tryGet(ptr &out) {
        out = std::make_shared<library_manager_v4>();
        return true;
    }
    bool is_initialized() { return fake_host::library.initialized; }
    void get_all_items(metadb_handle_list &out) {
        fake_host::called("get_all_items");
        out.remove_all();
        for (const metadb_handle_ptr &item : fake_host::library.items) out.add_item(item);
    }
};

struct search_filter_v2 : service_base {
    using ptr = FakeServicePtr<search_filter_v2>;
    std::string query;
};
// A query with SORT in it says its order.
struct search_filter_v3 : search_filter_v2 {
    using ptr = FakeServicePtr<search_filter_v3>;
    bool is_sort_explicit() const { return query.find("SORT") != std::string::npos; }
};
struct search_filter_manager_v2 : service_base {
    using ptr = FakeServicePtr<search_filter_manager_v2>;
    enum : uint32_t { KFlagSuppressNotify = 1, KFlagAllowSort = 2 };
    static bool tryGet(ptr &out) {
        if (fake_host::search.filters) out = std::make_shared<search_filter_manager_v2>();
        return fake_host::search.filters;
    }
    search_filter_v2::ptr create_ex(const char *query, void *, uint32_t) {
        fake_host::called("create_ex");
        if (!fake_host::search.filterThrows.empty()) throw std::runtime_error(fake_host::search.filterThrows);
        auto made = std::make_shared<search_filter_v3>();
        made->query = query;
        return std::shared_ptr<search_filter_v2>(made);
    }
};
struct search_index : service_base {
    using ptr = FakeServicePtr<search_index>;
    enum { flag_sort = 1 };
    std::vector<metadb_handle_ptr> all;
    void add_tracks(const pfc::list_base_const_t<metadb_handle_ptr> &tracks, metadb_io_callback_v2_data *) {
        fake_host::called("add_tracks");
        for (size_t i = 0; i < tracks.get_count(); i++) all.push_back(tracks[i]);
    }
    fb2k::arrayRef search(const search_filter_v2::ptr &filter, const metadb_handle_list *, uint32_t flags, abort_callback &abort) {
        fake_host::called("search");
        abort.check();
        auto found = std::make_shared<fb2k::array>();
        for (const metadb_handle_ptr &track : fake_host::search.answer(filter->query, all, (flags & flag_sort) != 0)) found->tracks.add_item(track);
        return found;
    }
};
struct search_index_manager : service_base {
    using ptr = FakeServicePtr<search_index_manager>;
    static bool tryGet(ptr &out) {
        if (fake_host::search.index) out = std::make_shared<search_index_manager>();
        return fake_host::search.index;
    }
    search_index::ptr create_index(const metadb_handle_list &, metadb_io_callback_v2_data *) {
        fake_host::called("create_index");
        if (!fake_host::search.indexThrows.empty()) throw std::runtime_error(fake_host::search.indexThrows);
        return std::make_shared<search_index>();
    }
};

struct library_callback_v2_dynamic {
    virtual ~library_callback_v2_dynamic() = default;
    virtual void on_items_added(metadb_handle_list_cref) {}
    virtual void on_items_removed(metadb_handle_list_cref) {}
    virtual void on_items_modified_v2(metadb_handle_list_cref, metadb_io_callback_v2_data &) {}
    virtual void on_library_initialized() {}
};
struct library_callback_v2_dynamic_impl_base : fake_host::Registration<library_callback_v2_dynamic> {
    library_callback_v2_dynamic_impl_base() : Registration(~0u) {}
};

#include "panel_services.h"
