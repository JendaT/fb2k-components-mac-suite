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
#include <exception>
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
inline bool paused = false;                    // as playback_control tells it; the test stops playTime itself
inline double playTime = 0.0;                  // seconds
inline bool rightInverted = false;
inline bool sound = true;                      // off: the stream has no audio for the time yet
inline int openStreams = 0;
inline std::vector<double> backlogs;           // asked for, one per stream
inline std::vector<GUID> openedPreferences;
inline std::vector<std::string> console;
}

class exception_aborted : public std::exception {};

namespace pfc {
class string_base {
public:
    virtual ~string_base() {}
    string_base& operator<<(const char* s) { _s += s; return *this; }
    const char* c_str() const { return _s.c_str(); }
    const char* get_ptr() const { return _s.c_str(); }
    size_t length() const { return _s.size(); }
private:
    std::string _s;
};
class string8 : public string_base {};
}

template <class T> class service_ptr_t {
public:
    service_ptr_t(T* p = nullptr) : _p(p) {}
    bool is_valid() const { return (bool)_p; }
    bool is_empty() const { return !_p; }
    void release() { _p.reset(); }
    void reset(T* p) { _p.reset(p); }
    T* operator->() const { return _p.get(); }
    T& operator*() const { return *_p; }
private:
    std::shared_ptr<T> _p;
};

// Of the store only whole numbers work, since the component keeps no others. The rest is what SdkServices.cpp names.
namespace fb2k {
class string {
public:
    typedef service_ptr_t<string> ptr;
    const char* c_str() const { return ""; }
};
typedef string::ptr stringRef;
class memBlock {
public:
    typedef service_ptr_t<memBlock> ptr;
    static ptr empty() { return {}; }
    static ptr blockWithData(const void*, size_t) { return {}; }
    const uint8_t* data() const { return nullptr; }
    const uint8_t* begin() const { return nullptr; }
    const uint8_t* end() const { return nullptr; }
    size_t size() const { return 0; }
};
typedef memBlock::ptr memBlockRef;
class object {
public:
    bool service_query_t(string::ptr&) const { return false; }
};
typedef service_ptr_t<object> objRef;
class array {
public:
    size_t count() const { return 0; }
    objRef itemAt(size_t) const { return {}; }
};
typedef service_ptr_t<array> arrayRef;

class configStore {
public:
    static service_ptr_t<configStore> get() { static const service_ptr_t<configStore> one(new configStore); return one; }
    static service_ptr_t<configStore> tryGet() { return get(); }
    int64_t getConfigInt(const char* key, int64_t def) {
        const auto it = fake::store.find(key);
        return it == fake::store.end() ? def : it->second;
    }
    void setConfigInt(const char* key, int64_t value) { fake::store[key] = value; }
    void deleteConfigInt(const char* key) { fake::store.erase(key); }
    double getConfigFloat(const char*, double def) { return def; }
    void setConfigFloat(const char*, double) {}
    void deleteConfigFloat(const char*) {}
    stringRef getConfigString(const char*, stringRef def) { return def; }
    void setConfigString(const char*, const char*) {}
    void deleteConfigString(const char*) {}
    memBlockRef getConfigBlob(const char*, memBlockRef def) { return def; }
    void setConfigBlob(const char*, const void*, size_t) {}
    void deleteConfigBlob(const char*) {}
    arrayRef listDomainValues(const char*, bool) { return {}; }
    objRef acquireTransactionScope() { return {}; }
    void commitBlocking() {}
};
}

class titleformat_object {
public:
    typedef service_ptr_t<titleformat_object> ptr;
};
class metadb_handle {
public:
    bool format_title(void*, pfc::string_base&, const titleformat_object::ptr&, void*) { return false; }
};
typedef service_ptr_t<metadb_handle> metadb_handle_ptr;

class audio_chunk {
public:
    std::vector<audio_sample> data;   // stereo
    unsigned get_channel_count() const { return 2; }
    t_size get_sample_count() const { return data.size() / 2; }
    const audio_sample* get_data() const { return data.data(); }
    unsigned get_sample_rate() const { return kSignalRate; }
    bool is_empty() const { return data.empty(); }
};
class audio_chunk_impl : public audio_chunk {};

class visualisation_stream_v2 {
public:
    enum { channel_mode_default = 0 };
    visualisation_stream_v2() { ++fake::openStreams; }
    ~visualisation_stream_v2() { --fake::openStreams; }
    void set_channel_mode(int) {}
    void request_backlog(double seconds) { fake::backlogs.push_back(seconds); }
    bool get_absolute_time(double& time) {
        time = fake::playTime;
        return fake::playing;
    }
    bool get_chunk_absolute(audio_chunk& chunk, double from, double length) {
        if (!fake::sound) return false;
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
    static service_ptr_t<visualisation_manager> tryGet() { return get(); }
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
    bool is_paused() const { return fake::paused; }
};

class ui_control {
public:
    static service_ptr_t<ui_control> get() { return new ui_control; }
    void show_preferences(const GUID& page) { fake::openedPreferences.push_back(page); }
};

struct service_ptr {};
namespace fb2k {
template <class T> service_ptr wrapNSObject(T) { return {}; }
}
class preferences_page {
public:
    preferences_page() { all().push_back(this); }
    virtual ~preferences_page() {}
    static std::vector<preferences_page*>& all() { static std::vector<preferences_page*> v; return v; }
    virtual service_ptr instantiate() = 0;
    virtual const char* get_name() = 0;
    virtual GUID get_guid() = 0;
    virtual GUID get_parent_guid() = 0;
    static constexpr GUID guid_display = {};
};

class initquit {
public:
    initquit() { all().push_back(this); }
    virtual ~initquit() {}
    static std::vector<initquit*>& all() { static std::vector<initquit*> v; return v; }
    virtual void on_init() {}
    virtual void on_quit() {}
};
#define FB2K_SERVICE_FACTORY(type) static type g_##type

class FB2K_console_formatter {
public:
    ~FB2K_console_formatter() { fake::console.push_back(_line.str()); }
    template <class T> FB2K_console_formatter& operator<<(const T& v) { _line << v; return *this; }
private:
    std::ostringstream _line;
};
namespace console {
inline void error(const char* line) { fake::console.push_back(line); }
inline void print(const char* line) { fake::console.push_back(line); }
}
