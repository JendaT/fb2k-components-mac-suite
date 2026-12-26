#pragma once

//
// The part of the SDK that Biography's layout element, callbacks and layer in core/biography/fb2k use, with a player in
// memory: enough to compile and run them in a test.
//

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <initializer_list>
#include <iterator>
#include <map>
#include <stdexcept>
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
    bool operator==(const service_ptr_t &) const = default;
    auto operator<=>(const service_ptr_t &) const = default;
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
inline std::vector<GUID> openedPreferences;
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
template <class T> class list_base_const_t {
public:
    virtual ~list_base_const_t() = default;
    virtual t_size get_count() const = 0;
    virtual T get_item(t_size n) const = 0;
    T operator[](t_size n) const { return get_item(n); }
};
template <class T> class list_t : public list_base_const_t<T> {
public:
    list_t() = default;
    list_t(std::initializer_list<T> items) : _items(items) {}
    explicit list_t(const list_base_const_t<T> &other) { for (t_size i = 0; i < other.get_count(); ++i) _items.push_back(other[i]); }
    t_size get_count() const override { return _items.size(); }
    T get_item(t_size n) const override { return _items.at(n); }
protected:
    std::vector<T> _items;
};
template <class T> list_t<T> list_single(const T &item) { return {item}; }
}

class file_info {
public:
    std::map<std::string, std::vector<std::string>> tags;
    t_size meta_get_count() const { return tags.size(); }
    const char *meta_enum_name(t_size tag) const { return at(tag).first.c_str(); }
    t_size meta_enum_value_count(t_size tag) const { return at(tag).second.size(); }
    const char *meta_enum_value(t_size tag, t_size value) const { return at(tag).second.at(value).c_str(); }
private:
    const std::pair<const std::string, std::vector<std::string>> &at(t_size tag) const { return *std::next(tags.begin(), static_cast<std::ptrdiff_t>(tag)); }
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
using metadb_handle_list_cref = const pfc::list_base_const_t<metadb_handle_ptr> &;

namespace metadb_handle_list_helper {
inline t_size bsearch_by_pointer(metadb_handle_list_cref list, const metadb_handle_ptr &track) {
    for (t_size i = 0; i < list.get_count(); ++i) {
        if (i > 0 && list[i] < list[i - 1]) throw std::logic_error("not sorted");
        if (list[i] == track) return i;
    }
    return pfc::infinite_size;
}
}
class metadb_handle_list : public pfc::list_t<metadb_handle_ptr> {
public:
    using list_t::list_t;
    void remove_all() { _items.clear(); }
    void sort_by_pointer() { std::sort(_items.begin(), _items.end()); }
    t_size bsearch_by_pointer(const metadb_handle_ptr &track) const { return metadb_handle_list_helper::bsearch_by_pointer(*this, track); }
};
using metadb_handle_list_ref = metadb_handle_list &;

class metadb_io_callback_dynamic_impl_base {
public:
    metadb_io_callback_dynamic_impl_base() { fake::services<metadb_io_callback_dynamic_impl_base>().push_back(this); }
    virtual ~metadb_io_callback_dynamic_impl_base() { std::erase(fake::services<metadb_io_callback_dynamic_impl_base>(), this); }
    virtual void on_changed_sorted(metadb_handle_list_cref, bool) {}
};

class ui_selection_callback {
public:
    ui_selection_callback() { fake::services<ui_selection_callback>().push_back(this); }
    virtual ~ui_selection_callback() { std::erase(fake::services<ui_selection_callback>(), this); }
    virtual void on_selection_changed(metadb_handle_list_cref) {}
};
class ui_selection_manager_v2 {
public:
    enum { flag_no_now_playing = 1 };
    metadb_handle_list selection;
    bool fails = false;
    static ui_selection_manager_v2 &fake() { static ui_selection_manager_v2 one; return one; }
    static service_ptr_t<ui_selection_manager_v2> get() { return &fake(); }
    void get_selection(metadb_handle_list_ref out, std::uint32_t flags) const {
        if (fails || flags != flag_no_now_playing) throw std::runtime_error("no selection");
        out = selection;
    }
};
template <unsigned flags> class ui_selection_callback_impl_base_ex : public ui_selection_callback {
    static_assert(flags == ui_selection_manager_v2::flag_no_now_playing);
};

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
    enum { flag_on_playback_new_track = 1 << 1, flag_on_playback_stop = 1 << 2, flag_on_playback_edited = 1 << 5, flag_on_playback_dynamic_info_track = 1 << 7 };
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

class playlist_manager {
public:
    metadb_handle_ptr focused;
    static playlist_manager &fake() { static playlist_manager one; return one; }
    static service_ptr_t<playlist_manager> get() { return &fake(); }
    bool activeplaylist_get_focus_item_handle(metadb_handle_ptr &out) const {
        if (focused.is_valid()) out = focused;
        return focused.is_valid();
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

class preferences_page {
public:
    static constexpr GUID guid_display = {1, 2, 3, {4}};           // made up
    preferences_page() { fake::services<preferences_page>().push_back(this); }
    virtual ~preferences_page() = default;
    virtual service_ptr instantiate() = 0;
    virtual const char *get_name() = 0;
    virtual GUID get_guid() = 0;
    virtual GUID get_parent_guid() = 0;
};

class ui_control {
public:
    static service_ptr_t<ui_control> get() { static ui_control one; return &one; }
    void show_preferences(const GUID &page) { fake::openedPreferences.push_back(page); }
};

class ui_element_mac {
public:
    ui_element_mac() { fake::services<ui_element_mac>().push_back(this); }
    virtual ~ui_element_mac() = default;
    virtual service_ptr instantiate(service_ptr arg) = 0;
    virtual bool match_name(const char *name) = 0;
    virtual fb2k::stringRef get_name() = 0;
    virtual GUID get_guid() = 0;
};
