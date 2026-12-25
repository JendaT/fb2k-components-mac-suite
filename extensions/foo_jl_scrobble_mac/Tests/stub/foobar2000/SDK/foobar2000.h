//
//  foobar2000.h
//  foo_jl_scrobble_mac
//
//  As much of the SDK as core/scrobble/fb2k/PlaybackCallbacks.cpp uses and
//  fb2k/SdkServices.h names, for tests without foobar2000.
//

#pragma once

#include <functional>
#include <map>
#include <memory>
#include <string>

struct GUID {
    std::uint32_t Data1;
    std::uint16_t Data2, Data3;
    std::uint8_t Data4[8];
};
namespace pfc { class string_base; }
class audio_chunk;
class visualisation_stream_v2;
template <class T> class service_ptr_t {
public:
    bool is_valid() const { return false; }
};
struct titleformat_object { using ptr = service_ptr_t<titleformat_object>; };

class file_info {
public:
    std::map<std::string, std::string> tags;
    double length = 0;
    const char* meta_get(const char* name, std::size_t) const {
        const auto found = tags.find(name);
        return found == tags.end() ? nullptr : found->second.c_str();
    }
    double get_length() const { return length; }
};
class metadb_info_container {
public:
    using ptr = std::shared_ptr<metadb_info_container>;
    file_info held;
    const file_info& info() const { return held; }
};
class metadb_handle_ptr {
public:
    std::shared_ptr<metadb_info_container> held;
    bool is_valid() const { return true; }
    const metadb_handle_ptr* operator->() const { return this; }
    bool get_info_ref(metadb_info_container::ptr& out) const { out = held; return held != nullptr; }
};

namespace play_control {
enum t_stop_reason { stop_reason_user, stop_reason_eof, stop_reason_starting_another, stop_reason_shutting_down };
enum t_track_command { track_command_default };
}

class play_callback_static {
public:
    enum {
        flag_on_playback_new_track = 1 << 1,
        flag_on_playback_stop = 1 << 2,
        flag_on_playback_seek = 1 << 3,
        flag_on_playback_pause = 1 << 4,
        flag_on_playback_edited = 1 << 5,
        flag_on_playback_dynamic_info_track = 1 << 7,
        flag_on_playback_time = 1 << 8,
    };
    virtual ~play_callback_static() = default;
    virtual unsigned get_flags() = 0;
    virtual void on_playback_starting(play_control::t_track_command, bool) = 0;
    virtual void on_playback_new_track(metadb_handle_ptr) = 0;
    virtual void on_playback_stop(play_control::t_stop_reason) = 0;
    virtual void on_playback_seek(double) = 0;
    virtual void on_playback_pause(bool) = 0;
    virtual void on_playback_edited(metadb_handle_ptr) = 0;
    virtual void on_playback_dynamic_info(const file_info&) = 0;
    virtual void on_playback_dynamic_info_track(const file_info&) = 0;
    virtual void on_playback_time(double) = 0;
    virtual void on_volume_change(float) = 0;
};

namespace stub {
inline std::function<std::unique_ptr<play_callback_static>()> makeCallback;
template <class T> struct Factory { Factory() { makeCallback = [] { return std::make_unique<T>(); }; } };
}
#define FB2K_SERVICE_FACTORY(T) static const stub::Factory<T> factory_##T
