// What the panels share outlives exit(): foobar2000's callbacks and views that go late still use it.
#include "fb2k/tests/FakeHost.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "playback_controls/fb2k/ControlsHost.h"

using namespace jl;

namespace {
struct Users {
    std::weak_ptr<Executor> executor;                              // of the updates, the selectors and the commands
    std::weak_ptr<SettingsStore> settings;                         // of the volume and the arrangements
    std::pair<std::int64_t, std::int64_t> counts() const { return {executor.use_count(), settings.use_count()}; }
    std::pair<std::int64_t, std::int64_t> before;
    // Made before the first of them, so exit() destroys it after them.
    ~Users() {
        if (counts() == before) return;
        std::fputs("TESTS FAILED: exit() destroyed what the panels share\n", stderr);
        std::abort();
    }
} users;
}

const Services& playback_controls::services() {
    static const Services& made = *new Services{.executor = std::make_shared<ManualExecutor>(), .settings = makeMemorySettings()};
    return made;
}

namespace {
struct Component : componentversion {
    inline static const char* file = "";
    void get_file_name(pfc::string_base& out) override { out = file; }
    void get_component_name(pfc::string_base& out) override { out = "Name"; }
    void get_component_version(pfc::string_base& out) override { out = "1.0"; }
    void get_about_message(pfc::string_base& out) override { out = ""; }
};
}

TEST(whetherTheShellIsThere) {
    Host& h = host();
    CHECK(!playback_controls::shellInstalled());
    h.services.push_back({componentversion::class_guid, new service_impl_t<Component>()});
    for (const char* file : {"foo_jl_shell", "foo_jl_shell.component", "/x/foo_jl_shell.component", "C:\\x\\foo_jl_shell.dll"}) {
        Component::file = file;
        CHECK(playback_controls::shellInstalled());
    }
    for (const char* file : {"foo_jl_shell_two", "/foo_jl_shell/foo_other.component", ""}) {
        Component::file = file;
        CHECK(!playback_controls::shellInstalled());
    }
}

TEST(whatThePanelsShareOutlivesExit) {
    host();
    users.executor = playback_controls::services().executor;
    users.settings = playback_controls::services().settings;
    const auto alone = users.counts();
    using namespace playback_controls;
    const auto made = [] { return std::vector<const void*>{&playerUpdates(), &volumeMemory(), &arrangements(), &selectors(), &menuCommands()}; };
    const auto first = made();
    CHECK(made() == first);
    users.before = users.counts();
    CHECK(users.before.first >= alone.first + 3);
    CHECK_EQ(users.before.second, alone.second + 2);
}
