//
//  IntakeCommandArgsMockTests.mm
//  foo_jl_intake_mac
//
//  buildInvocation (core/intake) with real files and this process's
//  environment, and real runs of a built argv against Tests/mock-cli.
//
// TEST_DEPS: src/Core/IntakeEnvironment.mm src/Core/IntakePathChecks.mm
//

#import <Foundation/Foundation.h>

#include "intake/IntakeCommandArgs.h"
#include "../src/Core/IntakeEnvironment.h"
#include "../src/Core/IntakePathChecks.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <cstdlib>

using namespace intake;

static std::string g_noBunDir;

static CliConfig plainConfig() {
    CliConfig c;
    c.cliPath = "/opt/intake/bin/intake";
    c.bunSearchDirs = {g_noBunDir};
    c.baseEnvironment = std::vector<std::string>{"HOME=/Users/test", "PATH=/usr/bin:/bin", "LANG=C"};
    c.cliVersion = "0.2.1";
    return c;
}

static CliRequest req(CliCommand command) {
    CliRequest r;
    r.command = command;
    return r;
}

static CliInvocation build(const CliConfig &config, const CliRequest &request) {
    return buildInvocation(config, request, cliFilesOnDisk());
}

static std::string envValue(const CliInvocation &inv, const std::string &name) {
    for (const std::string &e : inv.environment) {
        if (e.compare(0, name.size() + 1, name + "=") == 0) return e.substr(name.size() + 1);
    }
    return "<unset>";
}

static void testBun() {
    g_context = "bun";
    const std::string dirA = mock::newDir("bunA"), dirB = mock::newDir("bunB"), dirC = mock::newDir("bunC");
    const std::string cliTs = mock::newDir("cli") + "/cli.ts";
    mock::writeFile(cliTs, "// cli\n");
    mock::writeFile(dirA + "/bun", "#!/bin/bash\n", 0644); // not executable: skipped
    mock::writeFile(dirB + "/bun", "#!/bin/bash\n", 0755);
    mock::writeFile(dirC + "/bun", "#!/bin/bash\n", 0755);
    CliConfig c = plainConfig();
    c.cliPath = cliTs;
    c.bunSearchDirs = {g_noBunDir, dirA, dirB + "/", dirC};
    CliInvocation inv = build(c, req(CliCommand::Status));
    CHECK(inv.status == BuildStatus::Ok && inv.executable == dirB + "/bun",
          "first executable bun wins; a non-executable one is skipped");
    CHECK(inv.arguments == std::vector<std::string>({dirB + "/bun", cliTs, "status", "--json"}),
          ".ts argv: [bun, cli.ts, command, --json]");
    c.bunPath = dirA + "/bun";
    CHECK(build(c, req(CliCommand::Status)).status == BuildStatus::NoCli,
          "a .ts CLI with an explicit bun that is not executable: NoCli, no fallback");
    c.bunPath.clear();
    c.cliPath = cliTs + ".missing.ts";
    CHECK(build(c, req(CliCommand::Status)).status == BuildStatus::NoCli, "a missing .ts script: NoCli");
}

static void testEnvironment() {
    g_context = "env";
    setenv("INTAKE_B1_TEST_MARKER", "present", 1);
    CliConfig c = plainConfig();
    c.baseEnvironment = processEnvironmentSnapshot();
    const CliInvocation inv = build(c, req(CliCommand::Status));
    CHECK(inv.status == BuildStatus::Ok && envValue(inv, "INTAKE_B1_TEST_MARKER") == "present",
          "a snapshot of this process's environment is inherited");
    unsetenv("INTAKE_B1_TEST_MARKER");
}

// A built argv against the mock: "[A & B]" arrives literally.
static void testMock() {
    g_context = "mock";
    const std::string state = mock::setupState();
    CHECK(!state.empty(), "mock state set up");
    CliConfig c = plainConfig();
    c.cliPath = mock::mockPath();
    c.baseEnvironment = mock::mockEnv(state);
    CliRequest assign = req(CliCommand::Assign);
    assign.ids = {"itk_0000000e"};
    assign.collection = "[A & B]";
    CliInvocation inv = build(c, assign);
    CHECK(inv.status == BuildStatus::Ok, "assign against the mock builds");
    CHECK_EQ(mock::runSync(inv.arguments, inv.environment), 0, "the mock accepted the call");
    CHECK(mock::lastLine(mock::callsLog(state)) ==
              "assign\titk_0000000e\t--collection\t[A & B]\t--by\tuser\t--json",
          "calls.log shows --collection [A & B] as one literal argument");

    assign.collection = "Rock 'n' Roll; $(echo x) `id` * ?";
    inv = build(c, assign);
    CHECK_EQ(mock::runSync(inv.arguments, inv.environment), 0, "shell metacharacters: accepted");
    CHECK(mock::lastLine(mock::callsLog(state)) ==
              "assign\titk_0000000e\t--collection\tRock 'n' Roll; $(echo x) `id` * ?\t--by\tuser\t--json",
          "no shell: metacharacters arrive untouched");
}

int main() {
    @autoreleasepool {
        g_noBunDir = mock::newDir("nobun");
        testBun();
        testEnvironment();
        testMock();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
