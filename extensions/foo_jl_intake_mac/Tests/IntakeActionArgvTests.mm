//
//  IntakeActionArgvTests.mm
//  foo_jl_intake_mac
//
//  The arguments that buildInvocation makes of the action table's requests,
//  and that it accepts each Resume the capabilities offer.
//
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#import <Foundation/Foundation.h>

#include "intake/IntakeActionTable.h"
#include "../src/Core/IntakeCommandArgs.h"
#include "../src/Core/IntakePathChecks.h"
#include "TestHarness.h"
#include "intake/IntakeJson.h"

#include <algorithm>
#include <string>
#include <unistd.h>
#include <vector>

using namespace intake;
namespace {

const std::string kEllipsis = "\xE2\x80\xA6";
const std::string kReject = "Reject" + kEllipsis;

CliVersionInfo cli030() {
    CliVersionInfo info;
    info.cli = "0.3.0";
    info.hasCommands = true;
    info.commands = {"version", "status", "collections", "income", "propose", "assign",
                     "approve", "reject",  "execute",     "gc"};
    return info;
}

CliVersionInfo cliOld(const char *version) {
    CliVersionInfo info;
    info.cli = version;
    return info;
}

ActionContext ctx(CliVersionInfo info = cli030()) {
    ActionContext c;
    c.cliConfigured = true;
    c.cli = std::move(info);
    return c;
}

IntakeRecord rec(const char *id, IntakeStatus status) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = r.rootKey = std::string("/income/dump/Fixture Artist - Album ") + id;
    r.status = status;
    r.albumartist = "Fixture Artist";
    r.album = std::string("Album ") + id;
    return r;
}

IntakeRecord withProposal(IntakeRecord r, TargetPathState target = TargetPathState::Set) {
    r.hasProposal = true;
    r.proposal.targetCollection = "Test Collection A";
    r.proposal.confidence = 0.8;
    r.proposal.hasConfidence = true;
    r.proposal.assignedBy = AssignedBy::Engine;
    r.proposal.targetPathState = target;
    if (target == TargetPathState::Set) r.proposal.targetPath = "/library/Test Collection A/x";
    for (const char *name : {"Test Collection A", "Test Collection B", "Test Collection C", "Test & Ambient",
                             "Fixture Downtempo", "Test Collection B"}) {
        RankedCandidate c;
        c.collection = name;
        r.proposal.ranked.push_back(c);
    }
    r.proposal.rankedState = RankedState::Present;
    return r;
}

std::vector<std::string> ids(const ActionEntry &e) {
    std::vector<std::string> out;
    for (const ActionRoot &r : e.roots) out.push_back(r.id);
    return out;
}

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

const std::string kCli = "/opt/intake/bin/intake";
std::string g_emptyDir;

CliConfig cliConfig() {
    CliConfig c;
    c.cliPath = kCli;
    c.bunSearchDirs = {g_emptyDir};
    c.baseEnvironment = std::vector<std::string>{"HOME=/Users/test", "PATH=/usr/bin:/bin"};
    c.cliVersion = "0.3.0";
    c.cliListsCommands = true;
    return c;
}

std::vector<std::string> argvFor(const ActionEntry &e, const std::string &reason = std::string()) {
    CliRequest request;
    if (!requestForEntry(e, reason, request)) return {"<no request>"};
    CliInvocation inv = buildInvocation(cliConfig(), request, cliFilesOnDisk());
    if (inv.status != BuildStatus::Ok) return {"<" + inv.message + ">"};
    return inv.arguments;
}

} // namespace

static void testArgv() {
    g_context = "argv";
    IntakeRecord r = rec("itk_0000000b", IntakeStatus::Resolved);
    IntakeRecord p = withProposal(rec("itk_0000000d", IntakeStatus::Proposed));
    IntakeRecord p2 = withProposal(rec("itk_0000000e", IntakeStatus::Proposed));
    ActionTable t = buildActionTable({&r, &p, &p2}, ctx());

    CHECK(argvFor(*findEntry(t, IntakeAction::Propose)) == v({kCli, "propose", "itk_0000000b", "--json"}),
          "propose <qualifying ids> --json");
    CHECK(argvFor(*findEntry(t, IntakeAction::Approve)) ==
              v({kCli, "approve", "itk_0000000d", "itk_0000000e", "--json"}),
          "approve over the qualifying roots, no --batch");
    CHECK(argvFor(*findEntry(t, IntakeAction::Reject), "wrong genre & re-tag") ==
              v({kCli, "reject", "itk_0000000b", "itk_0000000d", "itk_0000000e", "--reason", "wrong genre & re-tag",
                 "--json"}),
          "reject with a reason, passed literally");
    CHECK(argvFor(*findEntry(t, IntakeAction::Reject)) ==
              v({kCli, "reject", "itk_0000000b", "itk_0000000d", "itk_0000000e", "--json"}),
          "reject without a reason: no --reason");

    CliRequest req;
    std::string why;
    CHECK(!requestForEntry(*findEntry(t, IntakeAction::Refresh), "", req, &why) && why == "not a CLI command",
          "Refresh is not a CLI call");
    ActionEntry disabled = *findEntry(t, IntakeAction::Propose);
    disabled.enabled = false;
    CHECK(!requestForEntry(disabled, "", req, &why) && why == "disabled", "a disabled entry runs nothing");
    ActionEntry emptyRoots = *findEntry(t, IntakeAction::Approve);
    emptyRoots.roots.clear();
    CHECK(!requestForEntry(emptyRoots, "", req, &why) && why == "no qualifying root",
          "zero ids: nothing runs (risk 3a)");
    ActionEntry repeated = *findEntry(t, IntakeAction::Approve);
    repeated.roots.push_back(repeated.roots.front());
    CHECK(requestForEntry(repeated, "", req) && req.ids == v({"itk_0000000d", "itk_0000000e"}), "ids passed once");
    CHECK(requestForEntry(*findEntry(t, IntakeAction::Propose), "ignored", req) && req.reason.empty(),
          "only reject takes the reason");

    std::vector<IntakeAction> withAssign = {IntakeAction::AssignTo};
    ActionTable qa = buildActionTable({&p}, ctx(), withAssign);
    CHECK(argvFor(qa.entries[0]) ==
              v({kCli, "assign", "itk_0000000d", "--collection", "Test Collection B", "--by", "user", "--json"}),
          "assign <id> --collection X --by user");
}

// A proposal with `ranked` in this order and `target` as the target.
static IntakeRecord withRanked(IntakeRecord r, const char *target, std::initializer_list<const char *> ranked,
                        bool user = false) {
    r.hasProposal = true;
    r.proposal.targetCollection = target;
    r.proposal.confidence = user ? 1.0 : 0.61;
    r.proposal.hasConfidence = true;
    r.proposal.assignedBy = user ? AssignedBy::User : AssignedBy::Engine;
    r.proposal.targetPathState = TargetPathState::Set;
    r.proposal.targetPath = std::string("/library/") + target + "/x";
    r.proposal.ranked.clear();
    for (const char *name : ranked) {
        RankedCandidate c;
        c.collection = name;
        r.proposal.ranked.push_back(c);
    }
    r.proposal.rankedState = r.proposal.ranked.empty() ? RankedState::Empty : RankedState::Present;
    return r;
}

const std::string kExecute = "Execute placement" + kEllipsis;
// B9: listed for every selection (disabled unless a root is placed with
// placed.verified); Delete asks first while confirm_gc is on.
const std::string kDelete = "Delete local copy" + kEllipsis;

static void testExecuteResume() {
    g_context = "execute-resume";
    IntakeRecord approved = withProposal(rec("itk_00000010", IntakeStatus::Approved));
    IntakeRecord placing = withProposal(rec("itk_00000011", IntakeStatus::Placing));
    IntakeRecord slot = withProposal(rec("itk_00000019", IntakeStatus::Approved), TargetPathState::Null);
    IntakeRecord proposed = withProposal(rec("itk_0000000d", IntakeStatus::Proposed));

    ActionTable one = buildActionTable({&approved}, ctx());
    const ActionEntry *e = findEntry(one, IntakeAction::Execute);
    CHECK(e != nullptr && e->enabled && e->title == kExecute && ids(*e) == v({"itk_00000010"}),
          "Execute placement… on an approved root with a target: enabled, the ellipsis (always asks)");
    const ActionEntry *resumeOnApproved = findEntry(one, IntakeAction::Resume);
    CHECK(resumeOnApproved != nullptr && !resumeOnApproved->enabled && resumeOnApproved->title == "Resume placement",
          "Resume listed but disabled on an approved root; no ellipsis");

    ActionTable mixed = buildActionTable({&approved, &slot, &proposed}, ctx());
    e = findEntry(mixed, IntakeAction::Execute);
    CHECK(e != nullptr && e->enabled && e->title == "Execute placement (1 of 3)" + kEllipsis &&
              ids(*e) == v({"itk_00000010"}),
          "mixed: (n of m) before the ellipsis, the slot-pending root left out");

    ActionTable slotOnly = buildActionTable({&slot}, ctx());
    CHECK(!findEntry(slotOnly, IntakeAction::Execute)->enabled, "a null target_path: Execute disabled");

    ActionTable resume = buildActionTable({&placing, &approved}, ctx());
    const ActionEntry *r = findEntry(resume, IntakeAction::Resume);
    CHECK(r != nullptr && r->enabled && r->title == "Resume placement (1 of 2)" && ids(*r) == v({"itk_00000011"}),
          "Resume placement on the placing root, (n of m), no ellipsis");
    CHECK(findEntry(resume, IntakeAction::Execute)->title == "Execute placement (1 of 2)" + kEllipsis,
          "Execute on the approved root of the same selection");

    // Hidden like Reject when the CLI cannot resume by id.
    ActionTable old = buildActionTable({&placing}, ctx(cliOld("0.2.0")));
    CHECK(findEntry(old, IntakeAction::Resume) == nullptr, "CLI 0.2.0: Resume is not listed");
    CHECK(findEntry(buildActionTable({&placing}, ctx(cliOld("0.1.0"))), IntakeAction::Resume) == nullptr,
          "CLI 0.1.0: Resume is not listed");
    CHECK(findEntry(buildActionTable({&placing}, ctx(CliVersionInfo())), IntakeAction::Resume) == nullptr,
          "CLI version unknown: Resume is not listed");
    const ActionTable t021 = buildActionTable({&placing}, ctx(cliOld("0.2.1")));
    const ActionEntry *r021 = findEntry(t021, IntakeAction::Resume);
    CHECK(r021 != nullptr && r021->enabled, "CLI 0.2.1: Resume listed and enabled");
    CHECK(findEntry(old, IntakeAction::Execute) != nullptr, "Execute does not depend on the CLI version");

    // A live run on the root (adopted, or own): Resume stays disabled.
    ActionContext live = ctx();
    live.liveRunIds = {"itk_00000011"};
    const ActionTable liveTable = buildActionTable({&placing}, live);
    const ActionEntry *liveResume = findEntry(liveTable, IntakeAction::Resume);
    CHECK(liveResume != nullptr && !liveResume->enabled && liveResume->roots.empty(),
          "Resume disabled for a root in a live run");

    // While an execute or resume holds the lane: every mutating item
    // disabled and titled "(execute running)"; Refresh stays enabled.
    ActionContext running = ctx();
    running.laneBusy = true;
    running.executeRunning = true;
    running.liveRunIds = {"itk_00000010"};
    ActionTable busy = buildActionTable({&approved, &placing, &proposed}, running);
    bool allDisabled = true, allLabelled = true;
    for (const ActionEntry &entry : busy.entries) {
        // Refresh, and Swap (B9: a playlist operation, no CLI call).
        if (entry.action == IntakeAction::Refresh || entry.action == IntakeAction::Swap) continue;
        allDisabled = allDisabled && !entry.enabled;
        allLabelled = allLabelled && entry.title.find(" (execute running)") != std::string::npos;
    }
    CHECK(allDisabled && allLabelled, "every mutating item disabled, \"(execute running)\" in each title");
    CHECK(findEntry(busy, IntakeAction::Execute)->title == "Execute placement (1 of 3) (execute running)" + kEllipsis,
          "Execute: (n of m), (execute running), then the ellipsis");
    CHECK(findEntry(busy, IntakeAction::Resume)->title == "Resume placement (1 of 3) (execute running)",
          "Resume: (execute running), no ellipsis");
    CHECK(busy.entries.back().action == IntakeAction::Refresh && busy.entries.back().enabled &&
              busy.entries.back().title == "Refresh intake status",
          "Refresh stays enabled, unlabelled");

    // A dry run holds the lane: disabled, but not "(execute running)".
    ActionContext dry = ctx();
    dry.laneBusy = true;
    ActionTable dryBusy = buildActionTable({&approved}, dry);
    CHECK(!findEntry(dryBusy, IntakeAction::Execute)->enabled && findEntry(dryBusy, IntakeAction::Execute)->title == kExecute,
          "another holder: disabled, no execute label");

    // The argv: the real call, and the per-root resume.
    CHECK(argvFor(*findEntry(one, IntakeAction::Execute)) == v({kCli, "execute", "itk_00000010", "--json"}),
          "execute <ids> --json (the dry run adds --dry-run)");
    CHECK(argvFor(*r) == v({kCli, "execute", "itk_00000011", "--resume", "--json"}), "execute <ids> --resume --json");
}

static void testAssignArgv() {
    g_context = "assign-argv";
    IntakeRecord d = withRanked(rec("itk_0000000d", IntakeStatus::Proposed), "Test Collection A",
                                {"Test Collection A", "Test & Ambient"});
    IntakeRecord e = withRanked(rec("itk_0000000e", IntakeStatus::Proposed), "Test Collection B",
                                {"Test Collection B"});
    ActionTable one = buildActionTable({&d}, ctx());
    const ActionEntry *quick = findEntry(one, IntakeAction::AssignTo);
    CHECK(quick != nullptr &&
              argvFor(*quick) == v({kCli, "assign", "itk_0000000d", "--collection", "Test & Ambient", "--by", "user",
                                    "--json"}),
          "quick assign: assign <id> --collection X --by user --json, X literal");

    ActionTable two = buildActionTable({&d, &e}, ctx());
    ActionEntry picked = *findEntry(two, IntakeAction::AssignOther);
    CliRequest req;
    std::string why;
    CHECK(!requestForEntry(picked, "", req, &why) && why == "no collection",
          "the picker entry runs nothing until a collection is chosen");
    picked.collection = "Test Collection C";
    CHECK(argvFor(picked) == v({kCli, "assign", "itk_0000000d", "itk_0000000e", "--collection", "Test Collection C",
                                "--by", "user", "--json"}),
          "picked: assign <ids> --collection <name> --by user --json");
    CHECK(requestForEntry(picked, "ignored", req) && req.reason.empty() && req.command == CliCommand::Assign,
          "assign takes no reason");
    ActionEntry noRoots = picked;
    noRoots.roots.clear();
    CHECK(!requestForEntry(noRoots, "", req, &why) && why == "no qualifying root", "never with zero ids");
}

static IntakeRecord placedRec(const char *id, bool verified = true) {
    IntakeRecord r = rec(id, IntakeStatus::Placed);
    r.hasPlaced = true;
    r.placedVerified = verified;
    r.placedTargetPath = std::string("/library/Test Collection A/") + id;
    return r;
}

static void testGcGuard() {
    g_context = "gc-guard";
    ActionEntry e;
    e.action = IntakeAction::DeleteLocal;
    e.enabled = true;
    // A hand-made entry, bypassing the table: whatever the caller holds,
    // only roots captured as placed reach gc.
    IntakeRecord placed = placedRec("itk_00000012");
    IntakeRecord second = placedRec("itk_00000016");
    IntakeRecord rejected = rec("itk_00000014", IntakeStatus::Rejected);
    IntakeRecord gcDone = rec("itk_00000013", IntakeStatus::GcDone);
    IntakeRecord approved = withProposal(rec("itk_00000010", IntakeStatus::Approved));
    e.roots = {actionRootFor(placed), actionRootFor(rejected), actionRootFor(gcDone), actionRootFor(placed),
               actionRootFor(approved), actionRootFor(second)};
    std::vector<std::string> eligible;
    for (const ActionRoot &r : gcEligibleRoots(e.roots)) eligible.push_back(r.id);
    CHECK(eligible == v({"itk_00000012", "itk_00000016"}), "gcEligibleRoots: placed only, each once, in order");
    CHECK(argvFor(e) == v({kCli, "gc", "itk_00000012", "itk_00000016", "--json"}),
          "gc <placed ids> --json: rejected, gc_done and approved roots never passed");

    // Placed without placed.verified (doc 04 v1.2 enables Delete only with
    // it): never passed, even from a hand-made entry (confirm_gc 0 has no
    // recheck before the guard).
    IntakeRecord unverified = placedRec("itk_00000020", false);
    ActionEntry mixed = e;
    mixed.roots = {actionRootFor(unverified), actionRootFor(placed)};
    CHECK(gcEligibleRoots(mixed.roots).size() == 1 && gcEligibleRoots(mixed.roots)[0].id == "itk_00000012",
          "gcEligibleRoots: a placed root without placed.verified is left out");
    CHECK(argvFor(mixed) == v({kCli, "gc", "itk_00000012", "--json"}), "gc never names an unverified root");
    ActionEntry onlyUnverified = e;
    onlyUnverified.roots = {actionRootFor(unverified)};
    CliRequest unverifiedRequest;
    std::string unverifiedWhy;
    CHECK(!requestForEntry(onlyUnverified, std::string(), unverifiedRequest, &unverifiedWhy) &&
              unverifiedWhy.find("no placed root") != std::string::npos,
          "only unverified placed roots: nothing runs");

    ActionEntry none = e;
    none.roots = {actionRootFor(rejected), actionRootFor(gcDone), actionRootFor(approved)};
    CliRequest request;
    std::string why;
    CHECK(!requestForEntry(none, std::string(), request, &why) && why.find("no placed root") != std::string::npos,
          "no placed root left: nothing runs");
    ActionEntry empty = e;
    empty.roots.clear();
    CHECK(!requestForEntry(empty, std::string(), request, &why) && why == "no qualifying root", "zero ids: never run");
    ActionEntry off = e;
    off.enabled = false;
    CHECK(!requestForEntry(off, std::string(), request, &why) && why == "disabled", "a disabled entry runs nothing");

    CliRequest bare;
    bare.command = CliCommand::Gc;
    CHECK(buildInvocation(cliConfig(), bare, cliFilesOnDisk()).status == BuildStatus::Refused, "IntakeCommandArgs refuses gc with no ids");
    bare.dryRun = true;
    CHECK(buildInvocation(cliConfig(), bare, cliFilesOnDisk()).status == BuildStatus::Refused, "and gc --dry-run with no ids");
    bool anyAll = false;
    for (const std::string &arg : argvFor(e)) anyAll = anyAll || arg == "--all" || arg.rfind("--all", 0) == 0;
    CHECK(!anyAll, "never --all");

    CHECK(actionIsMutating(IntakeAction::DeleteLocal) && !actionIsMutating(IntakeAction::Swap),
          "Delete is a mutating call, Swap is not");
    CliCommand command = CliCommand::Version;
    CHECK(actionCommand(IntakeAction::DeleteLocal, command) && command == CliCommand::Gc &&
              !actionCommand(IntakeAction::Swap, command),
          "Delete runs gc; Swap no CLI command");
    CliRequest gcRequest;
    gcRequest.command = CliCommand::Gc;
    gcRequest.ids = {"itk_00000012"};
    CHECK(commandClass(gcRequest) == CommandClass::Mutating,
          "gc is class Mutating (reported at 10 s, not killed before 15 min)");
    ActionEntry swapEntry;
    swapEntry.action = IntakeAction::Swap;
    swapEntry.enabled = true;
    swapEntry.roots = {actionRootFor(placed)};
    CHECK(!requestForEntry(swapEntry, std::string(), request, &why) && why == "not a CLI command",
          "Swap never becomes a CLI request");
}

// Integration sets CliConfig::cliVersion and cliListsCommands from the same
// CliVersionInfo; buildInvocation must not refuse a Resume that
// cliSupportsCommand offers.
static void testResumeAgreement() {
    const char *kV12 =
    R"({"cli":"0.3.0","schema":1,"engine":"0.2.0","commands":["scan","resolve","identify","assign",)"
    R"("propose","approve","reject","execute","gc","status","collections","income","version","bootstrap"]})";
    const char *preRelease = R"({"cli":"0.3.0-rc.1","schema":1,"commands":["reject","execute"]})";
    const char *noIncome = R"({"cli":"0.3.0","schema":1,"commands":["status","version","execute"]})";
    const char *v021 = R"({"cli":"0.2.1","schema":1,"engine":"0.2.0"})";
    const char *v020 = R"({"cli":"0.2.0","schema":1,"engine":"0.2.0"})";
    const char *v010 = R"({"cli":"0.1.0","schema":1,"engine":"0.1.0"})";
    const char *garbage = R"({"cli":"0.2.1-beta","schema":1})";
    g_context = "resume-agreement";
    const char *versions[] = {kV12, preRelease, noIncome, v021, v020, v010, garbage,
                              R"({"cli":"0.3.0-rc.1","schema":1,"commands":["status"]})",
                              R"({"schema":1,"commands":["execute"]})"};
    int agreed = 0;
    for (const char *v : versions) {
        CliVersionInfo vi = parseCliVersionInfo(parseJsonValue(v));
        CliConfig config;
        config.cliPath = "/opt/intake/bin/intake";
        config.baseEnvironment = std::vector<std::string>{"PATH=/usr/bin:/bin"};
        config.bunSearchDirs = {"/nonexistent-bun-dir"};
        config.cliVersion = vi.cli;
        config.cliListsCommands = vi.hasCommands;
        CliRequest resume;
        resume.command = CliCommand::Resume;
        resume.ids = {"itk_00000011"};
        const bool built = buildInvocation(config, resume, cliFilesOnDisk()).status == BuildStatus::Ok;
        if (!cliSupportsCommand(vi, CliCommand::Resume) || built) agreed++;
    }
    CHECK_EQ(agreed, (int)(sizeof versions / sizeof versions[0]),
             "every Resume that cliSupportsCommand offers also builds (a pre-release that lists execute included)");
}

int main() {
    @autoreleasepool {
        // An empty folder as the only bun search directory: no bun found.
        std::string base = NSTemporaryDirectory().UTF8String;
        if (base.empty() || base.back() != '/') base += '/';
        std::vector<char> dirTemplate;
        for (char ch : base + "intake-actiontable-XXXXXX") dirTemplate.push_back(ch);
        dirTemplate.push_back('\0');
        const char *dir = mkdtemp(dirTemplate.data());
        g_emptyDir = dir ? dir : "/nonexistent-intake-test-dir";
        testArgv();
        testExecuteResume();
        testAssignArgv();
        testGcGuard();
        testResumeAgreement();
        if (dir) rmdir(dir);
    }
    TEST_MAIN_END();
}
