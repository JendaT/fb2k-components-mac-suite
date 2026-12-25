//
//  IntakeSnapshotMockTests.mm
//  foo_jl_intake_mac
//
//  Snapshots from the version, status and sidecars of the mock CLI.
//
// TEST_DEPS: src/Core/IntakeSnapshot.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakeStatusModel.mm src/Core/IntakeSidecarMembers.mm
// TEST_DEPS: src/Core/IntakeDecorationMap.mm src/Core/IntakeReviewRule.mm
// TEST_DEPS: src/Core/IntakeVersionGate.mm src/Core/IntakeCapabilities.mm
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeGroupBadge.mm
// TEST_DEPS: src/Core/IntakeFields.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
// TEST_DEPS: src/Core/IntakeSidecarFiles.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeEnvelope.h"
#include "intake/IntakePath.h"
#include "../src/Core/IntakeSnapshot.h"
#include "../src/Core/IntakeVersionGate.h"
#include "MockCliSupport.h"
#include "TestHarness.h"
#include "../src/Core/IntakeSidecarFiles.h"

#include <atomic>
#include <chrono>
#include <map>
#include <string>
#include <thread>
#include <vector>

using namespace intake;

// Counts the I/O the pipeline does (the interface offers no stat at all).
class CountingAccess : public SidecarFileAccess {
public:
    explicit CountingAccess(SidecarFileAccess &inner) : inner_(inner) {}
    int lists = 0, reads = 0;
    std::string garbleSuffix;  // reads of a path ending in this return garbage
    bool listDirectory(const std::string &directory, std::vector<std::string> &names, jl::Error &error) override {
        lists++;
        return inner_.listDirectory(directory, names, error);
    }
    bool readFile(const std::string &path, std::string &contents, jl::Error &error) override {
        reads++;
        error = {};
        if (!garbleSuffix.empty() && path.size() >= garbleSuffix.size() &&
            path.compare(path.size() - garbleSuffix.size(), garbleSuffix.size(), garbleSuffix) == 0) {
            contents = "{\"files\":[{\"pa";
            return true;
        }
        return inner_.readFile(path, contents, error);
    }

private:
    SidecarFileAccess &inner_;
};

struct Pipeline {
    bool ok = false;
    std::string root;   // $STATE/root
    std::string state;
    VersionGateResult gate;
    StatusParseResult status;
};

static Pipeline mockPipeline(const std::string &scenario) {
    Pipeline p;
    p.state = mock::setupState(scenario);
    if (p.state.empty()) return p;
    p.root = p.state + "/root";
    std::string out;
    int exitCode = mock::runCapture({mock::mockPath(), "version", "--json"}, mock::mockEnv(p.state), out);
    EnvelopeResult version = parseEnvelope(out, exitCode);
    if (version.outcome != CliOutcome::Ok) return p;
    p.gate = checkVersionGate(version.data);
    exitCode = mock::runCapture({mock::mockPath(), "status", "--json"}, mock::mockEnv(p.state), out);
    EnvelopeResult status = parseEnvelope(out, exitCode);
    if (status.outcome != CliOutcome::Ok) return p;
    p.status = parseStatusRows(status.data);
    p.ok = p.status.ok;
    return p;
}

static void testMockDefault() {
    g_context = "mock-default";
    Pipeline p = mockPipeline("default");
    CHECK(p.ok && p.gate.passed(), "default: gate passes and status parses");
    CountingAccess io(posixSidecarFileAccess());
    MemberLoadStats stats;
    MemberTable table = loadMembers(p.status.records, io, nullptr, statusHasVisual, &stats);
    // 16 roots in 14 directories: the gc_done tombstone is skipped, the 12
    // lone roots are assumed whole-directory without I/O, and only Loose
    // Tracks (two albums and a single, all virtual) is listed and read.
    CHECK_EQ(io.lists, 1, "1 directory listing for 16 roots");
    CHECK_EQ(io.reads, 3, "3 sidecar reads (the virtual roots)");
    CHECK(stats.directories == 14 && stats.directoriesSkipped == 1 && stats.directoriesAssumed == 12 &&
              stats.directoriesListed == 1,
          "14 directories: 1 listed, 12 assumed, the tombstone skipped");
    auto s = IntakeSnapshot::build(p.status.records, table);
    const std::string dump = p.root + "/income/dump/";
    const std::string shop = p.root + "/income/shop/";

    const IntakeRecord *b1 = s->lookup(shop + "Loose Tracks/Fixture Artist B - Loose One.wav");
    CHECK(b1 && b1->id == "itk_00000016", "a virtual root's member");
    CHECK(b1 && b1->visual.bgTint == 0x4A90D938 && b1->visual.tooltip == "Intake: New \xC2\xB7 needs review",
          "new + needs_review: blue, needs review on the status line");
    const IntakeRecord *c1 = s->lookup(shop + "Loose Tracks/Fixture Artist C - Other One.wav");
    CHECK(c1 && c1->id == "itk_00000017" && c1->visual.icon == IntakeIcon::CircleOpen && !c1->singlesRoot,
          "the other virtual root in the same folder (not singles)");
    const IntakeRecord *f = s->lookup(dump + "Fixture Artist - Overridden Album/01 - Test Track One.wav");
    CHECK(f && f->id == "itk_0000000f" && f->visual.bgTint == 0xE5A50A38 &&
              f->visual.icon == IntakeIcon::CircleLeftHalf,
          "user-assigned proposal with needs_review: amber half circle");
    const IntakeRecord *c = s->lookup(dump + "Fixture Artist - Unsure Album/02 - Test Track Two.wav");
    CHECK(c && c->visual.icon == IntakeIcon::Warning && c->visual.tooltip == std::string("Intake: Resolved \xC2\xB7 needs review\n") + kTooltipNoTarget,
          "resolved + needs_review without a proposal: amber warning, needs review, no target yet");
    const IntakeRecord *e = s->lookup(dump + "Fixture Artist - Close Call/01 - Test Track One.wav");
    CHECK(e && e->visual.bgTint == 0xE5A50A38, "engine proposal with needs_review: amber");
    const IntakeRecord *d = s->lookup(dump + "Fixture Artist - Proposed Album/01 - Test Track One.wav");
    CHECK(d && d->visual.bgTint == 0x2AA19838 && d->visual.icon == IntakeIcon::CircleLeftHalf, "proposed: teal");
    const IntakeRecord *ap = s->lookup(dump + "Fixture Artist - Approved Album/01 - Test Track One.wav");
    CHECK(ap && ap->visual.icon == IntakeIcon::CircleRightHalf, "approved: right half circle");
    const IntakeRecord *pl = s->lookup(dump + "Fixture Artist - Placing Album/01 - Test Track One.wav");
    CHECK(pl && pl->visual.icon == IntakeIcon::ArrowRight && pl->visual.tooltip == std::string("Intake: Placing\n") + kTooltipPlacing +
                                           "\nTarget: music.hq/Test Collection B/Fixture Artist/Fixture Artist - 2026 - "
                                           "Placing Album\nAssigned by the engine (confidence 0.84)",
          "placing: arrow, the placing line, target and engine");
    const IntakeRecord *pd = s->lookup(dump + "Fixture Artist - Placed Album/01 - Test Track One.wav");
    CHECK(pd && pd->visual.icon == IntakeIcon::CircleFilled && pd->visual.bgTint == 0x3FB95038, "placed: green");
    const IntakeRecord *gc = s->lookup(dump + "Fixture Artist - Collected Album/01 - Test Track One.wav");
    CHECK(gc && gc->id == "itk_00000013" && gc->visual.isNone(), "gc_done: matched, renders nothing");
    const IntakeRecord *rj = s->lookup(dump + "Fixture Artist - Rejected Album/01 - Test Track One.wav");
    CHECK(rj && rj->visual.strikethrough && rj->visual.icon == IntakeIcon::Cross, "rejected: struck, cross");
    const IntakeRecord *va = s->lookup(dump + "Various Artists - Test Compilation/01 - Test Track One.wav");
    CHECK(va && va->proposal.targetPathState == TargetPathState::Set &&
              va->proposal.targetPath.find("/[Compilations]/") != std::string::npos &&
              va->visual.tooltip == "Intake: Resolved\nTarget: music.hq/Fixture Downtempo/[Compilations]/Various "
                                    "Artists - 2026 - Test Compilation\nAssigned by the engine (confidence 0.72)",
          "Various Artists (CLI 0.3.0): a [Compilations] target, no slot pending");
    const IntakeRecord *single = s->lookup(shop + "Loose Tracks/Fixture Artist E - Single Track.wav");
    CHECK(single && single->id == "itk_00000019" && single->visual.icon == IntakeIcon::Warning &&
              single->visual.bgTint == 0xE5A50A38 && single->visual.tooltip == "Intake: Resolved \xC2\xB7 needs review\nTarget: Test Collection A \xC2\xB7 slot "
                                        "pending\nAssigned by the engine (confidence 0.64)",
          "the single (null target, needs_review): amber warning, needs review and slot pending");
    CHECK(single && single->singlesRoot, "its sidecar's singles: true was read with its files");
    CHECK(s->lookup(p.root + "/library/music.hq/Test Collection A/Fixture Artist/"
                             "Fixture Artist - 2026 - Placed Album/01 - Test Track One.wav") == nullptr,
          "a library copy is not an intake row");

    g_context = "mock-default-reload";
    // A second load while one named sidecar is half-written: the member
    // list of the last snapshot is kept, so the row keeps its root.
    CountingAccess torn(posixSidecarFileAccess());
    torn.garbleSuffix = ".intake.itk_00000016.json";
    MemberLoadStats again;
    MemberTable reloaded = loadMembers(p.status.records, torn, &s->members(), statusHasVisual, &again);
    auto s2 = IntakeSnapshot::build(p.status.records, reloaded);
    CHECK(again.sidecarRetries == 1 && again.keptPrevious == 1, "one retry, then the previous list");
    const IntakeRecord *kept = s2->lookup(shop + "Loose Tracks/Fixture Artist B - Loose Two.wav");
    CHECK(kept && kept->id == "itk_00000016", "the torn sidecar's root still owns its files");
}

static void testMockOld() {
    g_context = "mock-cli-0.2.1";
    Pipeline p = mockPipeline("cli-0.2.1");
    CHECK(p.ok && p.gate.passed() && !p.gate.info.hasCommands, "cli-0.2.1: gate passes without commands");
    MemberTable table = loadMembers(p.status.records, posixSidecarFileAccess(), nullptr, statusHasVisual);
    auto s = IntakeSnapshot::build(p.status.records, table);
    const std::string dump = p.root + "/income/dump/";
    const IntakeRecord *va = s->lookup(dump + "Various Artists - Test Compilation/01 - Test Track One.wav");
    CHECK(va && va->visual.tooltip == "Intake: Resolved\nTarget: Fixture Downtempo\nConfidence 0.72",
          "0.2.1: no target_path or assigned_by: the collection and the confidence, no slot pending");
    const IntakeRecord *f = s->lookup(dump + "Fixture Artist - Overridden Album/01 - Test Track One.wav");
    CHECK(f && f->proposal.assignedBy == AssignedBy::Unknown && f->visual.bgTint == 0xE5A50A38,
          "0.2.1: assigned_by unknown, the needs_review override is amber");
    const IntakeRecord *b2 = s->lookup(p.root + "/income/shop/Loose Tracks/Fixture Artist B - Loose Two.wav");
    CHECK(b2 && b2->id == "itk_00000016", "0.2.1: virtual roots resolve");
    CHECK(s->recordForId("itk_00000019") == nullptr, "0.2.1: no single (a 0.3.0 fixture)");
}

// The tooltips of the mock's CLI 0.5.0 roots, from its status reply on.
static void testMock05() {
    g_context = "mock-cli-0.5";
    Pipeline p = mockPipeline("cli-0.5");
    CHECK(p.ok && p.gate.passed() && cliReportsBlockers(p.gate.info), "cli-0.5: gate passes");
    MemberTable table = loadMembers(p.status.records, posixSidecarFileAccess(), nullptr, statusHasVisual);
    auto s = IntakeSnapshot::build(p.status.records, table);
    auto tooltip = [&s](const char *id) {
        const IntakeRecord *r = s->recordForId(id);
        return r == nullptr ? std::string("<no root>") : r->visual.tooltip;
    };
    const std::string resolved = "Intake: Resolved\n";
    const std::string review = "Intake: Resolved \xC2\xB7 needs review: ";
    const std::string engine = "\nAssigned by the engine (confidence ";
    CHECK(tooltip("itk_000a0020") == resolved + "Target: none, no matching collection (assign one)", "no_collection");
    CHECK(tooltip("itk_000a0021") == review + "loose tracks, not identified\nTarget: Test Collection B \xC2\xB7 slot pending" + engine + "0.64)",
          "singles_slot");
    CHECK(tooltip("itk_000a0022") ==
              review + "quality too low\nTarget: none, quality too low for the library: MP3 128 kbps, below the lossy "
                       "tolerance",
          "tier_reject");
    CHECK(tooltip("itk_000a0023") == resolved + "Target: none, no library folder configured for music.uhq" + engine + "0.86)",
          "tier_unconfigured");
    CHECK(tooltip("itk_000a0024") == review + "low confidence in the album, release not identified\nTarget: none, no "
                                              "folder name can be built (artist or album missing)" + engine + "0.86)",
          "naming_failed");
    CHECK(tooltip("itk_000a0025") ==
              "Intake: New \xC2\xB7 needs review: files changed after the first scan, low confidence in the album",
          "files_changed");
    CHECK(tooltip("itk_000a0026") == "Intake: New", "a new root with nothing to say");
    CHECK(tooltip("itk_000a0004").find(" needs review\n") != std::string::npos, "a flag whose reason is gone");
}

int main(void) {
    atexit(mock::removeTempRoot);
    @autoreleasepool {
        testMockDefault();
        testMockOld();
        testMock05();
    }
    mock::removeTempRoot();
    TEST_MAIN_END();
}
