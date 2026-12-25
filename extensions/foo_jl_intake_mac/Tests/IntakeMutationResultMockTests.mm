//
//  IntakeMutationResultMockTests.mm
//  foo_jl_intake_mac
//
//  The replies of the mutating commands of the mock CLI, and what they
//  change in its state.
//
// TEST_DEPS: src/Core/IntakeMutationResult.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeRootErrors.mm src/Core/IntakeStatusModel.mm
// TEST_DEPS: src/Core/IntakeActivity.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeActivity.h"
#include "../src/Core/IntakeCommandArgs.h"
#include "../src/Core/IntakeErrorMap.h"
#include "../src/Core/IntakeMutationResult.h"
#include "../src/Core/IntakeRootErrors.h"
#include "../src/Core/IntakeStatusModel.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <cstdlib>
#include <string>
#include <vector>

using namespace intake;
namespace {

const std::string kLoose = "/income/shop/Loose Tracks";

std::string errorFor(const MutationOutcome &o, const std::string &id) {
    for (const auto &e : o.rootErrors) {
        if (e.first == id) return e.second;
    }
    return "<none>";
}

} // namespace

static std::string runMock(const std::string &state, CliRequest request, CliOutcome &outcome, EnvelopeResult &out) {
    CliConfig config;
    config.cliPath = mock::mockPath();
    config.bunSearchDirs = {mock::newDir("nobun")};
    config.baseEnvironment = mock::mockEnv(state);
    config.cliVersion = "0.3.0";
    config.cliListsCommands = true;
    CliInvocation inv = buildInvocation(config, request);
    if (inv.status != BuildStatus::Ok) return "build: " + inv.message;
    std::string stdoutText;
    const int code = mock::runCapture(inv.arguments, inv.environment, stdoutText);
    out = parseEnvelope(stdoutText, code);
    outcome = out.outcome;
    return std::string();
}

static void testAgainstMock() {
    g_context = "mock";
    const std::string state = mock::setupState("default");
    CHECK(!state.empty(), "mock state set up");
    if (state.empty()) return;

    CliRequest status;
    status.command = CliCommand::Status;
    CliOutcome outcome = CliOutcome::NoCli;
    EnvelopeResult statusEnv;
    CHECK(runMock(state, status, outcome, statusEnv).empty() && outcome == CliOutcome::Ok, "status ran");
    std::vector<IntakeRecord> records = parseStatusRows(statusEnv.data).records;
    auto rootOf = [&records](const char *id) {
        for (const IntakeRecord &r : records) {
            if (r.id == id) return MutationRoot{r.id, r.rootPath};
        }
        return MutationRoot{id, std::string()};
    };

    // approve d (proposed) and b (resolved): exit 1, E_BAD_STATUS on b.
    CliRequest approve;
    approve.command = CliCommand::Approve;
    approve.ids = {"itk_0000000d", "itk_0000000b"};
    EnvelopeResult approveEnv;
    CHECK(runMock(state, approve, outcome, approveEnv).empty() && outcome == CliOutcome::Partial, "approve: partial");
    CHECK(mock::lastLine(mock::callsLog(state)) == "approve\titk_0000000d\titk_0000000b\t--json",
          "calls.log has the argv the table built");
    MutationOutcome a = summarizeMutation(CliCommand::Approve, {rootOf("itk_0000000d"), rootOf("itk_0000000b")}, approveEnv);
    CHECK(a.succeeded == std::vector<std::string>({"itk_0000000d"}), "mock: d approved");
    CHECK(errorFor(a, "itk_0000000b") == "approve: Not allowed in the current state: cannot approve from status resolved",
          "mock: E_BAD_STATUS reaches b by its folder");

    // propose 17 and 19, two virtual roots in one folder: 19 is the single.
    CliRequest propose;
    propose.command = CliCommand::Propose;
    propose.ids = {"itk_00000017", "itk_00000019"};
    EnvelopeResult proposeEnv;
    CHECK(runMock(state, propose, outcome, proposeEnv).empty() && outcome == CliOutcome::Partial, "propose: partial");
    MutationOutcome p =
        summarizeMutation(CliCommand::Propose, {rootOf("itk_00000017"), rootOf("itk_00000019")}, proposeEnv);
    CHECK(p.succeeded == std::vector<std::string>({"itk_00000017"}), "mock: 17 proposed");
    CHECK(errorFor(p, "itk_00000019") == "propose: No target collection: cannot propose: singles slot pending",
          "mock: the folder's error goes to the single only");

    // reject with a reason: exit 0.
    CliRequest reject;
    reject.command = CliCommand::Reject;
    reject.ids = {"itk_0000000c"};
    reject.reason = "synthetic reason; with punctuation";
    EnvelopeResult rejectEnv;
    CHECK(runMock(state, reject, outcome, rejectEnv).empty() && outcome == CliOutcome::Ok, "reject: ok");
    CHECK(mock::lastLine(mock::callsLog(state)) ==
              "reject\titk_0000000c\t--reason\tsynthetic reason; with punctuation\t--json",
          "the reason arrives as one argument");
    MutationOutcome r = summarizeMutation(CliCommand::Reject, {rootOf("itk_0000000c")}, rejectEnv);
    CHECK(r.succeeded.size() == 1 && r.rootErrors.empty(), "mock: rejected");
}

static void testGcAgainstMock() {
    g_context = "gc-mock";
    const std::string state = mock::setupState("default");
    CHECK(!state.empty(), "mock state set up");
    if (state.empty()) return;
    const std::string root = state + "/root";
    const std::string placedDir = root + "/income/dump/Fixture Artist - Placed Album";
    const std::string target = root + "/library/music.hq/Test Collection A/Fixture Artist/Fixture Artist - 2026 - Placed Album";
    const MutationRoot placed{"itk_00000012", placedDir, IntakeStatus::Placed, target};
    CliOutcome outcome = CliOutcome::NoCli;
    CliRequest gc;
    gc.command = CliCommand::Gc;
    gc.ids = {"itk_00000012"};

    // E_VERIFY through gc.start: the root stays placed, nothing deleted.
    CHECK(mock::writeFile(state + "/gc.start", "gc-e_verify\n"), "gc.start written");
    EnvelopeResult verifyEnv;
    CHECK(runMock(state, gc, outcome, verifyEnv).empty() && outcome == CliOutcome::Failed, "gc: exit 2 (E_VERIFY)");
    MutationOutcome verify = summarizeMutation(CliCommand::Gc, {placed}, verifyEnv);
    CHECK(errorFor(verify, "itk_00000012") ==
              "gc: Verification failed: target re-verification failed: missing: 01 - Test Track One.wav (" + target + ")",
          "mock: the E_VERIFY tooltip");
    CHECK(mock::fileExists(placedDir + "/01 - Test Track One.wav"), "mock: nothing deleted");

    const std::string state2 = mock::setupState("default");
    CHECK(mock::writeFile(state2 + "/gc.start", "gc-e_no_journal\n"), "gc.start written");
    EnvelopeResult journalEnv;
    CHECK(runMock(state2, gc, outcome, journalEnv).empty() && outcome == CliOutcome::Failed, "gc: exit 2 (E_NO_JOURNAL)");
    const MutationRoot placed2{"itk_00000012", state2 + "/root/income/dump/Fixture Artist - Placed Album",
                               IntakeStatus::Placed, state2 + "/root/library/x"};
    CHECK(errorFor(summarizeMutation(CliCommand::Gc, {placed2}, journalEnv), "itk_00000012") ==
              "gc: Intake journal unavailable: journal record missing or mismatched",
          "mock: the E_NO_JOURNAL tooltip");

    // Done, then placed-gc_done applied (gc.next): gc_done, local audio gone,
    // the library copy and the tombstone sidecar stay.
    const std::string state3 = mock::setupState("default");
    CHECK(mock::writeFile(state3 + "/gc.next", "placed-gc_done\n"), "gc.next written");
    EnvelopeResult doneEnv;
    CHECK(runMock(state3, gc, outcome, doneEnv).empty() && outcome == CliOutcome::Ok, "gc: exit 0");
    CHECK(mock::lastLine(mock::callsLog(state3)) == "gc\titk_00000012\t--json", "calls.log: gc <id> --json");
    const std::string dir3 = state3 + "/root/income/dump/Fixture Artist - Placed Album";
    MutationOutcome done = summarizeMutation(
        CliCommand::Gc, {MutationRoot{"itk_00000012", dir3, IntakeStatus::Placed, std::string()}}, doneEnv);
    CHECK(done.succeeded.size() == 1 && done.consoleLine == "gc: done for 1 root", "mock: gc: done for 1 root");
    CHECK(!mock::fileExists(dir3 + "/01 - Test Track One.wav") && !mock::fileExists(dir3 + "/02 - Test Track Two.wav") &&
              mock::fileExists(dir3 + "/.intake.json"),
          "mock: the local audio is gone, the sidecar stays");
    CHECK(mock::fileExists(state3 + "/root/library/music.hq/Test Collection A/Fixture Artist/Fixture Artist - 2026 - Placed "
                                    "Album/01 - Test Track One.wav"),
          "mock: the library copy stays");
    CliRequest status;
    status.command = CliCommand::Status;
    status.filters = {{"id", "itk_00000012"}};
    EnvelopeResult statusEnv;
    CHECK(runMock(state3, status, outcome, statusEnv).empty() && outcome == CliOutcome::Ok, "status ran");
    std::vector<IntakeRecord> records = parseStatusRows(statusEnv.data).records;
    CHECK(records.size() == 1 && records[0].status == IntakeStatus::GcDone, "mock: the root is gc_done now");
}

int main() {
    @autoreleasepool {
        // Construct the sweep's statics before registering it, so they are
        // destroyed after it runs at exit.
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testAgainstMock();
        testGcAgainstMock();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
