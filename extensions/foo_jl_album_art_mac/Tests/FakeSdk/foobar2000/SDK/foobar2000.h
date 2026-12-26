//
//  foobar2000.h
//  foo_jl_album_art_mac
//
//  Stands in for the SDK in AlbumArtControllerTests: only what a panel uses.
//  A track counts who holds it, and its tags are what the test sets.
//

#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <exception>
#include <string>
#include <vector>

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};
typedef size_t t_size;

namespace pfc {
class string_base {
public:
    virtual ~string_base() {}
    string_base& operator=(const char* s) { _s = s; return *this; }
    const char* c_str() const { return _s.c_str(); }
    const char* get_ptr() const { return _s.c_str(); }
    size_t length() const { return _s.size(); }
private:
    std::string _s;
};
class string8 : public string_base {
public:
    using string_base::operator=;
};
}

class service_base {
public:
    virtual ~service_base() {}
    void service_add_ref() { ++_holders; }
    void service_release() { if (--_holders == 0) delete this; }
    int holders() const { return _holders; }
private:
    std::atomic<int> _holders{0};
};

template <class T> class service_ptr_t {
public:
    service_ptr_t() {}
    service_ptr_t(T* p) : _p(p) { if (_p) _p->service_add_ref(); }
    service_ptr_t(const service_ptr_t& o) : service_ptr_t(o._p) {}
    service_ptr_t(service_ptr_t&& o) noexcept : _p(o._p) { o._p = nullptr; }
    service_ptr_t& operator=(service_ptr_t o) noexcept { std::swap(_p, o._p); return *this; }
    ~service_ptr_t() { release(); }
    bool is_valid() const { return _p != nullptr; }
    void release() { if (T* p = _p) { _p = nullptr; p->service_release(); } }
    T* get_ptr() const { return _p; }
    T* operator->() const { return _p; }
    bool operator==(const service_ptr_t& o) const { return _p == o._p; }
    bool operator!=(const service_ptr_t& o) const { return _p != o._p; }
private:
    T* _p = nullptr;
};

class metadb_handle : public service_base {
public:
    std::string title, artist, album, path, native;                // native: for g_get_native_path, or empty
};
typedef service_ptr_t<metadb_handle> metadb_handle_ptr;

class metadb_handle_list {
public:
    void add_item(const metadb_handle_ptr& t) { _items.push_back(t); }
    t_size get_count() const { return _items.size(); }
    const metadb_handle_ptr& operator[](t_size i) const { return _items[i]; }
private:
    std::vector<metadb_handle_ptr> _items;
};
typedef const metadb_handle_list& metadb_handle_list_cref;

namespace metadb_handle_list_helper {
inline t_size bsearch_by_pointer(metadb_handle_list_cref list, const metadb_handle_ptr& track) {
    for (t_size i = 0; i < list.get_count(); ++i) if (list[i] == track) return i;
    return SIZE_MAX;
}
}

class titleformat_object : public service_base {
public:
    typedef service_ptr_t<titleformat_object> ptr;
    std::string script;
};
class titleformat_compiler : public service_base {
public:
    static service_ptr_t<titleformat_compiler> get() { return new titleformat_compiler; }
    void compile_safe(titleformat_object::ptr& out, const char* script) {
        out = new titleformat_object;
        out->script = script;
    }
};

class play_control : public service_base {
public:
    enum t_stop_reason { stop_reason_user = 0, stop_reason_eof, stop_reason_starting_another, stop_reason_shutting_down };
    enum t_display_level { display_level_none, display_level_basic, display_level_titles, display_level_all };
};
class playback_control : public play_control {
public:
    static service_ptr_t<playback_control> get() { return new playback_control; }
    bool playback_format_title_ex(metadb_handle_ptr track, void*, pfc::string_base& out, const titleformat_object::ptr& script, void*, t_display_level level) {
        const std::string& s = script->script;
        out = level != display_level_all ? "?" : s == "%title%" ? track->title.c_str() : s == "[%artist%]" ? track->artist.c_str() : s == "[%album%]" ? track->album.c_str() : "?";
        return true;
    }
};

class abort_callback {
public:
    bool is_aborting() const { return _aborting; }
protected:
    std::atomic<bool> _aborting{false};
};
class abort_callback_impl : public abort_callback {
public:
    void abort() { _aborting = true; }
};

// For the headers of core/fb2k alone
class audio_chunk {};
class album_art_extractor_instance_v2 : public service_base {
public:
    typedef service_ptr_t<album_art_extractor_instance_v2> ptr;
};
class visualisation_stream_v2 : public service_base {};
