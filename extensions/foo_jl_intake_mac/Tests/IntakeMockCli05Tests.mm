//
//  IntakeMockCli05Tests.mm
//  foo_jl_intake_mac
//
//  Tests for the mock CLI's CLI 0.5.0 scenario, cli-0.5 (Tests/mock-cli/
//  README.md "CLI 0.5.0"), what the component's amendment 004 items are
//  tested on:
//   - version 0.5.0, the same commands as 0.4.0; the component's checks;
//   - status: every root carries quality and review_signals, one root per
//     placement_blocker value, a flagged `new` root (files_changed);
//   - gc --dry-run lists paths (audio, shadow, artifact), and changes
//     nothing; slow-dry-run delays it, and leaves a real gc alone;
//   - scan: `deferred` is always listed; a state leaves archives; a state
//     rebuilds a known `new` root (listed in `written`, its id unchanged)
//     next to a new one; six resolved roots for a chunked propose; a root
//     whose tier is reject; a bad state is refused;
//   - those scans as the component reads them (IntakeAutoScanResult, the
//     scheduler): the rescan after archives left, no progress, the rebuilt
//     root counted as updated and proposed, nothing of it on CLI 0.4.0;
//   - scenario `tags` (CLI 0.4.0): no `deferred`, unless a state gives it
//     (the component must ignore it there); no paths in gc --dry-run.
//  Every directory is a fresh temp state (MockCliSupport), nothing real is
//  touched.
//
// TEST_DEPS: src/Core/IntakeCapabilities.mm src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeSettingsParse.mm src/Core/IntakeAutoScan.mm src/Core/IntakeAutoScanResult.mm
// TEST_DEPS: src/Core/IntakeActivity.mm src/Core/IntakeEnvelope.mm src/Core/IntakeMountAliases.mm
// TEST_DEPS: src/Core/IntakePath.mm src/Core/IntakeWatchSet.mm
// TEST_DEPS: src/Core/IntakeLinkReader.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_FRAMEWORKS: CoreServices
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeAutoScan.h"
#include "../src/Core/IntakeAutoScanResult.h"
#include "../src/Core/IntakeCapabilities.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <chrono>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace {

int runMock(const std::string &state, const std::vector<std::string> &args, std::string &out) {
    std::vector<std::string> argv = {mock::mockPath()};
    argv.insert(argv.end(), args.begin(), args.end());
    return mock::runCapture(argv, mock::mockEnv(state), out);
}

NSDictionary *parse(const std::string &out) {
    NSData *data = [NSData dataWithBytes:out.data() length:out.size()];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : nil;
}

std::string str(id value) {
    return [value isKindOfClass:[NSString class]] ? std::string([(NSString *)value UTF8String]) : std::string();
}

NSArray *arrayOf(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : nil;
}

NSDictionary *dictOf(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : nil;
}

NSDictionary *dictAt(NSArray *array, NSUInteger i) {
    return i < array.count ? dictOf(array[i]) : nil;
}

std::vector<std::string> strings(id value) {
    std::vector<std::string> out;
    for (id s in arrayOf(value)) out.push_back(str(s));
    return out;
}

std::vector<std::string> idsOf(id rows) {
    std::vector<std::string> out;
    for (id row in arrayOf(rows)) out.push_back(str(dictOf(row)[@"id"]));
    return out;
}

// The only block of a scan's reply.
NSDictionary *scanBlock(const std::string &state, int *code = nullptr) {
    std::string out;
    const int rc = runMock(state, {"scan", "uat", "--json"}, out);
    if (code != nullptr) *code = rc;
    NSArray *blocks = arrayOf(parse(out)[@"data"]);
    return blocks.count == 1 ? dictAt(blocks, 0) : nil;
}

std::map<std::string, NSDictionary *> statusById(const std::string &state) {
    std::map<std::string, NSDictionary *> rows;
    std::string out;
    runMock(state, {"status", "--json"}, out);
    for (id row in arrayOf(parse(out)[@"data"])) rows[str(dictOf(row)[@"id"])] = dictOf(row);
    return rows;
}

const std::vector<std::string> kNoIds;

} // namespace

static void testVersion() {
    g_context = "version";
    const std::string state = mock::setupState("cli-0.5");
    CHECK(!state.empty(), "cli-0.5 set up");
    std::string out;
    CHECK_EQ(runMock(state, {"version", "--json"}, out), 0, "version: exit 0");
    const intake::CliVersionInfo v = intake::parseCliVersionInfo(parse(out)[@"data"]);
    CHECK(v.cli == "0.5.0" && v.hasCommands, "0.5.0, with commands");
    CHECK(intake::cliListsGcPaths(v) && intake::cliReportsBlockers(v) && intake::cliDefersScans(v) &&
              intake::cliRebuildsGrownRoots(v),
          "the component's 0.5.0 checks hold");
    CHECK(intake::cliSupportsCommand(v, intake::CliCommand::Scan) && intake::cliSupportsCommand(v, intake::CliCommand::Tags),
          "scan and the tag commands are listed");
    const std::string old = mock::setupState("tags");
    CHECK_EQ(runMock(old, {"version", "--json"}, out), 0, "tags: version: exit 0");
    const intake::CliVersionInfo v04 = intake::parseCliVersionInfo(parse(out)[@"data"]);
    CHECK(v04.commands == v.commands && !intake::cliListsGcPaths(v04), "the same commands as 0.4.0, whose checks are off");
}

static void testStatus() {
    g_context = "status";
    const std::string state = mock::setupState("cli-0.5");
    CHECK(!state.empty(), "cli-0.5 set up");
    const auto rows = statusById(state);
    CHECK_EQ(rows.size(), 22, "the 15 uat roots and 7 more");
    size_t shaped = 0;
    for (const auto &[id, row] : rows) {
        NSDictionary *quality = dictOf(row[@"quality"]);
        if (!str(quality[@"tier_eligible"]).empty() && !str(quality[@"summary"]).empty() && arrayOf(row[@"review_signals"])) shaped++;
        CHECK([row[@"needs_review"] boolValue] || arrayOf(row[@"review_signals"]).count == 0,
              "no signals on a root that needs no review");
    }
    CHECK_EQ(shaped, 22, "every row has quality and review_signals");

    const std::map<std::string, std::string> blockers = {{"itk_000a0020", "no_collection"},
                                                         {"itk_000a0021", "singles_slot"},
                                                         {"itk_000a0022", "tier_reject"},
                                                         {"itk_000a0023", "tier_unconfigured"},
                                                         {"itk_000a0024", "naming_failed"}};
    for (const auto &[id, row] : rows) {
        auto it = blockers.find(id);
        CHECK(str(row[@"placement_blocker"]) == (it == blockers.end() ? "" : it->second), "placement_blocker");
    }
    NSDictionary *low = rows.at("itk_000a0022");
    CHECK(str(dictOf(low[@"quality"])[@"tier_eligible"]) == "reject" &&
              str(dictOf(low[@"quality"])[@"summary"]) == "MP3 128 kbps, below the lossy tolerance",
          "the rejected tier's summary");
    NSDictionary *flagged = rows.at("itk_000a0025");
    CHECK(str(flagged[@"status"]) == "new" &&
              strings(flagged[@"review_signals"]) == std::vector<std::string>({"files_changed", "low_confidence"}),
          "the flagged new root");
    CHECK(arrayOf(rows.at("itk_000a0004")[@"review_signals"]).count == 0 &&
              [rows.at("itk_000a0004")[@"needs_review"] boolValue],
          "a sticky flag whose reason is gone");

    // Clicks on them never leave a gap (exit 64).
    std::string out;
    CHECK_EQ(runMock(state, {"propose", "itk_000a0020", "itk_000a0022", "--json"}, out), 2, "propose: refused, exit 2");
    CHECK(str(dictAt(arrayOf(parse(out)[@"errors"]), 1)[@"msg"]) == "cannot propose: the release's quality tier is reject",
          "E_NO_TARGET with the CLI's reason");
    for (const char *id : {"itk_000a0020", "itk_000a0021", "itk_000a0022", "itk_000a0023", "itk_000a0024",
                           "itk_000a0025", "itk_000a0026"}) {
        CHECK_EQ(runMock(state, {"assign", id, "--collection", "Test Collection A", "--by", "user", "--json"}, out), 0, id);
        CHECK_EQ(runMock(state, {"reject", id, "--json"}, out), 0, id);
    }
}

static void testGcDryRun() {
    g_context = "gc-dry-run";
    const std::string state = mock::setupState("cli-0.5");
    CHECK(!state.empty(), "cli-0.5 set up");
    const std::string income = state + "/root/income/uat/";
    std::string out;
    CHECK_EQ(runMock(state, {"gc", "itk_000a0009", "itk_000a000c", "--dry-run", "--json"}, out), 0, "dry run: exit 0");
    NSArray *rows = arrayOf(parse(out)[@"data"]);
    CHECK(idsOf(rows) == std::vector<std::string>({"itk_000a0009", "itk_000a000c"}), "a row for each");
    NSArray *paths = arrayOf(dictAt(rows, 0)[@"paths"]);
    CHECK_EQ(paths.count, 3, "two tracks and the cover");
    CHECK(str(dictAt(paths, 2)[@"path"]) == income + "UAT Artist - 09 Placed/cover.jpg" &&
              str(dictAt(paths, 2)[@"kind"]) == "artifact" && dictAt(paths, 2)[@"to"] == [NSNull null],
          "the cover is an artifact");
    for (id p in paths) CHECK(mock::fileExists(str(dictOf(p)[@"path"])), "each file is on disk");
    NSArray *shadow = arrayOf(dictAt(rows, 1)[@"paths"]);
    CHECK(shadow.count == 3 && str(dictAt(shadow, 0)[@"kind"]) == "audio" &&
              str(dictAt(shadow, 2)[@"path"]) == income + "UAT Artist - 12 Placed Shadow/02 - Test Track Two (shadow).wav" &&
              str(dictAt(shadow, 2)[@"kind"]) == "shadow",
          "the shadow");

    // slow-dry-run: the dry run waits, a real gc does not, and its state applies.
    mock::setMode(state, "gc", "slow-dry-run 1.2");
    auto start = mock::Clock::now();
    CHECK_EQ(runMock(state, {"gc", "itk_000a0009", "--dry-run", "--json"}, out), 0, "slow dry run: exit 0");
    CHECK(mock::secondsSince(start) >= 1.2 && arrayOf(dictAt(arrayOf(parse(out)[@"data"]), 0)[@"paths"]).count == 3,
          "it answers after its pause");
    CHECK(mock::writeFile(state + "/gc.next", "uat-09-gc_done\n"), "gc.next written");
    start = mock::Clock::now();
    CHECK_EQ(runMock(state, {"gc", "itk_000a0009", "--json"}, out), 0, "the real gc: exit 0");
    CHECK(mock::secondsSince(start) < 1.2, "without a pause");
    const std::vector<std::string> left = mock::listDir(income + "UAT Artist - 09 Placed");
    CHECK(left.size() == 1 && left[0] == ".intake.json", "its tracks and cover are gone");
    CHECK(str(statusById(state)["itk_000a0009"][@"status"]) == "gc_done", "gc_done");

    const std::string old = mock::setupState("tags");
    CHECK_EQ(runMock(old, {"gc", "itk_000a0009", "--dry-run", "--json"}, out), 0, "0.4.0: exit 0");
    CHECK(dictAt(arrayOf(parse(out)[@"data"]), 0)[@"paths"] == nil, "0.4.0 lists no paths");
}

static void testScanDeferred() {
    g_context = "scan-deferred";
    const std::string state = mock::setupState("cli-0.5");
    CHECK(!state.empty(), "cli-0.5 set up");
    NSDictionary *block = scanBlock(state);
    CHECK(arrayOf(block[@"deferred"]) && arrayOf(block[@"deferred"]).count == 0 && arrayOf(block[@"written"]).count == 0,
          "nothing queued: deferred is there, and empty");
    const std::vector<std::string> archives = {state + "/root/income/uat/UAT Archive One.zip",
                                               state + "/root/income/uat/UAT Archive Two.zip"};
    CHECK(mock::writeFile(state + "/scan.next", "scan-deferred-one\nscan-rest\n"), "scan.next written");
    block = scanBlock(state);
    CHECK(strings(block[@"deferred"]) == archives && idsOf(block[@"written"]) == std::vector<std::string>({"itk_000a0030"}),
          "the first scan: one root, two archives left");
    CHECK(mock::writeFile(state + "/propose.next", "proposed-30\n"), "propose.next written");
    std::string out;
    CHECK_EQ(runMock(state, {"propose", "itk_000a0030", "--json"}, out), 0, "propose: exit 0");
    CHECK(str(statusById(state)["itk_000a0030"][@"status"]) == "proposed", "the root is proposed");
    block = scanBlock(state);
    CHECK(strings(block[@"deferred"]) == kNoIds && idsOf(block[@"written"]) == std::vector<std::string>({"itk_000a0031"}),
          "the second scan: one more root, none left");

    // The same list twice: no progress.
    CHECK(mock::writeFile(state + "/scan.next", "scan-deferred\nscan-deferred\n"), "scan.next written");
    block = scanBlock(state);
    CHECK(strings(block[@"deferred"]) == archives && arrayOf(block[@"written"]).count == 0, "archives left, nothing written");
    CHECK(strings(scanBlock(state)[@"deferred"]) == archives, "the same list again");

    // Six roots and two archives: a chunked propose, 4 and 2.
    const std::string six = mock::setupState("cli-0.5");
    CHECK(mock::writeFile(six + "/scan.next", "scan-deferred-six\n"), "scan.next written");
    block = scanBlock(six);
    CHECK(idsOf(block[@"written"]).size() == 6 && arrayOf(block[@"deferred"]).count == 2, "six roots, two archives left");
    CHECK(mock::writeFile(six + "/propose.next", "proposed-30-33\nproposed-34-35\n"), "propose.next written");
    CHECK_EQ(runMock(six, {"propose", "itk_000a0030", "itk_000a0031", "itk_000a0032", "itk_000a0033", "--json"}, out), 0,
             "the first four");
    CHECK_EQ(runMock(six, {"propose", "itk_000a0034", "itk_000a0035", "--json"}, out), 0, "the last two");
    auto rows = statusById(six);
    CHECK(str(rows["itk_000a0033"][@"status"]) == "proposed" && str(rows["itk_000a0035"][@"status"]) == "proposed",
          "all proposed");

    // CLI 0.4.0: no member, unless a state gives one.
    const std::string old = mock::setupState("tags");
    CHECK(scanBlock(old)[@"deferred"] == nil, "0.4.0: no deferred");
    CHECK(mock::writeFile(old + "/scan.next", "scan-deferred\n"), "scan.next written");
    CHECK_EQ(arrayOf(scanBlock(old)[@"deferred"]).count, 2, "0.4.0 with a state: listed (the component ignores it)");
}

static void testScanGrownAndReject() {
    g_context = "scan-grown";
    const std::string state = mock::setupState("cli-0.5");
    CHECK(!state.empty(), "cli-0.5 set up");
    CHECK(str(statusById(state)["itk_000a0026"][@"status"]) == "new", "the half album is new");
    CHECK(mock::writeFile(state + "/scan.next", "scan-grown\n"), "scan.next written");
    NSDictionary *block = scanBlock(state);
    CHECK(idsOf(block[@"written"]) == std::vector<std::string>({"itk_000a0026", "itk_000a0030"}),
          "the rebuilt root under its id, and a new one");
    CHECK(str(dictAt(arrayOf(block[@"written"]), 0)[@"status"]) == "resolved", "the rebuilt root is resolved now");
    bool kept = false;
    for (const std::string &path : strings(block[@"kept"])) kept = kept || path == state + "/root/income/uat/UAT Artist - 26 Grown";
    CHECK(!kept && strings(block[@"kept"]).size() == 21, "it is not kept; the 21 others are");
    CHECK(arrayOf(block[@"deferred"]).count == 0, "nothing deferred");
    std::string out;
    CHECK(mock::writeFile(state + "/propose.next", "proposed-26-30\n"), "propose.next written");
    CHECK_EQ(runMock(state, {"propose", "itk_000a0026", "itk_000a0030", "--json"}, out), 0, "both are proposed");
    CHECK(str(statusById(state)["itk_000a0026"][@"status"]) == "proposed", "proposed");
    CHECK_EQ(idsOf(scanBlock(state)[@"written"]).size(), 0, "the next scan writes neither");

    g_context = "scan-low-quality";
    const std::string low = mock::setupState("cli-0.5");
    CHECK(mock::writeFile(low + "/scan.next", "scan-low-quality\n"), "scan.next written");
    NSArray *written = arrayOf(scanBlock(low)[@"written"]);
    CHECK(written.count == 2 && str(dictAt(written, 0)[@"tier_eligible"]) == "hq" &&
              str(dictAt(written, 1)[@"tier_eligible"]) == "reject" && str(dictAt(written, 1)[@"status"]) == "resolved",
          "a good root and a resolved one whose tier is reject");
    CHECK(str(statusById(low)["itk_000a0036"][@"placement_blocker"]) == "tier_reject", "status names the blocker");

    // Before its root exists a rebuild is a mistake in the scenario.
    g_context = "scan-state-guard";
    const std::string bad = mock::setupState("cli-0.5");
    @autoreleasepool {
        [[NSFileManager defaultManager] removeItemAtPath:@((bad + "/responses/status.d/itk_000a0026.json").c_str()) error:nil];
    }
    CHECK(mock::writeFile(bad + "/scan.next", "scan-grown\n"), "scan.next written");
    int code = 0;
    scanBlock(bad, &code);
    CHECK_EQ(code, 64, "a rebuilt root that is not known: exit 64");
    CHECK(!mock::fileExists(bad + "/responses/status.d/itk_000a0030.json"), "nothing of the state is applied");
}

// What Integration gives autoScanOutcome: the CLI's own version, and the
// roots `status` lists before the scan.
static intake::AutoScanContext contextBefore(const std::string &state) {
    std::string out;
    runMock(state, {"version", "--json"}, out);
    const intake::CliVersionInfo cli = intake::parseCliVersionInfo(parse(out)[@"data"]);
    intake::AutoScanContext context;
    context.defersScans = intake::cliDefersScans(cli);
    if (intake::cliRebuildsGrownRoots(cli)) {
        auto before = std::make_shared<const std::map<std::string, NSDictionary *>>(statusById(state));
        context.knownRoot = [before](const std::string &id) { return before->count(id) != 0; };
    }
    return context;
}

static intake::CliResult scanResult(const std::string &state) {
    intake::CliResult r;
    r.command = intake::CliCommand::Scan;
    std::string out;
    const int code = runMock(state, {"scan", "uat", "--json"}, out);
    r.envelope = intake::parseEnvelope(out, code);
    r.process.elapsedSeconds = 1.0;
    return r;
}

// The propose that follows a scan, as Integration picks it.
static std::vector<std::string> proposedIds(const std::string &state, const intake::CliResult &scan,
                                            const intake::AutoScanOutcome &outcome) {
    const std::string path = state + "/root/income/uat";
    return intake::proposeAfterScan("uat", path, scan.envelope.outcome, outcome.reply, true).propose;
}

static void testComponentReadsScans() {
    using intake::AutoScanExit;
    using intake::AutoScanResult;
    using Sched = intake::AutoScanScheduler;
    const Sched::TimePoint t0 = Sched::TimePoint() + std::chrono::hours(1);
    const auto at = [t0](int s) { return t0 + std::chrono::seconds(s); };

    // Two archives left, then none.
    g_context = "component-deferred";
    const std::string state = mock::setupState("cli-0.5");
    intake::AutoScanIncome income;
    income.name = "uat";
    income.path = income.fsPath = income.fsKey = state + "/root/income/uat";
    Sched scheduler;
    scheduler.setIncomes({income});
    scheduler.noteStartup({"uat"}, at(0));
    std::optional<intake::AutoScanJob> job = scheduler.next(at(0), true);
    CHECK(job && scheduler.started(job->token), "a scan starts");
    CHECK(mock::writeFile(state + "/scan.next", "scan-deferred-one\nscan-rest\n"), "scan.next written");
    intake::AutoScanContext context = contextBefore(state);
    intake::CliResult scan = scanResult(state);
    intake::AutoScanOutcome o = intake::autoScanOutcome("uat", scan, context);
    CHECK(o.line == "auto-scan: uat done in 1.0 s: 1 new root, 22 kept, 2 deferred; scanning again", o.line.c_str());
    CHECK(proposedIds(state, scan, o) == std::vector<std::string>({"itk_000a0030"}), "the new root is proposed");
    CHECK(scheduler.exit(job->token, o.exit, at(20), o.deferred) == AutoScanResult::Rescan, "scanned again");
    job = scheduler.next(at(25), true);
    CHECK(job && job->rescan && scheduler.started(job->token), "5 s after the run");
    context = contextBefore(state);
    context.deferredBefore = job->deferredBefore;
    scan = scanResult(state);
    o = intake::autoScanOutcome("uat", scan, context);
    CHECK(o.line == "auto-scan: uat done in 1.0 s: 1 new root, 23 kept" && o.deferred.empty(), o.line.c_str());
    CHECK(scheduler.exit(job->token, o.exit, at(40), o.deferred) == AutoScanResult::Idle, "then no more");

    // The same two archives twice.
    g_context = "component-no-progress";
    CHECK(mock::writeFile(state + "/scan.next", "scan-deferred\nscan-deferred\n"), "scan.next written");
    scheduler.noteStartup({"uat"}, at(100));
    job = scheduler.next(at(100), true);
    scheduler.started(job->token);
    o = intake::autoScanOutcome("uat", scanResult(state), contextBefore(state));
    CHECK(o.activity.succeeded && o.activity.archivesLeft == 2, "the first time: two archives left");
    CHECK(scheduler.exit(job->token, o.exit, at(110), o.deferred) == AutoScanResult::Rescan, "scanned again");
    job = scheduler.next(at(115), true);
    scheduler.started(job->token);
    context = contextBefore(state);
    context.deferredBefore = job->deferredBefore;
    o = intake::autoScanOutcome("uat", scanResult(state), context);
    CHECK(!o.activity.succeeded && o.activity.reason == "2 archives left, no progress", "the second time: no progress");
    CHECK(scheduler.exit(job->token, o.exit, at(120), o.deferred) == AutoScanResult::NoProgress, "and the scans stop");
    CHECK(!scheduler.nextWakeup(at(120), true), "for good");

    // A rebuilt root and a new one.
    g_context = "component-grown";
    const std::string grown = mock::setupState("cli-0.5");
    CHECK(mock::writeFile(grown + "/scan.next", "scan-grown\n"), "scan.next written");
    context = contextBefore(grown);
    scan = scanResult(grown);
    o = intake::autoScanOutcome("uat", scan, context);
    CHECK(o.line == "auto-scan: uat done in 1.0 s: 1 new root, 1 updated, 21 kept", o.line.c_str());
    CHECK(o.newRoots == 1 && o.activity.updated == 1, "counted apart");
    CHECK(proposedIds(grown, scan, o) == std::vector<std::string>({"itk_000a0026", "itk_000a0030"}),
          "both are proposed: the rebuilt one is resolved now");

    // CLI 0.4.0 with `deferred` in its reply.
    g_context = "component-old";
    const std::string old = mock::setupState("tags");
    CHECK(mock::writeFile(old + "/scan.next", "scan-deferred\n"), "scan.next written");
    o = intake::autoScanOutcome("uat", scanResult(old), contextBefore(old));
    CHECK(o.reply.deferred.size() == 2 && o.deferred.empty() && o.line.find("deferred") == std::string::npos &&
              o.activity.archivesLeft == 0,
          "ignored: no rescan");
}

int main(void) {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testVersion();
        testStatus();
        testGcDryRun();
        testScanDeferred();
        testScanGrownAndReject();
        testComponentReadsScans();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
