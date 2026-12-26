#pragma once
// What the files under test need of foobar2000's SDK: core/intake/fb2k/IntakeSession.cpp and src/Integration/IntakeActions.mm.

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

using t_size = std::size_t;
using t_uint32 = std::uint32_t;
#define NOVTABLE

struct GUID {
    std::uint32_t Data1;
    std::uint16_t Data2, Data3;
    std::uint8_t Data4[8];
};

namespace pfc {
class string_base {
public:
    void set_string(const char *text, t_size length = SIZE_MAX) { text_.assign(text, strnlen(text, length)); }
    const char *get_ptr() const { return text_.c_str(); }
    const char *c_str() const { return text_.c_str(); }

private:
    std::string text_;
};
class string8 : public string_base {};

template <typename T>
class list_t {
public:
    t_size get_count() const { return all_.size(); }
    const T &operator[](t_size i) const { return all_.at(i); }
    void add_item(const T &item) { all_.push_back(item); }
    void remove_all() { all_.clear(); }

private:
    std::vector<T> all_;
};
} // namespace pfc

struct service_base {
    virtual ~service_base() = default;
};
#define FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(type) \
public:                                              \
    static const GUID class_guid

struct metadb_handle {
    std::string path;
    const char *get_path() const { return path.c_str(); }
};
struct metadb_handle_ptr {
    std::shared_ptr<metadb_handle> handle;
    bool is_valid() const { return handle != nullptr; }
    metadb_handle *operator->() const { return handle.get(); }
};
using metadb_handle_list = pfc::list_t<metadb_handle_ptr>;
using metadb_handle_list_cref = const metadb_handle_list &;

struct initquit {
    virtual ~initquit() = default;
    virtual void on_init() = 0;
    virtual void on_quit() = 0;
};

// The one the component registers.
inline initquit *g_initquit = nullptr;
template <typename T>
struct FakeFactory {
    T one;
    FakeFactory() { g_initquit = &one; }
};
#define FB2K_SERVICE_FACTORY(type) static FakeFactory<type> g_factory_##type

// Defined by the test, all below.
namespace console {
void info(const char *message);
void error(const char *message);
} // namespace console

namespace core_api {
void *get_main_window();
}

struct playlist_manager {
    static playlist_manager *get();
    t_size get_playlist_count();
    t_size get_active_playlist();
};
