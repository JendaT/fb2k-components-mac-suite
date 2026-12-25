//
//  IntakeExecutePlanMockTests.mm
//  foo_jl_intake_mac
//
//  The execute dry run of the mock CLI through CliRunner and its parser.
//
// TEST_DEPS: src/Core/IntakeExecutePlan.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm src/Core/IntakeMutationResult.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeActionTable.mm
// TEST_DEPS: src/Core/IntakeCapabilities.mm src/Core/IntakeReviewRule.mm src/Core/IntakeCliRunner.mm
// TEST_DEPS: src/Core/IntakeProcess.mm src/Core/IntakeDecorationMap.mm
// TEST_DEPS: src/Core/IntakeGroupBadge.mm
// TEST_DEPS: src/Core/IntakeCliChoice.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCliRunner.h"
#include "../src/Core/IntakeExecutePlan.h"
#include "MockCliSupport.h"
#include "TestHarness.h"
#include "intake/IntakeJson.h"

#include <string>
#include <vector>

using namespace intake;
namespace {

const std::string kArrow = " \xE2\x86\x92 ";
const std::string kDash = " \xE2\x80\x93 ";

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

ActionRoot root(const char *id, const char *artist, const char *album, const char *path = "") {
    ActionRoot r;
    r.id = id;
    r.albumartist = artist;
    r.album = album;
    r.rootPath = path;
    r.status = IntakeStatus::Approved;
    return r;
}

} // namespace

// A real dry run: the mock's approved root passes, a proposed one is
// refused with E_BAD_STATUS in errors[] only.
static void testAgainstMock() {
    g_context = "mock";
    std::string state = mock::setupState();
    CHECK(!state.empty(), "mock state");
    std::string noBun = mock::newDir("nobun");
    CliConfig config;
    config.cliPath = mock::mockPath();
    config.bunSearchDirs = {noBun};
    config.baseEnvironment = mock::mockEnv(state);
    config.cliVersion = "0.3.0";
    CliRequest request;
    request.command = CliCommand::Execute;
    request.ids = {"itk_00000010", "itk_0000000d"};
    request.dryRun = true;
    CliRunOptions options;
    options.outputDirectory = mock::newDir("out");
    ProcessRunner runner;
    dispatch_queue_t queue = dispatch_queue_create("intake.tests.plan", DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    auto result = std::make_shared<CliResult>();
    const bool started = startCliCommand(runner, config, request, options, queue, nullptr,
                                         [result, done](CliResult &&r) {
                                             *result = std::move(r);
                                             dispatch_semaphore_signal(done);
                                         },
                                         nullptr);
    CHECK(started && dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0,
          "the dry run ran");
    CHECK(result->commandClass == CommandClass::ExecuteDryRun && result->envelope.outcome == CliOutcome::Partial,
          "execute --dry-run: partial (one refused)");
    if (result->envelope.outcome != CliOutcome::Partial) {
        printf("  outcome %s: %s; stdout %s\n", cliOutcomeName(result->envelope.outcome),
               result->envelope.detail.c_str(), result->process.stdoutData.c_str());
    }
    std::vector<ActionRoot> roots = {root("itk_00000010", "Fixture Artist", "Approved Album",
                                          (state + "/root/income/dump/Fixture Artist - Approved Album").c_str()),
                                     root("itk_0000000d", "Fixture Artist", "Proposed Album",
                                          (state + "/root/income/dump/Fixture Artist - Proposed Album").c_str())};
    ExecutePlan p = planExecute(roots, result->envelope);
    CHECK(placeableIds(p) == v({"itk_00000010"}), "the approved root is placeable");
    CHECK(p.rows.size() == 1 && p.rows[0].hasFiles && p.rows[0].files == 2 && p.rows[0].hasShadows &&
              p.rows[0].skippedShadows == 0,
          "with its counts");
    CHECK(p.excludedWhy == v({"Not allowed in the current state: cannot execute from status proposed"}),
          "the proposed root is excluded with the CLI's refusal");
    CHECK(!p.placeable.empty() && executeSheetRow(p.placeable[0], p.rows[0]) ==
              "Fixture Artist" + kDash + "Approved Album" + kArrow + state +
                  "/root/library/music.hq/Test Collection A/Fixture Artist/Fixture Artist - 2026 - Approved Album (2 "
                  "files, 0 shadows skipped)",
          "the sheet row for the mock's approved root");
    CHECK(mock::lastLine(mock::callsLog(state)) == "execute\titk_00000010\titk_0000000d\t--dry-run\t--json",
          "calls.log: execute <ids> --dry-run --json");
}

int main() {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testAgainstMock();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
