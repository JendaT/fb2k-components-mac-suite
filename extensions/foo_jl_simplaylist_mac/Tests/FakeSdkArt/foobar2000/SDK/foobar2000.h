//
//  foobar2000.h
//  foo_simplaylist_mac
//
//  The few SDK names that the album art code and the headers it includes use, for Tests/AlbumArtCacheTests.mm: that test
//  puts this folder first on the include path, so src/fb2k_sdk.h finds this file. The host's answers are the test's: it
//  defines the functions of fake_art. Workers call them, up to nine at once.
//

#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <exception>
#include <memory>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

using t_size = size_t;

struct GUID {
    uint32_t Data1;
    uint16_t Data2, Data3;
    uint8_t Data4[8];
};
inline bool operator==(const GUID &a, const GUID &b) { return std::memcmp(&a, &b, sizeof(GUID)) == 0; }

namespace foobar2000_io {
struct exception_aborted : std::exception {};
struct exception_io : std::exception {};
struct exception_io_no_handler_for_path : exception_io {};

class abort_callback {
public:
    virtual ~abort_callback() = default;
    virtual bool is_aborting() const = 0;
    void check() const {
        if (is_aborting()) throw exception_aborted();
    }
};
class abort_callback_impl : public abort_callback {
public:
    void abort() { m_aborting = true; }
    bool is_aborting() const override { return m_aborting; }

private:
    std::atomic<bool> m_aborting{false};
};
}  // namespace foobar2000_io
using foobar2000_io::abort_callback;
using foobar2000_io::abort_callback_impl;

struct exception_album_art_not_found : foobar2000_io::exception_io {};
struct exception_album_art_unsupported_entry : foobar2000_io::exception_io {};
struct exception_album_art_unsupported_format : foobar2000_io::exception_io {};

namespace fake_art {
// What the host's art manager says of a track. Throwing is an answer too.
struct Art {
    std::vector<uint8_t> bytes;
    std::vector<std::string> paths;  // where it came from; none for embedded art
    bool pathsFail = false;
};
Art art(const std::string &track, abort_callback &abort);
bool exists(const std::string &track, abort_callback &abort);
void console(const std::string &line);
int64_t configInt(const std::string &key, int64_t value);

struct Track {
    std::string path;
    uint32_t subsong = 0;
    std::string album, artist;
};
}  // namespace fake_art

template <class T>
struct FakeServicePtr : std::shared_ptr<T> {
    using std::shared_ptr<T>::shared_ptr;
    FakeServicePtr(std::shared_ptr<T> p) : std::shared_ptr<T>(std::move(p)) {}
    bool is_valid() const { return this->get() != nullptr; }
    T *get_ptr() const { return this->get(); }
    template <class U>
    bool operator&=(const U &) {
        return false;
    }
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
template <class T>
class list_t {
public:
    void add_item(const T &item) { m_items.push_back(item); }
    size_t get_count() const { return m_items.size(); }
    const T &operator[](size_t i) const { return m_items[i]; }

private:
    std::vector<T> m_items;
};
inline constexpr GUID guid_null = {};
inline GUID GUID_from_text(const char *) { return {}; }
inline string8 print_guid(const GUID &) { return {}; }
}  // namespace pfc

struct file_info {
    const fake_art::Track &track;
    const char *meta_get(const char *name, size_t) const {
        const std::string &value = std::strcmp(name, "ALBUM") == 0 ? track.album : track.artist;
        return value.empty() ? nullptr : value.c_str();
    }
};
struct metadb_info_container {
    using ptr = FakeServicePtr<metadb_info_container>;
    fake_art::Track track;
    file_info fields{track};
    explicit metadb_info_container(const fake_art::Track &t) : track(t) {}
    const file_info &info() const { return fields; }
};
struct metadb_handle {
    fake_art::Track track;
    const char *get_path() const { return track.path.c_str(); }
    uint32_t get_subsong_index() const { return track.subsong; }
    bool get_info_ref(metadb_info_container::ptr &out) const {
        out = std::make_shared<metadb_info_container>(track);
        return true;
    }
};
using metadb_handle_ptr = FakeServicePtr<metadb_handle>;
using metadb_handle_list = pfc::list_t<metadb_handle_ptr>;
using metadb_handle_list_cref = const metadb_handle_list &;

struct FB2K_console_formatter {
    std::ostringstream text;
    ~FB2K_console_formatter() { fake_art::console(text.str()); }
    template <class T>
    FB2K_console_formatter &operator<<(const T &value) {
        text << value;
        return *this;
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
struct configStore {
    static FakeServicePtr<configStore> get() { return std::make_shared<configStore>(); }
    int64_t getConfigInt(const char *key, int64_t value) { return fake_art::configInt(key, value); }
    void setConfigInt(const char *, int64_t) {}
    stringRef getConfigString(const char *, const char *) { return {}; }
    void setConfigString(const char *, const char *) {}
    void deleteConfigString(const char *) {}
    arrayRef listDomainValues(const char *, bool) { return {}; }
};
}  // namespace fb2k

namespace foobar2000_io {
struct filesystem {
    static bool g_exists(const char *path, abort_callback &abort) { return fake_art::exists(path, abort); }
};
}  // namespace foobar2000_io

namespace album_art_ids {
inline constexpr GUID cover_front = {1, 2, 3, {}};
}
struct album_art_data {
    using ptr = FakeServicePtr<album_art_data>;
    std::vector<uint8_t> bytes;
    const void *data() const { return bytes.data(); }
    size_t size() const { return bytes.size(); }
};
struct album_art_path_list {
    using ptr = FakeServicePtr<album_art_path_list>;
    std::vector<std::string> paths;
    size_t get_count() const { return paths.size(); }
    const char *get_path(size_t i) const { return paths[i].c_str(); }
};
struct album_art_extractor_instance_v2 {
    using ptr = FakeServicePtr<album_art_extractor_instance_v2>;
    fake_art::Art art;
    album_art_path_list::ptr query_paths(const GUID &, abort_callback &) {
        if (art.pathsFail) throw foobar2000_io::exception_io();
        auto list = std::make_shared<album_art_path_list>();
        list->paths = art.paths;
        return list;
    }
    album_art_data::ptr query(const GUID &, abort_callback &) {
        auto data = std::make_shared<album_art_data>();
        data->bytes = art.bytes;
        return data;
    }
};
struct album_art_manager_v2 {
    using ptr = FakeServicePtr<album_art_manager_v2>;
    static ptr get() { return std::make_shared<album_art_manager_v2>(); }
    album_art_extractor_instance_v2::ptr open(const metadb_handle_list &tracks, const pfc::list_t<GUID> &, abort_callback &abort) {
        auto instance = std::make_shared<album_art_extractor_instance_v2>();
        instance->art = fake_art::art(tracks[0]->track.path, abort);
        return instance;
    }
};

// Named by core/fb2k/SdkServices.h, and used by nothing here.
template <class T>
using service_ptr_t = FakeServicePtr<T>;
struct titleformat_object {
    using ptr = FakeServicePtr<titleformat_object>;
};
struct visualisation_stream_v2 {};
struct audio_chunk {};
