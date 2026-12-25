#pragma once
#include <SDK/component.h>
#include "common/Base.h"
#include <deque>
#include <map>
// foobar2000 itself, as far as the SDK layer asks it for something, for tests on Windows. Call host() first in each test.
// Include it once in a program.

// The one function of foobar2000's shared.dll that the SDK calls before main; the linker takes this in place of the DLL's.
static HANDLE __stdcall infiniteWait() { static const HANDLE never = CreateEventW(nullptr, TRUE, FALSE, nullptr); return never; }
extern "C" void* const __imp_GetInfiniteWaitEvent = reinterpret_cast<void*>(infiniteWait);

namespace {
struct FakeStore : fb2k::configStore {
    std::map<std::string, std::int64_t> ints;
    std::map<std::string, std::string> strings;
    std::map<std::string, double> floats;
    std::map<std::string, jl::Bytes> blobs;
    int scopes = 0, commits = 0;
    bool broken = false;
    void use() const { if (broken) throw 5; }                      // not a std::exception

    fb2k::objRef acquireTransactionScope() override { use(); ++scopes; return fb2k::string::stringWithString("scope"); }
    void commitBlocking() override { ++commits; }
    template <class M> typename M::mapped_type get(const M& m, const char* name, typename M::mapped_type d) const { use(); const auto i = m.find(name); return i == m.end() ? d : i->second; }
    int64_t getConfigInt(const char* name, int64_t d) override { return get(ints, name, d); }
    void setConfigInt(const char* name, int64_t v) override { use(); ints[name] = v; }
    void deleteConfigInt(const char* name) override { use(); ints.erase(name); }
    fb2k::stringRef getConfigString(const char* name, fb2k::stringRef d) override { use(); const auto i = strings.find(name); return i == strings.end() ? d : fb2k::makeString(i->second.c_str()); }
    void setConfigString(const char* name, const char* v) override { use(); strings[name] = v; }
    void deleteConfigString(const char* name) override { use(); strings.erase(name); }
    fb2k::memBlockRef getConfigBlob(const char* name, fb2k::memBlockRef d) override { use(); const auto i = blobs.find(name); return i == blobs.end() ? d : fb2k::memBlock::blockWithVector(i->second); }
    void setConfigBlob(const char* name, const void* p, size_t n) override { use(); blobs[name].assign(static_cast<const std::uint8_t*>(p), static_cast<const std::uint8_t*>(p) + n); }
    void setConfigBlob(const char* name, fb2k::memBlockRef v) override { setConfigBlob(name, v->data(), v->size()); }
    void deleteConfigBlob(const char* name) override { use(); blobs.erase(name); }
    double getConfigFloat(const char* name, double d) override { return get(floats, name, d); }
    void setConfigFloat(const char* name, double v) override { use(); floats[name] = v; }
    void deleteConfigFloat(const char* name) override { use(); floats.erase(name); }
    void addNotify(const char*, fb2k::configStoreNotify*) override {}
    void removeNotify(const char*, fb2k::configStoreNotify*) override {}
    void callNotify(const char*) override {}
    fb2k::arrayRef listDomainValues(const char* domain, bool withSubdomains) override {
        use();
        const std::string prefix = std::string(domain) + '.';
        const auto found = fb2k::arrayMutable::empty();
        const auto add = [&](const auto& m) { for (const auto& [name, v] : m) if (name.starts_with(prefix) && (withSubdomains || name.find('.', prefix.size()) == std::string::npos)) found->add(fb2k::makeString(name.c_str())); };
        add(ints); add(strings); add(floats); add(blobs);
        return found->makeConst();
    }
};

struct FakeStream : visualisation_stream_v2 {
    inline static bool playing = true;
    inline static double time = 10, begin = 0, end = 20, backlog = 0;   // begin, end: what sound there is
    inline static std::vector<std::pair<double, double>> read;
    inline static bool broken = false;
    static void use() { if (broken) throw 5; }
    bool get_absolute_time(double& t) override { use(); t = time; return playing; }
    bool get_chunk_absolute(audio_chunk& chunk, double from, double length) override {
        use();
        read.emplace_back(from, length);
        if (from < begin || from + length > end) return false;
        const audio_sample samples[4] = {1, 2, 3, 4};
        chunk.set_data(samples, 2, 2, 1000);
        return true;
    }
    bool get_spectrum_absolute(audio_chunk&, double, unsigned) override { return false; }
    void make_fake_chunk_absolute(audio_chunk&, double, double) override {}
    void make_fake_spectrum_absolute(audio_chunk&, double, unsigned) override {}
    void request_backlog(double t) override { backlog = t; }
    void set_channel_mode(t_uint32) override {}
};
struct FakeManager : visualisation_manager {
    void create_stream(service_ptr_t<visualisation_stream>& out, unsigned) override { out = new service_impl_t<FakeStream>(); }
};
struct FakeConsole : console_receiver {
    inline static std::vector<std::string> lines;
    void print(const char* text, t_size length) override { lines.emplace_back(text, strnlen(text, length)); }
};

struct Host final : foobar2000_api {
    service_ptr_t<service_impl_t<FakeStore>> store = new service_impl_t<FakeStore>();
    std::deque<std::pair<GUID, service_ptr>> services{{fb2k::configStore::class_guid, store}, {visualisation_manager::class_guid, new service_impl_t<FakeManager>()}, {console_receiver::class_guid, new service_impl_t<FakeConsole>()}};   // a test adds its own at the end: the SDK keeps pointers to them
    service_class_ref service_enum_find_class(const GUID& id) override { for (const auto& s : services) if (s.first == id) return &s; return nullptr; }
    bool service_enum_create(service_ptr_t<service_base>& out, service_class_ref c, t_size i) override { if (!c || i > 0) return false; out = static_cast<const std::pair<GUID, service_ptr>*>(c)->second; return true; }
    t_size service_enum_get_count(service_class_ref c) override { return c ? 1 : 0; }
    HWND get_main_window() override { return nullptr; }
    bool assert_main_thread() override { return true; }
    bool is_main_thread() override { return true; }
    bool is_shutting_down() override { return false; }
    const char* get_profile_path() override { return ""; }
    bool is_initializing() override { return false; }
    bool is_portable_mode_enabled() override { return false; }
    bool is_quiet_mode_enabled() override { return false; }
};
extern "C" foobar2000_client* _cdecl foobar2000_get_interface(foobar2000_api*, HINSTANCE);
Host& host() {
    static Host h;
    static const bool started = [] { foobar2000_get_interface(&h, nullptr)->services_init(true); return true; }();
    (void)started;
    return h;
}
}
