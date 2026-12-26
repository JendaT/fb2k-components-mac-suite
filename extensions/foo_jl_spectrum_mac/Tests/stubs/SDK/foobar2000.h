#pragma once

//
// The part of the SDK that the panel's controller and its layer in
// core/spectrum/fb2k use: enough to compile and run them in a test, which
// plays the services.
//

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

using t_size = std::size_t;
using audio_sample = double;   // as on a 64-bit Mac

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};

template <class T> class service_ptr_t {
public:
    service_ptr_t(std::shared_ptr<T> object = nullptr) : _object(std::move(object)) {}
    bool is_valid() const { return _object != nullptr; }
    T* operator->() const { return _object.get(); }
    void release() { _object = nullptr; }
private:
    std::shared_ptr<T> _object;
};

class audio_chunk_impl {
public:
    const audio_sample* samples = nullptr;
    t_size frames = 0;
    unsigned channels = 0;
    double rate = 0;
    const audio_sample* get_data() const { return samples; }
    t_size get_sample_count() const { return frames; }
    unsigned get_channel_count() const { return channels; }
    double get_sample_rate() const { return rate; }
};

class visualisation_stream_v2 {
public:
    enum { channel_mode_default = 0 };
    virtual ~visualisation_stream_v2() = default;
    virtual bool get_absolute_time(double& time) = 0;
    virtual bool get_chunk_absolute(audio_chunk_impl& chunk, double from, double length) = 0;
    virtual void request_backlog(double seconds) = 0;
    void set_channel_mode(unsigned) {}
};

namespace stub {
inline std::string log;                      // what the user interface and the console got
inline bool playing = false, paused = false;
inline std::shared_ptr<visualisation_stream_v2> (*makeStream)() = nullptr;
template <class T> std::vector<T*>& services() { static std::vector<T*> all; return all; }
}

class visualisation_manager {
public:
    static service_ptr_t<visualisation_manager> get() { return std::make_shared<visualisation_manager>(); }
    void create_stream(service_ptr_t<visualisation_stream_v2>& out, unsigned) { out = stub::makeStream(); }
};

class playback_control {
public:
    static service_ptr_t<playback_control> get() { return std::make_shared<playback_control>(); }
    bool is_playing() { return stub::playing; }
    bool is_paused() { return stub::paused; }
};

class ui_control {
public:
    static service_ptr_t<ui_control> get() { return std::make_shared<ui_control>(); }
    void show_preferences(const GUID& page) {
        char text[40];
        std::snprintf(text, sizeof text, "preferences %08X", page.Data1);
        stub::log += text;
    }
};

class initquit {
public:
    initquit() { stub::services<initquit>().push_back(this); }
    virtual ~initquit() = default;
    virtual void on_init() {}
    virtual void on_quit() {}
};
#define FB2K_SERVICE_FACTORY(type) [[maybe_unused]] static type g_stub_##type;

class FB2K_console_formatter {
public:
    ~FB2K_console_formatter() { stub::log += _text.str() + "\n"; }
    template <class T> FB2K_console_formatter& operator<<(const T& v) { _text << v; return *this; }
private:
    std::ostringstream _text;
};
namespace console {
inline void error(const char* text) { stub::log += std::string("error ") + text; }
}
