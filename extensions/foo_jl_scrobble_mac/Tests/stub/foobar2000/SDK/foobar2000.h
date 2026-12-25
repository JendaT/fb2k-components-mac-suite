//
//  foobar2000.h
//  foo_jl_scrobble_mac
//
//  As much of the SDK as the scrobbler's service and playback callback use,
//  for tests that run them without foobar2000.
//

#pragma once

#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <sstream>
#include <string>

namespace stub {
inline std::map<std::string, std::string> settings;
inline std::function<void(const std::string&)> console;
}

namespace pfc {
class string8 {
public:
    template <class T> string8& operator<<(const T& v) {
        std::ostringstream s;
        s << v;
        text_ += s.str();
        return *this;
    }
    const char* c_str() const { return text_.c_str(); }
private:
    std::string text_;
};
}

namespace console {
inline void info(const char* text) { if (stub::console) stub::console(text); }
inline void error(const char* text) { if (stub::console) stub::console(std::string("Error: ") + text); }
}

class FB2K_console_formatter {
public:
    ~FB2K_console_formatter() { console::info(text_.c_str()); }
    template <class T> FB2K_console_formatter& operator<<(const T& v) { text_ << v; return *this; }
private:
    pfc::string8 text_;
};

namespace fb2k {
class stringRef {
public:
    explicit stringRef(std::string s) : text_(std::make_shared<std::string>(std::move(s))) {}
    bool is_valid() const { return text_ != nullptr; }
    const std::string* operator->() const { return text_.get(); }
private:
    std::shared_ptr<std::string> text_;
};
class configStore {
public:
    static configStore get() { return {}; }
    bool is_valid() const { return true; }
    configStore* operator->() { return this; }
    std::int64_t getConfigInt(const char* key, std::int64_t fallback) const {
        const auto found = stub::settings.find(key);
        return found == stub::settings.end() ? fallback : std::stoll(found->second);
    }
    bool getConfigBool(const char* key, bool fallback) const { return getConfigInt(key, fallback) != 0; }
    stringRef getConfigString(const char* key, const char* fallback) const {
        const auto found = stub::settings.find(key);
        return stringRef(found == stub::settings.end() ? fallback : found->second);
    }
    void setConfigInt(const char* key, std::int64_t v) { stub::settings[key] = std::to_string(v); }
    void setConfigBool(const char* key, bool v) { setConfigInt(key, v); }
    void setConfigString(const char* key, const char* v) { stub::settings[key] = v; }
};
}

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
    bool is_valid() const { return held != nullptr; }
    const metadb_handle_ptr* operator->() const { return this; }
    bool get_info_ref(metadb_info_container::ptr& out) const { out = held; return true; }
};

namespace play_control {
enum t_stop_reason { stop_reason_user, stop_reason_eof, stop_reason_starting_another, stop_reason_shutting_down };
enum t_track_command { track_command_play };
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
