#include "fb2k/SdkServices.h"
#include <SDK/component.h>
#include "common/tests/SettingsChecks.h"
#include <map>
#include <stdexcept>
// foobar2000 itself, as far as the code under test asks it for something.
using namespace jl;

// The one function of foobar2000's shared.dll that the SDK calls before main; the linker takes this in place of the DLL's.
static HANDLE __stdcall infiniteWait() { static const HANDLE never = CreateEventW(nullptr, TRUE, FALSE, nullptr); return never; }
extern "C" void* const __imp_GetInfiniteWaitEvent = reinterpret_cast<void*>(infiniteWait);

namespace {
struct FakeStore : fb2k::configStore {
    std::map<std::string, std::int64_t> ints;
    std::map<std::string, std::string> strings;
    std::map<std::string, double> floats;
    std::map<std::string, Bytes> blobs;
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
    bool get_absolute_time(double& t) override { t = time; return playing; }
    bool get_chunk_absolute(audio_chunk& chunk, double from, double length) override {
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
    std::vector<std::pair<GUID, service_ptr>> services{{fb2k::configStore::class_guid, store}, {visualisation_manager::class_guid, new service_impl_t<FakeManager>()}, {console_receiver::class_guid, new service_impl_t<FakeConsole>()}};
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
bool isAbout(double a, double b) { return std::abs(a - b) < 1e-9; }
}

TEST(settings) {
    FakeStore& store = *host().store;
    const auto s = fb2kx::makeSettingsStore();
    checkSettingsStore(*s);
    CHECK_EQ(store.scopes, 1);
    CHECK_EQ(store.commits, 1);
    // One key in two tables.
    s->setInt("jl.a", 1);
    s->setString("jl.a", "x");
    CHECK(s->keys("jl.") == std::vector<std::string>{"jl.a"});
    s->erase("jl.a");
    CHECK(store.ints.empty() && store.strings.empty());
    for (const std::int64_t v : {0, 1}) { s->setInt("jl.n", v); CHECK_EQ(s->presence("jl.n"), SettingsStore::Presence::Present); }
    s->erase("jl.n");
    for (const double v : {0.0, 1.0}) { s->setFloat("jl.f", v); CHECK_EQ(s->presence("jl.f"), SettingsStore::Presence::Present); }
    s->erase("jl.f");
    for (const char* v : {"", "a", "b"}) { s->setBlob("jl.b", bytesOf(v)); CHECK_EQ(s->presence("jl.b"), SettingsStore::Presence::Present); }
    s->erase("jl.b");
}

TEST(aStoreThatFails) {
    FakeStore& store = *host().store;
    const auto s = fb2kx::makeSettingsStore();
    s->setInt("jl.a", 3);
    store.broken = true;
    CHECK_EQ(s->getInt("jl.a", 7), 7);
    CHECK_EQ(s->getString("jl.a", "x"), "x");
    CHECK(s->getBlob("jl.a").empty());
    CHECK_EQ(s->presence("jl.a"), SettingsStore::Presence::Unreadable);
    CHECK(s->keys("jl.").empty());
    s->setInt("jl.a", 4);
    bool ran = false;
    s->transaction([&] { ran = true; });
    CHECK(ran);
    store.broken = false;
    CHECK_EQ(s->getInt("jl.a", 7), 3);
    s->erase("jl.a");
}

TEST(theConsole) {
    host();
    FakeConsole::lines.clear();
    fb2kx::makeConsoleLog("[Test]")->line("a line");
    CHECK(FakeConsole::lines == std::vector<std::string>{"[Test] a line"});
}

TEST(nothingGetsPastTheGuard) {
    host();
    auto& lines = FakeConsole::lines;
    lines.clear();
    CHECK(fb2kx::guarded("here", [] {}));
    CHECK(!fb2kx::guarded("here", [] { throw exception_aborted(); }));
    CHECK(lines.empty());
    CHECK(!fb2kx::guarded("here", [] { throw std::runtime_error("bad"); }));
    CHECK(!fb2kx::guarded("there", [] { throw exception_io_not_found(); }));
    CHECK(!fb2kx::guarded("here", [] { throw 5; }));
    CHECK_EQ(lines.size(), 3u);
    if (lines.size() == 3) CHECK(lines[0] == "here: bad" && lines[1].starts_with("there: ") && lines[2] == "here: unknown exception");
    lines.clear();
    fb2kx::setForeignCatch([](void (*body)(void*), void* context, std::string& what) { body(context); what = "foreign"; return false; });
    int runs = 0;
    CHECK(!fb2kx::guarded("here", [&] { ++runs; }));
    CHECK(!fb2kx::guarded("here", [] { throw std::runtime_error("bad"); }));
    fb2kx::setForeignCatch(nullptr);
    CHECK_EQ(runs, 1);
    CHECK((lines == std::vector<std::string>{"here: foreign", "here: bad"}));
}

TEST(guids) {
    constexpr GUID g = {0x01234567, 0x89AB, 0xCDEF, {0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10}};
    CHECK_EQ(fb2kx::fromGuid(g).text(true), "01234567-89AB-CDEF-FEDC-BA9876543210");
    CHECK_EQ(fb2kx::view(pfc::print_guid(g)), fb2kx::fromGuid(g).text(true));
    CHECK(fb2kx::toGuid(fb2kx::fromGuid(g)) == g);
}

TEST(soundSinceTheLastTime) {
    host();
    using Pulled = fb2kx::VisStreamPull::Pulled;
    auto& read = FakeStream::read;
    read.clear();
    fb2kx::VisStreamPull p({.firstWindow = 0.02, .maxWindow = 0.05, .backlog = 0.25});
    audio_chunk_impl chunk;
    CHECK(!p.hasStream());
    CHECK_EQ(p.next(chunk), Pulled::Audio);
    CHECK_EQ(FakeStream::backlog, 0.25);
    CHECK(read.size() == 1 && isAbout(read[0].first, 9.98) && isAbout(read[0].second, 0.02));
    CHECK((fb2kx::stereo(chunk) == std::vector<float>{1, 2, 3, 4}));
    CHECK_EQ(p.next(chunk), Pulled::NothingNew);
    FakeStream::time = 10.03;
    CHECK_EQ(p.next(chunk), Pulled::Audio);
    CHECK(read.size() == 2 && isAbout(read[1].first, 10) && isAbout(read[1].second, 0.03));
    FakeStream::time = 12;                                         // the panel stood still
    p.next(chunk);
    CHECK(read.size() == 3 && isAbout(read[2].first, 11.95) && isAbout(read[2].second, 0.05));
    FakeStream::time = 5;                                          // a seek back, and nothing behind it
    FakeStream::begin = 5;
    CHECK_EQ(p.next(chunk), Pulled::Audio);
    CHECK(read.size() == 5 && isAbout(read[3].first, 4.98) && isAbout(read[4].first, 5) && isAbout(read[4].second, 0.02));
    FakeStream::end = 5;
    FakeStream::time = 5.01;
    CHECK_EQ(p.next(chunk), Pulled::NoAudio);
    FakeStream::playing = false;
    CHECK_EQ(p.next(chunk), Pulled::NotPlaying);
    CHECK(!p.now());
    FakeStream::playing = true;
    FakeStream::begin = 0;
    FakeStream::end = 20;
    FakeStream::time = 0.01;                                       // not before the start
    read.clear();
    p.next(chunk);
    CHECK(read.size() == 1 && read[0].first == 0 && isAbout(read[0].second, 0.01));

    p.wantBacklog(0.1);
    CHECK_EQ(FakeStream::backlog, 0.25);
    p.wantBacklog(2);
    CHECK_EQ(FakeStream::backlog, 2.0);
    p.hide();
    CHECK(!p.hasStream());
    FakeStream::backlog = 0;
    CHECK(p.now().value_or(-1) == 0.01);
    CHECK(FakeStream::backlog == 2 && p.streams() == 2);
    read.clear();
    CHECK(p.read(chunk, -1, 1.5));
    CHECK(read.size() == 1 && read[0].first == 0 && isAbout(read[0].second, 0.5));
    CHECK(!p.read(chunk, -1, 0.5));
    fb2kx::VisStreamPull keeps({.releaseWhenHidden = false});
    keeps.now();
    keeps.hide();
    CHECK(keeps.hasStream());
}

TEST(monoAndSurround) {
    host();
    audio_chunk_impl chunk;
    const audio_sample samples[6] = {1, 2, 3, 4, 5, 6};
    chunk.set_data(samples, 2, 1, 1000);
    CHECK((fb2kx::stereo(chunk) == std::vector<float>{1, 1, 2, 2}));
    chunk.set_data(samples, 1, 6, 1000);
    CHECK((fb2kx::stereo(chunk) == std::vector<float>{1, 2}));
    chunk.reset();
    CHECK(fb2kx::stereo(chunk).empty());
}
