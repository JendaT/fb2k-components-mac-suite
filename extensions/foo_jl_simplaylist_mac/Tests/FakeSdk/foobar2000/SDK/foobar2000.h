//
//  foobar2000.h
//  foo_simplaylist_mac
//
//  The few SDK names that UI/JLSearchController.mm and the headers it includes use, for
//  Tests/JLSearchControllerOrderTests.mm: that test puts this folder first on the include path, so src/fb2k_sdk.h finds
//  this file. Only what the element calls does anything: the playlist manager's writes go to fakeSdkCall. The rest
//  compiles and is never reached.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

// The test's record of the host's calls.
void fakeSdkCall(const std::string &call);
size_t fakeBrowserItemCount();
size_t fakeBrowserFocusItem();
void fakeSetBrowserFocusItem(size_t item);

using t_size = size_t;

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};
inline bool operator==(const GUID &a, const GUID &b) { return std::memcmp(&a, &b, sizeof(GUID)) == 0; }

class bit_array {
public:
    virtual ~bit_array() = default;
    virtual bool get(size_t n) const = 0;
};

namespace pfc {
class string_base {
public:
    const char *get_ptr() const { return m_text.c_str(); }
    const char *c_str() const { return m_text.c_str(); }

protected:
    std::string m_text;
};
class string8 : public string_base {
public:
    string8() = default;
    string8(const char *text) { m_text = text; }
};
class bit_array_true : public bit_array {
public:
    bool get(size_t) const override { return true; }
};
class bit_array_one : public bit_array {
public:
    explicit bit_array_one(size_t at) : m_at(at) {}
    bool get(size_t n) const override { return n == m_at; }

private:
    size_t m_at;
};
inline constexpr GUID guid_null = {};
inline GUID GUID_from_text(const char *) { return {}; }
inline string8 print_guid(const GUID &) { return {}; }
}  // namespace pfc

struct metadb_handle_ptr {};
using metadb_handle_list = std::vector<metadb_handle_ptr>;
using metadb_handle_list_cref = const metadb_handle_list &;

struct FB2K_console_formatter {
    template <class T>
    FB2K_console_formatter &operator<<(const T &) {
        return *this;
    }
};

template <class T>
struct FakeServicePtr {
    T *object = nullptr;
    bool is_valid() const { return object != nullptr; }
    T *get_ptr() const { return object; }
    T *operator->() const { return object; }
    template <class U>
    bool operator&=(const U &) {
        return false;
    }
};

namespace fb2k {
struct string {
    const char *c_str() const { return ""; }
};
using stringRef = FakeServicePtr<string>;
struct array {
    size_t count() const { return 0; }
    stringRef itemAt(size_t) const { return {}; }
};
using arrayRef = FakeServicePtr<array>;
// No store: every read answers its default.
struct configStore {
    static FakeServicePtr<configStore> get() { return {}; }
    int64_t getConfigInt(const char *, int64_t value) { return value; }
    void setConfigInt(const char *, int64_t) {}
    stringRef getConfigString(const char *, const char *) { return {}; }
    void setConfigString(const char *, const char *) {}
    void deleteConfigString(const char *) {}
    arrayRef listDomainValues(const char *, bool) { return {}; }
};
}  // namespace fb2k

namespace foobar2000_io {
struct filesystem {
    using ptr = FakeServicePtr<filesystem>;
    static void g_get_display_path(const char *, pfc::string_base &, ptr &) {}
    static bool g_get_native_path(const char *, pfc::string_base &) { return false; }
};
inline bool extract_native_path(const char *, pfc::string_base &) { return false; }
}  // namespace foobar2000_io
using foobar2000_io::filesystem;

struct playlist_manager {
    static playlist_manager *get() {
        static playlist_manager manager;
        return &manager;
    }
    size_t playlist_get_item_count(size_t) { return fakeBrowserItemCount(); }
    size_t playlist_get_focus_item(size_t) { return fakeBrowserFocusItem(); }
    void playlist_set_focus_item(size_t, size_t item) {
        fakeSetBrowserFocusItem(item);
        fakeSdkCall("host focus item " + std::to_string(item));
    }
    void playlist_set_selection(size_t, const bit_array &affected, const bit_array &state) {
        std::string selected;
        for (size_t i = 0; i < fakeBrowserItemCount(); i++) {
            if (affected.get(i) && state.get(i)) selected += (selected.empty() ? "" : ",") + std::to_string(i);
        }
        fakeSdkCall("host selection " + selected);
    }
};
