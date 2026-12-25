//
//  IntakeStatusModelMockTests.mm
//  foo_jl_intake_mac
//
//  The status rows that the mock CLI writes, per scenario.
//
// TEST_DEPS: src/Core/IntakeStatusModel.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakePathNS.mm
//
// Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeEnvelope.h"
#include "intake/IntakeLog.h"
#include "../src/Core/IntakeStatusModel.h"
#include "MockCliSupport.h"
#include "TestHarness.h"
#include "intake/IntakeJson.h"

#include <map>
#include <string>
#include <vector>

using namespace intake;
static const IntakeRecord *byId(const StatusParseResult &r, const std::string &id) {
    for (const IntakeRecord &rec : r.records) {
        if (rec.id == id) return &rec;
    }
    return nullptr;
}

// Records from the mock's `status --json` in `scenario`, or ok=false.
static StatusParseResult mockStatus(const std::string &scenario, std::string *rootOut = nullptr) {
    std::string state = mock::setupState(scenario);
    if (state.empty()) return StatusParseResult();
    if (rootOut) *rootOut = state + "/root";
    std::string out;
    int exitCode = mock::runCapture({mock::mockPath(), "status", "--json"}, mock::mockEnv(state), out);
    EnvelopeResult env = parseEnvelope(out, exitCode);
    if (env.outcome != CliOutcome::Ok) return StatusParseResult();
    return parseStatusRows(env.data);
}

static void testMockDefault() {
    g_context = "mock-default";
    std::string root;
    StatusParseResult r = mockStatus("default", &root);
    CHECK(r.ok, "default status parses");
    CHECK_EQ(r.records.size(), 16, "sixteen roots");
    CHECK_EQ(r.dropped, 0, "nothing dropped");
    std::map<IntakeStatus, int> counts;
    for (const IntakeRecord &rec : r.records) counts[rec.status]++;
    CHECK(counts[IntakeStatus::New] == 2 && counts[IntakeStatus::Resolved] == 5 &&
              counts[IntakeStatus::Proposed] == 4 && counts[IntakeStatus::Approved] == 1 &&
              counts[IntakeStatus::Placing] == 1 && counts[IntakeStatus::Placed] == 1 &&
              counts[IntakeStatus::GcDone] == 1 && counts[IntakeStatus::Rejected] == 1,
          "every lifecycle status is present");
    CHECK(counts[IntakeStatus::Unknown] == 0, "no unknown status");

    const IntakeRecord *a = byId(r, "itk_0000000a");
    CHECK(a && a->rootPath == root + "/income/dump/Fixture Artist - New Album", "root_path under the mock root");
    CHECK(a && !a->hasProposal, "new: no proposal");
    const IntakeRecord *d = byId(r, "itk_0000000d");
    CHECK(d && d->proposal.assignedBy == AssignedBy::Engine, "engine proposal");
    CHECK(d && d->proposal.rankedState == RankedState::Present && d->proposal.ranked.size() == 3, "ranked list");
    CHECK(d && d->proposal.targetPathState == TargetPathState::Set, "v1.2 target_path set");
    const IntakeRecord *f = byId(r, "itk_0000000f");
    CHECK(f && f->proposal.assignedBy == AssignedBy::User && f->needsReview, "user override keeps needs_review");
    CHECK(f && f->proposal.hasConfidence && f->proposal.confidence == 1.0, "user override confidence 1");
    const IntakeRecord *va = byId(r, "itk_00000015");
    CHECK(va && va->status == IntakeStatus::Resolved && va->proposal.targetPathState == TargetPathState::Set &&
              va->proposal.targetPath == root + "/library/music.hq/Fixture Downtempo/[Compilations]/"
                                                "Various Artists - 2026 - Test Compilation",
          "Various Artists (CLI 0.3.0, amendment 003): a [Compilations] target");
    const IntakeRecord *single = byId(r, "itk_00000019");
    CHECK(single && single->status == IntakeStatus::Resolved && single->needsReview && single->album.empty() &&
              single->proposal.targetPathState == TargetPathState::Null,
          "the single: target_path null (the singles slot)");
    const IntakeRecord *pick = byId(r, "itk_00000018");
    CHECK(pick && pick->proposal.rankedState == RankedState::Empty, "user-only proposal: ranked []");
    const IntakeRecord *loose = byId(r, "itk_00000016");
    CHECK(loose && loose->status == IntakeStatus::New && loose->needsReview, "new root with needs_review");
    const IntakeRecord *loose2 = byId(r, "itk_00000017");
    CHECK(loose && loose2 && loose->rootKey == loose2->rootKey, "two virtual roots share one root_path");
    const IntakeRecord *placed = byId(r, "itk_00000012");
    CHECK(placed && placed->hasPlaced && placed->placedVerified, "placed verified");
}

static void testMockOld() {
    g_context = "mock-cli-0.2.1";
    StatusParseResult r = mockStatus("cli-0.2.1");
    CHECK(r.ok && r.records.size() == 15 && r.dropped == 0, "cli-0.2.1 status parses all fifteen");
    int unknownAssigned = 0, unknownTarget = 0, proposals = 0;
    for (const IntakeRecord &rec : r.records) {
        if (!rec.hasProposal) continue;
        proposals++;
        if (rec.proposal.assignedBy == AssignedBy::Unknown) unknownAssigned++;
        if (rec.proposal.targetPathState == TargetPathState::Unknown) unknownTarget++;
    }
    CHECK(proposals > 0 && unknownAssigned == proposals, "assigned_by Unknown on every 0.2.1 proposal");
    CHECK(proposals > 0 && unknownTarget == proposals, "target_path Unknown on every 0.2.1 proposal");
    const IntakeRecord *va = byId(r, "itk_00000015");
    CHECK(va && va->proposal.targetPathState == TargetPathState::Unknown,
          "Various Artists on 0.2.1: unknown, not slot pending");
    const IntakeRecord *f = byId(r, "itk_0000000f");
    CHECK(f && f->needsReview && f->proposal.hasConfidence, "0.2.1 override still parses");

    g_context = "mock-no-ranked";
    StatusParseResult nr = mockStatus("no-ranked");
    const IntakeRecord *d = byId(nr, "itk_0000000d");
    CHECK(nr.ok && d && d->hasProposal && d->proposal.rankedState == RankedState::Absent,
          "no-ranked: ranked Absent");
}

static void testMock05() {
    g_context = "mock-cli-0.5";
    StatusParseResult r = mockStatus("cli-0.5");
    CHECK(r.ok && r.records.size() == 22 && r.dropped == 0, "cli-0.5 status parses all");
    const IntakeRecord *low = byId(r, "itk_000a0022");
    CHECK(low && low->placementBlocker == kBlockerTierReject && low->tierEligible == "reject" &&
              low->qualitySummary == "MP3 128 kbps, below the lossy tolerance",
          "the album of too low a quality");
    const IntakeRecord *none = byId(r, "itk_000a0020");
    CHECK(none && none->placementBlocker == kBlockerNoCollection && !none->hasProposal, "no collection, no proposal");
    const IntakeRecord *flagged = byId(r, "itk_000a0025");
    CHECK(flagged && flagged->needsReview && flagged->placementBlocker.empty() &&
              flagged->reviewSignals == std::vector<std::string>({"files_changed", "low_confidence"}),
          "the flagged new root");
    StatusParseResult old = mockStatus("tags");
    bool any = false;
    for (const IntakeRecord &rec : old.records) any = any || !rec.placementBlocker.empty() || !rec.reviewSignals.empty();
    CHECK(old.ok && !old.records.empty() && !any, "CLI 0.4.0: none");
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
