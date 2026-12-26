//
//  ControlsServicesTests.mm
//  foo_jl_playback_controls_ext
//
//  The services outlive exit(), and a setting that isn't saved is told on the
//  console.
//

#include "../src/Integration/ControlsServices.mm"
#include "TestHarness.h"
#include <cstdlib>

namespace {

bool g_destroyed = false;
std::string g_lines;
jl::SettingsStore::FailedWrite g_failed;

// Made before the services, so exit() destroys it after them
struct AtExit {
    ~AtExit() {
        if (!g_destroyed) return;
        fputs("TESTS FAILED: exit() destroyed the services\n", stderr);
        std::_Exit(1);
    }
} g_atExit;

struct Lines final : jl::Log {
    void line(std::string_view text) override { g_lines += text; }
};
struct Settings final : jl::SettingsStore {
    std::int64_t getInt(const std::string &, std::int64_t f) override { return f; }
    double getFloat(const std::string &, double f) override { return f; }
    bool getBool(const std::string &, bool f) override { return f; }
    std::string getString(const std::string &, const std::string &f) override { return f; }
    jl::Bytes getBlob(const std::string &) override { return {}; }
    void setInt(const std::string &, std::int64_t) override {}
    void setFloat(const std::string &, double) override {}
    void setBool(const std::string &, bool) override {}
    void setString(const std::string &, const std::string &) override {}
    void setBlob(const std::string &, jl::ByteView) override {}
    void erase(const std::string &) override {}
    std::vector<std::string> keys(const std::string &) override { return {}; }
    void transaction(const std::function<void()> &) override {}
    void flush() override {}
    Presence presence(const std::string &) override { return Presence::Absent; }
    void onFailedWrite(FailedWrite told) override { g_failed = std::move(told); }
};

}  // namespace

std::shared_ptr<jl::Services> jl::makeServices(const ServiceOptions &) {
    std::shared_ptr<Services> made(new Services, [](Services *s) {
        g_destroyed = true;
        delete s;
    });
    made->settings = std::make_shared<Settings>();
    made->log = std::make_shared<Lines>();
    return made;
}

int main() {
    g_context = "services";
    const jl::Services *made = &jl::playback_controls::services();
    CHECK(made == &jl::playback_controls::services() && !g_destroyed, "made once");
    g_failed("some.key", "why");
    CHECK(g_lines == "Setting not saved: some.key", "a setting that isn't saved");
    TEST_MAIN_END();
}
