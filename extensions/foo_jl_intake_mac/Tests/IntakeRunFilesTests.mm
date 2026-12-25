//
//  IntakeRunFilesTests.mm
//  foo_jl_intake_mac
//
//  The run tracker (IntakeExecuteTracker, PLAN.md B8): run file names, the
//  run file format and its atomic write, liveness by pid and start time, the
//  leftover scan (adopt, finish, sweep, foreign files untouched), detached
//  output parsing without an exit code, the resume "reverted_to_approved"
//  rule, the tracker states, ProcessExitWatch, and an adopted run of the mock
//  end to end (a real orphan process, so waitpid gets ECHILD as in
//  production). Tag writes (tag plan "CLI calls"): the tagwrite- stem, its
//  run file (form, one id or the release dir, the undo id, the label), the
//  prefix and the command going together, and the leftover scan of both
//  stems. IntakeExecuteTrackerTests has the search for a run's writer.
//
//  Hermetic: temp directories only (MockCliSupport.h), the mock with a
//  fresh state directory, every wait bounded, leftovers swept.
//
// TEST_DEPS: src/Core/IntakeExecuteTracker.mm
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeExecuteTracker.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <atomic>
#include <memory>
#include <string>
#include <vector>

using namespace intake;

namespace {

dispatch_queue_t g_queue;

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

// A pid that existed a moment ago and has been reaped.
pid_t deadPid() {
    pid_t pid = 0;
    char arg0[] = "/usr/bin/true";
    char *argv[] = {arg0, nullptr};
    char *envp[] = {nullptr};
    if (posix_spawn(&pid, arg0, nullptr, nullptr, argv, envp) != 0) return 0;
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    return pid;
}

// /bin/sleep <seconds> as a child of this process.
pid_t spawnSleep(const char *seconds) {
    pid_t pid = 0;
    char arg0[] = "/bin/sleep";
    std::string s = seconds;
    char *argv[] = {arg0, &s[0], nullptr};
    char *envp[] = {nullptr};
    if (posix_spawn(&pid, arg0, nullptr, nullptr, argv, envp) != 0) return 0;
    return pid;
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

bool parseFails(const std::string &text, const std::string &errorPart) {
    RunFile f;
    std::string error;
    const bool ok = parseRunFile(text, f, error);
    if (ok || error.find(errorPart) == std::string::npos) {
        printf("  parse of %s: ok=%d error=%s\n", text.c_str(), ok, error.c_str());
        return false;
    }
    return true;
}

const char *kGoodRun =
    R"({"format":1,"command":"execute","pid":4242,"start_sec":1794791491,"start_usec":628172,)"
    R"("ids":["itk_00000010"],"output":"execute-x.json"})";

std::string withField(const std::string &json, const std::string &key, const std::string &value) {
    // Replaces "key":<old> in kGoodRun-shaped JSON (no nesting in the value).
    const std::string needle = "\"" + key + "\":";
    size_t at = json.find(needle);
    if (at == std::string::npos) return json;
    size_t start = at + needle.size();
    size_t end = start;
    int depth = 0;
    bool inString = false;
    for (; end < json.size(); end++) {
        char c = json[end];
        if (inString) {
            if (c == '"') inString = false;
            continue;
        }
        if (c == '"') inString = true;
        else if (c == '[' || c == '{') depth++;
        else if (c == ']' || c == '}') {
            if (depth == 0) break;
            depth--;
        } else if (c == ',' && depth == 0) break;
    }
    return json.substr(0, start) + value + json.substr(end);
}

const char *kNoFormat =
    R"({"command":"execute","pid":4242,"start_sec":1794791491,"start_usec":628172,"ids":["itk_00000010"],"output":"execute-x.json"})";
const char *kNoStartSec =
    R"({"format":1,"command":"execute","pid":4242,"start_usec":628172,"ids":["itk_00000010"],"output":"execute-x.json"})";
const char *kNoOutput =
    R"({"format":1,"command":"execute","pid":4242,"start_sec":1794791491,"start_usec":628172,"ids":["itk_00000010"]})";

bool contains(const std::vector<std::string> &list, const std::string &item) {
    return std::find(list.begin(), list.end(), item) != list.end();
}

} // namespace

// --- names ---

static void testNames() {
    g_context = "names";
    std::string stem;
    RunFileKind kind;
    CHECK(parseRunFileName("execute-20261116-101500-123.run", stem, kind) && kind == RunFileKind::Run &&
              stem == "execute-20261116-101500-123",
          "a run file");
    CHECK(parseRunFileName("execute-20261116-101500-123.json", stem, kind) && kind == RunFileKind::Output,
          "an output file");
    CHECK(parseRunFileName("execute-a-2.tmp", stem, kind) && kind == RunFileKind::Temp && stem == "execute-a-2",
          "a temp file");
    CHECK(!parseRunFileName("execute-.run", stem, kind), "an empty token is not ours");
    CHECK(!parseRunFileName("execute-a_b.run", stem, kind), "only [A-Za-z0-9-] in the token");
    CHECK(!parseRunFileName("execute-x.run.bak", stem, kind), "another extension is not ours");
    CHECK(!parseRunFileName("intake-123-1-1.out", stem, kind), "the runner's files are not ours");
    CHECK(!parseRunFileName("execute-" + std::string(65, 'a') + ".run", stem, kind), "a token over 64 is not ours");
    CHECK(parseRunFileName("execute-" + std::string(64, 'a') + ".run", stem, kind), "64 is the limit");
    CHECK(runFileName("execute-x") == "execute-x.run" && runOutputName("execute-x") == "execute-x.json" &&
              runTempName("execute-x") == "execute-x.tmp",
          "the three names of a stem");

    const std::string fresh = newRunStem(std::chrono::system_clock::now());
    CHECK(isRunStem(fresh) && fresh.size() == std::string("execute-YYYYMMDD-HHMMSS-mmm").size(),
          "newRunStem: execute-YYYYMMDD-HHMMSS-mmm");

    std::string dir = mock::newDir("stems");
    auto now = std::chrono::system_clock::now();
    const std::string first = uniqueRunStem(dir, now);
    CHECK(first == newRunStem(now), "a free stem is used as it is");
    mock::writeFile(dir + "/" + runOutputName(first), "");
    const std::string second = uniqueRunStem(dir, now);
    CHECK(second == first + "-2" && isRunStem(second), "a taken stem gets -2");
    mock::writeFile(dir + "/" + runTempName(second), "");
    CHECK(uniqueRunStem(dir, now) == first + "-3", "a temp file takes its stem too");
}

// --- the run file ---

static void testRunFileRoundTrip() {
    g_context = "run-file";
    ProcessStartTime start{1794791491, 628172};
    RunFile f = sampleRun(4242, start, "execute-20261116-101500-123");
    const std::string text = formatRunFile(f);
    CHECK(!text.empty() && text.back() == '\n', "one JSON object and a newline");
    RunFile back;
    std::string error;
    CHECK(parseRunFile(text, back, error), "it parses back");
    CHECK(back.command == CliCommand::Execute && back.pid == 4242 && back.start == start, "command, pid, start");
    CHECK(back.ids == f.ids && back.rootPaths == f.rootPaths, "ids and root paths, aligned");
    CHECK(back.output == "execute-20261116-101500-123.json", "the output name");

    f.command = CliCommand::Resume;
    f.rootPaths.clear();
    CHECK(parseRunFile(formatRunFile(f), back, error) && back.command == CliCommand::Resume && back.rootPaths.empty(),
          "resume, without root paths");
    f.rootPaths = {"/odd \"quoted\" path/\\ and \xC3\xA9"};
    f.ids = {"itk_00000011"};
    CHECK(parseRunFile(formatRunFile(f), back, error) && back.rootPaths == f.rootPaths,
          "a root path with quotes, a backslash and UTF-8 survives");
}

static void testRunFileMalformed() {
    g_context = "run-file-malformed";
    RunFile f;
    std::string error;
    CHECK(parseRunFile(kGoodRun, f, error) && f.pid == 4242 && f.ids == v({"itk_00000010"}), "the base case parses");
    CHECK(parseFails("", "not a JSON object"), "empty");
    CHECK(parseFails("{\"format\":1", "not a JSON object"), "truncated");
    CHECK(parseFails("[1,2]", "not a JSON object"), "an array");
    CHECK(parseFails(withField(kGoodRun, "format", "2"), "format"), "format 2");
    CHECK(parseFails(kNoFormat, "format"), "no format");
    CHECK(parseFails(withField(kGoodRun, "command", "\"gc\""), "command"), "another command");
    CHECK(parseFails(withField(kGoodRun, "pid", "1"), "pid"), "pid 1 (launchd)");
    CHECK(parseFails(withField(kGoodRun, "pid", "0"), "pid"), "pid 0");
    CHECK(parseFails(withField(kGoodRun, "pid", "-5"), "pid"), "a negative pid");
    CHECK(parseFails(withField(kGoodRun, "pid", "\"4242\""), "pid"), "a pid as a string");
    CHECK(parseFails(withField(kGoodRun, "pid", "4242.5"), "pid"), "a fractional pid");
    CHECK(parseFails(withField(kGoodRun, "pid", "true"), "pid"), "a boolean pid");
    CHECK(parseFails(withField(kGoodRun, "pid", "99999999999"), "pid"), "a pid past int32");
    CHECK(parseFails(withField(kGoodRun, "start_sec", "0"), "start_sec"), "start_sec 0 (unknown)");
    CHECK(parseFails(kNoStartSec, "start_sec"), "no start_sec");
    CHECK(parseFails(withField(kGoodRun, "start_usec", "1000000"), "start_usec"), "start_usec past a second");
    CHECK(parseFails(withField(kGoodRun, "ids", "[]"), "ids"), "no ids");
    CHECK(parseFails(withField(kGoodRun, "ids", "\"itk_00000010\""), "ids"), "ids not an array");
    CHECK(parseFails(withField(kGoodRun, "ids", "[\"itk_00000010\",\"/income/dump\"]"), "sidecar id"),
          "a path among the ids");
    CHECK(parseFails(withField(kGoodRun, "output", "\"../x.json\""), "output"), "an output outside the folder");
    CHECK(parseFails(withField(kGoodRun, "output", "\"execute-x.run\""), "output"), "an output that is a run file");
    CHECK(parseFails(withField(kGoodRun, "output", "\"notes.json\""), "output"), "an output not of our form");
    CHECK(parseFails(kNoOutput, "output"), "no output");

    CHECK(parseRunFile(withField(kGoodRun, "ids", "[\"itk_00000010\",\"itk_00000010\",\"itk_0000000b\"]"), f, error) &&
              f.ids == v({"itk_00000010", "itk_0000000b"}),
          "repeated ids are kept once");
    std::string mismatched = std::string(kGoodRun);
    mismatched.insert(mismatched.size() - 1, R"(,"root_paths":["/a","/b"])");
    CHECK(parseRunFile(mismatched, f, error) && f.rootPaths.empty(),
          "root_paths of another length are ignored (optional)");
    std::string extra = std::string(kGoodRun);
    extra.insert(extra.size() - 1, R"(,"future":{"x":1})");
    CHECK(parseRunFile(extra, f, error), "unknown keys are ignored");
}

// The Execute sheet's follow-ups (swap_after, delete_after): written
// together when recorded, read back; an older build's file (neither key),
// one key alone or a key of another type gives no follow-ups and still
// parses; delete counts only with swap.
static void testRunFileFollowUps() {
    g_context = "run-file-follow-ups";
    ProcessStartTime start{1794791491, 628172};
    RunFile f = sampleRun(4242, start, "execute-f");
    std::string text = formatRunFile(f);
    CHECK(text.find("swap_after") == std::string::npos && text.find("delete_after") == std::string::npos,
          "not recorded (resume, tests): no keys written");
    RunFile back;
    std::string error;
    CHECK(parseRunFile(text, back, error) && !back.followUps.recorded, "and none read back");

    f.followUps = RunFollowUps{true, true, false};
    text = formatRunFile(f);
    CHECK(text.find("\"swap_after\":true") != std::string::npos &&
              text.find("\"delete_after\":false") != std::string::npos,
          "swap only: both keys, JSON booleans");
    CHECK(parseRunFile(text, back, error) && back.followUps.recorded && back.followUps.swap &&
              !back.followUps.deleteLocal,
          "swap only reads back");
    f.followUps = RunFollowUps{true, true, true};
    CHECK(parseRunFile(formatRunFile(f), back, error) && back.followUps.recorded && back.followUps.swap &&
              back.followUps.deleteLocal,
          "swap, then delete reads back");
    f.followUps = RunFollowUps{true, false, true};
    text = formatRunFile(f);
    CHECK(text.find("\"delete_after\":false") != std::string::npos, "delete without swap is written as off");
    CHECK(parseRunFile(text, back, error) && back.followUps.recorded && !back.followUps.swap &&
              !back.followUps.deleteLocal,
          "recorded, nothing to do");

    CHECK(parseRunFile(kGoodRun, back, error) && !back.followUps.recorded, "an older build's file: no follow-ups");
    auto with = [](const std::string &extra) {
        std::string json = kGoodRun;
        json.insert(json.size() - 1, extra);
        return json;
    };
    CHECK(parseRunFile(with(R"(,"swap_after":true)"), back, error) && !back.followUps.recorded,
          "swap_after alone: no follow-ups, still parses");
    CHECK(parseRunFile(with(R"(,"delete_after":true)"), back, error) && !back.followUps.recorded,
          "delete_after alone: no follow-ups");
    CHECK(parseRunFile(with(R"(,"swap_after":1,"delete_after":0)"), back, error) && !back.followUps.recorded,
          "numbers are not booleans: no follow-ups, still parses");
    CHECK(parseRunFile(with(R"(,"swap_after":"true","delete_after":"false")"), back, error) &&
              !back.followUps.recorded,
          "strings are not booleans");
    CHECK(parseRunFile(with(R"(,"swap_after":null,"delete_after":null)"), back, error) && !back.followUps.recorded,
          "null is not a choice");
    CHECK(parseRunFile(with(R"(,"swap_after":false,"delete_after":true)"), back, error) && back.followUps.recorded &&
              !back.followUps.swap && !back.followUps.deleteLocal,
          "a hand-written delete without swap reads as off");

    // The provisional file carries them, and so does its rewrite with the
    // pid (startRunOnQueue copies the provisional one).
    RunFile p;
    p.provisional = true;
    p.ids = {"itk_00000010"};
    p.output = runOutputName("execute-pf");
    p.followUps = RunFollowUps{true, true, true};
    CHECK(parseRunFile(formatRunFile(p), back, error) && back.provisional && back.followUps.deleteLocal,
          "a provisional run file keeps them");
    RunFile full = p;
    full.provisional = false;
    full.pid = 4242;
    full.start = start;
    CHECK(parseRunFile(formatRunFile(full), back, error) && !back.provisional && back.followUps.recorded &&
              back.followUps.swap && back.followUps.deleteLocal,
          "the full rewrite keeps them");

    // A leftover run, live or dead, comes back with them.
    std::string dir = mock::newDir("follow-ups");
    RunFile live = sampleRun(4242, start, "execute-fl");
    live.followUps = RunFollowUps{true, true, false};
    RunFile dead = sampleRun(4343, start, "execute-fd");
    dead.followUps = RunFollowUps{true, true, true};
    mock::writeFile(dir + "/execute-fl.run", formatRunFile(live));
    mock::writeFile(dir + "/execute-fl.json", "");
    mock::writeFile(dir + "/execute-fd.run", formatRunFile(dead));
    mock::writeFile(dir + "/execute-fd.json", "{\"ok\":true,\"data\":[],\"errors\":[]}\n");
    LeftoverScan scan =
        scanLeftoverRuns(dir, [](pid_t pid, const ProcessStartTime &) { return pid == 4242; });
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].file.followUps.recorded && scan.adopt[0].file.followUps.swap &&
              !scan.adopt[0].file.followUps.deleteLocal,
          "an adopted run keeps its choice");
    CHECK(scan.finish.size() == 1 && scan.finish[0].file.followUps.recorded &&
              scan.finish[0].file.followUps.deleteLocal,
          "a run to finish keeps its choice");
}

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

// A run file written before the spawn (no pid): its liveness is a process
// that still has the output open.
static void testProvisional() {
    g_context = "provisional";
    RunFile p;
    p.command = CliCommand::Execute;
    p.provisional = true;
    p.ids = {"itk_00000010"};
    p.rootPaths = {"/income/dump/Fixture Artist - Approved Album"};
    p.output = runOutputName("execute-p");
    const std::string text = formatRunFile(p);
    CHECK(text.find("\"pid\"") == std::string::npos && text.find("start_sec") == std::string::npos &&
              text.find("start_usec") == std::string::npos,
          "no pid and no start time on disk");
    RunFile back;
    std::string error;
    CHECK(parseRunFile(text, back, error) && back.provisional && back.pid == 0 && back.ids == p.ids &&
              back.rootPaths == p.rootPaths,
          "it parses back as provisional, with ids and root paths");
    CHECK(parseRunFile(kGoodRun, back, error) && !back.provisional, "a full run file is not provisional");
    CHECK(parseFails(R"({"format":1,"command":"execute","start_sec":1794791491,"start_usec":1,"ids":["itk_00000010"],"output":"execute-x.json"})",
                     "pid"),
          "a start time without a pid is malformed");
    CHECK(parseFails(R"({"format":1,"command":"execute","pid":4242,"ids":["itk_00000010"],"output":"execute-x.json"})",
                     "start_sec"),
          "a pid without a start time is malformed");
    CHECK(parseFails(R"({"format":1,"command":"execute","pid":null,"start_sec":null,"start_usec":null,"ids":["itk_00000010"],"output":"execute-x.json"})",
                     "pid"),
          "null is not absent");

    // The scan, with a stand-in for the writer lookup.
    std::string dir = mock::newDir("provisional");
    auto put = [&dir](const std::string &name, const std::string &content) { mock::writeFile(dir + "/" + name, content); };
    auto provisionalFor = [&p](const std::string &stem) {
        RunFile f = p;
        f.output = runOutputName(stem);
        return formatRunFile(f);
    };
    put("execute-gone.run", provisionalFor("execute-gone"));  // the CLI never started: no output
    put("execute-held.run", provisionalFor("execute-held"));
    put("execute-held.json", "");
    put("execute-ended.run", provisionalFor("execute-ended"));
    put("execute-ended.json", "{\"ok\":true,\"data\":[{\"id\":\"itk_00000010\"}],\"errors\":[]}\n");
    auto livenessAsked = std::make_shared<int>(0);
    LivenessCheck live = [livenessAsked](pid_t, const ProcessStartTime &) {
        (*livenessAsked)++;
        return true;
    };
    OutputWriterLookup writer = [](const std::string &path, pid_t &pid, ProcessStartTime &start) {
        if (path.size() < 18 || path.compare(path.size() - 18, 18, "/execute-held.json") != 0) return false;
        pid = 4242;
        start = ProcessStartTime{7, 8};
        return true;
    };
    LeftoverScan scan = scanLeftoverRuns(dir, live, writer);
    CHECK(*livenessAsked == 0, "a provisional run has no pid to check");
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == "execute-held" && scan.adopt[0].byOutput &&
              scan.adopt[0].file.pid == 4242 && scan.adopt[0].file.start == (ProcessStartTime{7, 8}) &&
              scan.adopt[0].file.ids == v({"itk_00000010"}),
          "one with a live writer is adopted with the writer's pid and start time");
    CHECK(scan.finish.size() == 1 && scan.finish[0].stem == "execute-ended" &&
              scan.finish[0].output.find("itk_00000010") != std::string::npos,
          "one with an output nobody writes is finished from its output");
    CHECK(scan.swept == v({"execute-gone.run"}) && !mock::fileExists(dir + "/execute-gone.run"),
          "one without an output never started: swept");
    CHECK(mock::fileExists(dir + "/execute-held.run") && mock::fileExists(dir + "/execute-held.json") &&
              mock::fileExists(dir + "/execute-ended.run"),
          "the others' files stay");
}

// --- liveness ---

static void testLiveness() {
    g_context = "liveness";
    ProcessStartTime me;
    CHECK(readProcessStartTime(getpid(), me) && me.seconds > 0, "this process's start time");
    CHECK(processIsLive(getpid(), me), "live: the pid exists and the start time matches");
    pid_t dead = deadPid();
    CHECK(dead > 0 && !processIsLive(dead, me), "dead: the pid is gone");
    ProcessStartTime later = me;
    later.seconds += 1;
    CHECK(!processIsLive(getpid(), later), "reused pid: another start time (seconds)");
    ProcessStartTime otherMicros = me;
    otherMicros.micros = (me.micros + 1) % 1000000;
    CHECK(!processIsLive(getpid(), otherMicros), "reused pid: another start time (microseconds)");
    ProcessStartTime ignored;
    CHECK(!readProcessStartTime(0, ignored) && !readProcessStartTime(-1, ignored), "no start time for 0 or -1");
    CHECK(!processIsLive(1, me), "launchd (another user's, or another start time) is never one of our runs");
}

// --- leftovers ---

static void testScan() {
    g_context = "scan";
    std::string dir = mock::newDir("scan");
    const pid_t livePid = 4242, deadPidValue = 4343;
    LivenessCheck live = [](pid_t pid, const ProcessStartTime &) { return pid == 4242; };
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

// --- results ---

static void testDetachedOutput() {
    g_context = "detached-output";
    EnvelopeResult ok = parseDetachedOutput("{\"ok\":true,\"data\":[{\"id\":\"itk_00000010\"}],\"errors\":[]}\n");
    CHECK(ok.outcome == CliOutcome::Ok && idsInData(ok.data) == v({"itk_00000010"}), "ok true: exit 0, Ok");
    EnvelopeResult failed = parseDetachedOutput(
        "{\"ok\":false,\"data\":null,\"errors\":[{\"code\":\"E_VERIFY\",\"msg\":\"verify failed\",\"path\":\"/x\"}]}");
    CHECK(failed.outcome == CliOutcome::Failed && failed.errors.size() == 1 && failed.errors[0].code == "E_VERIFY",
          "ok false, data null: exit 2, Failed");
    EnvelopeResult emptyFailed = parseDetachedOutput(
        "{\"ok\":false,\"data\":[],\"errors\":[{\"code\":\"E_VERIFY\",\"msg\":\"verify failed\",\"path\":\"/x\"}]}");
    CHECK(emptyFailed.outcome == CliOutcome::Failed,
          "ok false, data []: exit 2, Failed (as parseEnvelope accepts for our own child)");
    CHECK(parseEnvelope("{\"ok\":false,\"data\":[],\"errors\":[{\"code\":\"E_VERIFY\",\"msg\":\"m\",\"path\":\"/x\"}]}", 2)
                  .outcome == emptyFailed.outcome,
          "the same outcome as our own child's exit 2");
    EnvelopeResult partial = parseDetachedOutput(
        "{\"ok\":false,\"data\":[{\"id\":\"itk_00000010\"}],\"errors\":[{\"code\":\"E_VERIFY\",\"msg\":\"m\",\"path\":null}]}");
    CHECK(partial.outcome == CliOutcome::Partial && idsInData(partial.data) == v({"itk_00000010"}),
          "ok false with data: exit 1, Partial");
    CHECK(parseDetachedOutput("").outcome == CliOutcome::NoCli, "empty: E_NO_CLI");
    CHECK(parseDetachedOutput("  \n").outcome == CliOutcome::NoCli, "blank: E_NO_CLI");
    CHECK(parseDetachedOutput("{\"ok\":true,\"data\":[").outcome == CliOutcome::NoCli, "truncated: E_NO_CLI");
    CHECK(parseDetachedOutput("[]").outcome == CliOutcome::NoCli, "a bare array: E_NO_CLI");
    CHECK(parseDetachedOutput("{\"ok\":true,\"data\":[],\"errors\":[{\"code\":\"E_X\",\"msg\":\"\",\"path\":null}]}")
                  .outcome == CliOutcome::NoCli,
          "ok true with errors: E_NO_CLI (the usual mismatch rule)");
    EnvelopeResult unreadable = parseDetachedOutput("{}", "no output file");
    CHECK(unreadable.outcome == CliOutcome::NoCli && !unreadable.errors.empty() &&
              unreadable.errors[0].msg.find("no output file") != std::string::npos,
          "an unreadable output: E_NO_CLI naming why");
}

static void testSummarizeRun() {
    g_context = "summarize-run";
    std::vector<MutationRoot> roots = {{"itk_00000011", "/income/dump/Fixture Artist - Placing Album", IntakeStatus::Unknown},
                                       {"itk_00000010", "/income/dump/Fixture Artist - Approved Album", IntakeStatus::Unknown}};
    EnvelopeResult both = parseEnvelope(
        R"({"ok":true,"data":[{"id":"itk_00000011","root_path":"/income/dump/Fixture Artist - Placing Album","resumed":"reverted_to_approved"},)"
        R"({"id":"itk_00000010","root_path":"/income/dump/Fixture Artist - Approved Album","resumed":"completed","target_path":"/lib/x"}],"errors":[]})",
        0);
    RunSummary s = summarizeRun(CliCommand::Resume, roots, both);
    CHECK(s.reverted == v({"itk_00000011"}), "the reverted root is a failure");
    CHECK(s.outcome.succeeded == v({"itk_00000010"}), "the completed root succeeded");
    CHECK(s.outcome.rootErrors.size() == 1 && s.outcome.rootErrors[0].first == "itk_00000011" &&
              s.outcome.rootErrors[0].second == std::string("resume: ") + kResumeRevertedText,
          "its tooltip: resume: reverted to approved ...");
    CHECK(s.outcome.isError && s.outcome.consoleLine.rfind("resume: done for 1 of 2 roots; reverted to approved", 0) == 0,
          "console: done for 1 of 2 roots; reverted to approved ...");

    std::vector<MutationRoot> one = {roots[0]};
    EnvelopeResult onlyReverted = parseEnvelope(
        R"({"ok":true,"data":[{"id":"itk_00000011","root_path":"/income/dump/Fixture Artist - Placing Album","resumed":"reverted_to_approved"}],"errors":[]})",
        0);
    RunSummary r = summarizeRun(CliCommand::Resume, one, onlyReverted);
    CHECK(r.reverted == v({"itk_00000011"}) && r.outcome.succeeded.empty(), "only reverted: no success");
    CHECK(r.outcome.consoleLine == std::string("resume failed for 1 root: ") + kResumeRevertedText + " (itk_00000011)",
          "console: resume failed for 1 root: reverted to approved ...");

    EnvelopeResult foreign = parseEnvelope(
        R"({"ok":true,"data":[{"id":"itk_00000011","resumed":"completed"},{"id":"itk_000000ff","resumed":"reverted_to_approved"}],"errors":[]})",
        0);
    RunSummary f = summarizeRun(CliCommand::Resume, one, foreign);
    CHECK(f.reverted.empty() && f.outcome.succeeded == v({"itk_00000011"}) && !f.outcome.isError &&
              f.outcome.consoleLine == "resume: done for 1 root",
          "a reverted row for a root this run did not name is dropped, never broadcast");

    EnvelopeResult executeOk = parseEnvelope(
        R"({"ok":true,"data":[{"id":"itk_00000010","root_path":"/income/dump/Fixture Artist - Approved Album","resumed":"reverted_to_approved"}],"errors":[]})",
        0);
    RunSummary e = summarizeRun(CliCommand::Execute, {roots[1]}, executeOk);
    CHECK(e.reverted.empty() && e.outcome.consoleLine == "execute: done for 1 root",
          "execute rows are never read as resume rows");

    EnvelopeResult executeFailed = parseEnvelope(
        R"({"ok":false,"data":null,"errors":[{"code":"E_VERIFY","msg":"verify failed: hash","path":"/income/dump/Fixture Artist - Approved Album"}]})",
        2);
    RunSummary ef = summarizeRun(CliCommand::Execute, {roots[1]}, executeFailed);
    CHECK(ef.outcome.rootErrors.size() == 1 &&
              ef.outcome.rootErrors[0].second == "execute: Verification failed: verify failed: hash" &&
              ef.outcome.consoleLine == "execute failed for 1 root: Verification failed: verify failed: hash "
                                        "(/income/dump/Fixture Artist - Approved Album)",
          "an execute failure: the B6 texts");
}

// --- the tracker ---

static void testTracker() {
    g_context = "tracker";
    ExecuteTracker t;
    CHECK(t.empty() && t.liveRunIds().empty(), "empty");
    CHECK(!t.begin("execute-a", CliCommand::Execute, {}), "no run without ids");
    CHECK(t.begin("execute-a", CliCommand::Execute, {"itk_00000010", "itk_0000000b"}, {"/a", "/b"}), "begin");
    CHECK(!t.begin("execute-a", CliCommand::Execute, {"itk_00000010"}), "a stem once");
    const TrackedRun *a = t.find("execute-a");
    CHECK(a != nullptr && a->state == RunState::Starting && a->pid == 0 && a->rootPaths == v({"/a", "/b"}), "Starting");
    CHECK(!t.exited("execute-a"), "Starting cannot exit (it never ran)");
    CHECK(t.spawned("execute-a", 4242, ProcessStartTime{1, 2}), "spawned");
    CHECK(t.find("execute-a")->state == RunState::Running && t.find("execute-a")->pid == 4242, "Running with a pid");
    CHECK(!t.spawned("execute-a", 4243, ProcessStartTime{}), "spawned once");

    RunFile adopted;
    adopted.command = CliCommand::Resume;
    adopted.pid = 5151;
    adopted.start = ProcessStartTime{3, 4};
    adopted.ids = {"itk_00000011", "itk_00000010"};
    adopted.output = "execute-b.json";
    CHECK(t.adopt("execute-b", adopted), "adopt");
    CHECK(!t.adopt("execute-b", adopted), "adopt a stem once");
    CHECK(t.find("execute-b")->state == RunState::Adopted && t.find("execute-b")->command == CliCommand::Resume,
          "Adopted, its command kept");
    CHECK(t.liveRunIds() == v({"itk_00000010", "itk_0000000b", "itk_00000011"}), "live roots: every run's, once");
    CHECK(t.exited("execute-b") && t.find("execute-b")->state == RunState::Exited, "Adopted -> Exited");
    CHECK(!t.exited("execute-b"), "exits once");
    CHECK(t.liveRunIds().size() == 3, "an exited run's roots stay live until its result is applied");
    CHECK(t.exited("execute-a"), "Running -> Exited");
    CHECK(t.remove("execute-a") && t.remove("execute-b") && t.empty(), "removed");
    CHECK(!t.remove("execute-a") && !t.spawned("execute-zz", 1, ProcessStartTime{}), "unknown stems");
    CHECK(t.begin("execute-c", CliCommand::Execute, {"itk_00000010"}) && t.remove("execute-c"),
          "a run can be removed while Starting (refused, spawn failed)");

    CHECK(t.begin("execute-d", CliCommand::Execute, {"itk_00000010"}, {}, RunFollowUps{true, true, true}) &&
              t.find("execute-d")->followUps.recorded && t.find("execute-d")->followUps.deleteLocal,
          "an own run keeps the sheet's choice");
    CHECK(t.begin("execute-e", CliCommand::Execute, {"itk_0000000b"}) && !t.find("execute-e")->followUps.recorded,
          "no choice given: none");
    RunFile withChoice = adopted;
    withChoice.followUps = RunFollowUps{true, true, false};
    CHECK(t.adopt("execute-f", withChoice) && t.find("execute-f")->followUps.recorded &&
              t.find("execute-f")->followUps.swap && !t.find("execute-f")->followUps.deleteLocal,
          "an adopted run keeps the run file's choice");
    CHECK(t.adopt("execute-g", adopted) && !t.find("execute-g")->followUps.recorded,
          "an adopted run of an older build has none");
}

// --- ProcessExitWatch ---

static void testExitWatch() {
    g_context = "exit-watch";
    // A child of ours: reported once, and reaped by the watch.
    pid_t child = spawnSleep("0.3");
    ProcessStartTime start;
    CHECK(child > 0 && readProcessStartTime(child, start), "a sleeping child");
    auto fired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    {
        ProcessExitWatch watch(child, start, g_queue, [fired, sem]() {
            (*fired)++;
            dispatch_semaphore_signal(sem);
        });
        CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0,
              "its exit is reported");
        dispatch_sync(g_queue, ^{});
    }
    CHECK_EQ(fired->load(), 1, "once");
    int status = 0;
    CHECK(waitpid(child, &status, WNOHANG) == -1 && errno == ECHILD, "reaped: no zombie left");

    // A pid that is already gone: reported at once.
    pid_t dead = deadPid();
    auto deadFired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t deadSem = dispatch_semaphore_create(0);
    auto t0 = mock::Clock::now();
    ProcessExitWatch deadWatch(dead, start, g_queue, [deadFired, deadSem]() {
        (*deadFired)++;
        dispatch_semaphore_signal(deadSem);
    });
    CHECK(dispatch_semaphore_wait(deadSem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0 &&
              mock::secondsSince(t0) < 3,
          "a dead pid is reported at once");

    // A live pid with another start time (a reused pid): reported at once,
    // and never waited for.
    pid_t other = spawnSleep("5");
    auto otherFired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t otherSem = dispatch_semaphore_create(0);
    ProcessStartTime wrong{1, 0};
    t0 = mock::Clock::now();
    {
        ProcessExitWatch reused(other, wrong, g_queue, [otherFired, otherSem]() {
            (*otherFired)++;
            dispatch_semaphore_signal(otherSem);
        });
        CHECK(dispatch_semaphore_wait(otherSem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0 &&
                  mock::secondsSince(t0) < 3,
              "another start time: reported at once, not after the 5 s sleep");
        dispatch_sync(g_queue, ^{});
    }
    CHECK(::kill(other, 0) == 0, "and never signalled");
    ::kill(other, SIGKILL);
    while (waitpid(other, &status, 0) < 0 && errno == EINTR) {
    }

    // Cancelled before the exit: never reported.
    pid_t cancelled = spawnSleep("0.3");
    ProcessStartTime cancelledStart;
    readProcessStartTime(cancelled, cancelledStart);
    auto cancelledFired = std::make_shared<std::atomic<int>>(0);
    {
        ProcessExitWatch watch(cancelled, cancelledStart, g_queue, [cancelledFired]() { (*cancelledFired)++; });
        watch.cancel();
    }
    usleep(800 * 1000);
    dispatch_sync(g_queue, ^{});
    CHECK_EQ(cancelledFired->load(), 0, "a cancelled watch never reports");
    CHECK(waitpid(cancelled, &status, 0) == cancelled, "the cancelled watch did not reap it");
}

// --- an adopted run of the mock, end to end ---

static void testAdoptedMockRun() {
    g_context = "adopted-run";
    std::string state = mock::setupState();
    CHECK(!state.empty(), "mock state set up");
    mock::writeFile(state + "/execute.start", "approved-placing\n");
    mock::writeFile(state + "/execute.next", "approved-placed\n");
    mock::setMode(state, "execute", "slow-real 1.5");
    std::string dir = mock::newDir("cache");
    const std::string stem = "execute-adopt-1";
    const std::string out = dir + "/" + runOutputName(stem);

    // The way an earlier foobar2000 left it: an orphan in its own process
    // group (set -m), stdout to the run's output file, not our child.
    std::string pidText;
    int rc = mock::runCapture({"/bin/sh", "-c",
                               "set -m; \"$0\" execute itk_00000010 --json > \"$1\" 2>/dev/null < /dev/null & echo $!",
                               mock::mockPath(), out},
                              mock::mockEnv(state), pidText);
    const pid_t pid = (pid_t)atoi(pidText.c_str());
    CHECK(rc == 0 && pid > 1, "the orphan mock started");
    ProcessStartTime start;
    CHECK(readProcessStartTime(pid, start), "its start time");
    struct proc_bsdinfo info;
    memset(&info, 0, sizeof info);
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, (int)sizeof info) == (int)sizeof info &&
        (pid_t)info.pbi_pgid == pid) {
        mock::trackGroup(pid, pid);
    }
    RunFile file;
    file.command = CliCommand::Execute;
    file.pid = pid;
    file.start = start;
    file.ids = {"itk_00000010"};
    file.rootPaths = {state + "/root/income/dump/Fixture Artist - Approved Album"};
    file.output = runOutputName(stem);
    std::string error;
    CHECK(writeRunFile(dir, stem, file, error), "its run file");

    LeftoverScan scan = scanLeftoverRuns(dir, processIsLive);
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == stem && scan.finish.empty() && scan.swept.empty(),
          "the live run is adopted, its files kept");
    const std::string sidecar = state + "/root/income/dump/Fixture Artist - Approved Album/.intake.json";
    CHECK(mock::waitUntil([&] { return mock::readFile(sidecar).find("\"status\": \"placing\"") != std::string::npos; },
                          5.0),
          "while it runs the sidecar says placing (execute.start)");

    auto fired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    auto watch = std::make_unique<ProcessExitWatch>(pid, start, g_queue, [fired, sem]() {
        (*fired)++;
        dispatch_semaphore_signal(sem);
    });
    CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC)) == 0,
          "the adopted run's exit is reported (a PROC source on a pid that is not our child)");
    watch.reset();
    int status = 0;
    CHECK(waitpid(pid, &status, WNOHANG) == -1 && errno == ECHILD, "not our child: waitpid says ECHILD");
    CHECK(mock::readFile(sidecar).find("\"status\": \"placed\"") != std::string::npos, "the sidecar ends placed");

    std::string text;
    CHECK(readRunOutput(dir, runOutputName(stem), text, error), "its output is read");
    EnvelopeResult envelope = parseDetachedOutput(text, error);
    CHECK(envelope.outcome == CliOutcome::Ok && idsInData(envelope.data) == v({"itk_00000010"}),
          "parsed without an exit code: Ok");
    std::vector<MutationRoot> roots = {{"itk_00000010", file.rootPaths[0], IntakeStatus::Unknown}};
    RunSummary summary = summarizeRun(CliCommand::Execute, roots, envelope);
    CHECK(summary.outcome.consoleLine == "execute: done for 1 root" && summary.outcome.rootErrors.empty(),
          "execute: done for 1 root");

    // Found dead by a later scan (the run ended while foobar2000 was away).
    LeftoverScan later = scanLeftoverRuns(dir, processIsLive);
    CHECK(later.adopt.empty() && later.finish.size() == 1 && later.finish[0].output == text,
          "a later session finishes it from its output");
    CHECK_EQ(deleteRunFiles(dir, stem), 2, "then both files are deleted");
    CHECK(mock::listDir(dir).empty(), "nothing left in the folder");
    std::string log = mock::callsLog(state);
    CHECK(log.find("execute\titk_00000010\t--json\n") != std::string::npos, "calls.log: execute itk_00000010 --json");
}

// Tag writes: the tagwrite- stem and its run file.
static void testTagWriteRuns() {
    g_context = "tagwrite-runs";
    std::string stem;
    RunFileKind kind;
    CHECK(parseRunFileName("tagwrite-20261209-101500-123.run", stem, kind) && kind == RunFileKind::Run &&
              stem == "tagwrite-20261209-101500-123" && isTagWriteStem(stem) && isRunStem(stem),
          "a tagwrite run file");
    CHECK(!isTagWriteStem("execute-x") && isRunStem("execute-x"), "execute stems are not tag stems");
    CHECK(!parseRunFileName("tagwrite-.json", stem, kind), "an empty token is not ours");
    CHECK(!parseRunFileName("tagchoices-3.json", stem, kind), "the choices file is not a run file");
    const auto now = std::chrono::system_clock::now();
    const std::string fresh = newRunStem(now, kTagWriteRunPrefix);
    CHECK(isTagWriteStem(fresh) && fresh.size() == std::string("tagwrite-YYYYMMDD-HHMMSS-mmm").size(),
          "newRunStem with the tag prefix");
    std::string dir = mock::newDir("tagstems");
    const std::string first = uniqueRunStem(dir, now, kTagWriteRunPrefix);
    mock::writeFile(dir + "/" + runFileName(first), "");
    CHECK(uniqueRunStem(dir, now, kTagWriteRunPrefix) == first + "-2", "a taken tag stem gets -2");

    for (TagWriteForm form : {TagWriteForm::Store, TagWriteForm::Write, TagWriteForm::Undo, TagWriteForm::Clear,
                              TagWriteForm::Recover}) {
        TagWriteForm back = TagWriteForm::Store;
        CHECK(parseTagWriteFormWord(tagWriteFormWord(form), back) && back == form, tagWriteFormWord(form));
    }
    TagWriteForm ignored;
    CHECK(!parseTagWriteFormWord("all-better", ignored), "no other form word");

    RunFile f;
    f.command = CliCommand::TagApply;
    f.tagForm = TagWriteForm::Undo;
    f.pid = 4242;
    f.start = ProcessStartTime{1794791491, 5};
    f.ids = {"itk_00000012"};
    f.undoId = "u_000000120001";
    f.label = "Fixture Artist â Fixture Album";
    f.output = runOutputName("tagwrite-a");
    const std::string text = formatRunFile(f);
    CHECK(text.find("\"command\":\"tag-apply\"") != std::string::npos && text.find("\"form\":\"undo\"") != std::string::npos,
          "command and form written");
    RunFile back;
    std::string error;
    CHECK(parseRunFile(text, back, error) && back.command == CliCommand::TagApply && back.tagForm == TagWriteForm::Undo &&
              back.ids == f.ids && back.undoId == f.undoId && back.label == f.label && back.releaseDir.empty(),
          "a tag run file parses back");

    f.tagForm = TagWriteForm::Write;
    f.ids.clear();
    f.releaseDir = "/Volumes/music/fixture-library/Fixture Artist/Fixture Album";
    CHECK(parseRunFile(formatRunFile(f), back, error) && back.ids.empty() && back.releaseDir == f.releaseDir &&
              back.undoId.empty(),
          "by release dir, no undo id outside the undo form");
    f.releaseDir.clear();
    CHECK(!parseRunFile(formatRunFile(f), back, error) && error.find("ids") != std::string::npos,
          "neither an id nor a release dir");
    f.ids = {"itk_00000012", "itk_00000013"};
    CHECK(!parseRunFile(formatRunFile(f), back, error), "two ids: one release only");
    f.ids = {"itk_00000012"};
    f.output = runOutputName("execute-a");
    CHECK(!parseRunFile(formatRunFile(f), back, error) && error.find("execute-") != std::string::npos,
          "a tag-apply run naming an execute- output");
    RunFile ex = sampleRun(4242, ProcessStartTime{1794791491, 5}, "tagwrite-b");
    CHECK(!parseRunFile(formatRunFile(ex), back, error) && error.find("tagwrite-") != std::string::npos,
          "an execute run naming a tagwrite- output");
    const char *kTag = R"({"format":1,"command":"tag-apply","form":"write","pid":4242,"start_sec":1794791491,)"
                       R"("start_usec":5,"ids":["itk_00000012"],"output":"tagwrite-x.json"})";
    CHECK(parseRunFile(kTag, back, error), "the base tag run parses");
    CHECK(parseFails(withField(kTag, "form", "\"all-better\""), "form"), "an unknown form");
    CHECK(parseFails(withField(kTag, "form", "3"), "form"), "a form that is not a string");
    std::string relative = std::string(kTag);
    relative.insert(relative.size() - 1, R"(,"release_dir":"music/x")");
    CHECK(parseFails(relative, "release_dir"), "a relative release dir");

    // The scan handles both stems; a tag run is adopted or finished as an
    // execute run is, and keeps its fields.
    std::string scanDir = mock::newDir("tagscan");
    LivenessCheck live = [](pid_t pid, const ProcessStartTime &) { return pid == 4242; };
    RunFile liveTag = f;
    liveTag.output = runOutputName("tagwrite-live");
    mock::writeFile(scanDir + "/tagwrite-live.run", formatRunFile(liveTag));
    mock::writeFile(scanDir + "/tagwrite-live.json", "");
    RunFile deadTag = f;
    deadTag.pid = 4343;
    deadTag.tagForm = TagWriteForm::Store;
    deadTag.output = runOutputName("tagwrite-dead");
    mock::writeFile(scanDir + "/tagwrite-dead.run", formatRunFile(deadTag));
    mock::writeFile(scanDir + "/tagwrite-dead.json", "{\"ok\":true,\"data\":{},\"errors\":[]}");
    mock::writeFile(scanDir + "/tagwrite-orphan.json", "{}");
    mock::writeFile(scanDir + "/tagchoices-7.json", "{}");
    LeftoverScan scan = scanLeftoverRuns(scanDir, live);
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == "tagwrite-live" &&
              scan.adopt[0].file.command == CliCommand::TagApply && scan.adopt[0].file.tagForm == TagWriteForm::Write,
          "a live tag run is adopted");
    CHECK(scan.finish.size() == 1 && scan.finish[0].stem == "tagwrite-dead" &&
              scan.finish[0].file.tagForm == TagWriteForm::Store && !scan.finish[0].output.empty(),
          "a dead tag run is finished with its output");
    CHECK(scan.swept.size() == 1 && scan.swept[0] == "tagwrite-orphan.json", "an orphan tag output is swept");
    CHECK(mock::fileExists(scanDir + "/tagchoices-7.json"), "a choices file is not the scan's");
}

// What the names, the scan and the summary do at their edges.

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
        CHECK(newRunStem(std::chrono::system_clock::time_point(milliseconds(ms))) == want, want);
    }
}

static void testStemsTaken() {
    g_context = "stems-taken";
    const std::string dir = mock::newDir("stems-taken");
    const auto now = std::chrono::system_clock::time_point(std::chrono::milliseconds(1767323045006LL));
    const std::string first = newRunStem(now);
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

static void testScanTexts() {
    g_context = "scan-texts";
    const std::string dir = mock::newDir("scan-texts");
    auto put = [&dir](const std::string &name, const std::string &content) { mock::writeFile(dir + "/" + name, content); };
    const ProcessStartTime start{1794791491, 1};
    LivenessCheck dead = [](pid_t, const ProcessStartTime &) { return false; };
    put("execute-a.json", "{}");
    put("execute-a.tmp", "{}");
    put("execute-b.run", "{\"format\":2}");
    put("execute-b.json", "");
    put("execute-b.tmp", "");
    RunFile other = sampleRun(4343, start, "execute-c");
    other.output = "execute-elsewhere.json";
    put("execute-c.run", formatRunFile(other));
    put("execute-d.run", std::string(64 * 1024 + 1, ' '));
    RunFile early = sampleRun(0, ProcessStartTime{}, "execute-e");
    early.provisional = true;
    put("execute-e.run", formatRunFile(early));
    put("execute-f.run", formatRunFile(sampleRun(4343, start, "execute-f")));
    put("execute-f.tmp", "");
    std::string padded = formatRunFile(sampleRun(4343, start, "execute-g"));
    padded.resize(64 * 1024, ' ');
    put("execute-g.run", padded);
    symlink((dir + "/execute-g.run").c_str(), (dir + "/execute-g.json").c_str());
    const LeftoverScan scan = scanLeftoverRuns(dir, dead, nullptr);
    const std::vector<std::string> notes = {
        "execute-a.json: an output file with no run file",
        "execute-a.tmp: a temporary file with no run file",
        "execute-b.run: unusable run file (format is not 1)",
        "execute-b.json: the output of an unusable run file (format is not 1)",
        "execute-b.tmp: a temporary file of an unusable run file (format is not 1)",
        "execute-c.run: unusable run file (it names another output file (execute-elsewhere.json))",
        "execute-d.run: unusable run file (larger than 65536 bytes)",
        "execute-e.run: a run file written before a start that never happened (no output)",
        "execute-f.tmp: a stale temporary file next to its run file",
    };
    CHECK(scan.notes == notes, "each deleted name and why, by stem: run file, output, temp file");
    CHECK(scan.finish.size() == 2 && scan.finish[0].stem == "execute-f" && scan.finish[1].stem == "execute-g" &&
              scan.finish[1].outputError == "no output file",
          "a run file of 64 KB is read; a link is no output");

    CHECK(scanLeftoverRuns(dir + "/execute-f.run", dead, nullptr).error ==
              "cannot list " + dir + "/execute-f.run: Not a directory",
          "a folder that can't be listed is an error");

    // An ended provisional run without a way to look for its writer.
    put("execute-e.run", formatRunFile(early));
    put("execute-e.json", "{}");
    const LeftoverScan blind = scanLeftoverRuns(dir, nullptr, nullptr);
    CHECK(blind.adopt.empty() && blind.finish.size() == 3 && blind.finish[0].output == "{}",
          "without the checks every run counts as ended");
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

static void testSummarizeOddRows() {
    g_context = "summarize-odd-rows";
    const std::vector<MutationRoot> roots = {{"itk_00000011", "/income/A", IntakeStatus::Unknown},
                                             {"itk_00000010", "/income/B", IntakeStatus::Unknown},
                                             {"itk_00000012", "/income/C", IntakeStatus::Unknown}};
    const EnvelopeResult partial = parseEnvelope(
        R"({"ok":false,"data":[{"id":"itk_00000011","resumed":"reverted_to_approved"},7,)"
        R"({"id":"itk_00000011","resumed":"reverted_to_approved"},{"resumed":"reverted_to_approved"},)"
        R"({"id":"itk_00000010","resumed":true}],"errors":[{"code":"E_VERIFY","msg":"bad","path":"/income/C"}]})",
        1);
    const RunSummary s = summarizeRun(CliCommand::Resume, roots, partial);
    CHECK(s.reverted == v({"itk_00000011"}), "a repeated row counts once, one without an id not at all");
    CHECK(s.outcome.succeeded == v({"itk_00000010"}) && s.outcome.rootErrors.size() == 2, "beside an error of the CLI's");
    CHECK(partial.data.asArray() && partial.data.asArray()->size() == 5 && partial.errors.size() == 1,
          "the reply itself is left as it was");

    const EnvelopeResult none = parseDetachedOutput("", "gone");
    CHECK(summarizeRun(CliCommand::Resume, roots, none).reverted.empty(), "no reply: nothing reverted");
}

int main() {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        g_queue = dispatch_queue_create("intake.tests.tracker", DISPATCH_QUEUE_SERIAL);
        testNames();
        testRunFileRoundTrip();
        testRunFileMalformed();
        testRunFileFollowUps();
        testRunFileWrite();
        testProvisional();
        testLiveness();
        testScan();
        testDetachedOutput();
        testSummarizeRun();
        testTracker();
        testExitWatch();
        testAdoptedMockRun();
        testTagWriteRuns();
        testStemTime();
        testStemsTaken();
        testScanTexts();
        testOutputRead();
        testWriteErrors();
        testSummarizeOddRows();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
