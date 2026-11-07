//
//  GroupBuilderTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for GroupBuilder (the shared group/subgroup detection loop).
//  Fake formatters over string arrays stand in for title-format evaluation.
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/GroupBuilder.h"
#import "TestHarness.h"

#include <string>
#include <vector>

// Test track data: parallel header/subgroup arrays.
struct FakeTracks {
    std::vector<std::string> headers;
    std::vector<std::string> subgroups;  // may be empty when unused

    simplaylist::GroupBuildCallbacks callbacks() const {
        simplaylist::GroupBuildCallbacks cb;
        cb.formatHeader = [this](size_t i) { return headers[i].c_str(); };
        if (!subgroups.empty()) {
            cb.formatSubgroup = [this](size_t i) { return subgroups[i].c_str(); };
        }
        return cb;
    }
};

struct BuildResult {
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
};

int main(void) {
    @autoreleasepool {

    // --- Basic grouping ---
    {
        g_context = "basic";
        FakeTracks t;
        t.headers = {"A", "A", "B", "B", "B", "C"};
        BuildResult r;
        std::string cur;
        SubgroupDetector det(true);
        simplaylist::buildGroups(0, t.headers.size(), false, true, cur, det, t.callbacks(), r.groupStarts,
                                 r.groupHeaders, r.subgroupStarts, r.subgroupHeaders);
        checkArray(r.groupStarts, @[@0, @2, @5], "group starts at header changes");
        checkArray(r.groupHeaders, @[@"A", @"B", @"C"], "group header text");
        CHECK(cur == "C", "currentHeader carries the last group");
    }

    // --- forceFirstNewGroup: empty headers still form one group from scratch ---
    {
        g_context = "force-first";
        FakeTracks t;
        t.headers = {"", "", ""};
        BuildResult r;
        std::string cur;
        SubgroupDetector det(true);
        simplaylist::buildGroups(0, 3, false, true, cur, det, t.callbacks(),
                                 r.groupStarts, r.groupHeaders,
                                 r.subgroupStarts, r.subgroupHeaders);
        checkArray(r.groupStarts, @[@0], "single group forced at index 0");
    }
    {
        g_context = "continuation-no-force";
        FakeTracks t;
        t.headers = {"", "", ""};
        BuildResult r;
        std::string cur;  // carried state equals the headers -> no boundary at the seam
        SubgroupDetector det(true);
        simplaylist::buildGroups(1, 3, false, false, cur, det, t.callbacks(),
                                 r.groupStarts, r.groupHeaders,
                                 r.subgroupStarts, r.subgroupHeaders);
        checkArray(r.groupStarts, @[], "no forced group in continuation");
    }

    // --- Chunked build == full build (a Scan's ranges) ---
    {
        g_context = "chunked-equals-full";
        FakeTracks t;
        t.headers = {"A", "A", "B", "B", "C", "C", "C", "D"};
        t.subgroups = {"1", "1", "1", "2", "", "1", "2", "1"};

        BuildResult full;
        {
            std::string cur;
            SubgroupDetector det(true);
            simplaylist::buildGroups(0, t.headers.size(), true, true, cur, det, t.callbacks(),
                                     full.groupStarts, full.groupHeaders,
                                     full.subgroupStarts, full.subgroupHeaders);
        }
        for (size_t split = 1; split < t.headers.size(); split++) {
            BuildResult chunked;
            std::string cur;
            SubgroupDetector det(true);
            simplaylist::buildGroups(0, split, true, true, cur, det, t.callbacks(),
                                     chunked.groupStarts, chunked.groupHeaders,
                                     chunked.subgroupStarts, chunked.subgroupHeaders);
            // Continuation with carried currentHeader + detector state, no force
            simplaylist::buildGroups(split, t.headers.size(), true, false, cur, det, t.callbacks(),
                                     chunked.groupStarts, chunked.groupHeaders,
                                     chunked.subgroupStarts, chunked.subgroupHeaders);
            char what[64];
            snprintf(what, sizeof(what), "split at %zu: groups match", split);
            checkArray(chunked.groupStarts, full.groupStarts, what);
            checkArray(chunked.groupHeaders, full.groupHeaders, what);
            checkArray(chunked.subgroupStarts, full.subgroupStarts, what);
            checkArray(chunked.subgroupHeaders, full.subgroupHeaders, what);
        }
    }

    // --- Subgroup wiring: isNewGroup reaches the detector ---
    {
        g_context = "subgroup-wiring";
        FakeTracks t;
        t.headers = {"A", "A", "B", "B"};
        t.subgroups = {"Disc 1", "Disc 2", "Disc 1", "Disc 1"};
        BuildResult r;
        std::string cur;
        SubgroupDetector det(true);  // showFirst ON
        simplaylist::buildGroups(0, 4, true, true, cur, det, t.callbacks(),
                                 r.groupStarts, r.groupHeaders,
                                 r.subgroupStarts, r.subgroupHeaders);
        // Group A: Disc 1 at group start (emitted), Disc 2 change (emitted).
        // Group B: Disc 1 at group start (emitted), same (skipped).
        checkArray(r.subgroupStarts, @[@0, @1, @2], "subgroup emission points");
        checkArray(r.subgroupHeaders, @[@"Disc 1", @"Disc 2", @"Disc 1"], "subgroup texts");
    }

    // --- Invalid UTF-8 from tags: guarded conversion yields "", never nil ---
    // Regression for the documented crash fix in GroupBuilder.h:
    // stringWithUTF8String: returns nil on invalid UTF-8; addObject:nil throws.
    {
        g_context = "invalid-utf8";
        FakeTracks t;
        t.headers = {"\xC3\x28", "\xC3\x28", "B"};
        t.subgroups = {"\xC3\x28", "", ""};
        BuildResult r;
        std::string cur;
        SubgroupDetector det(true);
        simplaylist::buildGroups(0, 3, true, true, cur, det, t.callbacks(),
                                 r.groupStarts, r.groupHeaders,
                                 r.subgroupStarts, r.subgroupHeaders);
        checkArray(r.groupStarts, @[@0, @2], "grouping compares raw bytes");
        checkArray(r.groupHeaders, @[@"", @"B"], "invalid UTF-8 header becomes empty string");
        checkArray(r.subgroupHeaders, @[@""], "invalid UTF-8 subgroup becomes empty string");
    }

    // --- Empty range is a no-op ---
    {
        g_context = "empty-range";
        FakeTracks t;
        BuildResult r;
        std::string cur;
        SubgroupDetector det(true);
        simplaylist::buildGroups(0, 0, false, true, cur, det, t.callbacks(),
                                 r.groupStarts, r.groupHeaders,
                                 r.subgroupStarts, r.subgroupHeaders);
        checkArray(r.groupStarts, @[], "no groups");
    }

    TEST_MAIN_END();

    }
}
