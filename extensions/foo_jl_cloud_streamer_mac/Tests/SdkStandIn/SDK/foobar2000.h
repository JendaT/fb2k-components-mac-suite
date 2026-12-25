#pragma once
#include <cstdint>
#include <cstring>
#include <memory>
#include <sstream>
#include <string>
#include <vector>
// As much of the SDK as the panel and the preferences page use, for tests without foobar2000. It notes what it is asked for.

using t_size = std::size_t;
using t_uint32 = std::uint32_t;
struct GUID { std::uint32_t Data1; std::uint16_t Data2, Data3; std::uint8_t Data4[8]; };

namespace pfc {
constexpr t_size infinite_size = ~t_size(0);
struct string8 {
    string8(const char* s) : text(s) {}
    const char* c_str() const { return text.c_str(); }
    std::string text;
};
template <class T> struct list_t { void add_item(const T& item) { items.push_back(item); } std::vector<T> items; };
struct bit_array_false {};
}

struct metadb_handle_list {
    t_size get_count() const { return tracks.size(); }
    std::vector<std::string> tracks;
};
using metadb_handle_list_cref = const metadb_handle_list&;

struct process_locations_notify {
    virtual ~process_locations_notify() = default;
    virtual void on_completion(metadb_handle_list_cref items) = 0;
    virtual void on_aborted() = 0;
};

struct playlist_manager {
    std::vector<std::vector<std::string>> playlists;
    t_size active = pfc::infinite_size;
    std::string played;
    static playlist_manager* get() { static playlist_manager one; return &one; }

    t_size get_playlist_count() { return playlists.size(); }
    t_size get_active_playlist() { return active; }
    void set_active_playlist(t_size n) { active = n; }
    t_size create_playlist_autoname(t_size at) { playlists.insert(playlists.begin() + (std::ptrdiff_t)at, std::vector<std::string>()); return at; }
    t_size playlist_get_item_count(t_size n) { return playlists.at(n).size(); }
    void playlist_insert_items(t_size n, t_size at, metadb_handle_list_cref items, const pfc::bit_array_false&) {
        playlists.at(n).insert(playlists.at(n).begin() + (std::ptrdiff_t)at, items.tracks.begin(), items.tracks.end());
    }
    void playlist_execute_default_action(t_size n, t_size item) { played = playlists.at(n).at(item); }
};

struct playlist_incoming_item_filter_v2 {
    enum { op_flag_no_filter = 1, op_flag_background = 2, op_flag_delay_ui = 4 };
    struct Asked { std::vector<std::string> urls; t_uint32 flags; std::shared_ptr<process_locations_notify> notify; };
    std::vector<Asked> asked;
    static playlist_incoming_item_filter_v2* get() { static playlist_incoming_item_filter_v2 one; return &one; }
    void process_locations_async(const pfc::list_t<const char*>& urls, t_uint32 flags, const char*, const char*, void*,
                                 std::shared_ptr<process_locations_notify> notify) {
        asked.push_back({{urls.items.begin(), urls.items.end()}, flags, std::move(notify)});
    }
};

namespace fb2k {
template <class T, class... A> std::shared_ptr<T> service_new(A&&... a) { return std::make_shared<T>(std::forward<A>(a)...); }
}

struct ConsoleLine {
    inline static std::vector<std::string> all;
    ~ConsoleLine() { all.push_back(text.str()); }
    template <class T> ConsoleLine& operator<<(const T& v) { text << v; return *this; }
    std::ostringstream text;
};
#define FB2K_console_formatter() ConsoleLine()
