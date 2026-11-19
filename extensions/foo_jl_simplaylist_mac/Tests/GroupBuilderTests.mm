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

// Test track data: parallel header/subgroup/group key arrays.
struct FakeTracks {
    std::vector<std::string> headers;
    std::vector<std::string> subgroups;  // may be empty when unused
    std::vector<std::string> groupKeys;  // may be empty when unused (no group pattern)
    // One buffer every callback writes into and returns, as a source that reuses its buffer does: a
    // pointer kept past the next call then reads another track's text.
    mutable std::string shared;
    bool reuseBuffer = false;

    simplaylist::GroupBuildCallbacks callbacks() const {
        simplaylist::GroupBuildCallbacks cb;
        cb.formatHeader = [this](size_t i) { return handOut(headers[i]); };
        if (!subgroups.empty()) {
            cb.formatSubgroup = [this](size_t i) { return handOut(subgroups[i]); };
        }
        if (!groupKeys.empty()) {
            cb.formatGroupKey = [this](size_t i) { return handOut(groupKeys[i]); };
        }
        return cb;
    }

private:
    const char *handOut(const std::string &text) const {
        if (!reuseBuffer) return text.c_str();
        shared = text;
        return shared.c_str();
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

    // --- The group key (P9-5, after PR #26 by Scannou's "group-key" case) ---
    // Boundaries on the key, each group's header from its first track.
    for (bool reuse : {false, true}) {
        g_context = reuse ? "group-key, one buffer" : "group-key";
        FakeTracks t;
        t.reuseBuffer = reuse;
        // A multi-artist album: the headers differ per track, the key keeps them together.
        t.headers = {"Artist1 - Album1", "Artist2 - Album1", "Artist3 - Album2", "Artist3 - Album2"};
        t.groupKeys = {"Album1", "Album1", "Album2", "Album2"};
        BuildResult r;
        std::string cur;
        SubgroupDetector det(true);
        simplaylist::buildGroups(0, t.headers.size(), false, true, cur, det, t.callbacks(), r.groupStarts,
                                 r.groupHeaders, r.subgroupStarts, r.subgroupHeaders);
        checkArray(r.groupStarts, @[@0, @2], "groups break on key changes only");
        checkArray(r.groupHeaders, (@[@"Artist1 - Album1", @"Artist3 - Album2"]), "header text from each group's first track");
        CHECK(cur == "Album2", "carried state holds the key, not the header");

        // A continuation seeded with the key: the same key at the seam is no boundary.
        BuildResult r2;
        simplaylist::buildGroups(2, t.headers.size(), false, false, cur, det, t.callbacks(), r2.groupStarts,
                                 r2.groupHeaders, r2.subgroupStarts, r2.subgroupHeaders);
        checkArray(r2.groupStarts, @[], "no boundary at the seam with a matching key");

        // Subgroups go by the key's groups too.
        FakeTracks d;
        d.reuseBuffer = reuse;
        d.headers = {"X - A", "Y - A", "Y - A", "Z - B"};
        d.groupKeys = {"A", "A", "A", "B"};
        d.subgroups = {"Disc 1", "Disc 1", "Disc 2", "Disc 1"};
        BuildResult r3;
        std::string cur3;
        SubgroupDetector det3(true);
        simplaylist::buildGroups(0, 4, true, true, cur3, det3, d.callbacks(), r3.groupStarts, r3.groupHeaders,
                                 r3.subgroupStarts, r3.subgroupHeaders);
        checkArray(r3.groupStarts, @[@0, @3], "two groups");
        checkArray(r3.groupHeaders, (@[@"X - A", @"Z - B"]), "named by their first tracks");
        checkArray(r3.subgroupStarts, (@[@0, @2, @3]), "a header change inside a group is no subgroup reset");
    }

    // A key equal to the header gives what no key gives, over random lists, subgroups and splits.
    {
        g_context = "group-key equal to the header";
        uint32_t seed = 12345;
        auto next = [&seed](uint32_t bound) {
            seed = seed * 1664525u + 1013904223u;
            return (seed >> 8) % bound;
        };
        for (int round = 0; round < 200; round++) {
            FakeTracks plain;
            const size_t count = 1 + next(40);
            for (size_t i = 0; i < count; i++) {
                plain.headers.push_back(next(3) == 0 ? "" : "H" + std::to_string(next(4)));
                plain.subgroups.push_back("S" + std::to_string(next(3)));
            }
            const bool subgroups = next(2) == 0;
            if (!subgroups) plain.subgroups.clear();
            FakeTracks keyed = plain;
            keyed.groupKeys = plain.headers;
            keyed.reuseBuffer = next(2) == 0;

            BuildResult want;
            std::string wantCur;
            SubgroupDetector wantDet(round % 3 != 0);
            simplaylist::buildGroups(0, count, subgroups, true, wantCur, wantDet, plain.callbacks(), want.groupStarts,
                                     want.groupHeaders, want.subgroupStarts, want.subgroupHeaders);

            BuildResult got;
            std::string gotCur;
            SubgroupDetector gotDet(round % 3 != 0);
            const size_t split = next((uint32_t)count + 1);
            simplaylist::buildGroups(0, split, subgroups, true, gotCur, gotDet, keyed.callbacks(), got.groupStarts,
                                     got.groupHeaders, got.subgroupStarts, got.subgroupHeaders);
            simplaylist::buildGroups(split, count, subgroups, split == 0, gotCur, gotDet, keyed.callbacks(),
                                     got.groupStarts, got.groupHeaders, got.subgroupStarts, got.subgroupHeaders);
            checkArray(got.groupStarts, want.groupStarts, "starts");
            checkArray(got.groupHeaders, want.groupHeaders, "headers");
            checkArray(got.subgroupStarts, want.subgroupStarts, "subgroup starts");
            checkArray(got.subgroupHeaders, want.subgroupHeaders, "subgroup headers");
            CHECK(gotCur == wantCur, "the carried key");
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
