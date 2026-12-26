//
//  HostFakes.h
//  foo_simplaylist_mac
//
//  For a suite that runs one of the component's process-wide hosts against Tests/FakeSdkHost: the console and the guard,
//  a wait that runs the main loop, and one process a case, as such a host starts and stops once in a process. Include it
//  once.
//

#pragma once

#include "Services.h"
#include "fb2k/SdkServices.h"
#import "TestHarness.h"

#include <chrono>
#include <functional>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

namespace host_fakes {

inline std::mutex g_mutex;
inline std::vector<std::string> g_console;
inline std::function<void(const std::string &)> g_onCall;  // each call of the fake host. Set while no worker is out
inline jl::fb2kx::ForeignCatch g_foreignCatch = nullptr;

inline void say(const std::string &line) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_console.push_back(line);
}
inline size_t said(const std::string &line) {
    std::lock_guard<std::mutex> lock(g_mutex);
    return (size_t)std::count(g_console.begin(), g_console.end(), line);
}
inline size_t saidLines() {
    std::lock_guard<std::mutex> lock(g_mutex);
    return g_console.size();
}

// Runs the main loop until done, or for this long.
inline bool waitFor(const std::function<bool()> &done, std::chrono::duration<double> limit = std::chrono::seconds(20)) {
    const auto end = std::chrono::steady_clock::now() + limit;
    while (!done()) {
        if (std::chrono::steady_clock::now() > end) return false;
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
        }
    }
    return true;
}
inline void settle(double seconds = 0.1) {
    waitFor([] { return false; }, std::chrono::duration<double>(seconds));
}

using Cases = std::vector<std::pair<std::string, void (*)()>>;

// main's whole body: with a name, that case; without one, this program again for each.
inline int runCases(int argc, char **argv, const Cases &cases) {
    @autoreleasepool {
        if (argc > 1) {
            g_context = argv[1];
            for (const auto &[name, run] : cases) if (name == argv[1]) run();
            CHECK(g_checks > 0, "a case of that name");
        } else {
            for (const auto &[name, run] : cases) {
                g_context = name;
                NSTask *task = [[NSTask alloc] init];
                task.executableURL = [NSURL fileURLWithPath:@(argv[0])];
                task.arguments = @[@(name.c_str())];
                const bool started = [task launchAndReturnError:nil];
                CHECK(started, "starts");
                if (!started) continue;
                [task waitUntilExit];
                CHECK_EQ(task.terminationStatus, 0, "passes");
            }
        }
    }
    TEST_MAIN_END();
}

struct ConsoleLog final : jl::Log {
    void line(std::string_view line) override { say(std::string(line)); }
};

}  // namespace host_fakes

void fake_host::called(const char *what) {
    if (host_fakes::g_onCall) host_fakes::g_onCall(what);
}
void fake_host::console(const std::string &line) { host_fakes::say(line); }

JL_BEGIN
namespace fb2kx {
std::shared_ptr<Log> makeConsoleLog(const char *) { return std::make_shared<host_fakes::ConsoleLog>(); }
std::shared_ptr<SettingsStore> makeSettingsStore() { return nullptr; }
Uuid fromGuid(const GUID &g) {
    Uuid out;
    for (int i = 0; i < 4; i++) out.bytes[(size_t)i] = (uint8_t)(g.Data1 >> (24 - 8 * i));
    for (int i = 0; i < 2; i++) out.bytes[(size_t)i + 4] = (uint8_t)(g.Data2 >> (8 - 8 * i));
    for (int i = 0; i < 2; i++) out.bytes[(size_t)i + 6] = (uint8_t)(g.Data3 >> (8 - 8 * i));
    std::copy(g.Data4, g.Data4 + 8, out.bytes.begin() + 8);
    return out;
}
void setForeignCatch(ForeignCatch hook) { host_fakes::g_foreignCatch = hook; }
// As core/fb2k/SdkServices.cpp, with the platform's catch around the body.
bool guarded(const char *where, const std::function<void()> &f, bool &aborted) noexcept {
    aborted = false;
    std::string what;
    try {
        const auto run = [](void *body) { (*static_cast<const std::function<void()> *>(body))(); };
        void *body = const_cast<std::function<void()> *>(&f);
        if (!host_fakes::g_foreignCatch) return run(body), true;
        if (host_fakes::g_foreignCatch(run, body, what)) return true;
    } catch (const exception_aborted &) {
        aborted = true;
        return false;
    } catch (const std::exception &e) {
        what = e.what();
    } catch (...) {
        what = "unknown exception";
    }
    host_fakes::say(std::string(where) + ": " + what);
    return false;
}
bool guarded(const char *where, const std::function<void()> &f) noexcept {
    bool aborted;
    return guarded(where, f, aborted);
}
}  // namespace fb2kx
JL_END
