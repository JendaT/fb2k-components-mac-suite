//
//  foobar2000.h
//  foo_jl_vectorscope_mac
//
//  Stands in for the SDK in the reference tests: only what the panel, its
//  stream reader and the preferences page use. Settings live in a map, and the
//  visualisation stream plays ScopeSignal.h at a time the test sets.
//

#pragma once

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <map>
#include <memory>
#include <sstream>
#include <string>
#include <vector>
#include "../../../ScopeSignal.h"

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};
typedef size_t t_size;
typedef double audio_sample;

namespace fake {
inline std::map<std::string, int64_t> store;   // full key -> value
inline bool playing = false;
inline double playTime = 0.0;                  // seconds
inline bool rightInverted = false;
inline int openStreams = 0;
}

namespace pfc {
class string8 {
public:
    string8& operator<<(const char* s) { _s += s; return *this; }
    const char* c_str() const { return _s.c_str(); }
private:
    std::string _s;
};
}

namespace fb2k {
class configStore {
public:
    static configStore* get() { static configStore one; return &one; }
    int64_t getConfigInt(const char* key, int64_t def) {
        const auto it = fake::store.find(key);
        return it == fake::store.end() ? def : it->second;
    }
    void setConfigInt(const char* key, int64_t value) { fake::store[key] = value; }
};
}

template <class T> class service_ptr_t {
public:
    bool is_valid() const { return (bool)_p; }
    bool is_empty() const { return !_p; }
    void release() { _p.reset(); }
    void reset(T* p) { _p.reset(p); }
    T* operator->() const { return _p.get(); }
private:
    std::shared_ptr<T> _p;
};

class audio_chunk_impl {
public:
    std::vector<audio_sample> data;   // stereo
    unsigned get_channel_count() const { return 2; }
    t_size get_sample_count() const { return data.size() / 2; }
    const audio_sample* get_data() const { return data.data(); }
    unsigned get_sample_rate() const { return kSignalRate; }
};

class visualisation_stream_v2 {
public:
    enum { channel_mode_default = 0 };
    visualisation_stream_v2() { ++fake::openStreams; }
    ~visualisation_stream_v2() { --fake::openStreams; }
    void set_channel_mode(int) {}
    void request_backlog(double) {}
    bool get_absolute_time(double& time) {
        time = fake::playTime;
        return fake::playing;
    }
    bool get_chunk_absolute(audio_chunk_impl& chunk, double from, double length) {
        const int64_t first = std::llround(from * kSignalRate);
        const int64_t count = std::llround(length * kSignalRate);
        chunk.data.resize((size_t)count * 2);
        for (int64_t i = 0; i < count; ++i) {
            const StereoSample s = signalAt(first + i);
            chunk.data[(size_t)i * 2] = s.left;
            chunk.data[(size_t)i * 2 + 1] = fake::rightInverted ? -s.right : s.right;
        }
        return true;
    }
};

class visualisation_manager {
public:
    static service_ptr_t<visualisation_manager> get() {
        service_ptr_t<visualisation_manager> p;
        p.reset(new visualisation_manager);
        return p;
    }
    void create_stream(service_ptr_t<visualisation_stream_v2>& out, unsigned) { out.reset(new visualisation_stream_v2); }
};

class playback_control {
public:
    static service_ptr_t<playback_control> get() {
        service_ptr_t<playback_control> p;
        p.reset(new playback_control);
        return p;
    }
    bool is_playing() const { return fake::playing; }
    bool is_paused() const { return false; }
};

class ui_control {
public:
    static service_ptr_t<ui_control> get() { return {}; }
    void show_preferences(const GUID&) {}
};

struct service_ptr {};
namespace fb2k {
template <class T> service_ptr wrapNSObject(T) { return {}; }
}
class preferences_page {
public:
    virtual ~preferences_page() {}
    virtual service_ptr instantiate() = 0;
    virtual const char* get_name() = 0;
    virtual GUID get_guid() = 0;
    virtual GUID get_parent_guid() = 0;
    static constexpr GUID guid_display = {};
};

class initquit {
public:
    virtual ~initquit() {}
    virtual void on_init() {}
    virtual void on_quit() {}
};
#define FB2K_SERVICE_FACTORY(type) static type g_##type

class FB2K_console_formatter {
public:
    template <class T> FB2K_console_formatter& operator<<(const T&) { return *this; }
};
namespace console {
inline void error(const char*) {}
}
