//
//  IntakeVersionGateMockTests.mm
//  foo_jl_intake_mac
//
//  The version gate on what the mock CLI answers, per scenario.
//
// TEST_DEPS: src/Core/IntakeVersionGate.mm
// TEST_DEPS: src/Core/IntakeCapabilities.mm src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeEnvelope.h"
#include "../src/Core/IntakeVersionGate.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <string>

using namespace intake;

// The gate over the mock's real `version --json` output.
static VersionGateResult mockGate(const std::string &scenario, bool &ran) {
    ran = false;
    std::string state = mock::setupState(scenario);
    if (state.empty()) return VersionGateResult();
    std::string out;
    int exitCode = mock::runCapture({mock::mockPath(), "version", "--json"}, mock::mockEnv(state), out);
    EnvelopeResult env = parseEnvelope(out, exitCode);
    if (env.outcome != CliOutcome::Ok) return VersionGateResult();
    ran = true;
    return checkVersionGate(env.data);
}

static void testMockScenarios() {
    g_context = "mock";
    bool ran = false;
    VersionGateResult d = mockGate("default", ran);
    CHECK(ran, "default: version ran");
    CHECK(d.passed(), "default passes");
    CHECK(d.info.cli == "0.3.0", "default reports CLI 0.3.0");
    CHECK(d.info.hasCommands, "default lists commands");
    CHECK(cliSupportsCommand(d.info, CliCommand::Income), "default: income listed");
    CHECK(cliSupportsCommand(d.info, CliCommand::Reject), "default: reject listed");

    VersionGateResult old = mockGate("cli-0.2.1", ran);
    CHECK(ran && old.passed(), "cli-0.2.1 passes");
    CHECK(old.info.cli == "0.2.1" && !old.info.hasCommands, "cli-0.2.1: no commands array");
    CHECK(!cliSupportsCommand(old.info, CliCommand::Income), "cli-0.2.1: no income");
    CHECK(cliSupportsCommand(old.info, CliCommand::Resume), "cli-0.2.1: per-root resume by semver");

    VersionGateResult v01 = mockGate("cli-0.1", ran);
    CHECK(ran && v01.passed(), "cli-0.1 passes the gate");
    CHECK(!cliSupportsCommand(v01.info, CliCommand::Reject), "cli-0.1: no reject");

    VersionGateResult s2 = mockGate("schema2", ran);
    CHECK(ran && s2.verdict == GateVerdict::SchemaUnsupported, "schema2 fails as unsupported");
    VersionGateResult ss = mockGate("schema-string", ran);
    CHECK(ran && ss.verdict == GateVerdict::SchemaNotInteger, "schema-string fails as not an integer");
}

int main(void) {
    atexit(mock::removeTempRoot);
    @autoreleasepool {
        testMockScenarios();
    }
    mock::removeTempRoot();
    TEST_MAIN_END();
}
