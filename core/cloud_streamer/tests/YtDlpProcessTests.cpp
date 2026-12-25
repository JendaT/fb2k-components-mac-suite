#include "ThreadExecutor.h"
#include "cloud_streamer/YtDlpProcess.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::cloud_streamer;
using End = YtDlpProcessResult::End;

namespace {
// The programs answer on the test's thread while run() waits on another.
struct Run {
    std::shared_ptr<FakeProcesses> processes = std::make_shared<FakeProcesses>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, path::Style::Posix);
    YtDlpRunner runner{processes, files, macYtDlpPlaces([] { return std::string("/usr/bin"); })};
    std::atomic<bool> abort{false};
    YtDlpProcessResult result;
    std::thread worker;

    std::shared_ptr<FakeProcesses::Program> start(const std::string& path, std::vector<std::string> arguments, double timeout) {
        const std::size_t before = processes->started().size();
        worker = std::thread([=, this] { result = runner.run(path, arguments, &abort, timeout); });
        CHECK(waitFor([&] { return processes->started().size() > before; }));
        return processes->started().back();
    }
    const YtDlpProcessResult& ended() { worker.join(); return result; }
    static bool waitFor(const std::function<bool()>& done) {
        for (int i = 0; i < 10000; ++i) {
            if (done()) return true;
            std::this_thread::sleep_for(Millis(1));
        }
        return false;
    }
};
}

TEST(whatIsStarted) {
    Run r;
    const auto p = r.start("/opt/homebrew/bin/yt-dlp", {"-J", "a b", "$HOME", std::string("cut\0here", 8)}, 0.3);
    CHECK_EQ(p->spec().program, "/opt/homebrew/bin/yt-dlp");
    CHECK(p->spec().arguments == std::vector<std::string>{"-J", "a b", "$HOME", "cut"});
    CHECK(p->spec().environment == std::vector<std::pair<std::string, std::string>>{{"PATH", "/usr/bin:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin"}});
    CHECK(p->spec().timeLimit == Millis(300) && p->spec().killAfter == Millis(1000));
    CHECK_EQ(p->spec().maxOutput, SIZE_MAX);
    p->finish({.exitCode = 3, .output = "\xEF\xBB\xBFout\n", .errors = "bad\n"});
    CHECK(r.ended().end == End::Exited && r.result.exitStatus == 3 && r.result.launchError.empty());
    CHECK(r.result.output == "out\n" && r.result.errorOutput == "bad\n");
}

TEST(outputThatIsNoText) {
    Run r;
    r.start("/a", {}, 5)->finish({.output = "a\xff", .errors = std::string("x\0y", 3)});
    CHECK(r.ended().end == End::Exited && r.result.output.empty() && r.result.errorOutput == "x");
}

TEST(notLaunched) {
    Run r;
    const auto why = [&](const std::string& path, std::vector<std::string> arguments) {
        const YtDlpProcessResult result = r.runner.run(path, arguments, nullptr, 5);
        CHECK(result.end == End::LaunchFailed && result.exitStatus == -1);
        return result.launchError;
    };
    CHECK_EQ(why("", {}), "The path or an argument is not valid text");
    CHECK_EQ(why("/a\xff", {}), "The path or an argument is not valid text");
    CHECK_EQ(why("/a", {"\xff"}), "The path or an argument is not valid text");
    CHECK(r.processes->started().empty());
    r.processes->failStart({ErrorKind::NotFound, 2, "/no/yt-dlp: No such file or directory"});
    CHECK_EQ(why("/no/yt-dlp", {}), "The file “yt-dlp” doesn’t exist.");
    // The program is there: something else is missing, such as a script's interpreter.
    r.files->addFile("/bin/yt-dlp", "x");
    r.files->setExecutable("/bin/yt-dlp");
    r.processes->failStart({ErrorKind::NotFound, 2, "/bin/yt-dlp: No such file or directory"});
    CHECK_EQ(why("/bin/yt-dlp", {}), "The operation couldn’t be completed. No such file or directory");
    r.processes->failStart({ErrorKind::Denied, 13, "/bin: Permission denied"});
    CHECK_EQ(why("/bin", {}), "The operation couldn’t be completed. Permission denied");
    r.files->addFile("/bin/plain", "x");                           // the Mac says so of a file that can't be run, too
    r.processes->failStart({ErrorKind::Denied, 13, "/bin/plain: Permission denied"});
    CHECK_EQ(why("/bin/plain", {}), "The file “plain” doesn’t exist.");
}

TEST(noTimeIsNotNoLimit) {
    for (const double seconds : {0.0, -1.0, 0.0001}) {
        Run r;
        const auto p = r.start("/a", {}, seconds);
        CHECK(p->spec().timeLimit == Millis(1));
        p->finish();
        r.ended();
    }
}

TEST(aborted) {
    Run r;
    const auto p = r.start("/a", {}, 20);
    CHECK(!p->terminated());
    r.abort = true;
    CHECK(Run::waitFor([&] { return p->terminated(); }));
    p->finish({.exitCode = 15, .signalled = true, .output = "so far"});
    CHECK(r.ended().end == End::Aborted && r.result.exitStatus == -1 && r.result.output == "so far");
}

TEST(timedOut) {
    Run r;
    r.start("/a", {}, 5)->finish({.exitCode = 15, .signalled = true, .timedOut = true, .output = "so far"});
    CHECK(r.ended().end == End::TimedOut && r.result.exitStatus == -1 && r.result.output == "so far");
}

TEST(quit) {
    Run r;
    const auto p = r.start("/a", {}, 20);
    const std::weak_ptr<FakeProcesses> processes = r.processes;
    r.processes.reset();
    r.runner.quit();
    CHECK(p->terminated());
    CHECK(processes.expired());                                    // which kills what still runs
    p->finish({.exitCode = 15, .signalled = true});
    CHECK(r.ended().end == End::Exited && r.result.exitStatus == 15);   // ended, not by us
    const YtDlpProcessResult late = r.runner.run("/a", {}, nullptr, 5);
    CHECK(late.end == End::LaunchFailed && late.launchError == "foobar2000 is quitting");
    r.runner.quit();
}
