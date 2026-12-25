//
//  IntakeRootErrorsTests.mm
//  foo_jl_intake_mac
//
//  RootErrorStore (IntakeRootErrors) by itself: which errors a status load
//  keeps, shows and drops. The loader's and the actions' use of it is in
//  IntakeLoaderTests and IntakeMutationResultTests.
//
// TEST_DEPS: src/Core/IntakeStatusModel.mm src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakePathNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeRootErrors.h"
#include "TestHarness.h"

using namespace intake;
using Clock = RootErrorStore::Clock;

static const Clock::time_point kStart = Clock::time_point() + std::chrono::hours(1);

static std::vector<IntakeRecord> records(IntakeStatus a, IntakeStatus b) {
    std::vector<IntakeRecord> all(2);
    all[0].id = "a";
    all[0].status = a;
    all[1].id = "b";
    all[1].status = b;
    all[1].lastError = "from before";
    return all;
}

static void testSetAndClear() {
    g_context = "set";
    RootErrorStore store(RootErrorStore::Clock::now);
    store.set("a", "one");
    store.setTimeout("b", "late");
    CHECK(store.size() == 2 && store.errorFor("a") == "one" && store.errorFor("b") == "late", "both kept");
    CHECK(!store.isTimeout("a") && store.isTimeout("b") && !store.isTimeout("c"), "which came from a timeout");
    CHECK(store.errorFor("c").empty(), "none for another root");
    store.set("a", "two");
    CHECK(store.size() == 2 && store.errorFor("a") == "two", "a new one replaces the old");
    store.set("b", "ordinary");
    CHECK(!store.isTimeout("b") && store.clearTimeouts() == 0, "an ordinary error replaces a timeout one");
    store.setTimeout("a", "late");
    CHECK(store.clearTimeouts() == 1 && store.errorFor("a").empty() && store.size() == 1, "timeouts cleared alone");
    store.set("b", "");
    CHECK(store.size() == 0, "an empty text clears");
    store.set("a", "one");
    store.clear("a");
    store.clear("a");
    CHECK(store.size() == 0, "cleared by id");
    store.set("a", "one");
    store.set("b", "two");
    store.clearAll();
    CHECK(store.size() == 0, "all cleared");
}

static void testApply() {
    g_context = "apply";
    RootErrorStore store(RootErrorStore::Clock::now);
    std::vector<IntakeRecord> r = records(IntakeStatus::Approved, IntakeStatus::Placed);
    store.apply(r);
    CHECK(r[0].lastError.empty() && r[1].lastError.empty(), "no errors: an old text goes");

    // Without a baseline the first load's status is it.
    store.set("a", "one", IntakeStatus::Unknown, kStart);
    r = records(IntakeStatus::Approved, IntakeStatus::Placed);
    store.apply(r, kStart + std::chrono::seconds(1));
    CHECK(r[0].lastError == "one" && r[1].lastError.empty(), "shown on its root alone");
    r = records(IntakeStatus::Approved, IntakeStatus::Placed);
    store.apply(r, kStart + std::chrono::seconds(2));
    CHECK(r[0].lastError == "one", "and again while the status stays");
    r = records(IntakeStatus::Placed, IntakeStatus::Placed);
    store.apply(r, kStart + std::chrono::seconds(3));
    CHECK(r[0].lastError.empty() && store.size() == 0, "dropped when the status changed");

    store.set("a", "one", IntakeStatus::Proposed, kStart);
    r = records(IntakeStatus::Approved, IntakeStatus::Placed);
    store.apply(r, kStart + std::chrono::seconds(1));
    CHECK(r[0].lastError.empty() && store.size() == 0, "a given baseline counts at the first load");

    store.set("gone", "one", IntakeStatus::Unknown, kStart);
    store.apply(r, kStart + std::chrono::seconds(1));
    CHECK(store.size() == 0, "dropped when its root is missing");
}

static void testLoadFromBefore() {
    g_context = "load from before";
    RootErrorStore store(RootErrorStore::Clock::now);
    // The status call began before the error, or at the same moment.
    for (const auto started : {kStart - std::chrono::seconds(1), kStart}) {
        store.set("a", "one", IntakeStatus::Proposed, kStart);
        store.set("gone", "two", IntakeStatus::Unknown, kStart);
        std::vector<IntakeRecord> r = records(IntakeStatus::Approved, IntakeStatus::Placed);
        store.apply(r, started);
        CHECK(r[0].lastError == "one" && store.size() == 2, "shown, and nothing decided");
    }
    // Nor does such a load set the baseline.
    store.set("a", "one", IntakeStatus::Unknown, kStart);
    std::vector<IntakeRecord> r = records(IntakeStatus::Approved, IntakeStatus::Placed);
    store.apply(r, kStart);
    r = records(IntakeStatus::Placed, IntakeStatus::Placed);
    store.apply(r, kStart + std::chrono::seconds(1));
    CHECK(r[0].lastError == "one", "the next load's status is the baseline");
}

int main() {
    @autoreleasepool {
        testSetAndClear();
        testApply();
        testLoadFromBefore();
    }
    TEST_MAIN_END();
}
