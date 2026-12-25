#pragma once

//
// The part of the SDK that the panel, its preferences page and its layer in
// core/spectrogram/fb2k use, with settings in memory and an invented playback:
// enough to compile and run them in a test.
//

#include "spectrogram/tests/PlaybackScript.h"
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

using t_size = size_t;

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t  Data4[8];
};

namespace pfc {
class string8 {
public:
    string8& operator<<(const char* s) { _text += s; return *this; }
    const char* c_str() const { return _text.c_str(); }
private:
    std::string _text;
};
}

// Pointers to objects that are never freed.
template <class T> class service_ptr_t {
public:
    service_ptr_t(T* object = nullptr) : _object(object) {}
    bool is_valid() const { return _object != nullptr; }
    void release() { if (_object) _object->released(); _object = nullptr; }
    T* operator->() const { return _object; }
private:
    T* _object;
};
class service_base {
public:
    virtual ~service_base() = default;
    void* object = nullptr;
};
using service_ptr = service_ptr_t<service_base>;

namespace stub {
inline jl::spectrogram::FakePlayback playback;
inline std::string log;                      // what was asked of foobar2000's user interface and console
template <class T> std::vector<T*>& services() { static std::vector<T*> all; return all; }
}

class initquit {
public:
    initquit() { stub::services<initquit>().push_back(this); }
    virtual ~initquit() = default;
    virtual void on_init() {}
    virtual void on_quit() {}
};
#define FB2K_SERVICE_FACTORY(type) [[maybe_unused]] static type g_stub_##type;

class preferences_page {
public:
    static constexpr GUID guid_display = {1, 2, 3, {4, 5, 6, 7, 8, 9, 10, 11}};
    preferences_page() { stub::services<preferences_page>().push_back(this); }
    virtual ~preferences_page() = default;
    virtual service_ptr instantiate() = 0;
    virtual const char* get_name() = 0;
    virtual GUID get_guid() = 0;
    virtual GUID get_parent_guid() = 0;
};

class playback_control {
public:
    static playback_control* get() { static playback_control control; return &control; }
    bool is_playing() { return stub::playback.playing; }
    bool is_paused() { return stub::playback.paused; }
};

class ui_control {
public:
    static service_ptr_t<ui_control> get() { static ui_control control; return &control; }
    void show_preferences(const GUID& page) {
        char text[40];
        snprintf(text, sizeof text, "preferences %08X;", page.Data1);
        stub::log += text;
    }
};

namespace console {
inline void error(const char* text) { stub::log += std::string("error ") + text + ";"; }
}

namespace fb2k {
class configStore {
public:
    static configStore* get() { static configStore store; return &store; }
    int64_t getConfigInt(const char* key, int64_t fallback) {
        const auto found = values.find(key);
        return found == values.end() ? fallback : found->second;
    }
    void setConfigInt(const char* key, int64_t value) { values[key] = value; }
    std::map<std::string, int64_t> values;
};
#ifdef __OBJC__
inline service_ptr wrapNSObject(id object) {
    service_base* wrapped = new service_base;
    wrapped->object = const_cast<void*>(CFBridgingRetain(object));
    return wrapped;
}
#endif
}
