//
//  IntakeCommandArgsTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeCommandArgs: argv shapes, the zero-id invariant,
//  id validation, the forbidden flags, scan's one-income rule (B12: by
//  name, by path for a name starting with "-", refusals), bun resolution,
//  the environment, and one real run of a built argv against
//  Tests/mock-cli/intake-mock to show "[A & B]" arrives literally
//  (calls.log).
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeSettingsParse.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCommandArgs.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <algorithm>
#include <cstdlib>

using intake::BuildStatus;
using intake::CliCommand;
using intake::CliConfig;
using intake::CliInvocation;
using intake::CliRequest;
using intake::CommandClass;

namespace {

const std::string kCli = "/opt/intake/bin/intake";
std::string g_noBunDir;

CliConfig plainConfig() {
    CliConfig c;
    c.cliPath = kCli;
    c.bunSearchDirs = {g_noBunDir};
    c.baseEnvironment = std::vector<std::string>{"HOME=/Users/test", "PATH=/usr/bin:/bin", "LANG=C"};
    c.cliVersion = "0.2.1";
    return c;
}

CliRequest req(CliCommand command, std::vector<std::string> ids = {}) {
    CliRequest r;
    r.command = command;
    r.ids = std::move(ids);
    return r;
}

std::vector<std::string> args(const CliInvocation &inv) {
    return inv.arguments;
}

std::vector<std::string> v(std::initializer_list<const char *> items) {
    std::vector<std::string> out;
    for (const char *s : items) out.emplace_back(s);
    return out;
}

std::string envValue(const CliInvocation &inv, const std::string &name) {
    for (const std::string &e : inv.environment) {
        if (e.compare(0, name.size() + 1, name + "=") == 0) return e.substr(name.size() + 1);
    }
    return "<unset>";
}

int envCount(const CliInvocation &inv, const std::string &name) {
    int n = 0;
    for (const std::string &e : inv.environment) {
        if (e.compare(0, name.size() + 1, name + "=") == 0) n++;
    }
    return n;
}

bool refusedFor(const CliRequest &r) {
    CliInvocation inv = intake::buildInvocation(plainConfig(), r);
    return inv.status == BuildStatus::Refused && !inv.message.empty() && inv.arguments.empty();
}

} // anonymous namespace

int main(void) {
    @autoreleasepool {
        g_noBunDir = mock::newDir("nobun");

        // --- argv shapes ---
        g_context = "argv";
        CliInvocation inv = intake::buildInvocation(plainConfig(), req(CliCommand::Version));
        CHECK(inv.status == BuildStatus::Ok, "version builds");
        CHECK(inv.executable == kCli, "a non-.ts CLI runs directly");
        CHECK(args(inv) == v({"/opt/intake/bin/intake", "version", "--json"}), "version argv");

        CliRequest status = req(CliCommand::Status);
        status.filters = {{"status", "proposed"}, {"root_path", "/a=b"}};
        CHECK(args(intake::buildInvocation(plainConfig(), status)) ==
                  v({"/opt/intake/bin/intake", "status", "--filter", "status=proposed", "--filter",
                     "root_path=/a=b", "--json"}),
              "status --filter argv (value may contain '=')");
        CHECK(args(intake::buildInvocation(plainConfig(), req(CliCommand::Collections))) ==
                  v({"/opt/intake/bin/intake", "collections", "--json"}),
              "collections argv");
        CHECK(args(intake::buildInvocation(plainConfig(), req(CliCommand::Income))) ==
                  v({"/opt/intake/bin/intake", "income", "--json"}),
              "income argv");
        CHECK(args(intake::buildInvocation(plainConfig(),
                                           req(CliCommand::Propose, {"itk_0000000b", "itk_0000000c"}))) ==
                  v({"/opt/intake/bin/intake", "propose", "itk_0000000b", "itk_0000000c", "--json"}),
              "propose argv");

        CliRequest assign = req(CliCommand::Assign, {"itk_0000000e"});
        assign.collection = "[A & B]";
        CHECK(args(intake::buildInvocation(plainConfig(), assign)) ==
                  v({"/opt/intake/bin/intake", "assign", "itk_0000000e", "--collection", "[A & B]", "--by",
                     "user", "--json"}),
              "assign argv: collection as one literal argument, --by user");

        CHECK(args(intake::buildInvocation(plainConfig(), req(CliCommand::Approve, {"itk_0000000d"}))) ==
                  v({"/opt/intake/bin/intake", "approve", "itk_0000000d", "--json"}),
              "approve argv");
        CliRequest reject = req(CliCommand::Reject, {"itk_0000000a"});
        CHECK(args(intake::buildInvocation(plainConfig(), reject)) ==
                  v({"/opt/intake/bin/intake", "reject", "itk_0000000a", "--json"}),
              "reject argv without a reason");
        reject.reason = "--approved";
        CHECK(args(intake::buildInvocation(plainConfig(), reject)) ==
                  v({"/opt/intake/bin/intake", "reject", "itk_0000000a", "--reason", "--approved", "--json"}),
              "a reason that looks like a flag stays the value of --reason");
        CHECK(args(intake::buildInvocation(plainConfig(), req(CliCommand::Execute, {"itk_00000010"}))) ==
                  v({"/opt/intake/bin/intake", "execute", "itk_00000010", "--json"}),
              "execute argv");
        CHECK(args(intake::buildInvocation(plainConfig(), req(CliCommand::Resume, {"itk_00000011"}))) ==
                  v({"/opt/intake/bin/intake", "execute", "itk_00000011", "--resume", "--json"}),
              "resume argv");
        CliRequest gc = req(CliCommand::Gc, {"itk_00000012"});
        gc.dryRun = true;
        CHECK(args(intake::buildInvocation(plainConfig(), gc)) ==
                  v({"/opt/intake/bin/intake", "gc", "itk_00000012", "--dry-run", "--json"}),
              "gc --dry-run argv");
        CHECK(args(intake::buildInvocation(plainConfig(),
                                           req(CliCommand::Approve,
                                               {"itk_0000000d", "itk_0000000e", "itk_0000000d"}))) ==
                  v({"/opt/intake/bin/intake", "approve", "itk_0000000d", "itk_0000000e", "--json"}),
              "a repeated id is passed once, first position kept");

        // --- the zero-id invariant, every mutating command, dry runs too ---
        g_context = "zero-ids";
        const CliCommand mutating[] = {CliCommand::Propose, CliCommand::Assign, CliCommand::Approve,
                                       CliCommand::Reject,  CliCommand::Execute, CliCommand::Resume,
                                       CliCommand::Gc};
        int refusedCount = 0, total = 0;
        for (CliCommand cmd : mutating) {
            for (bool dry : {false, true}) {
                CliRequest r = req(cmd);
                r.dryRun = dry;
                if (cmd == CliCommand::Assign) r.collection = "Test Collection A";
                total++;
                if (refusedFor(r)) refusedCount++;
            }
        }
        CHECK_EQ(refusedCount, total, "every mutating command with no ids is refused");
        CHECK(intake::buildInvocation(plainConfig(), req(CliCommand::Gc)).message.find("every root") !=
                  std::string::npos,
              "the gc refusal explains the danger");
        CliRequest gcOnlyBad = req(CliCommand::Gc, {});
        gcOnlyBad.dryRun = true;
        CHECK(refusedFor(gcOnlyBad), "bare gc --dry-run is refused");

        // --- ids must be sidecar ids ---
        g_context = "ids";
        const char *badIds[] = {"--approved", "--all", "--all-resolved", "-x", "itk_0000000G", "itk_000000b",
                                "itk_0000000bb", "ITK_0000000B", " itk_0000000b", "", "/Volumes/x",
                                "income/dump", "itk_0000000b\n"};
        int badRefused = 0;
        for (const char *bad : badIds) {
            if (refusedFor(req(CliCommand::Approve, {"itk_0000000d", bad}))) badRefused++;
        }
        CHECK_EQ(badRefused, (int)(sizeof badIds / sizeof badIds[0]), "every non-id ref is refused");
        CHECK(intake::isSidecarId("itk_0123abcd"), "a sidecar id is accepted");
        CHECK(!intake::isSidecarId(std::string("itk_0123abc\0", 12)), "a NUL inside an id is not an id");

        // --- other request checks ---
        g_context = "request-checks";
        CHECK(refusedFor(req(CliCommand::Status, {"itk_0000000b"})), "status takes no ids");
        CHECK(refusedFor(req(CliCommand::Income, {"itk_0000000b"})), "income takes no ids");
        CliRequest dryRead = req(CliCommand::Version);
        dryRead.dryRun = true;
        CHECK(refusedFor(dryRead), "read commands have no --dry-run");
        CliRequest dryIncome = req(CliCommand::Income);
        dryIncome.dryRun = true;
        CHECK(refusedFor(dryIncome), "income has no --dry-run");
        CliRequest noCollection = req(CliCommand::Assign, {"itk_0000000e"});
        CHECK(refusedFor(noCollection), "assign without a collection is refused");
        CliRequest stray = req(CliCommand::Approve, {"itk_0000000d"});
        stray.collection = "X";
        CHECK(refusedFor(stray), "a collection on another command is refused");
        CliRequest strayReason = req(CliCommand::Approve, {"itk_0000000d"});
        strayReason.reason = "x";
        CHECK(refusedFor(strayReason), "a reason on another command is refused");
        CliRequest strayFilter = req(CliCommand::Collections);
        strayFilter.filters = {{"status", "new"}};
        CHECK(refusedFor(strayFilter), "filters on another command are refused");
        CliRequest badKey = req(CliCommand::Status);
        badKey.filters = {{"", "new"}};
        CHECK(refusedFor(badKey), "an empty filter key is refused");
        badKey.filters = {{"a=b", "c"}};
        CHECK(refusedFor(badKey), "a filter key containing '=' is refused");
        CliRequest nul = req(CliCommand::Assign, {"itk_0000000e"});
        nul.collection = std::string("A\0B", 3);
        CHECK(refusedFor(nul), "a NUL byte in the collection is refused");

        // --- forbidden flags never appear in any argv ---
        g_context = "forbidden-flags";
        std::vector<CliRequest> all = {req(CliCommand::Version), req(CliCommand::Status),
                                       req(CliCommand::Collections), req(CliCommand::Income)};
        for (CliCommand cmd : mutating) {
            for (bool dry : {false, true}) {
                CliRequest r = req(cmd, {"itk_0000000b"});
                r.dryRun = dry;
                if (cmd == CliCommand::Assign) r.collection = "C";
                if (cmd == CliCommand::Reject) r.reason = "why";
                all.push_back(r);
            }
        }
        bool clean = true, allBuilt = true, allJson = true;
        for (const CliRequest &r : all) {
            CliInvocation i = intake::buildInvocation(plainConfig(), r);
            if (i.status != BuildStatus::Ok) allBuilt = false;
            for (const std::string &a : i.arguments) {
                if (a == "--all-resolved" || a == "--approved" || a == "--all") clean = false;
            }
            if (i.arguments.empty() || i.arguments.back() != "--json") allJson = false;
            if (r.command == CliCommand::Gc && i.arguments.size() < 4) clean = false; // bare gc
        }
        CHECK(allBuilt, "every valid request builds");
        CHECK(clean, "no --all-resolved, --approved, --all or bare gc in any argv");
        CHECK(allJson, "every argv ends with --json");

        // --- command classes (doc 03 v1.2 "Timeouts") ---
        g_context = "classes";
        CHECK(intake::commandClass(req(CliCommand::Status)) == CommandClass::ReadOnly, "status: read-only");
        CHECK(intake::commandClass(req(CliCommand::Income)) == CommandClass::ReadOnly,
              "income: read-only, killable at the budget");
        CHECK(!intake::isMutatingCommand(CliCommand::Income), "income is not mutating");
        CHECK(intake::commandClass(req(CliCommand::Approve, {"itk_0000000d"})) == CommandClass::Mutating,
              "approve: mutating");
        CHECK(intake::commandClass(req(CliCommand::Execute, {"itk_00000010"})) == CommandClass::Detached,
              "execute: detached");
        CHECK(intake::commandClass(req(CliCommand::Resume, {"itk_00000011"})) == CommandClass::Detached,
              "resume: detached");
        // A mutating command is classified by command, whatever its flags: a
        // dry run is never killed at the budget.
        CliRequest dryExec = req(CliCommand::Execute, {"itk_00000010"});
        dryExec.dryRun = true;
        CHECK(intake::commandClass(dryExec) == CommandClass::ExecuteDryRun,
              "execute --dry-run: reported at the budget, never killed");
        CliRequest dryGc = req(CliCommand::Gc, {"itk_00000012"});
        dryGc.dryRun = true;
        CHECK(intake::commandClass(dryGc) == CommandClass::Mutating, "gc --dry-run: mutating policy");
        CliRequest dryResume = req(CliCommand::Resume, {"itk_00000011"});
        dryResume.dryRun = true;
        CHECK(intake::commandClass(dryResume) == CommandClass::ExecuteDryRun,
              "resume --dry-run: execute's dry-run policy");
        CliRequest dryPropose = req(CliCommand::Propose, {"itk_0000000b"});
        dryPropose.dryRun = true;
        CHECK(intake::commandClass(dryPropose) == CommandClass::Mutating, "propose --dry-run: mutating policy");
        CliRequest dryReject = req(CliCommand::Reject, {"itk_0000000a"});
        dryReject.dryRun = true;
        CHECK(intake::commandClass(dryReject) == CommandClass::Mutating, "reject --dry-run: mutating policy");
        CHECK(intake::commandClass(req(CliCommand::Gc, {"itk_00000012"})) == CommandClass::Mutating,
              "gc: mutating");
        CHECK(std::string(intake::cliCommandName(CliCommand::Resume)) == "resume" &&
                  std::string(intake::cliCommandWord(CliCommand::Resume)) == "execute",
              "resume is logged as resume, sent as execute");

        // --- resume needs a CLI that scopes it to the ids (0.2.1, 5a665e93) ---
        g_context = "resume-version";
        CliConfig old = plainConfig();
        int resumeRefused = 0;
        const char *tooOld[] = {"", "0.1.0", "0.2.0", "0.2.1-rc.1", "garbage"};
        for (const char *version : tooOld) {
            old.cliVersion = version;
            CliInvocation i = intake::buildInvocation(old, req(CliCommand::Resume, {"itk_00000011"}));
            if (i.status == BuildStatus::Refused && i.arguments.empty() &&
                i.message.find("every placing root") != std::string::npos) {
                resumeRefused++;
            }
        }
        CHECK_EQ(resumeRefused, (int)(sizeof tooOld / sizeof tooOld[0]),
                 "resume is refused while the CLI is unknown or older than 0.2.1");
        old.cliVersion = "0.2.0";
        CHECK(intake::buildInvocation(old, dryResume).status == BuildStatus::Refused,
              "resume --dry-run is refused on 0.2.0 too");
        CHECK(intake::buildInvocation(old, req(CliCommand::Execute, {"itk_00000010"})).status == BuildStatus::Ok,
              "plain execute is scoped by its ids on every version");
        old.cliVersion = "0.3.0";
        CHECK(intake::buildInvocation(old, req(CliCommand::Resume, {"itk_00000011"})).status == BuildStatus::Ok,
              "resume builds on a later CLI");
        // A v1.2 CLI (it lists commands) scopes resume to the ids whatever
        // its cli string: the same rule as cliSupportsCommand.
        CliConfig listed = plainConfig();
        listed.cliListsCommands = true;
        listed.cliVersion = "0.3.0-rc.1";
        CHECK(intake::buildInvocation(listed, req(CliCommand::Resume, {"itk_00000011"})).status == BuildStatus::Ok,
              "resume builds on a pre-release that lists commands");
        listed.cliVersion.clear();
        CHECK(intake::buildInvocation(listed, dryResume).status == BuildStatus::Ok,
              "and on a CLI that lists commands without a cli string");

        // --- scan (B12): one income, by name, or by path for a name
        // starting with "-"; never with ids, never bare, never --all ---
        g_context = "scan";
        CliRequest scan = req(CliCommand::Scan);
        scan.income = "local";
        scan.incomePath = "/Users/x/Music/fixture-income";
        inv = intake::buildInvocation(plainConfig(), scan);
        CHECK(inv.status == BuildStatus::Ok && args(inv) == v({"/opt/intake/bin/intake", "scan", "local", "--json"}),
              "scan <name> --json");
        scan.incomePath.clear();
        CHECK(args(intake::buildInvocation(plainConfig(), scan)) ==
                  v({"/opt/intake/bin/intake", "scan", "local", "--json"}),
              "the path is optional for an ordinary name");
        scan.income = "[A & B] 2024";
        CHECK(args(intake::buildInvocation(plainConfig(), scan)) ==
                  v({"/opt/intake/bin/intake", "scan", "[A & B] 2024", "--json"}),
              "a name with spaces and shell characters arrives as one literal argument");
        bool byPath = true, noFlag = true;
        for (const char *dash : {"--all", "-x", "--json", "--force", "--filter", "-"}) {
            CliRequest r = req(CliCommand::Scan);
            r.income = dash;
            r.incomePath = "/Users/x/Music/fixture-income";
            CliInvocation i = intake::buildInvocation(plainConfig(), r);
            if (args(i) != v({"/opt/intake/bin/intake", "scan", "/Users/x/Music/fixture-income", "--json"})) byPath = false;
            for (size_t k = 0; k < i.arguments.size(); k++) {
                const std::string &a = i.arguments[k];
                // The last argument is the module's own --json, which equals
                // the name "--json" and is no leak of it.
                const bool ownJson = k + 1 == i.arguments.size() && a == "--json";
                if (a == "--all" || (a == dash && !ownJson)) noFlag = false;
            }
        }
        CHECK(byPath, "a name starting with '-' is sent as the income's absolute path");
        CHECK(noFlag, "so neither the name nor --all ever reaches the CLI as a flag");
        CliRequest dashNoPath = req(CliCommand::Scan);
        dashNoPath.income = "--all";
        CHECK(refusedFor(dashNoPath), "a name starting with '-' without its path is refused");
        CliRequest bareScan = req(CliCommand::Scan);
        CHECK(refusedFor(bareScan), "scan with no income is refused (the only other form is --all)");
        CHECK(intake::buildInvocation(plainConfig(), bareScan).message.find("--all") != std::string::npos,
              "the refusal says why");
        CliRequest scanIds = req(CliCommand::Scan, {"itk_0000000b"});
        scanIds.income = "local";
        CHECK(refusedFor(scanIds), "scan takes no ids");
        CliRequest scanDry = req(CliCommand::Scan);
        scanDry.income = "local";
        scanDry.dryRun = true;
        CHECK(refusedFor(scanDry), "no scan dry run is built");
        CliRequest scanNul = req(CliCommand::Scan);
        scanNul.income = std::string("lo\0cal", 6);
        CHECK(refusedFor(scanNul), "a NUL byte in the income name is refused");
        CliRequest scanRelative = req(CliCommand::Scan);
        scanRelative.income = "-x";
        scanRelative.incomePath = "Music/fixture-income";
        CHECK(refusedFor(scanRelative), "a relative income path is refused");
        scanRelative.income = "local";
        CHECK(refusedFor(scanRelative), "also when the name would be sent");
        CliRequest scanPathNul = req(CliCommand::Scan);
        scanPathNul.income = "-x";
        scanPathNul.incomePath = std::string("/Users/x/\0intake", 16);
        CHECK(refusedFor(scanPathNul), "a NUL byte in the income path is refused");
        CliRequest strayIncome = req(CliCommand::Status);
        strayIncome.income = "local";
        CHECK(refusedFor(strayIncome), "an income on another command is refused");
        CliRequest strayIncomePath = req(CliCommand::Approve, {"itk_0000000d"});
        strayIncomePath.incomePath = "/Users/x/Music/fixture-income";
        CHECK(refusedFor(strayIncomePath), "an income path on another command is refused");
        CliRequest scanCollection = scan;
        scanCollection.collection = "X";
        CHECK(refusedFor(scanCollection), "scan takes no collection");
        CHECK(intake::isMutatingCommand(CliCommand::Scan), "scan is mutating");
        CHECK(intake::commandClass(scan) == CommandClass::Mutating,
              "scan: class Mutating (reported at 10 s, killed only at the 15-minute cap)");
        CHECK(std::string(intake::cliCommandWord(CliCommand::Scan)) == "scan" &&
                  std::string(intake::cliCommandName(CliCommand::Scan)) == "scan",
              "sent and logged as scan");
        CliConfig unconfigured = plainConfig();
        unconfigured.cliPath.clear();
        CHECK(intake::buildInvocation(unconfigured, bareScan).status == BuildStatus::Refused,
              "request checks come first: a bare scan is refused even when unconfigured");

        // --- configuration problems are NoCli, never a spawn ---
        g_context = "no-cli";
        CliConfig c = plainConfig();
        c.cliPath.clear();
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).status == BuildStatus::NoCli,
              "no CLI path: NoCli");
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).message == intake::kNotSetUpText,
              "with the not-set-up text");
        c.noCliReason = "the bundled CLI is missing";
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).message == "the bundled CLI is missing",
              "or the reason there is");
        c.cliPath = "intake";
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).status == BuildStatus::NoCli,
              "a relative CLI path: NoCli");
        c.cliPath = "~/intake/cli.ts";
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).status == BuildStatus::NoCli,
              "an unexpanded ~ path: NoCli");
        c = plainConfig();
        c.cliPath = "";
        CHECK(intake::buildInvocation(c, req(CliCommand::Gc)).status == BuildStatus::Refused,
              "request checks come first: a bare gc is refused even when unconfigured");

        // --- .ts through bun ---
        g_context = "bun";
        std::string dirA = mock::newDir("bunA"), dirB = mock::newDir("bunB"), dirC = mock::newDir("bunC");
        std::string cliTs = mock::newDir("cli") + "/cli.ts";
        mock::writeFile(cliTs, "// cli\n");
        mock::writeFile(dirA + "/bun", "#!/bin/bash\n", 0644); // not executable: skipped
        mock::writeFile(dirB + "/bun", "#!/bin/bash\n", 0755);
        mock::writeFile(dirC + "/bun", "#!/bin/bash\n", 0755);
        c = plainConfig();
        c.cliPath = cliTs;
        c.bunSearchDirs = {g_noBunDir, dirA, dirB + "/", dirC};
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(inv.status == BuildStatus::Ok, ".ts with bun builds");
        CHECK(inv.executable == dirB + "/bun", "first executable bun wins; a non-executable one is skipped");
        CHECK(args(inv) == std::vector<std::string>({dirB + "/bun", cliTs, "status", "--json"}),
              ".ts argv: [bun, cli.ts, command, --json]");
        CHECK(envValue(inv, "PATH") == dirB + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
              "PATH: bun dir, standard dirs, inherited extras, no duplicates");

        c.bunPath = dirC + "/bun";
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(inv.executable == dirC + "/bun", "an explicit bun path wins over the search");
        c.bunPath = dirA + "/bun";
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).status == BuildStatus::NoCli,
              "a .ts CLI with an explicit bun that is not executable: NoCli, no fallback");
        c.bunPath.clear();
        c.bunSearchDirs = {g_noBunDir, dirA};
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(inv.status == BuildStatus::NoCli && inv.message.find("bun") != std::string::npos,
              "no executable bun: NoCli naming bun");
        c.bunSearchDirs = {dirB};
        c.cliPath = cliTs + ".missing.ts";
        CHECK(intake::buildInvocation(c, req(CliCommand::Status)).status == BuildStatus::NoCli,
              "a missing .ts script: NoCli");

        // A non-.ts CLI still gets the bun directory on PATH (bun shebang).
        c = plainConfig();
        c.bunSearchDirs = {dirB};
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(inv.executable == kCli && envValue(inv, "PATH").rfind(dirB + ":", 0) == 0,
              "non-.ts CLI: run directly, bun dir still first on PATH");
        // It does not need bun, so a stale explicit bun is ignored, not fatal.
        for (const std::string &stale : {dirA + "/bun", std::string("/nonexistent/bun"), std::string("bun")}) {
            c.bunPath = stale;
            inv = intake::buildInvocation(c, req(CliCommand::Status));
            CHECK(inv.status == BuildStatus::Ok && inv.executable == kCli &&
                      envValue(inv, "PATH").rfind(dirB + ":", 0) == 0,
                  "non-.ts CLI with an unusable explicit bun: ignored, bun probed instead");
        }

        std::vector<std::string> dirs =
            intake::defaultBunSearchDirs({"HOME=/Users/test/", "PATH=/x"});
        CHECK(dirs == std::vector<std::string>({"/Users/test/.bun/bin", "/opt/homebrew/bin", "/usr/local/bin"}),
              "default bun dirs: ~/.bun/bin, /opt/homebrew/bin, /usr/local/bin");
        CHECK(intake::defaultBunSearchDirs({"PATH=/x"}).size() == 2, "no HOME: ~/.bun/bin skipped");
        CHECK(intake::defaultBunSearchDirs({"HOME=relative"}).size() == 2, "relative HOME: skipped");

        // --- environment ---
        g_context = "env";
        c = plainConfig();
        c.baseEnvironment = std::vector<std::string>{
            "HOME=/Users/test", "PATH=/custom/bin:/usr/bin::/sbin", "INTAKE_RULES_DIR=/inherited/rules",
            "MALFORMED", "=nokey", "KEEP=a=b"};
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(envValue(inv, "PATH") == "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/custom/bin",
              "PATH: standard dirs first, inherited extras kept, empty entries dropped");
        CHECK_EQ(envCount(inv, "PATH"), 1, "exactly one PATH");
        CHECK(envValue(inv, "INTAKE_RULES_DIR") == "/inherited/rules",
              "not configured: an inherited INTAKE_RULES_DIR is kept");
        CHECK(envValue(inv, "KEEP") == "a=b" && envValue(inv, "HOME") == "/Users/test",
              "other variables pass through");
        CHECK(std::find(inv.environment.begin(), inv.environment.end(), "MALFORMED") == inv.environment.end() &&
                  std::find(inv.environment.begin(), inv.environment.end(), "=nokey") == inv.environment.end(),
              "malformed entries are dropped");
        c.rulesDir = "/Users/test/music-rules";
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(envValue(inv, "INTAKE_RULES_DIR") == "/Users/test/music-rules" &&
                  envCount(inv, "INTAKE_RULES_DIR") == 1,
              "configured: INTAKE_RULES_DIR set, replacing the inherited one");
        c.baseEnvironment = std::vector<std::string>{"HOME=/h"};
        c.rulesDir.clear();
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(envValue(inv, "INTAKE_RULES_DIR") == "<unset>", "not configured and not inherited: unset");
        CHECK(envValue(inv, "PATH") == "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
              "no inherited PATH: the standard directories");

        // buildInvocation never reads environ (worker queues); the caller
        // snapshots it on the main thread.
        setenv("INTAKE_B1_TEST_MARKER", "present", 1);
        c.baseEnvironment.reset();
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(inv.status == BuildStatus::NoCli && inv.message.find("environment") != std::string::npos,
              "no environment snapshot: NoCli, environ is not read");
        c.baseEnvironment = intake::processEnvironmentSnapshot();
        inv = intake::buildInvocation(c, req(CliCommand::Status));
        CHECK(inv.status == BuildStatus::Ok && envValue(inv, "INTAKE_B1_TEST_MARKER") == "present",
              "a snapshot of this process's environment is inherited");
        unsetenv("INTAKE_B1_TEST_MARKER");

        // --- a built argv against the mock: "[A & B]" arrives literally ---
        // --- tag commands (doc 03 v1.3, amendment 004) ---
        g_context = "tags";
        {
            const std::string intakeBin = "/opt/intake/bin/intake";
            const std::string mbid = "0d4b5c1a-2f3e-4a5b-9c6d-7e8f9a0b1c2d";
            CliRequest tags = req(CliCommand::Tags, {"itk_000a0003"});
            tags.offline = true;
            CHECK(args(intake::buildInvocation(plainConfig(), tags)) ==
                      v({"/opt/intake/bin/intake", "tags", "itk_000a0003", "--offline", "--json"}),
                  "tags by id, offline");
            CHECK(intake::commandClass(tags) == CommandClass::ReadOnly, "tags: read-only");
            CHECK(!intake::isMutatingCommand(CliCommand::Tags), "tags is not mutating");

            CliRequest lookup = req(CliCommand::Tags, {"itk_000a0003"});
            lookup.mbRelease = mbid;
            lookup.discogsRelease = "1234567";
            CHECK(args(intake::buildInvocation(plainConfig(), lookup)) ==
                      std::vector<std::string>({intakeBin, "tags", "itk_000a0003", "--mb", mbid, "--discogs", "1234567",
                                                "--json"}),
                  "tags with a release switch, online");

            CliRequest byDir = req(CliCommand::Tags);
            byDir.releaseDir = "/Volumes/music/music.hq/Test Collection A/UAT Artist/UAT Artist - 2026 - 09 Placed";
            byDir.incomeFolders = {"/Volumes/music/income", "/Users/x/Music/fixture-income"};
            CHECK(args(intake::buildInvocation(plainConfig(), byDir)) ==
                      std::vector<std::string>({intakeBin, "tags", "--release-dir", byDir.releaseDir, "--json"}),
                  "tags --release-dir, without --offline (Look up by audio)");
            byDir.offline = true;
            CHECK(args(intake::buildInvocation(plainConfig(), byDir)).back() == "--json" &&
                      args(intake::buildInvocation(plainConfig(), byDir))[4] == "--offline",
                  "tags --release-dir --offline");

            // One release, its rules.
            CHECK(refusedFor(req(CliCommand::Tags)), "tags with no release: refused");
            CHECK(refusedFor(req(CliCommand::Tags, {"itk_000a0003", "itk_000a0004"})), "two ids: refused");
            CHECK(refusedFor(req(CliCommand::Tags, {"/Volumes/music/x"})), "a folder as an id: refused");
            CliRequest both = byDir;
            both.ids = {"itk_000a0003"};
            CHECK(refusedFor(both), "an id and a release dir: refused");
            auto dirRefused = [&](const std::string &dir) {
                CliRequest r = req(CliCommand::Tags);
                r.releaseDir = dir;
                r.incomeFolders = {"/Volumes/music/income", "/Users/x/Music/fixture-income"};
                return refusedFor(r);
            };
            CHECK(dirRefused("music.hq/Album"), "a relative release dir: refused");
            CHECK(dirRefused(std::string("/Volumes/music/a\0b", 18)), "a NUL byte: refused");
            CHECK(dirRefused("/Volumes/music/music.hq/../income/x"), "a '..' segment: refused");
            CHECK(dirRefused("/Volumes/music//music.hq/x"), "a '//': refused");
            CHECK(dirRefused("/Volumes/music/music.hq/x/"), "a trailing '/': refused");
            CHECK(dirRefused("/"), "the root folder: refused");
            CHECK(dirRefused("/Volumes/music/income"), "an income folder itself: refused");
            CHECK(dirRefused("/Volumes/music/income/Artist - Album"), "a folder in an income folder: refused");
            CHECK(dirRefused("/Users/x/Music/fixture-income/a/b"), "under the second income folder: refused");
            CHECK(!dirRefused("/Volumes/music/income2/Artist - Album"), "a sibling with a longer name: allowed");
            CHECK(!dirRefused("/Volumes/music"), "a folder above an income folder: allowed (the CLI decides)");
            CliRequest badIncome = byDir;
            badIncome.incomeFolders = {"income"};
            CHECK(refusedFor(badIncome), "a relative income folder: refused");
            CliRequest incomeById = req(CliCommand::Tags, {"itk_000a0003"});
            incomeById.incomeFolders = {"/Volumes/music/income"};
            CHECK(refusedFor(incomeById), "income folders without a release dir: refused");

            CliRequest badMb = lookup;
            badMb.mbRelease = "not-a-uuid";
            CHECK(refusedFor(badMb), "--mb that is not a UUID: refused");
            badMb.mbRelease = "0d4b5c1a-2f3e-4a5b-9c6d-7e8f9a0b1c2";
            CHECK(refusedFor(badMb), "--mb one digit short: refused");
            CliRequest badDiscogs = lookup;
            badDiscogs.discogsRelease = "0123";
            CHECK(refusedFor(badDiscogs), "--discogs with a leading 0: refused");
            badDiscogs.discogsRelease = "12345678901234567";
            CHECK(refusedFor(badDiscogs), "--discogs of 17 digits: refused");
            badDiscogs.discogsRelease = "--offline";
            CHECK(refusedFor(badDiscogs), "--discogs that looks like a flag: refused");
            CliRequest dryTags = tags;
            dryTags.dryRun = true;
            CHECK(refusedFor(dryTags), "tags --dry-run: refused");
            CliRequest formTags = tags;
            formTags.choicesFile = "/tmp/x.json";
            CHECK(refusedFor(formTags), "tags with a choices file: refused");
            CliRequest tagOptsOnStatus = req(CliCommand::Status);
            tagOptsOnStatus.offline = true;
            CHECK(refusedFor(tagOptsOnStatus), "status --offline: refused");
            CliRequest dirOnPropose = req(CliCommand::Propose, {"itk_0000000b"});
            dirOnPropose.releaseDir = "/Volumes/music/x";
            CHECK(refusedFor(dirOnPropose), "propose with a release dir: refused");

            CHECK(intake::isMbReleaseId("0D4B5C1A-2F3E-4A5B-9C6D-7E8F9A0B1C2D"), "upper-case UUID accepted");
            CHECK(intake::isDiscogsReleaseId("1") && intake::isDiscogsReleaseId("1234567890123456"),
                  "1 to 16 digits");
            CHECK(intake::isUndoId("u_0123456789ab") && !intake::isUndoId("u_0123456789AB") &&
                      !intake::isUndoId("u_0123456789a"),
                  "undo ids: u_ and 12 lower-case hex digits");
            CHECK(intake::pathAtOrUnder("/a/b", "/a") && intake::pathAtOrUnder("/a", "/a") &&
                      !intake::pathAtOrUnder("/ab", "/a") && intake::pathAtOrUnder("/x", "/"),
                  "pathAtOrUnder: whole components");
        }

        g_context = "tag-apply";
        {
            const std::string intakeBin = "/opt/intake/bin/intake";
            CHECK(intake::isMutatingCommand(CliCommand::TagApply), "tag-apply is mutating");
            CliRequest store = req(CliCommand::TagApply, {"itk_000a0003"});
            store.tagForm = intake::TagApplyForm::Choices;
            store.choicesFile = "/Users/x/Library/Caches/foo_jl_intake/tagchoices-1.json";
            store.rememberArtist = true;
            CHECK(args(intake::buildInvocation(plainConfig(), store)) ==
                      std::vector<std::string>({intakeBin, "tag-apply", "itk_000a0003", "--choices", store.choicesFile,
                                                "--remember-artist", "--json"}),
                  "store or write: --choices with --remember-artist");
            CHECK(intake::commandClass(store) == CommandClass::TagWrite, "a real tag-apply: TagWrite");

            CliRequest preview = store;
            preview.rememberArtist = false;
            preview.dryRun = true;
            preview.offline = true;
            CHECK(args(intake::buildInvocation(plainConfig(), preview)) ==
                      std::vector<std::string>({intakeBin, "tag-apply", "itk_000a0003", "--choices", store.choicesFile,
                                                "--offline", "--dry-run", "--json"}),
                  "Preview: --choices --offline --dry-run");
            CHECK(intake::commandClass(preview) == CommandClass::ReadOnly, "tag-apply --dry-run: read-only");

            CliRequest better = req(CliCommand::TagApply, {"itk_000a0003"});
            better.tagForm = intake::TagApplyForm::AllBetter;
            better.filesFrom = "income";
            better.discogsRelease = "1234567";
            better.dryRun = true;
            better.offline = true;
            CHECK(args(intake::buildInvocation(plainConfig(), better)) ==
                      std::vector<std::string>({intakeBin, "tag-apply", "itk_000a0003", "--all-better", "--files-from",
                                                "income", "--discogs", "1234567", "--offline", "--dry-run", "--json"}),
                  "Pick all better: --all-better --files-from --dry-run --offline");
            CliRequest realBetter = better;
            realBetter.dryRun = false;
            CHECK(refusedFor(realBetter), "a real --all-better: refused (never sent)");
            CliRequest noFilesFrom = better;
            noFilesFrom.filesFrom = "";
            CHECK(refusedFor(noFilesFrom), "--all-better without --files-from: refused");
            noFilesFrom.filesFrom = "both";
            CHECK(refusedFor(noFilesFrom), "--files-from other than income or library: refused");
            CliRequest rememberBetter = better;
            rememberBetter.rememberArtist = true;
            CHECK(refusedFor(rememberBetter), "--remember-artist with --all-better: refused");

            CliRequest clear = req(CliCommand::TagApply, {"itk_000a0003"});
            clear.tagForm = intake::TagApplyForm::Clear;
            CHECK(args(intake::buildInvocation(plainConfig(), clear)) ==
                      v({"/opt/intake/bin/intake", "tag-apply", "itk_000a0003", "--clear", "--json"}),
                  "--clear");
            CliRequest undo = req(CliCommand::TagApply, {"itk_000a0009"});
            undo.tagForm = intake::TagApplyForm::Undo;
            undo.undoId = "u_0123456789ab";
            CHECK(args(intake::buildInvocation(plainConfig(), undo)) ==
                      v({"/opt/intake/bin/intake", "tag-apply", "itk_000a0009", "--undo", "u_0123456789ab", "--json"}),
                  "--undo");
            CliRequest recover = req(CliCommand::TagApply);
            recover.releaseDir = "/Volumes/music/music.hq/A/B";
            recover.tagForm = intake::TagApplyForm::Recover;
            CHECK(args(intake::buildInvocation(plainConfig(), recover)) ==
                      v({"/opt/intake/bin/intake", "tag-apply", "--release-dir", "/Volumes/music/music.hq/A/B",
                         "--recover", "--json"}),
                  "--recover by release dir");
            CHECK(intake::commandClass(recover) == CommandClass::TagWrite, "--recover: TagWrite");

            CHECK(refusedFor(req(CliCommand::TagApply)), "tag-apply with no release: refused");
            CliRequest noFile = req(CliCommand::TagApply, {"itk_000a0003"});
            CHECK(refusedFor(noFile), "the choices form without a file: refused");
            noFile.choicesFile = "tagchoices.json";
            CHECK(refusedFor(noFile), "a relative choices file: refused");
            CliRequest badUndo = undo;
            badUndo.undoId = "u_XYZ";
            CHECK(refusedFor(badUndo), "a malformed undo id: refused");
            CliRequest undoIdOnClear = clear;
            undoIdOnClear.undoId = "u_0123456789ab";
            CHECK(refusedFor(undoIdOnClear), "an undo id with --clear: refused");
            CliRequest fileOnClear = clear;
            fileOnClear.choicesFile = store.choicesFile;
            CHECK(refusedFor(fileOnClear), "a choices file with --clear: refused");
            CliRequest mbOnChoices = store;
            mbOnChoices.mbRelease = "0d4b5c1a-2f3e-4a5b-9c6d-7e8f9a0b1c2d";
            CHECK(refusedFor(mbOnChoices), "--mb with --choices: refused");
            CliRequest filesFromOnChoices = store;
            filesFromOnChoices.filesFrom = "income";
            CHECK(refusedFor(filesFromOnChoices), "--files-from with --choices: refused");
            CliRequest dryClear = clear;
            dryClear.dryRun = true;
            CHECK(refusedFor(dryClear), "--clear --dry-run: refused");
            CliRequest dryRecover = recover;
            dryRecover.dryRun = true;
            CHECK(refusedFor(dryRecover), "--recover --dry-run: refused");
            CliRequest dirInIncome = recover;
            dirInIncome.releaseDir = "/Volumes/music/income/A";
            dirInIncome.incomeFolders = {"/Volumes/music/income"};
            CHECK(refusedFor(dirInIncome), "tag-apply --release-dir in an income folder: refused");
        }

        // --- setup commands (doc 03 v1.4) ---
        g_context = "setup-argv";
        const std::string specDir = "/Users/x/Library/Caches/foo_jl_intake";
        const std::string specFile = specDir + "/setupspec-4242-7.json";
        CliRequest init = req(CliCommand::Init);
        init.targetRulesDir = "/Users/x/.config/intake/rules";
        init.specFile = specFile;
        init.specDirectory = specDir;
        inv = intake::buildInvocation(plainConfig(), init);
        CHECK(inv.status == BuildStatus::Ok, "init builds");
        CHECK(args(inv) == v({"/opt/intake/bin/intake", "init", "--rules-dir", "/Users/x/.config/intake/rules", "--spec",
                              "/Users/x/Library/Caches/foo_jl_intake/setupspec-4242-7.json", "--json"}),
              "init argv");
        CHECK(inv.commandClass == CommandClass::Mutating, "init: class Mutating");
        CliRequest initDry = init;
        initDry.dryRun = true;
        inv = intake::buildInvocation(plainConfig(), initDry);
        CHECK(args(inv) == v({"/opt/intake/bin/intake", "init", "--rules-dir", "/Users/x/.config/intake/rules", "--spec",
                              "/Users/x/Library/Caches/foo_jl_intake/setupspec-4242-7.json", "--dry-run", "--json"}),
              "init dry run argv");
        CHECK(inv.commandClass == CommandClass::Mutating, "init --dry-run: class Mutating (never killed before the cap)");
        CHECK(intake::isMutatingCommand(CliCommand::Init) && intake::isMutatingCommand(CliCommand::Bootstrap) &&
                  !intake::isMutatingCommand(CliCommand::Doctor),
              "init and bootstrap mutate, doctor does not");

        CliRequest boot = req(CliCommand::Bootstrap);
        boot.trees = {"/Volumes/music/fixture-library/music.hq"};
        boot.libraryRoots = {"/Volumes/music/fixture-library/music.hq", "/Volumes/music/fixture-library/music.uhq"};
        boot.targetRulesDir = "/Users/x/.config/intake/rules";
        inv = intake::buildInvocation(plainConfig(), boot);
        CHECK(inv.status == BuildStatus::Ok, "bootstrap builds");
        CHECK(args(inv) == v({"/opt/intake/bin/intake", "bootstrap", "--tree", "/Volumes/music/fixture-library/music.hq",
                              "--out", "/Users/x/.config/intake/rules", "--json"}),
              "bootstrap argv, one tree");
        CHECK(inv.commandClass == CommandClass::Bootstrap, "bootstrap: class Bootstrap");
        boot.trees.push_back("/Volumes/music/fixture-library/music.uhq");
        inv = intake::buildInvocation(plainConfig(), boot);
        CHECK(args(inv) == v({"/opt/intake/bin/intake", "bootstrap", "--tree", "/Volumes/music/fixture-library/music.hq",
                              "--tree", "/Volumes/music/fixture-library/music.uhq", "--out",
                              "/Users/x/.config/intake/rules", "--json"}),
              "bootstrap argv, two trees");
        for (const CliRequest &r : {init, initDry, boot}) {
            const std::vector<std::string> a = args(intake::buildInvocation(plainConfig(), r));
            CHECK(std::find(a.begin(), a.end(), "--force") == a.end() &&
                      std::find(a.begin(), a.end(), "--prior-weight") == a.end(),
                  "never --force or --prior-weight");
        }
        inv = intake::buildInvocation(plainConfig(), req(CliCommand::Doctor));
        CHECK(args(inv) == v({"/opt/intake/bin/intake", "doctor", "--json"}), "doctor argv");
        CHECK(inv.commandClass == CommandClass::ReadOnly, "doctor: read-only");

        g_context = "setup-refusals";
        auto initWith = [&](auto change) {
            CliRequest r = init;
            change(r);
            return refusedFor(r);
        };
        CHECK(initWith([](CliRequest &r) { r.ids = {"itk_0000000a"}; }), "init: ids");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir.clear(); }), "init: no rules folder");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir = "relative/rules"; }), "init: a relative rules folder");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir = "/Users/x/./rules"; }), "init: a '.' segment");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir = "/Users/x/../rules"; }), "init: a '..' segment");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir = "/Users/x/rules/"; }), "init: a trailing slash");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir = "/"; }), "init: the root folder");
        CHECK(initWith([](CliRequest &r) { r.targetRulesDir = std::string("/Users/x/ru\0les", 16); }), "init: a NUL byte");
        CHECK(initWith([](CliRequest &r) { r.specFile.clear(); }), "init: no spec file");
        CHECK(initWith([](CliRequest &r) { r.specFile = "setupspec-4242-7.json"; }), "init: a relative spec file");
        CHECK(initWith([](CliRequest &r) { r.specFile = r.specDirectory + "/spec.json"; }), "init: not a spec file name");
        CHECK(initWith([](CliRequest &r) { r.specFile = r.specDirectory + "/setupspec-0-7.json"; }), "init: pid 0");
        CHECK(initWith([](CliRequest &r) { r.specFile = "/Users/x/setupspec-4242-7.json"; }),
              "init: a spec file outside the spec directory");
        CHECK(initWith([](CliRequest &r) { r.specDirectory.clear(); }), "init: no spec directory");
        CHECK(initWith([](CliRequest &r) { r.trees = {"/Volumes/music/fixture-library/music.hq"}; }), "init: trees");
        CHECK(initWith([](CliRequest &r) { r.libraryRoots = {"/Volumes/music/fixture-library/music.hq"}; }),
              "init: library roots");
        CHECK(initWith([](CliRequest &r) { r.offline = true; }), "init: a tag option");
        CHECK(initWith([](CliRequest &r) { r.collection = "[A]"; }), "init: a collection");
        CHECK(initWith([](CliRequest &r) { r.filters = {{"status", "new"}}; }), "init: a filter");
        CHECK(intake::buildInvocation(plainConfig(), init).message.empty(), "the base init request is fine");
        inv = intake::buildInvocation(plainConfig(), [&] { CliRequest r = init; r.targetRulesDir = "/"; return r; }());
        CHECK(inv.message.rfind("refusing init: ", 0) == 0, "an init refusal reads \"refusing init: ...\"");

        auto bootWith = [&](auto change) {
            CliRequest r = boot;
            change(r);
            return refusedFor(r);
        };
        CHECK(bootWith([](CliRequest &r) { r.ids = {"itk_0000000a"}; }), "bootstrap: ids");
        CHECK(bootWith([](CliRequest &r) { r.trees.clear(); }), "bootstrap: no tree");
        CHECK(bootWith([](CliRequest &r) { r.trees.push_back("/Volumes/music/other"); r.libraryRoots.push_back("/Volumes/music/other"); }),
              "bootstrap: three trees");
        CHECK(bootWith([](CliRequest &r) { r.trees = {"music.hq"}; r.libraryRoots = {"music.hq"}; }), "bootstrap: a relative tree");
        CHECK(bootWith([](CliRequest &r) { r.trees = {"/"}; r.libraryRoots = {"/"}; }), "bootstrap: the root folder as a tree");
        CHECK(bootWith([](CliRequest &r) { r.trees = {"/Volumes/music/a/../b"}; r.libraryRoots = r.trees; }),
              "bootstrap: a tree with '..'");
        CHECK(bootWith([](CliRequest &r) {
                  r.trees = {std::string("/Volumes/mu\0sic", 15)};
                  r.libraryRoots = r.trees;
              }),
              "bootstrap: a tree with a NUL byte");
        CHECK(bootWith([](CliRequest &r) {
                  r.trees = {"/Volumes/music/lib", "/Volumes/music/lib"};
                  r.libraryRoots = {"/Volumes/music/lib"};
              }),
              "bootstrap: the same tree twice");
        CHECK(bootWith([](CliRequest &r) {
                  r.trees = {"/Volumes/music/lib", "/Volumes/music/lib/hires"};
                  r.libraryRoots = r.trees;
              }),
              "bootstrap: one tree inside the other");
        CHECK(bootWith([](CliRequest &r) {
                  r.trees = {"/Volumes/music/lib/hires", "/Volumes/music/lib"};
                  r.libraryRoots = r.trees;
              }),
              "bootstrap: one tree inside the other, the other order");
        CHECK(!bootWith([](CliRequest &r) {
                  r.trees = {"/Volumes/music/lib", "/Volumes/music/libx"};
                  r.libraryRoots = r.trees;
              }),
              "bootstrap: a shared name prefix is not nesting");
        CHECK(bootWith([](CliRequest &r) { r.libraryRoots = {"/Volumes/music/fixture-library/music.uhq"}; }),
              "bootstrap: a tree that is not a library root");
        CHECK(bootWith([](CliRequest &r) { r.libraryRoots = {"/Volumes/music/fixture-library/music.hq/"}; }),
              "bootstrap: library roots compare byte for byte");
        CHECK(bootWith([](CliRequest &r) { r.targetRulesDir.clear(); }), "bootstrap: no --out");
        CHECK(bootWith([](CliRequest &r) { r.targetRulesDir = "/"; }), "bootstrap: --out /");
        CHECK(bootWith([](CliRequest &r) { r.targetRulesDir = "/Users/x/rules/."; }), "bootstrap: --out with '.'");
        CHECK(bootWith([](CliRequest &r) { r.specFile = "/Users/x/setupspec-1-1.json"; }), "bootstrap: a spec file");
        CHECK(bootWith([](CliRequest &r) { r.dryRun = true; }), "bootstrap: a dry run");
        CHECK(bootWith([](CliRequest &r) { r.reason = "x"; }), "bootstrap: a reason");

        CliRequest doctor = req(CliCommand::Doctor);
        doctor.ids = {"itk_0000000a"};
        CHECK(refusedFor(doctor), "doctor: ids");
        doctor = req(CliCommand::Doctor);
        doctor.dryRun = true;
        CHECK(refusedFor(doctor), "doctor: a dry run");
        doctor = req(CliCommand::Doctor);
        doctor.targetRulesDir = "/Users/x/rules";
        CHECK(refusedFor(doctor), "doctor: a setup option");

        g_context = "setup-options-elsewhere";
        const CliCommand others[] = {CliCommand::Version, CliCommand::Status, CliCommand::Collections,
                                     CliCommand::Income,  CliCommand::Propose, CliCommand::Assign,
                                     CliCommand::Approve, CliCommand::Reject,  CliCommand::Execute,
                                     CliCommand::Resume,  CliCommand::Gc,      CliCommand::Scan,
                                     CliCommand::Tags,    CliCommand::TagApply, CliCommand::Doctor};
        int refusedAll = 0;
        for (CliCommand cmd : others) {
            for (int option = 0; option < 5; option++) {
                CliRequest r = req(cmd);
                if (option == 0) r.targetRulesDir = "/Users/x/rules";
                if (option == 1) r.specFile = "/Users/x/setupspec-1-1.json";
                if (option == 2) r.specDirectory = "/Users/x";
                if (option == 3) r.trees = {"/Volumes/music/lib"};
                if (option == 4) r.libraryRoots = {"/Volumes/music/lib"};
                CHECK(intake::hasSetupOptions(r), "hasSetupOptions sees each option");
                const CliInvocation refusedInv = intake::buildInvocation(plainConfig(), r);
                if (refusedInv.status == BuildStatus::Refused &&
                    refusedInv.message == std::string(intake::cliCommandName(cmd)) + " takes no setup options") {
                    refusedAll++;
                }
            }
        }
        CHECK_EQ(refusedAll, (int)(sizeof others / sizeof others[0]) * 5,
                 "every other command refuses each setup option with \"<name> takes no setup options\"");
        CHECK(!intake::hasSetupOptions(req(CliCommand::Status)), "a plain request has none");

        g_context = "spec-file-name";
        CHECK(intake::isSetupSpecFileName("setupspec-4242-7.json"), "pid and serial");
        CHECK(intake::isSetupSpecFileName("setupspec-99999-18446744073709551615.json"), "a long serial");
        CHECK(!intake::isSetupSpecFileName("setupspec-4242.json"), "no serial");
        CHECK(!intake::isSetupSpecFileName("setupspec-04242-7.json"), "a leading zero");
        CHECK(!intake::isSetupSpecFileName("setupspec-4242-7.json.tmp"), "another suffix");
        CHECK(!intake::isSetupSpecFileName("setupspec--7.json"), "an empty pid");
        CHECK(!intake::isSetupSpecFileName("setupspec-4a-7.json"), "not decimal");
        CHECK(!intake::isSetupSpecFileName("intake-4242-7-1.out"), "the runner's files are not spec files");
        CHECK(!intake::isSetupSpecFileName("setupspec-4242-7-1.json"), "a third number");

        g_context = "mock";
        std::string state = mock::setupState();
        CHECK(!state.empty(), "mock state set up");
        c = plainConfig();
        c.cliPath = mock::mockPath();
        c.baseEnvironment = mock::mockEnv(state);
        assign.collection = "[A & B]";
        inv = intake::buildInvocation(c, assign);
        CHECK(inv.status == BuildStatus::Ok, "assign against the mock builds");
        CHECK_EQ(mock::runSync(inv.arguments, inv.environment), 0, "the mock accepted the call");
        CHECK(mock::lastLine(mock::callsLog(state)) ==
                  "assign\titk_0000000e\t--collection\t[A & B]\t--by\tuser\t--json",
              "calls.log shows --collection [A & B] as one literal argument");

        assign.collection = "Rock 'n' Roll; $(echo x) `id` * ?";
        inv = intake::buildInvocation(c, assign);
        CHECK_EQ(mock::runSync(inv.arguments, inv.environment), 0, "shell metacharacters: accepted");
        CHECK(mock::lastLine(mock::callsLog(state)) ==
                  "assign\titk_0000000e\t--collection\tRock 'n' Roll; $(echo x) `id` * ?\t--by\tuser\t--json",
              "no shell: metacharacters arrive untouched");

        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
