//
//  IntakeItemPathTests.cpp
//  foo_jl_intake
//
//  Which item paths can lie on a disk, on both systems, and the rules for the
//  path of a row on a network share: when it is asked for and what is logged.
//

#include "intake/IntakeItemPath.h"

#include "intake/IntakeLog.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

std::vector<std::string> g_log;

struct Log {
    explicit Log(LogLevel level) {
        g_log.clear();
        setLogBackend([](LogLevel, const char *line) { g_log.push_back(std::string(line).substr(9)); });
        setLogLevel(level);
    }
    ~Log() {
        setLogBackend(nullptr);
        setLogLevel(LogLevel::Info);
    }
};

} // anonymous namespace

TEST(kinds) {
    const auto kind = [](std::string_view path, jl::path::Style style) {
        switch (itemPathKind(path, style)) {
            case ItemPathKind::Native: return "native";
            case ItemPathKind::MacVolume: return "volume";
            case ItemPathKind::None: break;
        }
        return "none";
    };
    struct Case { const char *path, *posix, *windows; };
    for (const Case &c : std::initializer_list<Case>{
             {"/m/a.flac", "native", "none"},
             {"file:///m/a.flac", "native", "native"},
             {"FILE://D:\\m\\a.flac", "native", "native"},
             {"file:/m/a.flac", "none", "none"},
             {"D:\\m\\a.flac", "none", "native"},
             {"\\\\nas\\m\\a.flac", "none", "native"},
             {"mac-volume://AB-1/a.flac", "volume", "none"},
             {"Mac-Volume://", "volume", "none"},
             {"mac-volume:/x", "none", "none"},
             {"tidal://1", "none", "none"},
             {"http://x/y", "none", "none"},
             {"unpack://zip|1|file://m|a", "none", "none"},
             {"m/a.flac", "none", "none"},
             {"", "none", "none"}}) {
        g_context = c.path;
        CHECK_EQ(std::string(kind(c.path, kPosix)), c.posix, "from /");
        CHECK_EQ(std::string(kind(c.path, kWindows)), c.windows, "on Windows");
    }
}

TEST(slowVolumes) {
    Log log(LogLevel::Debug);
    SlowVolumeGuard guard;
    NativePathMenuBudget menu;
    g_context = "marked";
    for (int i = 0; i < 2; i++) noteConversion(guard, nullptr, "AB-1", 20001, guard.generation());
    CHECK(mayConvert(guard, nullptr, "AB-1") && g_log.empty(), "two slow ones are let pass");
    noteConversion(guard, nullptr, "AB-1", 35999, guard.generation());
    CHECK(!mayConvert(guard, nullptr, "AB-1") && mayConvert(guard, nullptr, "CD-2"), "after three nobody asks");
    CHECK_EQ(g_log.at(0),
             "mac-volume AB-1: 3 path conversions in a row took over 20 ms (the last 35 ms); its rows get no tint until "
             "the next mount, unmount or Refresh",
             "said once");
    CHECK(forgetSlowVolumes(guard, "mount change") && mayConvert(guard, nullptr, "AB-1"), "until something is mounted");
    CHECK_EQ(g_log.back(), "mount change: 1 slow mac-volume(s) get tints again", "said too");
    const size_t lines = g_log.size();
    CHECK(!forgetSlowVolumes(guard, "refresh") && g_log.size() == lines, "nothing to forget");

    g_context = "menu";
    for (int i = 0; i < 3; i++) {
        noteConversion(guard, &menu, "CD-2", 21000, guard.generation());
        noteConversion(guard, &menu, "CD-2", 10, guard.generation());
    }
    CHECK(!mayConvert(guard, &menu, "CD-2") && mayConvert(guard, nullptr, "CD-2"), "one menu gives up earlier");
    CHECK_EQ(g_log.back(),
             "native path: mac-volume CD-2 refused for the rest of this menu or census after 3 conversions over 20 ms (63 "
             "ms in all, the last 21 ms)",
             "said");

    g_context = "long";
    g_log.clear();
    const std::string longest(300, 'x');
    for (int i = 0; i < 3; i++) noteConversion(guard, nullptr, longest, 21000, guard.generation());
    CHECK_EQ(g_log.at(0), "mac-volume " + std::string(244, 'x'), "a line has 255 bytes at most");
}
