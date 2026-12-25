#pragma once

//
// The part of the SDK that Biography's layout element, callbacks and layer in core/biography/fb2k use, with a player in
// memory: enough to compile and run them in a test.
//

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <utility>
#include <vector>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

using t_size = std::size_t;

struct GUID {
    std::uint32_t Data1;
    std::uint16_t Data2, Data3;
    std::uint8_t Data4[8];
};

// Pointers to objects that are never freed.
template <class T> class service_ptr_t {
public:
    service_ptr_t(T *object = nullptr) : _object(object) {}
    bool is_valid() const { return _object != nullptr; }
    bool is_empty() const { return _object == nullptr; }
    T *operator->() const { return _object; }
    void release() { _object = nullptr; }
private:
    T *_object;
};
class service_base {
public:
    virtual ~service_base() = default;
    const void *object = nullptr;
};
using service_ptr = service_ptr_t<service_base>;

namespace fake {
inline std::vector<std::string> console;                           // each line, with its kind in front
inline std::vector<std::string> versions;                          // name, version and text of the component
template <class T> std::vector<T *> &services() { static std::vector<T *> all; return all; }   // those that were registered
}
#define FB2K_SERVICE_FACTORY(type) [[maybe_unused]] static type g_fake_##type;
#define DECLARE_COMPONENT_VERSION(name, version, about) \
    [[maybe_unused]] static const bool g_fake_version = (fake::versions = {name, version, about}, true);
#define VALIDATE_COMPONENT_FILENAME(name)

namespace console {
inline void info(const char *text) { fake::console.push_back(std::string("info ") + text); }
inline void print(const char *text) { fake::console.push_back(std::string("print ") + text); }
}

class initquit {
public:
    initquit() { fake::services<initquit>().push_back(this); }
    virtual ~initquit() = default;
    virtual void on_init() {}
    virtual void on_quit() {}
};

namespace pfc {
constexpr t_size infinite_size = static_cast<t_size>(-1);
class string_base {
public:
    virtual ~string_base() = default;
};
class string8 : public string_base {};
class bit_array {
public:
    virtual ~bit_array() = default;
    virtual bool get(t_size n) const = 0;
};
class bit_array_bittable : public bit_array {
public:
    explicit bit_array_bittable(t_size count) : _bits(count) {}
    bool get(t_size n) const override { return _bits.at(n); }
    void set(t_size n, bool on) { _bits.at(n) = on; }
private:
    std::vector<bool> _bits;
};
template <class T> class list_base_const_t {};
}
using pfc::bit_array, pfc::bit_array_bittable;

class file_info {
public:
    std::map<std::string, std::string> tags;
    const char *meta_get(const char *name, t_size index) const {
        const auto found = tags.find(name);
        return index > 0 || found == tags.end() ? nullptr : found->second.c_str();
    }
};
class metadb_info_container {
public:
    using ptr = service_ptr_t<metadb_info_container>;
    const file_info &info() { return tags; }
    file_info tags;
};
class metadb_handle {
public:
    metadb_info_container known;
    bool hasInfo = true;
    bool get_info_ref(metadb_info_container::ptr &out) const {
        if (!hasInfo) return false;
        out = const_cast<metadb_info_container *>(&known);
        return true;
    }
};
using metadb_handle_ptr = service_ptr_t<metadb_handle>;

class titleformat_object {
public:
    using ptr = service_ptr_t<titleformat_object>;
};
class audio_chunk;
class visualisation_stream_v2 {};

struct play_control {
    enum t_stop_reason { stop_reason_user, stop_reason_eof, stop_reason_starting_another, stop_reason_shutting_down };
    enum t_track_command { track_command_default };
    enum t_display_level { display_level_none };
};

class play_callback_static {
public:
    enum { flag_on_playback_new_track = 1 << 1, flag_on_playback_stop = 1 << 2 };
    play_callback_static() { fake::services<play_callback_static>().push_back(this); }
    virtual ~play_callback_static() = default;
    virtual unsigned get_flags() = 0;
    virtual void on_playback_starting(play_control::t_track_command command, bool paused) = 0;
    virtual void on_playback_new_track(metadb_handle_ptr track) = 0;
    virtual void on_playback_stop(play_control::t_stop_reason reason) = 0;
    virtual void on_playback_seek(double time) = 0;
    virtual void on_playback_pause(bool state) = 0;
    virtual void on_playback_edited(metadb_handle_ptr track) = 0;
    virtual void on_playback_dynamic_info(const file_info &info) = 0;
    virtual void on_playback_dynamic_info_track(const file_info &info) = 0;
    virtual void on_playback_time(double time) = 0;
    virtual void on_volume_change(float volume) = 0;
};

class playlist_callback_static {
public:
    struct t_on_items_replaced_entry {};
    enum { flag_on_items_selection_change = 1 << 4, flag_on_playlist_activate = 1 << 10 };
    playlist_callback_static() { fake::services<playlist_callback_static>().push_back(this); }
    virtual ~playlist_callback_static() = default;
    virtual unsigned get_flags() = 0;
    virtual void on_items_added(t_size, t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const bit_array &) = 0;
    virtual void on_items_reordered(t_size, const t_size *, t_size) = 0;
    virtual void on_items_removing(t_size, const bit_array &, t_size, t_size) = 0;
    virtual void on_items_removed(t_size, const bit_array &, t_size, t_size) = 0;
    virtual void on_items_selection_change(t_size, const bit_array &, const bit_array &) = 0;
    virtual void on_item_focus_change(t_size, t_size, t_size) = 0;
    virtual void on_items_modified(t_size, const bit_array &) = 0;
    virtual void on_items_modified_fromplayback(t_size, const bit_array &, play_control::t_display_level) = 0;
    virtual void on_items_replaced(t_size, const bit_array &, const pfc::list_base_const_t<t_on_items_replaced_entry> &) = 0;
    virtual void on_item_ensure_visible(t_size, t_size) = 0;
    virtual void on_playlist_activate(t_size, t_size) = 0;
    virtual void on_playlist_created(t_size, const char *, t_size) = 0;
    virtual void on_playlists_reorder(const t_size *, t_size) = 0;
    virtual void on_playlists_removing(const bit_array &, t_size, t_size) = 0;
    virtual void on_playlists_removed(const bit_array &, t_size, t_size) = 0;
    virtual void on_playlist_renamed(t_size, const char *, t_size) = 0;
    virtual void on_default_format_changed() = 0;
    virtual void on_playback_order_changed(t_size) = 0;
    virtual void on_playlist_locked(t_size, bool) = 0;
};

class playlist_manager {
public:
    struct Item { metadb_handle *track; bool selected; };
    struct Playlist { std::vector<Item> items; t_size focus = pfc::infinite_size; };
    std::vector<Playlist> playlists;
    t_size active = pfc::infinite_size;

    static playlist_manager &fake() { static playlist_manager all; return all; }
    static service_ptr_t<playlist_manager> get() { return &fake(); }
    t_size get_active_playlist() const { return active; }
    t_size playlist_get_item_count(t_size list) const { return playlists.at(list).items.size(); }
    t_size playlist_get_focus_item(t_size list) const { return playlists.at(list).focus; }
    void playlist_get_selection_mask(t_size list, bit_array_bittable &out) const {
        for (t_size i = 0; i < playlists.at(list).items.size(); ++i) out.set(i, playlists[list].items[i].selected);
    }
    bool playlist_get_item_handle(metadb_handle_ptr &out, t_size list, t_size item) const {
        if (item >= playlists.at(list).items.size()) return false;
        out = playlists[list].items[item].track;
        return true;
    }
};

namespace fb2k {
using stringRef = std::string;
inline stringRef makeString(const char *text) { return text; }
#ifdef __OBJC__
inline service_ptr wrapNSObject(id object) {
    service_base *wrapped = new service_base;
    wrapped->object = CFBridgingRetain(object);
    return wrapped;
}
// The caller has it then, and the wrapping is empty.
inline id unwrapNSObject(service_ptr wrapped) {
    return CFBridgingRelease(std::exchange(wrapped->object, nullptr));
}
#endif
}

class ui_element_mac {
public:
    ui_element_mac() { fake::services<ui_element_mac>().push_back(this); }
    virtual ~ui_element_mac() = default;
    virtual service_ptr instantiate(service_ptr arg) = 0;
    virtual bool match_name(const char *name) = 0;
    virtual fb2k::stringRef get_name() = 0;
    virtual GUID get_guid() = 0;
};
