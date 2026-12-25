//
//  IntakeTagWriteRunTests.mm
//  foo_jl_intake_mac
//
//  startTagWriteRun (core/intake/IntakeTagWriteRun.h) against the mock CLI
//  (scenario `tags`): the provisional run file before the spawn, the full
//  one with the pid after it, stdout in <stem>.json, the 10 s report as a
//  report (never a kill), the result; a refused request leaves no file; a
//  dry run is not a tag write; scanLeftoverRuns finds a running write and
//  a finished one, and parseDetachedOutput reads its output.
//
// TEST_DEPS: src/Core/IntakeCliMac.mm
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeRunFiles.mm src/Core/IntakeRunProcesses.mm
// TEST_DEPS: src/Core/IntakeExecuteTracker.mm
// TEST_DEPS: src/Core/IntakeLinkReader.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: Cocoa
//

#include "intake/IntakeTagAddress.h"
#include "intake/IntakeTagReview.h"
#include "intake/IntakeTagWriteRun.h"
#include "../src/Core/IntakeCliMac.h"
#include "../src/Core/IntakeRunFiles.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <atomic>
#include <memory>

using namespace intake;

namespace {

dispatch_queue_t g_queue;

CliConfig mockConfig(const std::string &state) {
    CliConfig c;
    c.cliPath = mock::mockPath();
    c.baseEnvironment = mock::mockEnv(state);
    c.cliVersion = "0.4.0";
    c.cliListsCommands = true;
    return c;
}

CliRequest storeRequest(const std::string &choices) {
    CliRequest r;
    r.command = CliCommand::TagApply;
    r.ids = {"itk_000a0003"};
    r.tagForm = TagApplyForm::Choices;
    r.choicesFile = choices;
    return r;
}

struct Seen {
    std::atomic<int> spawned{0};
    std::atomic<int> reports{0};
    std::atomic<bool> done{false};
    std::int64_t pid = 0;
    bool written = false;
    std::string provisionalAtSpawn;  // the run file's text read in `spawned`
    CliResult result;
};

TagWriteRunSpec specFor(const std::string &out, const std::string &stem) {
    TagWriteRunSpec spec;
    spec.directory = out;
    spec.stem = stem;
    spec.file.command = CliCommand::TagApply;
    spec.file.tagForm = TagWriteForm::Store;
    spec.file.ids = {"itk_000a0003"};
    spec.file.label = "UAT Artist \xE2\x80\x93 03 Resolved";
    return spec;
}

TagWriteRunHandlers handlersFor(std::shared_ptr<Seen> seen, const std::string &out, const std::string &stem) {
    TagWriteRunHandlers h;
    h.spawned = [seen, out, stem](std::int64_t pid, bool written, const std::string &) {
        seen->pid = pid;
        seen->written = written;
        seen->provisionalAtSpawn = mock::readFile(out + "/" + runFileName(stem));
        seen->spawned++;
    };
    h.report = [seen] { seen->reports++; };
    h.done = [seen](CliResult &&r) {
        seen->result = std::move(r);
        seen->done = true;
    };
    return h;
}

bool start(ProcessRunner &runner, const std::string &state, const CliRequest &request, const TagWriteRunSpec &spec,
           TagWriteRunHandlers handlers, std::string &refusal) {
    return startTagWriteRun(runner, cliHostOnMac(), runFilesOnDisk(), mockConfig(state), request, spec, laneOn(g_queue),
                            std::move(handlers), refusal);
}

} // namespace

static void testRun(ProcessRunner &runner) {
    g_context = "run";
    const std::string state = mock::setupState("tags");
    const std::string out = mock::newDir("out");
    const std::string choices = out + "/tagchoices-1.json";
    mock::writeFile(choices, "{\"files_from\":\"income\",\"releases\":{},\"changes\":[]}\n", 0600);
    mock::setMode(state, "tag-apply", "slow 1.5");
    const std::string stem = uniqueRunStem(out, std::chrono::system_clock::now(), kTagWriteRunPrefix);
    CHECK(isTagWriteStem(stem), "a tagwrite- stem");
    auto seen = std::make_shared<Seen>();
    TagWriteRunSpec spec = specFor(out, stem);
    const CliRequest request = storeRequest(choices);
    spec.limits = tagCallLimits(request);
    spec.limits.budgetSeconds = 0.5;  // the report, early
    std::string refusal;
    CHECK(start(runner, state, request, spec, handlersFor(seen, out, stem), refusal),
          "started");
    CHECK(mock::waitUntil([&] { return seen->spawned.load() == 1; }, 10), "spawned");
    RunFile file;
    std::string error;
    CHECK(parseRunFile(seen->provisionalAtSpawn, file, error) && file.provisional == false && file.pid == seen->pid &&
              seen->written,
          "the full run file with the pid, written in `spawned`");
    CHECK(file.command == CliCommand::TagApply && file.tagForm == TagWriteForm::Store &&
              file.ids == std::vector<std::string>({"itk_000a0003"}) && file.output == runOutputName(stem) &&
              file.label == spec.file.label,
          "its form, id, output and label");
    CHECK(mock::waitUntil([&] { return seen->reports.load() == 1; }, 5), "the report at the budget");
    CHECK(!seen->done.load(), "not killed at the report");

    g_context = "leftovers while running";
    LeftoverScan scan = scanLeftoverRuns(out, processIsLive);
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == stem && scan.finish.empty(), "a running write: adopt");

    CHECK(mock::waitUntil([&] { return seen->done.load(); }, 15), "ends");
    CHECK(seen->result.envelope.outcome == CliOutcome::Ok && seen->result.commandClass == CommandClass::TagWrite,
          "exit 0, class TagWrite");
    CHECK(mock::fileExists(out + "/" + runOutputName(stem)), "stdout in <stem>.json");

    g_context = "leftovers after the end";
    scan = scanLeftoverRuns(out, processIsLive);
    CHECK(scan.finish.size() == 1 && scan.finish[0].stem == stem && scan.adopt.empty(), "an ended write: finish");
    const EnvelopeResult env = parseDetachedOutput(scan.finish[0].output, scan.finish[0].outputError);
    const TagApplyReply reply = env.outcome == CliOutcome::Ok ? parseTagApplyReply(env.data) : TagApplyReply();
    CHECK(reply.ok && reply.mode == "stored", "its output reads as the store's reply");
    CHECK(deleteRunFiles(out, stem) == 2, "the run file and the output deleted");
    CHECK(scanLeftoverRuns(out, processIsLive).finish.empty(), "nothing left");
}

static void testRefused(ProcessRunner &runner) {
    g_context = "refused";
    const std::string state = mock::setupState("tags");
    const std::string out = mock::newDir("out");
    const std::string stem = uniqueRunStem(out, std::chrono::system_clock::now(), kTagWriteRunPrefix);
    auto seen = std::make_shared<Seen>();
    std::string refusal;
    CliRequest bad = storeRequest("relative/choices.json");  // the args refuse a relative choices file
    CHECK(!start(runner, state, bad, specFor(out, stem), handlersFor(seen, out, stem), refusal) &&
              !refusal.empty(),
          "refused with a reason");
    CHECK(!mock::fileExists(out + "/" + runFileName(stem)), "the provisional run file deleted");

    CliRequest dry = storeRequest(out + "/c.json");
    dry.dryRun = true;
    refusal.clear();
    CHECK(!start(runner, state, dry, specFor(out, stem), handlersFor(seen, out, stem), refusal) &&
              refusal == "not a tag write",
          "a dry run is not a tag write");
    CHECK(!mock::fileExists(out + "/" + runFileName(stem)), "no run file for it");
    CHECK(seen->spawned.load() == 0, "nothing spawned");
}

int main(void) {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        g_queue = dispatch_queue_create("intake.tests.tagwrite", DISPATCH_QUEUE_SERIAL);
        ProcessRunner runner;
        testRun(runner);
        testRefused(runner);
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
