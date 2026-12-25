//
//  IntakeExecuteTrackerTests.cpp
//  foo_jl_intake
//
//  The run tracker (IntakeExecuteTracker): the stem of a new run and its
//  files, the leftover scan (adopt, finish, sweep, foreign files untouched),
//  detached output parsing without an exit code, the resume
//  "reverted_to_approved" rule and the tracker states. The disk is a map
//  here; the Mac's has its own tests (IntakeRunFilesTests).
//

#include "intake/IntakeExecuteTracker.h"
#include "common/tests/Fakes.h"
#include "intake/tests/Suite.h"

#include <map>
#include <memory>
#include <set>

using namespace jl::intake;

namespace {

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

// One folder with files, and with others that are no files (folders, links).
struct FakeFiles final : RunFileAccess {
    explicit FakeFiles(std::string prefix = "/cache/") : folder(std::move(prefix)) {}

    std::string folder;
    std::map<std::string, std::string> files;
    std::set<std::string> others;
    std::string listError, writeError;
    std::vector<std::string> asked;  // isFile and remove

    void put(const std::string &name, const std::string &text) { files[folder + name] = text; }
    bool has(const std::string &name) const { return files.count(folder + name) != 0; }

    bool list(const std::string &, std::vector<std::string> &names, std::string &error) override {
        error = listError;
        if (!error.empty()) return false;
        // Last name first: the order of a folder says nothing.
        for (auto it = files.rbegin(); it != files.rend(); ++it) names.push_back(it->first.substr(folder.size()));
        for (const std::string &path : others) names.push_back(path.substr(folder.size()));
        return true;
    }
    bool exists(const std::string &path) override { return files.count(path) != 0 || others.count(path) != 0; }
    bool isFile(const std::string &path) override {
        asked.push_back(path);
        return files.count(path) != 0;
    }
    bool read(const std::string &path, size_t cap, std::string &text, std::string &error) override {
        text.clear();
        const auto it = files.find(path);
        if (it == files.end()) error = "cannot open";
        else if (it->second.size() > cap) error = "larger than " + std::to_string(cap) + " bytes";
        else text = it->second;
        return it != files.end() && it->second.size() <= cap;
    }
    bool replace(const std::string &dir, const std::string &path, const std::string &temp, const std::string &text,
                 std::string &error) override {
        asked = {dir, path, temp};
        error = writeError;
        if (error.empty()) files[path] = text;
        return error.empty();
    }
    bool remove(const std::string &path) override {
        asked.push_back(path);
        return files.erase(path) != 0;
    }
};

RunFile sampleRun(std::int64_t pid, ProcessStartTime start, const std::string &stem) {
    RunFile f;
    f.command = CliCommand::Execute;
    f.pid = pid;
    f.start = start;
    f.ids = {"itk_00000010", "itk_0000000b"};
    f.rootPaths = {"/income/dump/Fixture Artist - Approved Album", "/income/dump/Fixture Artist - Resolved Album"};
    f.output = runOutputName(stem);
    return f;
}

bool only4242(std::int64_t pid, const ProcessStartTime &) {
    return pid == 4242;
}

} // namespace

// --- the files ---

TEST(uniqueStems) {
    g_context = "unique-stems";
    FakeFiles files;
    const jl::WallTime now{std::chrono::milliseconds(1767323045006LL)};
    const jl::FixedCalendar utc;
    const auto stem = [&] { return uniqueRunStem(files, "/cache", now, utc, kRunFilePrefix, kPosix); };
    const std::string first = "execute-20260102-030405-006";
    CHECK_EQ(stem(), first, "a free stem is used as it is");
    files.put(runOutputName(first), "");
    CHECK_EQ(stem(), first + "-2", "a taken stem gets -2");
    files.put(runTempName(first + "-2"), "");
    CHECK_EQ(stem(), first + "-3", "a temp file takes its stem too");
    files.others.insert("/cache/" + runFileName(first + "-3"));
    CHECK_EQ(stem(), first + "-4", "so does anything else of the name");
    for (int n = 4; n <= 99; n++) files.put(runFileName(first + "-" + std::to_string(n)), "");
    CHECK_EQ(stem(), first + "-100", "after 99 taken ones");
    files.put(runFileName(first + "-100"), "");
    CHECK_EQ(stem(), first + "-100", "the last is returned, taken or not");
    CHECK_EQ(uniqueRunStem(files, "/cache", now, utc, kTagWriteRunPrefix, kPosix), "tagwrite-20260102-030405-006",
             "a tag write's stems are their own");
}

TEST(filesOnDisk) {
    g_context = "files-on-disk";
    FakeFiles files;
    const RunFile run = sampleRun(4242, ProcessStartTime{1794791491, 5}, "execute-a");
    std::string error, text;
    CHECK(writeRunFile(files, "/cache", "execute-a", run, error, kPosix), "written");
    CHECK(files.asked == v({"/cache", "/cache/execute-a.run", "/cache/execute-a.tmp"}), "through its temp file");
    CHECK(files.files["/cache/execute-a.run"] == formatRunFile(run), "its text");
    CHECK(!writeRunFile(files, "/cache", "notes", run, error, kPosix) && error == "not a run stem: notes",
          "only run stems");
    files.writeError = "cannot sync";
    CHECK(!writeRunFile(files, "/cache", "execute-b", run, error, kPosix) && error == "cannot sync", "why it failed");
    files.writeError.clear();

    files.put("execute-a.json", "{}");
    CHECK(readRunOutput(files, "/cache/", "execute-a.json", text, error, kPosix) && text == "{}",
          "the output, in a folder that ends in a slash");
    CHECK(!readRunOutput(files, "/cache", "execute-b.json", text, error, kPosix) && error == "cannot open", "no output");
    files.put("execute-b.json", std::string((size_t(32) << 20) + 1, ' '));
    CHECK(!readRunOutput(files, "/cache", "execute-b.json", text, error, kPosix) &&
              error == "larger than 33554432 bytes",
          "over 32 MB");
    files.files.erase("/cache/execute-b.json");

    CHECK_EQ(deleteRunFiles(files, "/cache", "execute-a", kPosix), 2, "the run file and its output");
    CHECK(files.files.empty(), "are gone");
    files.asked.clear();
    CHECK_EQ(deleteRunFiles(files, "/cache", "../execute-a", kPosix), 0, "no path instead of a stem");
    CHECK(files.asked.empty(), "and nothing is asked of the disk");

    const RunFileStore store = runFileStore(files, kPosix);
    CHECK(store.write("/cache", "tagwrite-a", run, error) && files.has("tagwrite-a.run"), "the store writes");
    store.remove("/cache", "tagwrite-a");
    CHECK(files.files.empty(), "and removes");
}

// The files of a Windows folder, with and without a backslash at its end.
TEST(windowsFolder) {
    g_context = "windows-folder";
    const RunFile run = sampleRun(4242, ProcessStartTime{1794791491, 5}, "execute-a");
    for (const char *dir : {"C:\\Cache", "C:\\Cache\\"}) {
        FakeFiles files("C:\\Cache\\");
        std::string error;
        CHECK(writeRunFile(files, dir, "execute-a", run, error, kWindows) && files.has("execute-a.run"), dir);
        files.put("execute-a.json", "");
        files.put("execute-b.json", "");
        const LeftoverScan scan = scanLeftoverRuns(files, dir, only4242, nullptr, kWindows);
        CHECK(scan.adopt.size() == 1 && scan.swept == v({"execute-b.json"}) && files.files.size() == 2, "scanned");

        RunFile tag;
        tag.command = CliCommand::TagApply;
        tag.tagForm = TagWriteForm::Write;
        tag.pid = 4242;
        tag.start = run.start;
        tag.releaseDir = "D:\\Music\\A";
        tag.output = runOutputName("tagwrite-a");
        files.put("tagwrite-a.run", formatRunFile(tag));
        files.put("tagwrite-a.json", "");
        const LeftoverScan tags = scanLeftoverRuns(files, dir, only4242, nullptr, kWindows);
        CHECK(tags.swept.empty() && tags.adopt.size() == 2 && tags.adopt[1].file.releaseDir == "D:\\Music\\A",
              "a tag write by folder: its path is read in the folder's style");
    }
}

// --- leftovers ---

// A leftover run, live or dead, comes back with the Execute sheet's
// follow-ups.
TEST(runFileFollowUps) {
    g_context = "run-file-follow-ups";
    ProcessStartTime start{1794791491, 628172};
    FakeFiles files;
    const std::string dir = "/cache";
    RunFile live = sampleRun(4242, start, "execute-fl");
    live.followUps = RunFollowUps{true, true, false};
    RunFile dead = sampleRun(4343, start, "execute-fd");
    dead.followUps = RunFollowUps{true, true, true};
    files.put("execute-fl.run", formatRunFile(live));
    files.put("execute-fl.json", "");
    files.put("execute-fd.run", formatRunFile(dead));
    files.put("execute-fd.json", "{\"ok\":true,\"data\":[],\"errors\":[]}\n");
    LeftoverScan scan = scanLeftoverRuns(files, dir, only4242, nullptr, kPosix);
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].file.followUps.recorded && scan.adopt[0].file.followUps.swap &&
              !scan.adopt[0].file.followUps.deleteLocal,
          "an adopted run keeps its choice");
    CHECK(scan.finish.size() == 1 && scan.finish[0].file.followUps.recorded &&
              scan.finish[0].file.followUps.deleteLocal,
          "a run to finish keeps its choice");
}

// A run file written before the spawn (no pid): its liveness is a process
// that still has the output open.
TEST(provisional) {
    g_context = "provisional";
    RunFile p;
    p.command = CliCommand::Execute;
    p.provisional = true;
    p.ids = {"itk_00000010"};
    p.rootPaths = {"/income/dump/Fixture Artist - Approved Album"};
    p.output = runOutputName("execute-p");

    // The scan, with a stand-in for the writer lookup.
    FakeFiles files;
    const std::string dir = "/cache";
    auto provisionalFor = [&p](const std::string &stem) {
        RunFile f = p;
        f.output = runOutputName(stem);
        return formatRunFile(f);
    };
    files.put("execute-gone.run", provisionalFor("execute-gone"));  // the CLI never started: no output
    files.put("execute-held.run", provisionalFor("execute-held"));
    files.put("execute-held.json", "");
    files.put("execute-ended.run", provisionalFor("execute-ended"));
    files.put("execute-ended.json", "{\"ok\":true,\"data\":[{\"id\":\"itk_00000010\"}],\"errors\":[]}\n");
    auto livenessAsked = std::make_shared<int>(0);
    LivenessCheck live = [livenessAsked](std::int64_t, const ProcessStartTime &) {
        (*livenessAsked)++;
        return true;
    };
    OutputWriterLookup writer = [](const std::string &path, std::int64_t &pid, ProcessStartTime &start) {
        if (path.size() < 18 || path.compare(path.size() - 18, 18, "/execute-held.json") != 0) return false;
        pid = 4242;
        start = ProcessStartTime{7, 8};
        return true;
    };
    LeftoverScan scan = scanLeftoverRuns(files, dir, live, writer, kPosix);
    CHECK(*livenessAsked == 0, "a provisional run has no pid to check");
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == "execute-held" && scan.adopt[0].byOutput &&
              scan.adopt[0].file.pid == 4242 && scan.adopt[0].file.start == (ProcessStartTime{7, 8}) &&
              scan.adopt[0].file.ids == v({"itk_00000010"}),
          "one with a live writer is adopted with the writer's pid and start time");
    CHECK(scan.finish.size() == 1 && scan.finish[0].stem == "execute-ended" &&
              scan.finish[0].output.find("itk_00000010") != std::string::npos,
          "one with an output nobody writes is finished from its output");
    CHECK(scan.swept == v({"execute-gone.run"}) && !files.has("execute-gone.run"),
          "one without an output never started: swept");
    CHECK(files.has("execute-held.run") && files.has("execute-held.json") &&
              files.has("execute-ended.run"),
          "the others' files stay");
}

TEST(scanTexts) {
    g_context = "scan-texts";
    FakeFiles files;
    const std::string dir = "/cache";
    const ProcessStartTime start{1794791491, 1};
    LivenessCheck dead = [](std::int64_t, const ProcessStartTime &) { return false; };
    files.put("execute-a.json", "{}");
    files.put("execute-a.tmp", "{}");
    files.put("execute-b.run", "{\"format\":2}");
    files.put("execute-b.json", "");
    files.put("execute-b.tmp", "");
    RunFile other = sampleRun(4343, start, "execute-c");
    other.output = "execute-elsewhere.json";
    files.put("execute-c.run", formatRunFile(other));
    files.put("execute-d.run", std::string(64 * 1024 + 1, ' '));
    RunFile early = sampleRun(0, ProcessStartTime{}, "execute-e");
    early.provisional = true;
    files.put("execute-e.run", formatRunFile(early));
    files.put("execute-f.run", formatRunFile(sampleRun(4343, start, "execute-f")));
    files.put("execute-f.tmp", "");
    std::string padded = formatRunFile(sampleRun(4343, start, "execute-g"));
    padded.resize(64 * 1024, ' ');
    files.put("execute-g.run", padded);
    files.others.insert("/cache/execute-g.json");
    files.put("execute-h.run", formatRunFile(sampleRun(4343, start, "execute-h")));
    files.put("execute-h.json", std::string((size_t(32) << 20) + 1, ' '));
    const LeftoverScan scan = scanLeftoverRuns(files, dir, dead, nullptr, kPosix);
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
    CHECK(scan.finish.size() == 3 && scan.finish[0].stem == "execute-f" && scan.finish[1].stem == "execute-g" &&
              scan.finish[1].outputError == "no output file",
          "a run file of 64 KB is read; a folder or a link is no output");
    CHECK(scan.finish.back().stem == "execute-h" && scan.finish.back().output.empty() &&
              scan.finish.back().outputError == "larger than 33554432 bytes",
          "an output that can't be read whole: why");
    files.files.erase("/cache/execute-h.run");
    files.files.erase("/cache/execute-h.json");

    FakeFiles closed;
    closed.listError = "Not a directory";
    CHECK(scanLeftoverRuns(closed, dir, dead, nullptr, kPosix).error == "cannot list /cache: Not a directory",
          "a folder that can't be listed is an error");
    CHECK(closed.asked.empty(), "and nothing in it is looked at");

    // An ended provisional run without a way to look for its writer.
    files.put("execute-e.run", formatRunFile(early));
    files.put("execute-e.json", "{}");
    const LeftoverScan blind = scanLeftoverRuns(files, dir, nullptr, nullptr, kPosix);
    CHECK(blind.adopt.empty() && blind.finish.size() == 3 && blind.finish[0].output == "{}",
          "without the checks every run counts as ended");
}

// Tag writes are scanned as execute runs are.
TEST(scanTagWrites) {
    g_context = "tagwrite-runs";
    RunFile f;
    f.command = CliCommand::TagApply;
    f.tagForm = TagWriteForm::Write;
    f.pid = 4242;
    f.start = ProcessStartTime{1794791491, 5};
    f.ids = {"itk_00000012"};
    // The scan handles both stems; a tag run is adopted or finished as an
    // execute run is, and keeps its fields.
    FakeFiles files;
    const std::string scanDir = "/cache";
    RunFile liveTag = f;
    liveTag.output = runOutputName("tagwrite-live");
    files.put("tagwrite-live.run", formatRunFile(liveTag));
    files.put("tagwrite-live.json", "");
    RunFile deadTag = f;
    deadTag.pid = 4343;
    deadTag.tagForm = TagWriteForm::Store;
    deadTag.output = runOutputName("tagwrite-dead");
    files.put("tagwrite-dead.run", formatRunFile(deadTag));
    files.put("tagwrite-dead.json", "{\"ok\":true,\"data\":{},\"errors\":[]}");
    files.put("tagwrite-orphan.json", "{}");
    files.put("tagchoices-7.json", "{}");
    LeftoverScan scan = scanLeftoverRuns(files, scanDir, only4242, nullptr, kPosix);
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == "tagwrite-live" &&
              scan.adopt[0].file.command == CliCommand::TagApply && scan.adopt[0].file.tagForm == TagWriteForm::Write,
          "a live tag run is adopted");
    CHECK(scan.finish.size() == 1 && scan.finish[0].stem == "tagwrite-dead" &&
              scan.finish[0].file.tagForm == TagWriteForm::Store && !scan.finish[0].output.empty(),
          "a dead tag run is finished with its output");
    CHECK(scan.swept.size() == 1 && scan.swept[0] == "tagwrite-orphan.json", "an orphan tag output is swept");
    CHECK(files.has("tagchoices-7.json"), "a choices file is not the scan's");
}

// --- results ---

TEST(detachedOutput) {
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

TEST(summary) {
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

TEST(summarizeOddRows) {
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

    const EnvelopeResult nul = parseEnvelope(
        R"({"ok":true,"data":[{"id":"itk_00000011\u0000x","resumed":"reverted_to_approved"}],"errors":[]})", 0);
    CHECK(summarizeRun(CliCommand::Resume, roots, nul).reverted == v({"itk_00000011"}), "an id counts up to a NUL");

    const EnvelopeResult none = parseDetachedOutput("", "gone");
    CHECK(summarizeRun(CliCommand::Resume, roots, none).reverted.empty(), "no reply: nothing reverted");
}

// --- the tracker ---

TEST(tracker) {
    g_context = "tracker";
    ExecuteTracker t;
    CHECK(t.empty() && t.liveRunIds().empty(), "empty");
    CHECK(!t.begin("execute-a", CliCommand::Execute, {}), "no run without ids");
    CHECK(t.begin("execute-a", CliCommand::Execute, {"itk_00000010", "itk_0000000b"}, {"/a", "/b"}), "begin");
    CHECK(!t.begin("execute-a", CliCommand::Execute, {"itk_00000010"}), "a stem once");
    const TrackedRun *a = t.find("execute-a");
    CHECK(a != nullptr && a->state == RunState::Starting && a->pid == 0 && a->rootPaths == v({"/a", "/b"}), "Starting");
    CHECK(!t.exited("execute-a"), "Starting cannot exit (it never ran)");
    CHECK(!t.spawned("execute-a", 0, ProcessStartTime{1, 2}) && !t.spawned("execute-a", -1, ProcessStartTime{1, 2}) &&
              t.find("execute-a")->state == RunState::Starting,
          "no run without a real pid");
    CHECK(t.spawned("execute-a", 4242, ProcessStartTime{1, 2}), "spawned");
    CHECK(t.find("execute-a")->state == RunState::Running && t.find("execute-a")->pid == 4242 &&
              t.find("execute-a")->start == (ProcessStartTime{1, 2}),
          "Running with a pid and its start time");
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
    CHECK(t.find("execute-b")->pid == 5151 && t.find("execute-b")->start == (ProcessStartTime{3, 4}),
          "with the run file's pid and start time");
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

    CHECK(t.begin("execute-h", CliCommand::Resume, {"itk_00000010"}) &&
              t.find("execute-h")->command == CliCommand::Resume,
          "an own run keeps its command");
    CHECK(t.begin("execute-i", CliCommand::Execute, {"itk_00000010", "itk_0000000b"}, {"/a"}) &&
              t.find("execute-i")->rootPaths.empty(),
          "paths that don't line up with the ids are dropped");
    RunFile onePath = adopted;
    onePath.rootPaths = {"/a"};
    CHECK(t.adopt("execute-j", onePath) && t.find("execute-j")->rootPaths.empty(), "from a run file too");
    onePath.rootPaths = {"/a", "/b"};
    CHECK(t.adopt("execute-k", onePath) && t.find("execute-k")->rootPaths == v({"/a", "/b"}), "those that do are kept");
}
