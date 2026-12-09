//
//  SubgroupDetectorTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for SubgroupDetector (disc-header emission state machine).
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/SubgroupDetector.h"
#import "TestHarness.h"

#include <string>

// Assert the emitted (index, header) pairs so far.
static void checkEmittedImpl(NSArray<NSNumber *> *starts, NSArray<NSString *> *headers,
                             NSArray<NSNumber *> *wantStarts, NSArray<NSString *> *wantHeaders,
                             const char *what, const char *file, int line) {
    g_checks++;
    if (![starts isEqualToArray:wantStarts] || ![headers isEqualToArray:wantHeaders]) {
        FAIL_AT(file, line, "%s: got %s/%s, expected %s/%s", what,
                starts.description.UTF8String, headers.description.UTF8String,
                wantStarts.description.UTF8String, wantHeaders.description.UTF8String);
    }
}
// Variadic: array literals as arguments contain bare commas.
#define checkEmitted(...) checkEmittedImpl(__VA_ARGS__, __FILE__, __LINE__)

int main(void) {
    @autoreleasepool {

    // --- showFirst=ON: first subgroup emitted only at the group's first track ---
    {
        g_context = "showFirst-on";
        SubgroupDetector d(true);
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        NSMutableArray<NSString *> *headers = [NSMutableArray array];

        d.enterNewGroup();
        CHECK(d.shouldAddSubgroup("Disc 1", true, starts, headers, 0), "first at group start emits");
        CHECK(!d.shouldAddSubgroup("Disc 1", false, starts, headers, 1), "same value skipped");
        CHECK(d.shouldAddSubgroup("Disc 2", false, starts, headers, 2), "disc change emits");
        checkEmitted(starts, headers, @[@0, @2], @[@"Disc 1", @"Disc 2"], "two headers total");

        // New group: state resets, first subgroup NOT on first track -> suppressed
        d.enterNewGroup();
        CHECK(!d.shouldAddSubgroup("Disc 1", false, starts, headers, 5),
              "first subgroup mid-group suppressed");
        CHECK(d.shouldAddSubgroup("Disc 2", false, starts, headers, 6),
              "but a change after it still emits");
    }

    // --- showFirst=OFF: first subgroup never emitted, changes still are ---
    {
        g_context = "showFirst-off";
        SubgroupDetector d(false);
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        NSMutableArray<NSString *> *headers = [NSMutableArray array];

        d.enterNewGroup();
        CHECK(!d.shouldAddSubgroup("Disc 1", true, starts, headers, 0),
              "first at group start suppressed with showFirst=OFF");
        CHECK(d.shouldAddSubgroup("Disc 2", false, starts, headers, 3), "disc change emits");
        checkEmitted(starts, headers, @[@3], @[@"Disc 2"], "only the change emitted");
    }

    // --- Empty values: skipped AND do not update tracking state ---
    {
        g_context = "empty-values";
        SubgroupDetector d(true);
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        NSMutableArray<NSString *> *headers = [NSMutableArray array];

        d.enterNewGroup();
        CHECK(!d.shouldAddSubgroup("", true, starts, headers, 0), "empty skipped");
        CHECK(d.currentSubgroup.empty(), "empty does not update state");
        // First non-empty appears on track 1 (not group start) -> suppressed,
        // matching the original semantics for albums whose disc tag starts late.
        CHECK(!d.shouldAddSubgroup("Disc 1", false, starts, headers, 1),
              "first non-empty mid-group suppressed");
        CHECK(!d.shouldAddSubgroup("", false, starts, headers, 2), "empty between discs skipped");
        CHECK(d.currentSubgroup == "Disc 1", "state survives empty value");
        CHECK(!d.shouldAddSubgroup("Disc 1", false, starts, headers, 3),
              "same disc after gap not re-emitted");
    }

    // --- Invalid UTF-8: emitted header is "", never nil (documented crash fix) ---
    {
        g_context = "invalid-utf8";
        SubgroupDetector d(true);
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        NSMutableArray<NSString *> *headers = [NSMutableArray array];

        d.enterNewGroup();
        CHECK(d.shouldAddSubgroup("\xC3\x28", true, starts, headers, 0),
              "invalid UTF-8 still emits at group start");
        checkEmitted(starts, headers, @[@0], @[@""], "guarded conversion yields empty string");
        CHECK(d.currentSubgroup == "\xC3\x28",
              "raw bytes still tracked for change detection");
    }

    TEST_MAIN_END();

    }
}
