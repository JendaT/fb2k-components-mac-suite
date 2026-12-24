//
//  IntakeMutationLaneMenuTests.mm
//  foo_jl_intake_mac
//
//  The busy mutation lane (IntakeMutationLane) disables the mutating menu
//  items (IntakeActionTable) until it is free again, and a background scan
//  is named "(scan running)" there.
//
// TEST_DEPS: src/Core/IntakeCommandArgs.mm src/Core/IntakeSettingsParse.mm
// TEST_DEPS: src/Core/IntakeActionTable.mm src/Core/IntakeCapabilities.mm src/Core/IntakeReviewRule.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeActionTable.h"
#include "intake/IntakeMutationLane.h"
#include "TestHarness.h"

using namespace intake;

static void testMenuWhileBusy() {
    g_context = "menu-busy";
    IntakeRecord r;
    r.id = "itk_0000000b";
    r.rootPath = r.rootKey = "/income/dump/Fixture Artist - Resolved Album";
    r.status = IntakeStatus::Resolved;
    ActionContext c;
    c.cliConfigured = true;
    c.cli.cli = "0.2.1";
    MutationLane lane;

    auto table = [&]() {
        c.laneBusy = lane.busy();
        c.executeRunning = lane.executeRunning();
        return buildActionTable({&r}, c);
    };
    CHECK(findEntry(table(), IntakeAction::Propose)->enabled, "free lane: Propose enabled");
    const uint64_t t = lane.acquire(LaneHolder::Mutating);
    ActionTable busy = table();
    CHECK(!findEntry(busy, IntakeAction::Propose)->enabled, "busy: Propose disabled");
    CHECK(!findEntry(busy, IntakeAction::Reject)->enabled, "busy: Reject disabled");
    CHECK(findEntry(busy, IntakeAction::Refresh)->enabled, "busy: Refresh enabled");
    lane.finish(t);
    CHECK(findEntry(table(), IntakeAction::Propose)->enabled, "free again: enabled");
    const uint64_t e = lane.acquire(LaneHolder::Execute);
    CHECK(findEntry(table(), IntakeAction::Propose)->title == "Propose (execute running)",
          "execute running is named");
    lane.finish(e);
    const uint64_t s = lane.acquire(LaneHolder::Scan);
    c.scanRunning = lane.scanRunning();
    ActionTable scanning = table();
    CHECK(!findEntry(scanning, IntakeAction::Propose)->enabled &&
              findEntry(scanning, IntakeAction::Propose)->title == "Propose (scan running)",
          "a background scan is named");
    lane.finish(s);
    c.scanRunning = lane.scanRunning();
    CHECK(findEntry(table(), IntakeAction::Propose)->enabled &&
              findEntry(table(), IntakeAction::Propose)->title == "Propose",
          "enabled and unlabelled again after it");
}

static void testTagWriteMenu() {
    g_context = "tag-write";
    // Mutating items disabled with "(tag write running)", the 30 min form with
    // the pid once its entry passed the deadline.
    IntakeRecord resolved;
    resolved.id = "itk_0000000b";
    resolved.status = IntakeStatus::Resolved;
    ActionContext c;
    c.cliConfigured = true;
    c.laneBusy = true;
    c.tagWriteRunning = true;
    ActionTable busy = buildActionTable({&resolved}, c, {IntakeAction::Propose, IntakeAction::Refresh});
    const ActionEntry *propose = findEntry(busy, IntakeAction::Propose);
    CHECK(propose && !propose->enabled && propose->title == "Propose (tag write running)",
          "\"(tag write running)\"");
    c.stuckTagWritePid = 1234;
    busy = buildActionTable({&resolved}, c, {IntakeAction::Propose, IntakeAction::Refresh});
    propose = findEntry(busy, IntakeAction::Propose);
    CHECK(propose && propose->title == "Propose (tag write running 30+ min, pid 1234)",
          "\"(tag write running 30+ min, pid N)\" after the deadline");
}

int main() {
    @autoreleasepool {
        testTagWriteMenu();
        testMenuWhileBusy();
    }
    TEST_MAIN_END();
}
