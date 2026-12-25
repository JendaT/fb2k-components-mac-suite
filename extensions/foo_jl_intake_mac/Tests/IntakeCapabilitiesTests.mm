//
//  IntakeCapabilitiesTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeCapabilities: parsing `intake version --json` data,
//  and command support from a v1.2 `commands` array or, without one, from
//  the `cli` semver (CLI 0.2.1 and older); the CLI 0.5.0 checks, by the
//  semver alone. The version data mirrors the mock's `default` (CLI 0.3.0)
//  and `cli-0.2.1` scenarios.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCapabilities.h"
#include "TestHarness.h"
#include "intake/IntakeJson.h"

using jl::Json;
using jl::intake::parseJsonValue;
using intake::CliCommand;
using intake::CliVersionInfo;

namespace {

Json json(const char *text) {
    // In an array: the reader refuses a value that is no object or array.
    return parseJsonValue(std::string("[") + text + "]").asArray()->front();
}

bool supports(const char *versionData, CliCommand command) {
    return intake::cliSupportsCommand(intake::parseCliVersionInfo(json(versionData)), command);
}

const CliCommand kAll[] = {CliCommand::Version, CliCommand::Status, CliCommand::Collections,
                           CliCommand::Income,  CliCommand::Propose, CliCommand::Assign,
                           CliCommand::Approve, CliCommand::Reject,  CliCommand::Execute,
                           CliCommand::Resume,  CliCommand::Gc,      CliCommand::Scan};

// The real CLI's dispatch table (feature/intake-cli cli.ts COMMANDS), as the
// mock's default scenario reports it.
const char *kV12 =
    R"({"cli":"0.3.0","schema":1,"engine":"0.2.0","commands":["scan","resolve","identify","assign",)"
    R"("propose","approve","reject","execute","gc","status","collections","income","version","bootstrap"]})";

} // anonymous namespace

int main(void) {
    @autoreleasepool {
        // --- parsing ---
        g_context = "parse";
        CliVersionInfo info = intake::parseCliVersionInfo(json(kV12));
        CHECK(info.cli == "0.3.0", "cli read");
        CHECK(info.hasCommands, "commands array seen");
        CHECK_EQ(info.commands.size(), 14, "every command name kept");
        CHECK(info.commands.front() == "scan" && info.commands.back() == "bootstrap", "in order");

        info = intake::parseCliVersionInfo(json(R"({"cli":"0.2.1","schema":1,"engine":"0.2.0"})"));
        CHECK(info.cli == "0.2.1" && !info.hasCommands && info.commands.empty(), "0.2.1: no commands array");

        info = intake::parseCliVersionInfo(json(R"({"cli":7,"commands":"reject income"})"));
        CHECK(info.cli.empty(), "a non-string cli reads as empty");
        CHECK(!info.hasCommands, "a non-array commands counts as absent");

        info = intake::parseCliVersionInfo(json(R"({"cli":"0.3.0","commands":["income",1,null,{"x":1},"gc"]})"));
        CHECK(info.hasCommands && info.commands == std::vector<std::string>({"income", "gc"}),
              "non-string entries are ignored");

        info = intake::parseCliVersionInfo(json(R"(["income"])"));
        CHECK(info.cli.empty() && !info.hasCommands, "an array is not version data");
        info = intake::parseCliVersionInfo(Json());
        CHECK(info.cli.empty() && !info.hasCommands, "nil is not version data");

        // --- contract v1.2: the commands array decides ---
        g_context = "commands";
        int supported = 0;
        for (CliCommand c : kAll) {
            if (supports(kV12, c)) supported++;
        }
        CHECK_EQ(supported, (int)(sizeof kAll / sizeof kAll[0]), "CLI 0.3.0 supports every component command");
        CHECK(supports(kV12, CliCommand::Income), "income listed: supported");
        CHECK(supports(kV12, CliCommand::Resume), "resume is execute: supported");

        const char *noIncome = R"({"cli":"0.3.0","schema":1,"commands":["status","version","execute"]})";
        CHECK(!supports(noIncome, CliCommand::Income), "income not listed: unsupported");
        CHECK(!supports(noIncome, CliCommand::Reject), "reject not listed: unsupported, whatever cli says");
        CHECK(!supports(noIncome, CliCommand::Gc), "even an old command is unsupported when not listed");
        CHECK(supports(noIncome, CliCommand::Resume), "resume follows execute");
        CHECK(supports(kV12, CliCommand::Scan), "scan listed: supported (B12)");
        CHECK(!supports(noIncome, CliCommand::Scan), "scan not listed: unsupported");

        // Amendment 004: the tag commands, only when listed (CLI 0.4.0).
        const char *v04 = R"({"cli":"0.4.0","schema":1,"commands":["status","version","tags","tag-apply"]})";
        CHECK(supports(v04, CliCommand::Tags) && supports(v04, CliCommand::TagApply), "tags and tag-apply listed");
        CHECK(!supports(kV12, CliCommand::Tags) && !supports(kV12, CliCommand::TagApply),
              "CLI 0.3.0 lists neither tag command");
        CHECK(!supports(R"({"cli":"0.4.0","schema":1})", CliCommand::Tags) &&
                  !supports(R"({"cli":"9.0.0","schema":1})", CliCommand::TagApply),
              "without a commands array: never, whatever cli says");

        // The list wins over the version: a pre-release that the strict
        // semver rejects still gets what it lists.
        const char *preRelease = R"({"cli":"0.3.0-rc.1","schema":1,"commands":["reject","execute"]})";
        CHECK(supports(preRelease, CliCommand::Reject), "listed reject on a pre-release: supported");
        CHECK(supports(preRelease, CliCommand::Resume), "listed execute on a pre-release: resume supported");
        CHECK(!supports(R"({"cli":"0.3.0","commands":[]})", CliCommand::Status),
              "an empty commands array lists nothing");

        // --- CLI 0.2.1 and older: the semver fallback ---
        g_context = "fallback";
        const char *v021 = R"({"cli":"0.2.1","schema":1,"engine":"0.2.0"})";
        CHECK(supports(v021, CliCommand::Reject), "0.2.1: reject");
        CHECK(supports(v021, CliCommand::Resume), "0.2.1: per-root resume");
        CHECK(!supports(v021, CliCommand::Income), "0.2.1: no income");
        CHECK(!supports(v021, CliCommand::Scan), "0.2.1: no automatic scan (only a CLI that lists scan)");
        CHECK(supports(v021, CliCommand::Gc) && supports(v021, CliCommand::Collections), "0.2.1: the rest");

        const char *v020 = R"({"cli":"0.2.0","schema":1,"engine":"0.2.0"})";
        CHECK(supports(v020, CliCommand::Reject), "0.2.0: reject");
        CHECK(!supports(v020, CliCommand::Resume), "0.2.0: resume would act on every placing root");

        const char *v010 = R"({"cli":"0.1.0","schema":1,"engine":"0.1.0"})";
        CHECK(!supports(v010, CliCommand::Reject), "0.1.0: no reject");
        CHECK(!supports(v010, CliCommand::Resume), "0.1.0: no per-root resume");
        CHECK(supports(v010, CliCommand::Approve) && supports(v010, CliCommand::Execute), "0.1.0: the rest");

        // A later version without the array still never gets income: only
        // the array announces it.
        CHECK(!supports(R"({"cli":"0.4.0","schema":1})", CliCommand::Income), "no array: income never");
        CHECK(!supports(R"({"cli":"0.4.0","schema":1})", CliCommand::Scan), "no array: scan never");
        CHECK(supports(R"({"cli":"0.4.0","schema":1})", CliCommand::Reject), "no array, 0.4.0: reject");

        const char *garbage = R"({"cli":"0.2.1-beta","schema":1})";
        CHECK(!supports(garbage, CliCommand::Reject) && !supports(garbage, CliCommand::Resume),
              "an unparseable cli turns the version-gated commands off");
        CHECK(supports(garbage, CliCommand::Status), "and leaves the always-present ones on");

        // --- CLI 0.5.0 (amendment 004): the semver decides, for each item ---
        g_context = "0.5.0";
        struct Check05 {
            const char *name;
            bool (*on)(const CliVersionInfo &);
        };
        const Check05 checks[] = {{"gc paths", intake::cliListsGcPaths},
                                  {"blockers", intake::cliReportsBlockers},
                                  {"deferred scans", intake::cliDefersScans},
                                  {"grown roots", intake::cliRebuildsGrownRoots}};
        for (const Check05 &c : checks) {
            auto on = [&c](const char *cli) {
                CliVersionInfo vi;
                vi.cli = cli;
                return c.on(vi);
            };
            CHECK(on("0.5.0") && on("0.5.1") && on("0.10.0") && on("1.0.0"), c.name);
            CHECK(!on("0.4.0") && !on("0.4.9") && !on("0.2.1"), c.name);
            CHECK(!on("0.5.0-rc.1") && !on("0.5") && !on(""), c.name);
            CliVersionInfo listed = intake::parseCliVersionInfo(
                json(R"({"cli":"0.4.0","schema":1,"commands":["status","gc","scan","tags","tag-apply"]})"));
            CHECK(!c.on(listed), "the commands list does not turn it on");
            listed.cli = "0.5.0";
            listed.hasCommands = false;
            listed.commands.clear();
            CHECK(c.on(listed), "nor does its absence turn it off");
        }

        // --- the argv builder accepts Resume exactly where it is offered ---
        // Integration sets CliConfig::cliVersion and cliListsCommands from
        // the same CliVersionInfo; buildInvocation must not refuse a Resume
        // that cliSupportsCommand offers.
        g_context = "resume-agreement";
        const char *versions[] = {kV12, preRelease, noIncome, v021, v020, v010, garbage,
                                  R"({"cli":"0.3.0-rc.1","schema":1,"commands":["status"]})",
                                  R"({"schema":1,"commands":["execute"]})"};
        int agreed = 0;
        for (const char *v : versions) {
            CliVersionInfo vi = intake::parseCliVersionInfo(json(v));
            intake::CliConfig config;
            config.cliPath = "/opt/intake/bin/intake";
            config.baseEnvironment = std::vector<std::string>{"PATH=/usr/bin:/bin"};
            config.bunSearchDirs = {"/nonexistent-bun-dir"};
            config.cliVersion = vi.cli;
            config.cliListsCommands = vi.hasCommands;
            intake::CliRequest resume;
            resume.command = CliCommand::Resume;
            resume.ids = {"itk_00000011"};
            const bool built = intake::buildInvocation(config, resume).status == intake::BuildStatus::Ok;
            if (!intake::cliSupportsCommand(vi, CliCommand::Resume) || built) agreed++;
        }
        CHECK_EQ(agreed, (int)(sizeof versions / sizeof versions[0]),
                 "every Resume that cliSupportsCommand offers also builds (a pre-release that lists execute included)");

        // --- contract v1.4 (CLI 0.6.0): features and the setup commands ---
        g_context = "features";
        CliVersionInfo vi = intake::parseCliVersionInfo(json(kV12));
        CHECK(!vi.hasFeatures && vi.features.empty(), "no features member: none");
        vi = intake::parseCliVersionInfo(json(R"({"cli":"0.6.0","commands":["init"],"features":"bootstrap-safe"})"));
        CHECK(!vi.hasFeatures && vi.features.empty(), "features not an array: ignored");
        vi = intake::parseCliVersionInfo(json(R"({"cli":"0.6.0","features":["bootstrap-safe",3,null,"later"]})"));
        CHECK(vi.hasFeatures && vi.features == std::vector<std::string>({"bootstrap-safe", "later"}),
              "mixed types: the strings, in order");
        CHECK(intake::cliHasFeature(vi, "bootstrap-safe") && !intake::cliHasFeature(vi, "bootstrap"), "cliHasFeature");

        g_context = "setup-commands";
        const char *v06 =
            R"({"cli":"0.6.0","schema":1,"commands":["status","version","init","doctor","bootstrap"],"features":["bootstrap-safe"]})";
        CHECK(supports(v06, CliCommand::Init) && supports(v06, CliCommand::Doctor), "0.6.0: init and doctor listed");
        CHECK(supports(v06, CliCommand::Bootstrap), "0.6.0: bootstrap listed with bootstrap-safe");
        // CLI 0.3.0 lists an older bootstrap, without the feature.
        CHECK(!supports(kV12, CliCommand::Bootstrap), "bootstrap listed without bootstrap-safe: never run");
        CHECK(!supports(kV12, CliCommand::Init) && !supports(kV12, CliCommand::Doctor), "0.3.0: no init, no doctor");
        CHECK(!supports(R"({"cli":"0.6.0","commands":["status"],"features":["bootstrap-safe"]})", CliCommand::Bootstrap),
              "the feature without the command: no bootstrap");
        const char *noArray = R"({"cli":"0.6.0","schema":1,"features":["bootstrap-safe"]})";
        CHECK(!supports(noArray, CliCommand::Init) && !supports(noArray, CliCommand::Doctor) &&
                  !supports(noArray, CliCommand::Bootstrap),
              "no commands array: the semver fallback never offers a setup command");
        CHECK(!supports(R"({"cli":"9.9.9","schema":1})", CliCommand::Init), "no fallback for a later version either");
    }
    TEST_MAIN_END();
}
