//
//  IntakeRunFilesTests.mm
//  foo_jl_intake_mac
//
//  The run files on the Mac's disk (IntakeRunFiles): a new run's stem in
//  local time, the atomic write and its errors, the output's read, and the
//  leftover scan of a real folder. IntakeExecuteTrackerTests in core has the
//  scan's rules, IntakeRunProcessesTests a run's process.
//
//  Hermetic: temp directories only (MockCliSupport.h).
//
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeRunProcesses.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: Cocoa
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeRunFiles.h"
#include "Services.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace intake;

namespace {

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

RunFile sampleRun(pid_t pid, ProcessStartTime start, const std::string &stem) {
    RunFile f;
    f.command = CliCommand::Execute;
    f.pid = pid;
    f.start = start;
    f.ids = {"itk_00000010", "itk_0000000b"};
    f.rootPaths = {"/income/dump/Fixture Artist - Approved Album", "/income/dump/Fixture Artist - Resolved Album"};
    f.output = runOutputName(stem);
    return f;
}

// The stem of a run started at `now`, in the system's local time.
std::string stemAt(std::chrono::system_clock::time_point now, const char *prefix = kRunFilePrefix) {
    return newRunStem(now, *jl::makeCalendar(), prefix);
}

bool contains(const std::vector<std::string> &list, const std::string &item) {
    return std::find(list.begin(), list.end(), item) != list.end();
}

} // namespace

// --- names ---

static void testNames() {
    g_context = "names";
    const std::string fresh = stemAt(std::chrono::system_clock::now());
    CHECK(isRunStem(fresh) && fresh.size() == std::string("execute-YYYYMMDD-HHMMSS-mmm").size(),
          "newRunStem: execute-YYYYMMDD-HHMMSS-mmm");

    std::string dir = mock::newDir("stems");
    auto now = std::chrono::system_clock::now();
    const std::string first = uniqueRunStem(dir, now);
    CHECK(first == stemAt(now), "a free stem is used as it is");
    mock::writeFile(dir + "/" + runOutputName(first), "");
    const std::string second = uniqueRunStem(dir, now);
    CHECK(second == first + "-2" && isRunStem(second), "a taken stem gets -2");
    mock::writeFile(dir + "/" + runTempName(second), "");
    CHECK(uniqueRunStem(dir, now) == first + "-3", "a temp file takes its stem too");
    const std::string tag = uniqueRunStem(dir, now, kTagWriteRunPrefix);
    CHECK(tag == stemAt(now, kTagWriteRunPrefix) && isTagWriteStem(tag), "a tag write's stem");
}

// --- the run file ---

static void testRunFileWrite() {
    g_context = "run-file-write";
    std::string dir = mock::newDir("write");
    const std::string stem = "execute-20261116-101500-123";
    RunFile f = sampleRun(4242, ProcessStartTime{1794791491, 5}, stem);
    std::string error;
    mock::writeFile(dir + "/" + runTempName(stem), "stale");
    CHECK(writeRunFile(dir, stem, f, error), "written");
    CHECK(!mock::fileExists(dir + "/" + runTempName(stem)), "through the temp file, which is gone (a stale one replaced)");
    RunFile back;
    CHECK(parseRunFile(mock::readFile(dir + "/" + runFileName(stem)), back, error) && back.pid == 4242 &&
              back.start.micros == 5,
          "the run file on disk parses");
    CHECK(!writeRunFile(dir, "notes", f, error) && !error.empty(), "only run stems");
    struct stat st;
    CHECK(writeRunFile(dir + "/missing/deeper", stem, f, error) &&
              mock::fileExists(dir + "/missing/deeper/" + runFileName(stem)) &&
              stat((dir + "/missing/deeper").c_str(), &st) == 0 && (st.st_mode & 0777) == 0700,
          "a missing directory is created (0700), as the runner does for the output");
    mock::writeFile(dir + "/plain", "a file");
    CHECK(!writeRunFile(dir + "/plain/sub", stem, f, error) && !error.empty(), "a directory that cannot exist fails");
    f.provisional = true;
    CHECK(writeRunFile(dir, stem, f, error), "a provisional run file replaces nothing it should not");
    RunFile again = sampleRun(4343, ProcessStartTime{1794791491, 6}, stem);
    CHECK(writeRunFile(dir, stem, again, error) &&
              parseRunFile(mock::readFile(dir + "/" + runFileName(stem)), back, error) && !back.provisional &&
              back.pid == 4343,
          "the full run file replaces the provisional one");
}

// --- leftovers ---

static void testScan() {
    g_context = "scan";
    std::string dir = mock::newDir("scan");
    const pid_t livePid = 4242, deadPidValue = 4343;
    LivenessCheck live = [](std::int64_t pid, const ProcessStartTime &) { return pid == 4242; };
    ProcessStartTime start{1794791491, 1};

    auto put = [&dir](const std::string &name, const std::string &content) { mock::writeFile(dir + "/" + name, content); };
    // A live run with its output (still being written).
    put("execute-live.run", formatRunFile(sampleRun(livePid, start, "execute-live")));
    put("execute-live.json", "");
    // A dead run with a result.
    put("execute-dead.run", formatRunFile(sampleRun(deadPidValue, start, "execute-dead")));
    put("execute-dead.json", "{\"ok\":true,\"data\":[{\"id\":\"itk_00000010\"}],\"errors\":[]}\n");
    // A dead run that left no output.
    put("execute-nooutput.run", formatRunFile(sampleRun(deadPidValue, start, "execute-nooutput")));
    // A run file that does not parse, with its output.
    put("execute-garbage.run", "not json");
    put("execute-garbage.json", "{}");
    // A run file naming another output.
    RunFile other = sampleRun(deadPidValue, start, "execute-other");
    other.output = "execute-elsewhere.json";
    put("execute-other.run", formatRunFile(other));
    // Orphans.
    put("execute-orphan.json", "{}");
    put("execute-orphan2.tmp", "{}");
    // A stale temp file next to a good (live) run.
    put("execute-live.tmp", "half");
    // Foreign files and things that are not regular files.
    put("intake-4343-1-1.out", "runner's");
    put("notes.txt", "mine");
    put("execute-x.log", "not ours");
    mkdir((dir + "/execute-dir.json").c_str(), 0700);
    symlink((dir + "/notes.txt").c_str(), (dir + "/execute-link.run").c_str());

    LeftoverScan scan = scanLeftoverRuns(dir, live);
    CHECK(scan.error.empty(), "no error");
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == "execute-live" && scan.adopt[0].file.pid == livePid,
          "the live run is adopted");
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].file.ids == v({"itk_00000010", "itk_0000000b"}) &&
              scan.adopt[0].file.rootPaths.size() == 2,
          "with its ids and root paths");
    CHECK(scan.finish.size() == 2, "two dead runs to finish");
    const LeftoverRun *dead = nullptr, *noOutput = nullptr;
    for (const LeftoverRun &r : scan.finish) {
        if (r.stem == "execute-dead") dead = &r;
        if (r.stem == "execute-nooutput") noOutput = &r;
    }
    CHECK(dead != nullptr && dead->output.find("itk_00000010") != std::string::npos && dead->outputError.empty(),
          "a dead run's output is read");
    CHECK(noOutput != nullptr && noOutput->output.empty() && noOutput->outputError == "no output file",
          "a dead run without output says so");
    CHECK(mock::fileExists(dir + "/execute-dead.run") && mock::fileExists(dir + "/execute-dead.json"),
          "a dead run's files stay until its result is applied");
    CHECK(mock::fileExists(dir + "/execute-live.run") && mock::fileExists(dir + "/execute-live.json"),
          "a live run's files stay");

    CHECK(contains(scan.swept, "execute-garbage.run") && contains(scan.swept, "execute-garbage.json"),
          "an unparseable run file and its output are swept");
    CHECK(contains(scan.swept, "execute-other.run"), "a run file naming another output is swept");
    CHECK(contains(scan.swept, "execute-orphan.json") && contains(scan.swept, "execute-orphan2.tmp"),
          "orphan output and temp files are swept");
    CHECK(contains(scan.swept, "execute-live.tmp"), "a stale temp file next to a run file is swept");
    CHECK_EQ(scan.swept.size(), 6, "six files swept");
    CHECK_EQ(scan.notes.size(), scan.swept.size(), "one note per swept file");
    bool notesName = true;
    for (size_t i = 0; i < scan.swept.size(); i++) notesName = notesName && scan.notes[i].rfind(scan.swept[i], 0) == 0;
    CHECK(notesName, "each note starts with the file's name");
    for (const std::string &name : scan.swept) {
        CHECK(!mock::fileExists(dir + "/" + name), ("swept file is gone: " + name).c_str());
    }
    CHECK(mock::readFile(dir + "/intake-4343-1-1.out") == "runner's" && mock::readFile(dir + "/notes.txt") == "mine" &&
              mock::fileExists(dir + "/execute-x.log"),
          "foreign files are untouched");
    struct stat st;
    CHECK(lstat((dir + "/execute-dir.json").c_str(), &st) == 0 && S_ISDIR(st.st_mode), "a directory is untouched");
    CHECK(lstat((dir + "/execute-link.run").c_str(), &st) == 0 && S_ISLNK(st.st_mode), "a symlink is untouched");

    // A second scan finds the same runs and nothing more to sweep.
    LeftoverScan again = scanLeftoverRuns(dir, live);
    CHECK(again.adopt.size() == 1 && again.finish.size() == 2 && again.swept.empty(), "a second scan sweeps nothing");

    CHECK_EQ(deleteRunFiles(dir, "execute-dead"), 2, "deleteRunFiles: the run file and its output");
    CHECK(!mock::fileExists(dir + "/execute-dead.run") && !mock::fileExists(dir + "/execute-dead.json"),
          "both are gone");
    CHECK_EQ(deleteRunFiles(dir, "notes"), 0, "only run stems");
    CHECK(mock::fileExists(dir + "/notes.txt"), "nothing else deleted");

    LeftoverScan missing = scanLeftoverRuns(dir + "/does-not-exist", live);
    CHECK(missing.error.empty() && missing.adopt.empty() && missing.finish.empty(), "a missing folder is empty, not an error");
}

static void testStemTime() {
    g_context = "stem-time";
    using std::chrono::milliseconds;
    // Winter, summer, the hour that a clock change repeats in Europe, a second's last millisecond.
    for (const long long ms : {1767323045006LL, 1782961445000LL, 1793061000120LL, 1793064600999LL}) {
        const time_t seconds = (time_t)(ms / 1000);
        struct tm local;
        localtime_r(&seconds, &local);
        char day[32];
        strftime(day, sizeof day, "%Y%m%d-%H%M%S", &local);
        char want[64];
        snprintf(want, sizeof want, "execute-%s-%03d", day, (int)(ms % 1000));
        CHECK(stemAt(std::chrono::system_clock::time_point(milliseconds(ms))) == want, want);
    }
}

static void testStemsTaken() {
    g_context = "stems-taken";
    const std::string dir = mock::newDir("stems-taken");
    const auto now = std::chrono::system_clock::time_point(std::chrono::milliseconds(1767323045006LL));
    const std::string first = stemAt(now);
    CHECK(symlink("nowhere", (dir + "/" + runFileName(first)).c_str()) == 0 && uniqueRunStem(dir, now) == first + "-2",
          "a dangling link takes its stem");
    mkdir((dir + "/" + runOutputName(first + "-2")).c_str(), 0700);
    CHECK(uniqueRunStem(dir, now) == first + "-3", "so does a folder");
    for (int n = 3; n <= 99; n++) mock::writeFile(dir + "/" + runOutputName(first + "-" + std::to_string(n)), "");
    CHECK(uniqueRunStem(dir, now) == first + "-100", "after 99 taken ones");
    mock::writeFile(dir + "/" + runOutputName(first + "-100"), "");
    CHECK(uniqueRunStem(dir, now) == first + "-100", "the last is returned, taken or not");
    CHECK(uniqueRunStem(dir + "/missing", now) == first, "a missing folder holds none");
}

// What only the disk can say in a scan.
static void testScanDisk() {
    g_context = "scan-disk";
    const std::string dir = mock::newDir("scan-disk");
    const ProcessStartTime start{1794791491, 1};
    LivenessCheck dead = [](std::int64_t, const ProcessStartTime &) { return false; };
    mock::writeFile(dir + "/execute-d.run", std::string(64 * 1024 + 1, ' '));
    std::string padded = formatRunFile(sampleRun(4343, start, "execute-g"));
    padded.resize(64 * 1024, ' ');
    mock::writeFile(dir + "/execute-g.run", padded);
    symlink((dir + "/execute-g.run").c_str(), (dir + "/execute-g.json").c_str());
    const LeftoverScan scan = scanLeftoverRuns(dir, dead, nullptr);
    CHECK(scan.notes == v({"execute-d.run: unusable run file (larger than 65536 bytes)"}), "a run file over 64 KB");
    CHECK(scan.finish.size() == 1 && scan.finish[0].stem == "execute-g" &&
              scan.finish[0].outputError == "no output file",
          "one of 64 KB is read; a link is no output");
    CHECK(scanLeftoverRuns(dir + "/execute-g.run", dead, nullptr).error ==
              "cannot list " + dir + "/execute-g.run: Not a directory",
          "a folder that can't be listed is an error");
}

static void testOutputRead() {
    g_context = "output-read";
    const std::string dir = mock::newDir("output-read");
    std::string text = "old", error;
    CHECK(!readRunOutput(dir, "execute-a.json", text, error) && text.empty() &&
              error == "cannot open: No such file or directory",
          "a missing output");
    mock::writeFile(dir + "/execute-a.json", "{}");
    CHECK(readRunOutput(dir, "execute-a.json", text, error) && text == "{}", "read");
    symlink((dir + "/execute-a.json").c_str(), (dir + "/execute-b.json").c_str());
    CHECK(!readRunOutput(dir, "execute-b.json", text, error) && error == "cannot open: Too many levels of symbolic links",
          "a link is not followed");
    mkdir((dir + "/execute-c.json").c_str(), 0700);
    CHECK(!readRunOutput(dir, "execute-c.json", text, error) && error == "not a regular file", "a folder");
    CHECK(truncate((dir + "/execute-a.json").c_str(), (off_t(32) << 20) + 1) == 0 &&
              !readRunOutput(dir, "execute-a.json", text, error) && error == "larger than 33554432 bytes",
          "over 32 MB");
    CHECK(truncate((dir + "/execute-a.json").c_str(), off_t(32) << 20) == 0 &&
              readRunOutput(dir, "execute-a.json", text, error) && text.size() == size_t(32) << 20,
          "32 MB are read");
}

static void testWriteErrors() {
    g_context = "write-errors";
    const std::string dir = mock::newDir("write-errors");
    const RunFile f = sampleRun(4242, ProcessStartTime{1794791491, 5}, "execute-a");
    std::string error;
    CHECK(!writeRunFile(dir, "notes", f, error) && error == "not a run stem: notes", "not a stem");
    mkdir((dir + "/execute-a.tmp").c_str(), 0700);
    CHECK(!writeRunFile(dir, "execute-a", f, error) &&
              error == "cannot create " + dir + "/execute-a.tmp: File exists",
          "a folder in the temp file's place");
    rmdir((dir + "/execute-a.tmp").c_str());
    mkdir((dir + "/execute-a.run").c_str(), 0700);
    CHECK(!writeRunFile(dir, "execute-a", f, error) &&
              error == "cannot rename " + dir + "/execute-a.tmp: Is a directory" &&
              !mock::fileExists(dir + "/execute-a.tmp"),
          "a folder in the run file's place; the temp file is gone again");
    rmdir((dir + "/execute-a.run").c_str());
    // A link in the temp file's place is no file of ours.
    symlink((dir + "/elsewhere").c_str(), (dir + "/execute-a.tmp").c_str());
    CHECK(!writeRunFile(dir, "execute-a", f, error) && !mock::fileExists(dir + "/elsewhere"), "a link is never written through");
    unlink((dir + "/execute-a.tmp").c_str());
    struct stat st;
    CHECK(writeRunFile(dir, "execute-a", f, error) && stat((dir + "/execute-a.run").c_str(), &st) == 0 &&
              (st.st_mode & 0777) == 0600,
          "0600");
    CHECK_EQ(deleteRunFiles(dir, "../execute-a"), 0, "no path instead of a stem");
}

int main() {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testNames();
        testRunFileWrite();
        testScan();
        testStemTime();
        testStemsTaken();
        testScanDisk();
        testOutputRead();
        testWriteErrors();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
