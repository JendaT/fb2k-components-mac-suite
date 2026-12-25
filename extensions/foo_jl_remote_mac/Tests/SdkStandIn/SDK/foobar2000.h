//
//  foobar2000.h
//
//  The part of the SDK that SdkPlayer uses, with a player the test describes.
//  Names, constants and signatures are the SDK's; the component build checks
//  SdkPlayer against the real ones.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <tuple>
#include <utility>
#include <vector>

constexpr std::size_t pfc_infinite = SIZE_MAX;

namespace pfc {
class string8 {
public:
    string8() = default;
    string8(std::string s) : s_(std::move(s)) {}
    const char* c_str() const { return s_.c_str(); }
private:
    std::string s_;
};
}

template <class T> struct service_ptr_t : std::shared_ptr<T> {
    using std::shared_ptr<T>::shared_ptr;
    service_ptr_t(std::shared_ptr<T> p) : std::shared_ptr<T>(std::move(p)) {}
    bool is_valid() const { return this->get() != nullptr; }
};

// What the test sets and reads.
struct StandIn {
    struct Row {
        std::string path;                      // Empty: no track behind the row
        std::uint32_t subsong = 0;
        double length = 0;
    };
    std::vector<std::string> calls;
    bool playing = false, paused = false, canSeek = false;
    double position = 0, length = 0;
    float volume = 0;
    bool muted = false;                        // What is_muted() says
    bool customVolume = false;
    bool hasV4 = true, hasVolumeInterface = true, arbitrary = true, deviceMuted = false;
    std::vector<std::pair<std::string, std::vector<Row>>> playlists;
    std::size_t active = pfc_infinite;
    std::optional<std::pair<std::size_t, std::size_t>> playingAt;
    int compiled = 0;

    static StandIn& now() { static StandIn s; return s; }
};

struct titleformat_object {
    using ptr = service_ptr_t<titleformat_object>;
    std::string script;
};
struct titleformat_hook;
struct titleformat_text_filter;

struct titleformat_compiler {
    static service_ptr_t<titleformat_compiler> get() { return std::make_shared<titleformat_compiler>(); }
    void compile_safe(titleformat_object::ptr& out, const char* script) {
        ++StandIn::now().compiled;
        out = std::make_shared<titleformat_object>(titleformat_object{script});
    }
};

struct volume_control {
    using ptr = service_ptr_t<volume_control>;
    enum style_t { styleDB, styleArbitrary };
    style_t getStyle() { return StandIn::now().arbitrary ? styleArbitrary : styleDB; }
    bool arbitraryGetMute() { return StandIn::now().deviceMuted; }
};

struct playback_control {
    using ptr = service_ptr_t<playback_control>;
    enum t_display_level { display_level_none, display_level_basic, display_level_titles, display_level_all };

    void play_or_pause() { call("play_or_pause"); }
    void play_or_unpause() { call("play_or_unpause"); }
    void pause(bool on) { call(on ? "pause on" : "pause off"); }
    void stop() { call("stop"); }
    void next() { call("next"); }
    void previous() { call("previous"); }
    void volume_mute_toggle() { call("volume_mute_toggle"); }
    void volume_up() { call("volume_up"); }
    void volume_down() { call("volume_down"); }
    void set_volume(float db) { call("set_volume " + std::to_string(db)); }
    void playback_seek(double to) { call("playback_seek " + std::to_string(to)); }

    bool is_playing() { return s().playing; }
    bool is_paused() { return s().paused; }
    float get_volume() { return s().volume; }
    bool is_muted() { return s().muted; }
    bool playback_can_seek() { return s().canSeek; }
    double playback_get_position() { return s().position; }
    double playback_get_length() { return s().length; }
    // The text says what it was asked for: "<script> at <level>".
    bool playback_format_title(titleformat_hook* hook, pfc::string8& out, const titleformat_object::ptr& script,
                               titleformat_text_filter* filter, t_display_level level) {
        if (hook || filter || !s().playing) return false;
        out = script->script + " at " + std::to_string(level);
        return true;
    }

protected:
    static StandIn& s() { return StandIn::now(); }
    static void call(std::string what) { s().calls.push_back(std::move(what)); }
};

struct playback_control_v3 : playback_control {
    using ptr = service_ptr_t<playback_control_v3>;
    static ptr get() { return std::make_shared<playback_control_v3>(); }
    bool custom_volume_is_active() { return s().customVolume; }
};

struct playback_control_v4 : playback_control_v3 {
    using ptr = service_ptr_t<playback_control_v4>;
    static bool tryGet(ptr& out) {
        if (!s().hasV4) return false;
        out = std::make_shared<playback_control_v4>();
        return true;
    }
    volume_control::ptr get_volume_interface() {
        return s().hasVolumeInterface ? volume_control::ptr(std::make_shared<volume_control>()) : volume_control::ptr();
    }
};

struct metadb_handle {
    StandIn::Row row;
    const char* get_path() const { return row.path.c_str(); }
    std::uint32_t get_subsong_index() const { return row.subsong; }
    double get_length() const { return row.length; }
};
using metadb_handle_ptr = service_ptr_t<metadb_handle>;

struct playlist_manager {
    using ptr = service_ptr_t<playlist_manager>;
    static ptr get() { return std::make_shared<playlist_manager>(); }

    std::size_t get_playlist_count() { return s().playlists.size(); }
    bool playlist_get_name(std::size_t playlist, pfc::string8& out) {
        if (playlist >= s().playlists.size()) return false;
        out = s().playlists[playlist].first;
        return true;
    }
    std::size_t playlist_get_item_count(std::size_t playlist) {
        return playlist < s().playlists.size() ? s().playlists[playlist].second.size() : 0;
    }
    std::size_t get_active_playlist() { return s().active; }
    bool get_playing_item_location(std::size_t* playlist, std::size_t* item) {
        if (!s().playingAt) {
            *playlist = 77;                    // Without an answer these mean nothing
            *item = 78;
            return false;
        }
        std::tie(*playlist, *item) = *s().playingAt;
        return true;
    }
    bool playlist_get_item_handle(metadb_handle_ptr& out, std::size_t playlist, std::size_t item) {
        if (item >= playlist_get_item_count(playlist)) return false;
        const StandIn::Row& row = s().playlists[playlist].second[item];
        if (row.path.empty()) return false;
        out = std::make_shared<metadb_handle>(metadb_handle{row});
        return true;
    }
    void playlist_item_format_title(std::size_t playlist, std::size_t item, titleformat_hook* hook, pfc::string8& out,
                                    const titleformat_object::ptr& script, titleformat_text_filter* filter,
                                    playback_control::t_display_level level) {
        if (hook || filter) return;
        out = std::to_string(playlist) + "/" + std::to_string(item) + " " + script->script + " at " + std::to_string(level);
    }
    bool playlist_execute_default_action(std::size_t playlist, std::size_t item) {
        s().calls.push_back("default action " + std::to_string(playlist) + " " + std::to_string(item));
        return true;
    }

private:
    static StandIn& s() { return StandIn::now(); }
};
