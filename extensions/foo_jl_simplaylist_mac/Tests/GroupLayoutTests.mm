//
//  GroupLayoutTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for GroupLayout: deriving what the view shows from what detection produced.
//  Detection here is the real loop (GroupBuilder.h) over fake tracks, and the derived
//  arrays go into the real PlaylistLayoutModel. The oracle at the top is what the controller
//  did before derive existed, moved verbatim. At the end, Rows' and Grid's derive (D170).
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_DEPS: src/Core/PlaylistLayoutModel.mm

#import <Foundation/Foundation.h>
#include "simplaylist/DisplayStyle.h"
#import "../src/Core/GroupBuilder.h"
#import "../src/Core/GroupLayout.h"
#include "simplaylist/GroupPadding.h"
#include "../src/Core/CoreNames.h"
#import "../src/Core/PlaylistLayoutModel.h"
#import "TestHarness.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

uint64_t g_rngState = 1;
uint64_t nextRand() {
    g_rngState ^= g_rngState << 13;
    g_rngState ^= g_rngState >> 7;
    g_rngState ^= g_rngState << 17;
    return g_rngState;
}
long randRange(long lo, long hi) {  // inclusive
    return lo + (long)(nextRand() % (uint64_t)(hi - lo + 1));
}

// ---------------------------------------------------------------------------
// The oracle: SimPlaylistController's -updateSubgroupCountPerGroup,
// -filterSingleSubgroupsIfNeeded and the padding loop of -applyGroupData:, as they were
// before derive, with the view's arrays turned into this struct's.
// ---------------------------------------------------------------------------

struct OracleView {
    NSArray<NSNumber *> *groupStarts;
    NSArray<NSNumber *> *subgroupStarts;
    NSArray<NSString *> *subgroupHeaders;
    NSArray<NSNumber *> *subgroupCountPerGroup;
    NSArray<NSNumber *> *groupPaddingRows;
};

void oracleUpdateCounts(OracleView &v) {
    NSArray<NSNumber *> *groupStarts = v.groupStarts;
    NSArray<NSNumber *> *subgroupStarts = v.subgroupStarts;
    std::vector<NSInteger> rawCounts(groupStarts.count, 0);
    NSUInteger groupIndex = 0;
    for (NSNumber *subgroupStart in subgroupStarts) {
        NSInteger sgIndex = [subgroupStart integerValue];
        while (groupIndex + 1 < groupStarts.count && [groupStarts[groupIndex + 1] integerValue] <= sgIndex) {
            groupIndex++;
        }
        if (groupIndex < rawCounts.size()) {
            rawCounts[groupIndex]++;
        }
    }
    NSMutableArray<NSNumber *> *counts = [NSMutableArray arrayWithCapacity:rawCounts.size()];
    for (NSInteger c : rawCounts) {
        [counts addObject:@(c)];
    }
    v.subgroupCountPerGroup = counts;
}

void oracleFilter(OracleView &v, bool hideSingleSubgroup) {
    if (!hideSingleSubgroup) return;
    NSArray<NSNumber *> *groupStarts = v.groupStarts;
    NSArray<NSNumber *> *subgroupStarts = v.subgroupStarts;
    NSArray<NSString *> *subgroupHeaders = v.subgroupHeaders;
    NSArray<NSNumber *> *subgroupCountPerGroup = v.subgroupCountPerGroup;
    if (subgroupStarts.count == 0 || groupStarts.count == 0) return;
    if (subgroupHeaders.count != subgroupStarts.count) return;
    NSMutableArray<NSNumber *> *filteredStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *filteredHeaders = [NSMutableArray array];
    NSUInteger groupIndex = 0;
    for (NSUInteger i = 0; i < subgroupStarts.count; i++) {
        NSInteger sgIndex = [subgroupStarts[i] integerValue];
        while (groupIndex + 1 < groupStarts.count && [groupStarts[groupIndex + 1] integerValue] <= sgIndex) {
            groupIndex++;
        }
        if (groupIndex < subgroupCountPerGroup.count) {
            NSInteger count = [subgroupCountPerGroup[groupIndex] integerValue];
            if (count > 1) {
                [filteredStarts addObject:subgroupStarts[i]];
                [filteredHeaders addObject:subgroupHeaders[i]];
            }
        }
    }
    if (filteredStarts.count != subgroupStarts.count) {
        v.subgroupStarts = filteredStarts;
        v.subgroupHeaders = filteredHeaders;
        oracleUpdateCounts(v);
    }
}

OracleView oracleApply(const GroupLayout &raw, const DisplayPolicy &p) {
    OracleView v;
    v.groupStarts = raw.groupStarts;
    v.subgroupStarts = raw.subgroupStarts;
    v.subgroupHeaders = raw.subgroupHeaders;
    oracleUpdateCounts(v);
    oracleFilter(v, p.hideSingleSubgroup);

    NSArray<NSNumber *> *groupStarts = raw.groupStarts;
    const NSInteger lastGroupEnd = (NSInteger)raw.detectedEnd;
    NSMutableArray<NSNumber *> *paddingRows = [NSMutableArray arrayWithCapacity:groupStarts.count];
    for (NSUInteger g = 0; g < groupStarts.count; g++) {
        NSInteger groupStart = [groupStarts[g] integerValue];
        NSInteger groupEnd = (g + 1 < groupStarts.count) ? [groupStarts[g + 1] integerValue] : lastGroupEnd;
        NSInteger trackCount = groupEnd - groupStart;
        NSInteger subgroupsInGroup = (g < v.subgroupCountPerGroup.count) ? [v.subgroupCountPerGroup[g] integerValue] : 0;
        [paddingRows addObject:@(paddingRowsForGroup(trackCount, subgroupsInGroup, p.albumArtSize, p.rowHeight,
                                                     p.headerStyle, p.inlineSpacingRows))];
    }
    v.groupPaddingRows = paddingRows;
    return v;
}

// ---------------------------------------------------------------------------
// Detection over fake tracks, the way the controller's paths drive the shared loop
// ---------------------------------------------------------------------------

struct FakeTrack {
    std::string header;
    std::string subgroup;
};
using FakeTracks = std::vector<FakeTrack>;

struct Scan {
    std::string currentHeader;
    SubgroupDetector detector;
    explicit Scan(bool showFirst) : detector(showFirst) {}
};

GroupLayout scanRange(const FakeTracks &tracks, size_t begin, size_t end, bool first, Scan &scan) {
    GroupBuildCallbacks cb;
    cb.formatHeader = [&](size_t i) { return tracks[i].header.c_str(); };
    cb.formatSubgroup = [&](size_t i) { return tracks[i].subgroup.c_str(); };
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    NSMutableArray<NSNumber *> *subStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subHeaders = [NSMutableArray array];
    buildGroups(begin, end, true, first, scan.currentHeader, scan.detector, cb, starts, headers, subStarts, subHeaders);
    GroupLayout layout;
    layout.itemCount = tracks.size();
    layout.detectedEnd = end;
    layout.groupStarts = starts;
    layout.groupHeaders = headers;
    layout.subgroupStarts = subStarts;
    layout.subgroupHeaders = subHeaders;
    return layout;
}

GroupLayout detectAll(const FakeTracks &tracks, bool showFirst) {
    Scan scan(showFirst);
    return scanRange(tracks, 0, tracks.size(), true, scan);
}

// The groups of the first k tracks: the shape of a window at the top of a list.
GroupLayout detectPrefixOf(const FakeTracks &tracks, size_t k, bool showFirst) {
    Scan head(showFirst);
    return scanRange(tracks, 0, k, true, head);
}

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

// A: two discs. B: one disc. C: no disc tag. D: two discs, one track each.
FakeTracks goldenTracks() {
    return {
        {"A", "Disc 1"}, {"A", "Disc 1"}, {"A", "Disc 2"}, {"A", "Disc 2"},
        {"B", "Disc 1"}, {"B", "Disc 1"},
        {"C", ""},       {"C", ""},
        {"D", "Disc 1"}, {"D", "Disc 2"},
    };
}

FakeTracks randomTracks(long count) {
    FakeTracks tracks;
    int album = 0;
    while ((long)tracks.size() < count) {
        album++;
        // Same header twice in a row, now and then: one group, whatever its tracks say.
        if (randRange(0, 9) == 0) album--;
        const std::string header = "Album " + std::to_string(album);
        const long discs = randRange(0, 3);
        const long albumTracks = randRange(1, 12);
        for (long t = 0; t < albumTracks && (long)tracks.size() < count; t++) {
            std::string disc;
            if (discs > 0) disc = "Disc " + std::to_string(1 + t * discs / albumTracks);
            // A missing tag in the middle of a disc doesn't start anything.
            if (randRange(0, 19) == 0) disc = "";
            tracks.push_back({header, disc});
        }
    }
    return tracks;
}

#define CHECK_DISPLAY_EQ(a, b, what)                                                     \
    do {                                                                                 \
        CHECK_EQ((a).itemCount, (b).itemCount, what " itemCount");                       \
        checkArray((a).groupStarts, (b).groupStarts, what " groupStarts");               \
        checkArray((a).groupHeaders, (b).groupHeaders, what " groupHeaders");            \
        checkArray((a).groupPaddingRows, (b).groupPaddingRows, what " padding");         \
        checkArray((a).subgroupStarts, (b).subgroupStarts, what " subgroupStarts");      \
        checkArray((a).subgroupHeaders, (b).subgroupHeaders, what " subgroupHeaders");   \
        checkArray((a).subgroupCountPerGroup, (b).subgroupCountPerGroup, what " counts"); \
    } while (0)

// Into the real model, the way the view's arrays go, and check a row for every track.
void checkAgainstModel(const DisplayLayout &d, const DisplayPolicy &p) {
    PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
    model.rowHeight = p.rowHeight;
    model.headerHeight = p.rowHeight + 6;
    model.headerDisplayStyle = p.headerStyle;
    model.itemCount = (NSInteger)d.itemCount;
    model.groupStarts = d.groupStarts;
    model.subgroupStarts = d.subgroupStarts;
    model.subgroupHeaders = d.subgroupHeaders;
    model.subgroupCountPerGroup = d.subgroupCountPerGroup;
    model.groupPaddingRows = d.groupPaddingRows;
    [model rebuildPaddingCache];
    [model rebuildSubgroupRowCache];

    NSInteger padding = 0;
    for (NSNumber *rows in d.groupPaddingRows) padding += rows.integerValue;
    const NSInteger headers = (p.headerStyle == 3) ? 0 : (NSInteger)d.groupStarts.count;
    CHECK_EQ([model rowCount], (NSInteger)d.itemCount + headers + (NSInteger)d.subgroupStarts.count + padding, "row count");

    NSInteger lastRow = -1;
    for (NSInteger i = 0; i < (NSInteger)d.itemCount; i++) {
        const NSInteger row = [model rowForPlaylistIndex:i];
        if (row <= lastRow || [model playlistIndexForRow:row] != i) {
            CHECK_EQ([model playlistIndexForRow:row], i, "row mapping");
            CHECK(row > lastRow, "rows ascend");
        }
        lastRow = row;
    }
    g_checks++;
}

struct GoldenRow {
    bool showFirst;
    bool hideSingle;
    long style;
    NSArray<NSNumber *> *subgroupStarts;
    NSArray<NSString *> *subgroupHeaders;
    NSArray<NSNumber *> *counts;
    NSArray<NSNumber *> *padding;
};

}  // namespace

// What the header shows for a total: SimPlaylistView's formatGroupDuration, as whole seconds.
static int shownSeconds(double seconds) {
    return (int)(seconds + 0.5);
}

int main() {
    @autoreleasepool {
        {
            // P9-D10: with no group pattern the key is byte for byte what every layout file was written under.
            g_context = "the spec key, golden";
            GroupSpec spec;
            spec.headerPattern = "[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]";
            spec.subgroupPattern = "[Disc %discnumber%]";
            spec.showFirstSubgroup = true;
            const std::string off = spec.key();
            const char golden[] = "[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]\0[Disc %discnumber%]\0" "1";
            CHECK(off == std::string(golden, sizeof(golden) - 1), "the literal bytes, option off");
            CHECK_EQ(std::count(off.begin(), off.end(), '\0'), 2, "two NULs");
            CHECK(!spec.hasGroupPattern(), "no group pattern");
            spec.showFirstSubgroup = false;
            CHECK(spec.key() == std::string("[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]\0[Disc %discnumber%]\0" "0",
                                            sizeof(golden) - 1),
                  "the flag's byte");
            spec.showFirstSubgroup = true;

            g_context = "the spec key, with a group pattern";
            spec.groupPattern = "['['%date%']' ][%album%]";
            CHECK(spec.hasGroupPattern(), "a group pattern");
            const std::string on = spec.key();
            CHECK(on != off, "differs with it on");
            CHECK(on == off + std::string("\0g\0", 3) + "['['%date%']' ][%album%]", "the old key, then NUL g NUL and the pattern");
            CHECK_EQ(std::count(on.begin(), on.end(), '\0'), 4, "four NULs");

            // A header that ends in what the suffix holds still has two NULs, so it can't be the same key.
            GroupSpec tricky;
            tricky.headerPattern = "H";
            tricky.subgroupPattern = "";
            GroupSpec withG = tricky;
            withG.groupPattern = "g";
            GroupSpec headerHasG = tricky;
            headerHasG.headerPattern = std::string("H") + "g";
            CHECK(withG.key() != headerHasG.key(), "distinct from a header that contains g");
            GroupSpec subgroupHasG = tricky;
            subgroupHasG.subgroupPattern = "g";
            CHECK(withG.key() != subgroupHasG.key(), "and from a subgroup pattern that does");
            GroupSpec other = withG;
            other.groupPattern = "h";
            CHECK(withG.key() != other.key(), "another group pattern, another key");
            other.groupPattern.clear();
            CHECK(other.key() == tricky.key(), "an empty group pattern is none");
        }

        {
            g_context = "keptGroupDuration";
            CHECK_FLOAT_EQ(keptGroupDuration(2412.39), 2412.3, "cut, not rounded");
            CHECK_FLOAT_EQ(keptGroupDuration(2412.3), 2412.3, "a tenth stays");
            CHECK_FLOAT_EQ(keptGroupDuration(0), 0, "nothing stays nothing, so no time shows");
            CHECK_FLOAT_EQ(keptGroupDuration(-3), 0, "nor from a bad length");
            CHECK_FLOAT_EQ(keptGroupDuration(0.04), 0.1, "something stays something, so a time still shows");
            CHECK_FLOAT_EQ(keptGroupDuration(NAN), 0, "not a number");
            CHECK_FLOAT_EQ(keptGroupDuration(INFINITY), 0, "not finite");

            // Around every half second, where the header's rounding turns over.
            for (int whole = 0; whole < 5000; whole++) {
                for (double delta : {-0.2, -0.1, -0.05, -0.001, 0.0, 0.001, 0.05, 0.1, 0.2}) {
                    const double total = whole + 0.5 + delta;
                    if (total <= 0) continue;
                    CHECK_EQ(shownSeconds(keptGroupDuration(total)), shownSeconds(total), "the same time in the header");
                }
            }
            uint64_t seed = 12345;
            for (int i = 0; i < 20000; i++) {
                seed ^= seed << 13;
                seed ^= seed >> 7;
                seed ^= seed << 17;
                const double total = (double)(seed % 100000000) / 7919.0;
                CHECK_EQ(shownSeconds(keptGroupDuration(total)), shownSeconds(total), "the same time in the header");
            }
        }

        {
            g_context = "isFull";
            GroupLayout layout = makeGroupLayout(10, 10, @[@0], @[@"a"], @[], @[]);
            CHECK(layout.isFull(), "the whole list");
            layout.detectedEnd = 5;
            CHECK(!layout.isFull(), "a window at the top");
            layout.detectedEnd = 10;
            layout.detectedBegin = 5;
            CHECK(!layout.isFull(), "a window that reaches the end");
            CHECK(!flatLayout(10).isFull(), "no groups");
            CHECK(!flatLayout(0).isFull(), "nothing");
        }

        {
            g_context = "equalRaw is about the groups";
            GroupLayout a = makeGroupLayout(10, 10, @[@0], @[@"a"], @[], @[]);
            GroupLayout b = a;
            b.groupDurations = @[@12];
            b.fingerprint = 5;
            b.specKey = "x";
            CHECK(equalRaw(a, b), "durations and the fingerprint don't move a row");
        }

        const FakeTracks golden = goldenTracks();

        // Worked by hand from SubgroupDetector's rules and paddingRowsForGroup at art 64,
        // row 22, Close above tracks and One row for the others. Above the tracks: 4 content rows at least. Inline: art covers
        // 3 rows, plus the spacing. Under the art: 4 cover rows, a caption and the spacing.
        //
        // With showFirst off, D's second disc is its only emitted subgroup, so hideSingle
        // takes that too. It's what the controller did, and it stays.
        NSArray<NSNumber *> *allStarts = @[@0, @2, @4, @8, @9];
        NSArray<NSString *> *allHeaders = @[@"Disc 1", @"Disc 2", @"Disc 1", @"Disc 1", @"Disc 2"];
        const std::vector<GoldenRow> goldenRows = {
            {true, false, 0, allStarts, allHeaders, @[@2, @1, @0, @2], @[@0, @1, @2, @0]},
            {true, true, 0, @[@0, @2, @8, @9], @[@"Disc 1", @"Disc 2", @"Disc 1", @"Disc 2"], @[@2, @0, @0, @2], @[@0, @2, @2, @0]},
            {false, false, 0, @[@2, @9], @[@"Disc 2", @"Disc 2"], @[@1, @0, @0, @1], @[@0, @2, @2, @1]},
            {false, true, 0, @[], @[], @[@0, @0, @0, @0], @[@0, @2, @2, @2]},
            {true, false, 2, allStarts, allHeaders, @[@2, @1, @0, @2], @[@1, @1, @1, @1]},
            {true, true, 2, @[@0, @2, @8, @9], @[@"Disc 1", @"Disc 2", @"Disc 1", @"Disc 2"], @[@2, @0, @0, @2], @[@1, @1, @1, @1]},
            {true, false, 3, allStarts, allHeaders, @[@2, @1, @0, @2], @[@1, @3, @4, @2]},
        };
        for (const GoldenRow &row : goldenRows) {
            g_context = "golden showFirst=" + std::to_string(row.showFirst) + " hideSingle=" +
                        std::to_string(row.hideSingle) + " style=" + std::to_string(row.style);
            DisplayPolicy p;
            p.hideSingleSubgroup = row.hideSingle;
            p.albumArtSize = 64;
            p.rowHeight = 22;
            p.headerStyle = row.style;
            p.inlineSpacingRows = row.style == 0 ? 0 : 1;
            const GroupLayout raw = detectAll(golden, row.showFirst);
            const DisplayLayout d = deriveDisplayLayout(raw, p);
            CHECK_EQ(d.itemCount, 10, "item count");
            checkArray(d.groupStarts, @[@0, @4, @6, @8], "group starts");
            checkArray(d.groupHeaders, @[@"A", @"B", @"C", @"D"], "group headers");
            checkArray(d.subgroupStarts, row.subgroupStarts, "subgroup starts");
            checkArray(d.subgroupHeaders, row.subgroupHeaders, "subgroup headers");
            checkArray(d.subgroupCountPerGroup, row.counts, "counts");
            checkArray(d.groupPaddingRows, row.padding, "padding");
            checkAgainstModel(d, p);
        }

        // Raw doesn't depend on the policy, and derive leaves it as it found it.
        g_context = "raw is raw";
        {
            GroupLayout raw = detectAll(golden, true);
            NSArray *before = raw.subgroupStarts;
            DisplayPolicy p;
            p.hideSingleSubgroup = true;
            p.rowHeight = 22;
            const DisplayLayout d = deriveDisplayLayout(raw, p);
            CHECK(raw.subgroupStarts == before, "same array");
            CHECK_EQ(raw.subgroupStarts.count, 5, "single subgroups kept");
            CHECK_EQ(d.subgroupStarts.count, 4, "the display lost one");

            p.hideSingleSubgroup = false;
            const DisplayLayout shared = deriveDisplayLayout(raw, p);
            CHECK(shared.groupStarts == raw.groupStarts, "group starts shared, no boxing");
            CHECK(shared.groupHeaders == raw.groupHeaders, "group headers shared");
            CHECK(shared.subgroupStarts == raw.subgroupStarts, "subgroup starts shared");
            CHECK(shared.subgroupHeaders == raw.subgroupHeaders, "subgroup headers shared");

            // hideSingle with nothing to hide
            GroupLayout twoDiscs = detectAll({{"A", "Disc 1"}, {"A", "Disc 2"}}, true);
            p.hideSingleSubgroup = true;
            const DisplayLayout unfiltered = deriveDisplayLayout(twoDiscs, p);
            CHECK(unfiltered.subgroupStarts == twoDiscs.subgroupStarts, "nothing filtered, nothing copied");
        }

        // Starts and headers out of step: leave both alone rather than drop them unevenly.
        g_context = "desynced subgroups";
        {
            GroupLayout raw;
            raw.itemCount = 4;
            raw.detectedEnd = 4;
            raw.groupStarts = @[@0];
            raw.groupHeaders = @[@"A"];
            raw.subgroupStarts = @[@1];
            raw.subgroupHeaders = @[];
            DisplayPolicy p;
            p.hideSingleSubgroup = true;
            p.rowHeight = 22;
            const DisplayLayout d = deriveDisplayLayout(raw, p);
            checkArray(d.subgroupStarts, @[@1], "kept");
            checkArray(d.subgroupCountPerGroup, @[@1], "counted");
        }

        g_context = "empty and flat";
        {
            const GroupLayout empty;
            DisplayPolicy p;
            p.rowHeight = 22;
            const DisplayLayout d = deriveDisplayLayout(empty, p);
            CHECK_EQ(d.itemCount, 0, "no items");
            checkArray(d.groupStarts, @[], "no groups");
            checkArray(d.groupPaddingRows, @[], "no padding");
            checkArray(d.subgroupCountPerGroup, @[], "no counts");

            GroupLayout flat;
            flat.itemCount = 50;
            flat.detectedEnd = 50;
            const DisplayLayout flatDisplay = deriveDisplayLayout(flat, p);
            CHECK_EQ(flatDisplay.itemCount, 50, "item count without groups");
            checkArray(flatDisplay.groupStarts, @[], "still no groups");
            checkAgainstModel(flatDisplay, p);
        }

        // A window: the last group's padding counts detected tracks, not the rows past the seam,
        // and the rest of the list still maps to rows.
        g_context = "last group end";
        {
            FakeTracks tracks = golden;
            for (int i = 0; i < 5; i++) tracks.push_back({"D", "Disc 2"});  // D grows past the seam
            Scan scan(true);
            const GroupLayout prefix = scanRange(tracks, 0, 9, true, scan);
            CHECK_EQ(prefix.itemCount, 15, "whole list");
            CHECK_EQ(prefix.detectedEnd, 9, "detected part");
            DisplayPolicy p;
            p.albumArtSize = 64;
            p.rowHeight = 22;
            const DisplayLayout d = deriveDisplayLayout(prefix, p);
            // D so far: one track, one subgroup. 4 content rows, so 2 of padding.
            const NSUInteger lastDetected = NSMaxRange(d.detectedGroups) - 1;
            CHECK_EQ(d.groupPaddingRows[lastDetected].integerValue, paddingRowsForGroup(1, 1, 64, 22, 0, 0), "by the formula");
            CHECK_EQ(d.groupPaddingRows[lastDetected].integerValue, 2, "by hand");
            const DisplayLayout whole = deriveDisplayLayout(detectAll(tracks, true), p);
            CHECK_EQ([whole.groupPaddingRows.lastObject integerValue], 0, "enough tracks once detected");
            checkAgainstModel(d, p);
        }

        // Parity with what the controller did: what's derived from a full scan is what the oracle says, and so
        // are a window's own groups, however far one at the top got. Nothing's merged since S18: a correction
        // puts a full scan up in its place, so the first of these is what shows after one (M3).
        g_rngState = 0x5EED5EED;
        for (int round = 0; round < 60; round++) {
            const long count = randRange(1, 48);
            const FakeTracks tracks = randomTracks(count);
            for (int showFirst = 0; showFirst <= 1; showFirst++) {
                const GroupLayout full = detectAll(tracks, showFirst);
                for (int hideSingle = 0; hideSingle <= 1; hideSingle++) {
                    for (long style = 0; style <= 3; style++) {
                        DisplayPolicy p;
                        p.hideSingleSubgroup = hideSingle;
                        p.albumArtSize = (double)randRange(0, 200);
                        p.rowHeight = (double)randRange(0, 2) * 3.5 + 19;
                        p.headerStyle = style;
                        p.inlineSpacingRows = randRange(0, 2);
                        g_context = "round=" + std::to_string(round) + " n=" + std::to_string(count) +
                                    " showFirst=" + std::to_string(showFirst) + " hideSingle=" +
                                    std::to_string(hideSingle) + " style=" + std::to_string(style);

                        const DisplayLayout d = deriveDisplayLayout(full, p);
                        const OracleView oracle = oracleApply(full, p);
                        checkArray(d.subgroupStarts, oracle.subgroupStarts, "oracle subgroup starts");
                        checkArray(d.subgroupHeaders, oracle.subgroupHeaders, "oracle subgroup headers");
                        checkArray(d.subgroupCountPerGroup, oracle.subgroupCountPerGroup, "oracle counts");
                        checkArray(d.groupPaddingRows, oracle.groupPaddingRows, "oracle padding");
                        checkAgainstModel(d, p);

                        for (size_t k = 1; k < tracks.size(); k++) {
                            // Its own groups come out as the oracle says, ahead of the estimated ones.
                            const GroupLayout prefix = detectPrefixOf(tracks, k, showFirst);
                            const DisplayLayout prefixDisplay = deriveDisplayLayout(prefix, p);
                            const OracleView prefixOracle = oracleApply(prefix, p);
                            const NSRange real = prefixDisplay.detectedGroups;
                            checkArray([prefixDisplay.groupPaddingRows subarrayWithRange:real], prefixOracle.groupPaddingRows, "prefix padding");
                            checkArray([prefixDisplay.subgroupCountPerGroup subarrayWithRange:real], prefixOracle.subgroupCountPerGroup, "prefix counts");
                        }
                    }
                }
            }
        }

        g_context = "equalRaw";
        {
            const GroupLayout base = detectAll(golden, true);
            CHECK(equalRaw(base, detectAll(golden, true)), "same detection");

            GroupLayout other = base;
            other.itemCount++;
            CHECK(!equalRaw(base, other), "item count");
            other = base;
            other.detectedBegin++;
            CHECK(!equalRaw(base, other), "detected begin");
            other = base;
            other.detectedEnd--;
            CHECK(!equalRaw(base, other), "detected end");
            other = base;
            other.groupStarts = @[@0, @4, @6, @9];
            CHECK(!equalRaw(base, other), "group starts");
            other = base;
            other.groupHeaders = @[@"A", @"B", @"C", @"E"];
            CHECK(!equalRaw(base, other), "group headers");
            other = base;
            other.subgroupStarts = @[@0, @2, @4, @8];
            CHECK(!equalRaw(base, other), "subgroup starts");
            other = base;
            other.subgroupHeaders = @[@"Disc 1", @"Disc 2", @"Disc 1", @"Disc 1", @"Disc 3"];
            CHECK(!equalRaw(base, other), "subgroup headers");
            CHECK(!equalRaw(detectAll(golden, true), detectAll(golden, false)), "showFirst shapes raw");
        }

        g_context = "makeGroupLayout";
        {
            NSMutableArray<NSNumber *> *starts = [@[@0, @4] mutableCopy];
            NSMutableArray<NSString *> *headers = [@[@"A", @"B"] mutableCopy];
            const GroupLayout layout = makeGroupLayout(9, 6, starts, headers, nil, nil);
            CHECK_EQ(layout.itemCount, 9, "item count");
            CHECK_EQ(layout.detectedEnd, 6, "detected end");
            CHECK(layout.subgroupStarts != nil && layout.subgroupStarts.count == 0, "nil subgroup starts come out empty");
            CHECK(layout.subgroupHeaders != nil && layout.subgroupHeaders.count == 0, "nil subgroup headers come out empty");
            [starts addObject:@6];
            [headers addObject:@"C"];
            CHECK_EQ(layout.groupStarts.count, 2, "starts don't follow the array they came from");
            CHECK_EQ(layout.groupHeaders.count, 2, "headers don't follow the array they came from");
        }

        g_context = "flatLayout";
        {
            const GroupLayout flat = flatLayout(7);
            CHECK_EQ(flat.itemCount, 7, "item count");
            DisplayPolicy p;
            p.hideSingleSubgroup = true;
            p.albumArtSize = 80;
            p.rowHeight = 22;
            const DisplayLayout display = deriveDisplayLayout(flat, p);
            CHECK_EQ(display.itemCount, 7, "the view gets the item count");
            CHECK_EQ(display.groupStarts.count, 0, "no groups");
            CHECK_EQ(display.groupPaddingRows.count, 0, "no padding");
            PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
            model.itemCount = (NSInteger)display.itemCount;
            model.rowHeight = 22;
            model.headerHeight = 22;
            model.groupStarts = display.groupStarts;
            model.groupPaddingRows = display.groupPaddingRows;
            model.subgroupStarts = display.subgroupStarts;
            model.subgroupHeaders = display.subgroupHeaders;
            model.subgroupCountPerGroup = display.subgroupCountPerGroup;
            [model rebuildPaddingCache];
            [model rebuildSubgroupRowCache];
            CHECK_EQ([model rowCount], 7, "every row a track");
            CHECK_EQ([model playlistIndexForRow:3], 3, "row 3 is track 3");
        }

        // Rows and Grid (D170): every group as detected, no padding and no subgroup rows, whatever the rest of the
        // policy says. The model takes the view's header style, Rows' light (0) or none (3), Grid's 3, and Rows' row.
        const long kStyled[] = {kDisplayStyleRows, kDisplayStyleGrid};
        g_context = "styled: a full layout";
        {
            for (int showFirst = 0; showFirst <= 1; showFirst++) {
                const GroupLayout raw = detectAll(golden, showFirst);
                CHECK(raw.subgroupStarts.count > 0, "subgroups to drop");
                for (long style : kStyled) {
                    for (int hideSingle = 0; hideSingle <= 1; hideSingle++) {
                        for (long headerStyle = 0; headerStyle <= 3; headerStyle++) {
                            DisplayPolicy p;
                            p.hideSingleSubgroup = hideSingle;
                            p.albumArtSize = 154;
                            p.rowHeight = 22;
                            p.headerStyle = headerStyle;
                            p.inlineSpacingRows = 2;
                            p.displayStyle = style;
                            const DisplayLayout d = deriveDisplayLayout(raw, p);
                            CHECK_EQ(d.itemCount, 10, "item count");
                            CHECK(d.groupStarts == raw.groupStarts, "the raw's own starts");
                            CHECK(d.groupHeaders == raw.groupHeaders, "the raw's own headers");
                            checkArray(d.groupPaddingRows, @[@0, @0, @0, @0], "no padding, one per group");
                            checkArray(d.subgroupCountPerGroup, @[@0, @0, @0, @0], "no subgroups counted");
                            checkArray(d.subgroupStarts, @[], "no subgroup starts");
                            checkArray(d.subgroupHeaders, @[], "no subgroup headers");
                            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 4)), "every group detected");
                            for (long modelStyle : {0L, 3L}) {
                                DisplayPolicy view = p;
                                view.rowHeight = rowsTrackHeight(1);
                                view.headerStyle = modelStyle;
                                checkAgainstModel(d, view);
                            }
                        }
                    }
                }
            }
            CHECK(golden.size() == 10, "the golden tracks");
        }

        g_context = "styled: random lists";
        g_rngState = 0x57A1ED;
        for (int round = 0; round < 40; round++) {
            const FakeTracks tracks = randomTracks(randRange(1, 48));
            const GroupLayout full = detectAll(tracks, true);
            for (long style : kStyled) {
                DisplayPolicy p;
                p.albumArtSize = (double)randRange(0, 200);
                p.rowHeight = 22;
                p.headerStyle = randRange(0, 3);
                p.displayStyle = style;
                const DisplayLayout d = deriveDisplayLayout(full, p);
                CHECK_EQ(d.groupPaddingRows.count, full.groupStarts.count, "padding of group count");
                CHECK_EQ(d.subgroupCountPerGroup.count, full.groupStarts.count, "counts of group count");
                bool zeros = true;
                for (NSUInteger g = 0; g < d.groupPaddingRows.count; g++) {
                    zeros = zeros && d.groupPaddingRows[g].integerValue == 0 && d.subgroupCountPerGroup[g].integerValue == 0;
                }
                CHECK(zeros, "all of them 0");
                CHECK(d.subgroupStarts.count == 0 && d.subgroupHeaders.count == 0, "no subgroups");
                DisplayPolicy view = p;
                view.headerStyle = 0;
                checkAgainstModel(d, view);
            }
        }

        // The same estimated groups as List's, every K, the real ones where List has them, and no padding for any.
        g_context = "styled: a window";
        {
            GroupLayout window;
            window.itemCount = 100;
            window.detectedBegin = 40;
            window.detectedEnd = 60;
            window.groupStarts = @[@40, @45, @52];
            window.groupHeaders = @[@"X", @"Y", @"Z"];
            window.subgroupStarts = @[@45, @48];
            window.subgroupHeaders = @[@"Disc 1", @"Disc 2"];
            DisplayPolicy list;
            list.albumArtSize = 300;  // past 8 tracks' rows, so List pads every group
            list.rowHeight = 22;
            const DisplayLayout listed = deriveDisplayLayout(window, list, 8);
            for (long style : kStyled) {
                DisplayPolicy p = list;
                p.displayStyle = style;
                const DisplayLayout d = deriveDisplayLayout(window, p, 8);
                checkArray(d.groupStarts, @[@0, @8, @16, @24, @32, @40, @45, @52, @60, @68, @76, @84, @92], "every 8, around the real ones");
                checkArray(d.groupStarts, listed.groupStarts, "as List's");
                checkArray(d.groupHeaders, @[@"", @"", @"", @"", @"", @"X", @"Y", @"Z", @"", @"", @"", @"", @""], "blank estimated headers");
                CHECK(NSEqualRanges(d.detectedGroups, listed.detectedGroups), "the detected range as List has it");
                CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(5, 3)), "five estimated before");
                checkArray(d.groupPaddingRows, @[@0, @0, @0, @0, @0, @0, @0, @0, @0, @0, @0, @0, @0], "no padding, estimated or not");
                checkArray(d.subgroupCountPerGroup, d.groupPaddingRows, "no subgroups counted");
                checkArray(d.subgroupStarts, @[], "no subgroup rows");
                DisplayPolicy view = p;
                view.headerStyle = 3;
                checkAgainstModel(d, view);
            }
            bool listPads = false;
            for (NSNumber *rows in listed.groupPaddingRows) listPads = listPads || rows.integerValue > 0;
            CHECK(listPads, "where List's estimated groups have padding");

            // A window at the top, from real detection.
            const FakeTracks tracks = randomTracks(40);
            const GroupLayout prefix = detectPrefixOf(tracks, 12, true);
            DisplayPolicy p = list;
            p.displayStyle = kDisplayStyleRows;
            const DisplayLayout d = deriveDisplayLayout(prefix, p, 4);
            const DisplayLayout l = deriveDisplayLayout(prefix, list, 4);
            checkArray(d.groupStarts, l.groupStarts, "a top window's starts as List's");
            CHECK(NSEqualRanges(d.detectedGroups, l.detectedGroups), "and its detected range");
            CHECK(d.groupStarts.count > prefix.groupStarts.count, "with estimated groups after it");
            for (NSNumber *rows in d.groupPaddingRows) CHECK_EQ(rows.integerValue, 0, "no padding");
            CHECK_EQ(d.groupPaddingRows.count, d.groupStarts.count, "one per group");
        }

        g_context = "styled: flat stays flat";
        for (long style : kStyled) {
            DisplayPolicy p;
            p.rowHeight = 48;
            p.albumArtSize = 154;
            p.displayStyle = style;
            const GroupLayout flat = flatLayout(50);
            const DisplayLayout d = deriveDisplayLayout(flat, p, 8);
            CHECK_EQ(d.itemCount, 50, "item count");
            checkArray(d.groupStarts, @[], "no groups");
            checkArray(d.groupPaddingRows, @[], "no padding");
            checkArray(d.subgroupCountPerGroup, @[], "no counts");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 0)), "nothing detected");
            checkAgainstModel(d, p);
            const DisplayLayout empty = deriveDisplayLayout(GroupLayout(), p);
            CHECK_EQ(empty.itemCount, 0, "and an empty list");
        }

        // List's own derive, the default, with the field said out loud.
        g_context = "styled: List's output unchanged";
        {
            const GroupLayout raw = detectAll(golden, true);
            DisplayPolicy p;
            p.hideSingleSubgroup = true;
            p.albumArtSize = 64;
            p.rowHeight = 22;
            p.inlineSpacingRows = 1;
            const DisplayLayout implicit = deriveDisplayLayout(raw, p);
            p.displayStyle = kDisplayStyleList;
            const DisplayLayout explicitList = deriveDisplayLayout(raw, p);
            CHECK_DISPLAY_EQ(explicitList, implicit, "List");
            checkArray(explicitList.groupPaddingRows, @[@1, @3, @3, @1], "the golden table plus one spacing row");
        }
    }
    TEST_MAIN_END();
}
