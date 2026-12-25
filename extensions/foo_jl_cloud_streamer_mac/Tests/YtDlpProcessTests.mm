//
//  YtDlpProcessTests.mm
//  foo_jl_cloud_streamer_mac
//
//  YtDlpProcess on the Mac's processes, with /bin/sh as the program: ends,
//  output, abort, kill, timeout, many threads and quit. By hand it also runs
//  under -fsanitize=thread.
//

#import <Foundation/Foundation.h>
#include "Services.h"
#include "cloud_streamer/YtDlpProcess.h"

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <signal.h>
#include <sys/stat.h>
#include <string>
#include <thread>
#include <vector>

using namespace jl::cloud_streamer;
using End = YtDlpProcessResult::End;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

using Clock = std::chrono::steady_clock;

static double secondsSince(Clock::time_point start) {
    return std::chrono::duration<double>(Clock::now() - start).count();
}

static void sleepSeconds(double seconds) {
    std::this_thread::sleep_for(std::chrono::duration<double>(seconds));
}

static YtDlpRunner& runner = *new YtDlpRunner(jl::makeProcesses(), jl::makeFiles(), macYtDlpPlaces([] {
    const char* path = getenv("PATH");
    return std::string(path ? path : "");
}));

static YtDlpProcessResult sh(const std::string& script, std::atomic<bool>* abort = nullptr, double timeout = 20) {
    return runner.run("/bin/sh", {"-c", script}, abort, timeout);
}

static bool processGone(const std::string& pidText) {
    pid_t pid = (pid_t)std::atoi(pidText.c_str());
    return pid > 0 && kill(pid, 0) == -1 && errno == ESRCH;
}

// Runs the script on another thread, sets the abort flag after a while and
// reports how long the end took from there.
static YtDlpProcessResult abortedRun(const std::string& script, double after, double& took) {
    std::atomic<bool> abort{false};
    YtDlpProcessResult result;
    std::thread worker([&] { result = sh(script, &abort); });
    sleepSeconds(after);
    auto start = Clock::now();
    abort = true;
    worker.join();
    took = secondsSince(start);
    return result;
}

int main(void) {
    @autoreleasepool {

    // --- PATH: the package managers' folders are there, after the system's ---
    {
        g_context = "path";
        const char* before = getenv("PATH");
        const std::string kept = before ? before : "";
        for (const char* path : {"/usr/bin:/bin", ""}) {
            setenv("PATH", path, 1);
            const std::string got = ":" + sh("printf %s \"$PATH\"").output + ":";
            const size_t brew = got.find(":/opt/homebrew/bin:");
            CHECK(brew != std::string::npos, "Homebrew's folder, where deno is");
            CHECK(got.find(":/usr/local/bin:") != std::string::npos, "Intel Homebrew's");
            CHECK(got.find(":/usr/bin:") < brew, "after the system's");
        }
        setenv("PATH", "/opt/homebrew/bin:/usr/bin:/bin", 1);
        CHECK(sh("printf %s \"$PATH\"").output.find("/opt/homebrew/bin", 1) == std::string::npos, "not twice");
        setenv("PATH", kept.c_str(), 1);
    }

    // --- A process that ends at once is never missed, and never costs a wait ---
    {
        g_context = "quick-exits";
        auto start = Clock::now();
        int exited = 0;
        double slowest = 0;
        for (int i = 0; i < 200; i++) {
            auto one = Clock::now();
            YtDlpProcessResult r = sh("exit 0");
            if (r.end == End::Exited && r.exitStatus == 0) exited++;
            slowest = std::max(slowest, secondsSince(one));
        }
        CHECK(exited == 200, "all 200 exited with 0");
        CHECK(slowest < 1.9, "none waited 2 s for its pipes");
        CHECK(secondsSince(start) < 15, "all within a few seconds");
    }

    // --- Output larger than the pipes' buffers, on both ---
    {
        g_context = "large-output";
        YtDlpProcessResult r = sh("/usr/bin/head -c 1048576 /dev/zero | /usr/bin/tr '\\0' 'a'; "
                                  "/usr/bin/head -c 1048576 /dev/zero | /usr/bin/tr '\\0' 'b' >&2");
        CHECK(r.end == End::Exited && r.exitStatus == 0, "exited");
        CHECK(r.output == std::string(1048576, 'a'), "stdout whole");
        CHECK(r.errorOutput == std::string(1048576, 'b'), "stderr whole");
    }

    // --- Exit status and stderr; arguments are passed as they are ---
    {
        g_context = "status";
        YtDlpProcessResult r = sh("echo bad >&2; exit 3");
        CHECK(r.end == End::Exited && r.exitStatus == 3, "status 3");
        CHECK(r.errorOutput == "bad\n" && r.output.empty(), "stderr text");

        YtDlpProcessResult args = runner.run("/bin/sh", {"-c", "printf '%s|' \"$@\"", "sh", "a b", "$HOME", "\"&"},
                                                  nullptr, 20);
        CHECK(args.output == "a b|$HOME|\"&|", "no shell expansion of arguments");
    }

    // --- Launch failures ---
    {
        g_context = "launch-failed";
        YtDlpProcessResult missing = runner.run("/nonexistent/yt-dlp", {"--version"}, nullptr, 5);
        CHECK(missing.end == End::LaunchFailed && missing.launchError == "The file “yt-dlp” doesn’t exist.", "missing path");
        // What NSTask said of these. A script stays behind like the first when its Python is removed.
        NSString* script = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [@"#!/nonexistent/python\n" writeToFile:script atomically:NO encoding:NSUTF8StringEncoding error:nil];
        const std::string path = script.fileSystemRepresentation;
        chmod(path.c_str(), 0755);
        CHECK(runner.run(path, {}, nullptr, 5).launchError == "The operation couldn’t be completed. No such file or directory",
              "a script without its interpreter");
        chmod(path.c_str(), 0644);
        CHECK(runner.run(path, {}, nullptr, 5).launchError ==
                  "The file “" + std::string(script.lastPathComponent.UTF8String) + "” doesn’t exist.", "not executable");
        [NSFileManager.defaultManager removeItemAtPath:script error:nil];
        CHECK(runner.run("/usr/bin", {}, nullptr, 5).launchError == "The operation couldn’t be completed. Permission denied",
              "a folder");
        CHECK(runner.run("", {}, nullptr, 5).end == End::LaunchFailed, "empty path");
        CHECK(runner.run("/bin/sh", {"-c", "\xff"}, nullptr, 5).end == End::LaunchFailed,
              "argument that isn't UTF-8");
    }

    // --- Abort ---
    {
        g_context = "abort";
        double took = 0;
        YtDlpProcessResult r = abortedRun("echo $$; exec sleep 30", 0.5, took);
        CHECK(r.end == End::Aborted, "aborted");
        CHECK(took < 0.5, "within 0.5 s");
        CHECK(processGone(r.output), "the process is gone");
    }

    // --- A process that ignores SIGTERM is killed ---
    {
        g_context = "kill";
        double took = 0;
        YtDlpProcessResult r = abortedRun("trap '' TERM; echo $$; while :; do sleep 0.1; done", 0.5, took);
        CHECK(r.end == End::Aborted, "aborted");
        CHECK(took > 0.9, "SIGTERM was ignored");
        CHECK(took < 2.5, "killed within 2.5 s");
        CHECK(processGone(r.output), "the process is gone");
    }

    // --- Timeout ---
    {
        g_context = "timeout";
        auto start = Clock::now();
        YtDlpProcessResult r = sh("echo $$; exec sleep 30", nullptr, 0.3);
        CHECK(r.end == End::TimedOut, "timed out");
        CHECK(secondsSince(start) >= 0.3 && secondsSince(start) < 1.5, "at its timeout");
        CHECK(processGone(r.output), "the process is gone");
    }

    // --- Many threads at once ---
    {
        g_context = "threads";
        std::vector<YtDlpProcessResult> results(8);
        std::vector<std::thread> threads;
        for (int i = 0; i < 8; i++) {
            threads.emplace_back([&results, i] {
                std::string n = std::to_string(i);
                results[i] = sh("echo out" + n + "; echo err" + n + " >&2; exit " + n);
            });
        }
        for (auto& thread : threads) thread.join();
        for (int i = 0; i < 8; i++) {
            std::string n = std::to_string(i);
            CHECK(results[i].end == End::Exited && results[i].exitStatus == i, "own status");
            CHECK(results[i].output == "out" + n + "\n" && results[i].errorOutput == "err" + n + "\n", "own output");
        }
    }

    // --- Quit, last because it is final for this process ---
    {
        g_context = "quit";
        YtDlpProcessResult r;
        std::thread worker([&] { r = sh("echo $$; exec sleep 30"); });
        sleepSeconds(0.5);
        auto start = Clock::now();
        runner.quit();
        CHECK(secondsSince(start) < 0.1, "returns at once");
        worker.join();
        CHECK(secondsSince(start) < 1, "the running process ended");
        CHECK(r.end == End::Exited && r.exitStatus != 0, "ended by the signal");
        CHECK(processGone(r.output), "the process is gone");
        CHECK(sh("exit 0").end == End::LaunchFailed, "nothing is launched afterwards");
    }

    printf("\n%s: %d checks, %d failures\n",
           g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    }
    return g_failures == 0 ? 0 : 1;
}
