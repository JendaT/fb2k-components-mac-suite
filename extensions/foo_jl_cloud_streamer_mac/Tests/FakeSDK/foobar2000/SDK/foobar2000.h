#pragma once
//
//  foobar2000.h (stand-in)
//  foo_jl_cloud_streamer_mac
//
//  Just enough of the SDK for shared/jl_source_api.h, CloudSourceEngine and
//  CloudConfig.h to compile in the unit tests, which link no SDK. Only the tests find it, with
//  -I Tests/FakeSDK; the component always includes the real header.
//

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <utility>
#include <vector>

#define NOVTABLE

struct GUID {
    uint32_t Data1;
    uint16_t Data2;
    uint16_t Data3;
    uint8_t Data4[8];
};

namespace pfc {

class string_base {
public:
    virtual ~string_base() = default;
    virtual void set_string(const char* text) = 0;
    virtual const char* get_ptr() const = 0;
};

class string8 : public string_base {
public:
    void set_string(const char* text) override { m_text = text ? text : ""; }
    const char* get_ptr() const override { return m_text.c_str(); }
    const char* c_str() const { return m_text.c_str(); }
    string8& operator<<(const char* text) { m_text += text; return *this; }

private:
    std::string m_text;
};

} // namespace pfc

namespace console {
inline std::vector<std::string> lines;
inline void info(const char* text) { lines.push_back(text); }
inline void error(const char* text) { lines.push_back(text); }
} // namespace console

// Counts its references itself; in the SDK fb2k::service_new adds that.
class service_base {
public:
    int service_add_ref() noexcept { return ++m_references; }
    int service_release() noexcept {
        int left = --m_references;
        if (left == 0) delete this;
        return left;
    }

protected:
    service_base() = default;
    virtual ~service_base() = default;

private:
    service_base(const service_base&) = delete;
    service_base& operator=(const service_base&) = delete;

    std::atomic<int> m_references{0};
};

template <typename T>
class service_ptr_t {
public:
    service_ptr_t() = default;
    service_ptr_t(T* object) : m_object(object) { if (m_object) m_object->service_add_ref(); }
    service_ptr_t(const service_ptr_t& other) : service_ptr_t(other.get_ptr()) {}
    template <typename U>
    service_ptr_t(const service_ptr_t<U>& other) : service_ptr_t(other.get_ptr()) {}
    service_ptr_t(service_ptr_t&& other) noexcept : m_object(std::exchange(other.m_object, nullptr)) {}
    ~service_ptr_t() { release(); }

    service_ptr_t& operator=(service_ptr_t other) noexcept {
        std::swap(m_object, other.m_object);
        return *this;
    }

    void release() noexcept {
        if (T* object = std::exchange(m_object, nullptr)) object->service_release();
    }
    T* get_ptr() const noexcept { return m_object; }
    T* operator->() const noexcept { return m_object; }
    bool is_valid() const noexcept { return m_object != nullptr; }
    bool is_empty() const noexcept { return m_object == nullptr; }

private:
    T* m_object = nullptr;
};

namespace fb2k {

template <typename T, typename... Args>
service_ptr_t<T> service_new(Args&&... args) {
    return service_ptr_t<T>(new T(std::forward<Args>(args)...));
}

class string : public service_base {
public:
    explicit string(std::string text) : m_text(std::move(text)) {}
    const char* c_str() const { return m_text.c_str(); }

private:
    std::string m_text;
};
typedef service_ptr_t<string> stringRef;

// Keeps the values in memory. Bools are integers, as in the SDK.
class configStore : public service_base {
public:
    static service_ptr_t<configStore> get() {
        static service_ptr_t<configStore> store(new configStore);
        return store;
    }
    int64_t getConfigInt(const char* key, int64_t fallback) { return ints.count(key) ? ints[key] : fallback; }
    void setConfigInt(const char* key, int64_t value) { ints[key] = value; }
    bool getConfigBool(const char* key, bool fallback) { return getConfigInt(key, fallback) != 0; }
    void setConfigBool(const char* key, bool value) { setConfigInt(key, value); }
    stringRef getConfigString(const char* key, const char* fallback) {
        return stringRef(new string(strings.count(key) ? strings[key] : fallback));
    }
    void setConfigString(const char* key, const char* value) { strings[key] = value; }

    std::map<std::string, int64_t> ints;
    std::map<std::string, std::string> strings;
};

} // namespace fb2k

#define FB2K_MAKE_SERVICE_INTERFACE(THISCLASS, PARENTCLASS)                      \
public:                                                                          \
    static const GUID class_guid;                                                \
    typedef service_ptr_t<THISCLASS> ptr;                                        \
                                                                                 \
protected:                                                                       \
    THISCLASS() {}                                                               \
    ~THISCLASS() {}

#define FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(THISCLASS)                        \
    FB2K_MAKE_SERVICE_INTERFACE(THISCLASS, service_base)

// The SDK's is an interface; here it only carries a location.
class metadb_handle : public service_base {
public:
    metadb_handle(const char* path, uint32_t subsong) : m_path(path), m_subsong(subsong) {}
    const char* get_path() const { return m_path.c_str(); }
    uint32_t get_subsong_index() const { return m_subsong; }

private:
    std::string m_path;
    uint32_t m_subsong;
};

typedef service_ptr_t<metadb_handle> metadb_handle_ptr;

class metadb_handle_list {
public:
    size_t add_item(const metadb_handle_ptr& item) {
        m_items.push_back(item);
        return m_items.size() - 1;
    }
    size_t get_count() const { return m_items.size(); }
    const metadb_handle_ptr& operator[](size_t index) const { return m_items[index]; }

private:
    std::vector<metadb_handle_ptr> m_items;
};

typedef const metadb_handle_list& metadb_handle_list_cref;
