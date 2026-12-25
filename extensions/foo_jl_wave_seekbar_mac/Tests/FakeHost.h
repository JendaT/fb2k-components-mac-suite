//
//  FakeHost.h
//  foo_wave_seekbar_mac
//
//  As much of foobar2000 as the view and the cache ask for: the settings
//  store, the console, a profile folder and invented tracks. For tests built with the SDK
//  (TEST_SDK in the test file); one file per program includes it.
//

#pragma once

#include <foobar2000/SDK/foobar2000.h>
#include <foobar2000/SDK/component.h>

#include <map>
#include <string>
#include <utility>
#include <vector>

namespace fakehost {

class Store : public fb2k::configStore {
public:
    std::map<std::string, int64_t> values;
    std::vector<std::pair<std::string, int64_t>> reads;     // each key's first read, with the default asked for

    int64_t getConfigInt(const char *name, int64_t def) override {
        bool known = false;
        for (const auto &r : reads) known = known || r.first == name;
        if (!known) reads.emplace_back(name, def);
        const auto it = values.find(name);
        return it == values.end() ? def : it->second;
    }
    void setConfigInt(const char *name, int64_t val) override { values[name] = val; }
    void deleteConfigInt(const char *name) override { values.erase(name); }

    fb2k::objRef acquireTransactionScope() override { return nullptr; }
    void commitBlocking() override {}
    fb2k::stringRef getConfigString(const char *, fb2k::stringRef def) override { return def; }
    void setConfigString(const char *, const char *) override { pfc::crash(); }
    void deleteConfigString(const char *) override { pfc::crash(); }
    fb2k::memBlockRef getConfigBlob(const char *, fb2k::memBlockRef def) override { return def; }
    void setConfigBlob(const char *, const void *, size_t) override { pfc::crash(); }
    void setConfigBlob(const char *, fb2k::memBlockRef) override { pfc::crash(); }
    void deleteConfigBlob(const char *) override { pfc::crash(); }
    double getConfigFloat(const char *, double def) override { return def; }
    void setConfigFloat(const char *, double) override { pfc::crash(); }
    void deleteConfigFloat(const char *) override { pfc::crash(); }
    void addNotify(const char *, fb2k::configStoreNotify *) override {}
    void removeNotify(const char *, fb2k::configStoreNotify *) override {}
    fb2k::arrayRef listDomainValues(const char *, bool) override { return nullptr; }
    void callNotify(const char *) override {}
};

class Console : public console_receiver {
public:
    std::vector<std::string> lines;
    void print(const char *text, t_size length) override { lines.emplace_back(text, strnlen(text, length)); }
};

inline service_impl_single_t<Store> store;
inline service_impl_single_t<Console> consoleLines;
inline std::string profile = "file:///nowhere";
// What a test adds: services by the class they are asked for
inline std::vector<std::pair<GUID, service_base *>> services;

class Track : public metadb_handle {
public:
    Track(const char *path, t_uint32 subsong, t_filesize size, t_filetimestamp stamp) : _location(path, subsong) {
        _stats.m_size = size;
        _stats.m_timestamp = stamp;
    }
    const playable_location &get_location() const override { return _location; }
    t_filestats get_filestats() const override { return _stats; }

    bool format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void metadb_lock() override {}
    void metadb_unlock() override {}
    bool is_info_loaded() const override { return false; }
    bool get_info(file_info &) const override { return false; }
    bool get_info_locked(const file_info *&) const override { return false; }
    bool is_info_loaded_async() const override { return false; }
    bool get_info_async(file_info &) const override { return false; }
    bool get_info_async_locked(const file_info *&) const override { return false; }
    void format_title_from_external_info(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool format_title_nonlocking(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override { return false; }
    void format_title_from_external_info_nonlocking(const file_info &, titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *) override {}
    bool get_browse_info(file_info &, t_filetimestamp &) const override { return false; }
    bool get_browse_info_locked(const file_info *&, t_filetimestamp &) const override { return false; }
    bool get_info_ref(metadb_info_container::ptr &) const override { return false; }
    bool get_async_info_ref(metadb_info_container::ptr &) const override { return false; }
    void get_browse_info_ref(metadb_info_container::ptr &, metadb_info_container::ptr &) const override {}
    metadb_info_container::ptr get_info_ref() const override { return nullptr; }
    metadb_info_container::ptr get_async_info_ref() const override { return nullptr; }

private:
    playable_location_impl _location;
    t_filestats _stats;
};

inline metadb_handle_ptr track(const char *path, t_uint32 subsong, t_filesize size, t_filetimestamp stamp) {
    return new service_impl_t<Track>(path, subsong, size, stamp);
}

class Api : public foobar2000_api {
public:
    service_class_ref service_enum_find_class(const GUID &guid) override {
        if (guid == fb2k::configStore::class_guid) return &store;
        if (guid == console_receiver::class_guid) return &consoleLines;
        for (const auto &[known, service] : services) {
            if (known == guid) return service;
        }
        return nullptr;
    }
    bool service_enum_create(service_ptr_t<service_base> &out, service_class_ref which, t_size) override {
        if (which == &store) out = &store;
        else if (which == &consoleLines) out = &consoleLines;
        else {
            for (const auto &[known, service] : services) {
                if (which == service) out = service;
            }
        }
        return out.is_valid();
    }
    t_size service_enum_get_count(service_class_ref which) override { return which ? 1 : 0; }
    fb2k::hwnd_t get_main_window() override { return nullptr; }
    bool assert_main_thread() override { return true; }
    bool is_main_thread() override { return true; }
    bool is_shutting_down() override { return false; }
    const char *get_profile_path() override { return profile.c_str(); }
    bool is_initializing() override { return false; }
    bool is_portable_mode_enabled() override { return false; }
    bool is_quiet_mode_enabled() override { return false; }
};

}  // namespace fakehost

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *api, void *reserved);

namespace fakehost {

inline void start() {
    static Api api;
    foobar2000_get_interface(&api, nullptr)->services_init(true);
}

}  // namespace fakehost
