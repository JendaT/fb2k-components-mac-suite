//
//  PlaylistLayoutModelTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for PlaylistLayoutModel (the pure sparse-group geometry model).
//
//  Strategy: an independent NAIVE REFERENCE builds the row structure explicitly
//  (walk groups -> emit header/subgroup/track/padding rows) and every model
//  query is checked against it. The reference is a different formulation from
//  the model's O(log n) arithmetic, so agreement across randomized fixtures is
//  strong evidence of correctness. Roundtrip invariants are asserted on top.
//
//  Compiled standalone (Foundation only, no SDK, no Xcode target) and run as a
//  gating phase of Scripts/build.sh. See Scripts/run_tests.sh.
//
//  The Rows style's metrics (p6-design D171, Y6): a header shorter than the row
//  (28 against 48 at display size 1, 25/40 and 32/56 at the others), with no
//  padding and no subgroups as the styled derive gives, light (header style 0)
//  and none (3). Every row's offset is the sum of the rows above it, offsets
//  only grow, and rowAtPoint takes each row's top, middle and last half point
//  back to that row. Tests only: PlaylistLayoutModel is unchanged.
//

#import <Foundation/Foundation.h>
#import "../src/Core/PlaylistLayoutModel.h"
#import "TestHarness.h"

#include <cmath>
#include <vector>
#include <string>

// Deterministic PRNG (seeded) so failures are reproducible.
static uint64_t g_rngState = 0;
static void seedRng(uint64_t seed) { g_rngState = seed ? seed : 1; }
static uint64_t nextRand(void) {
    g_rngState ^= g_rngState << 13;
    g_rngState ^= g_rngState >> 7;
    g_rngState ^= g_rngState << 17;
    return g_rngState;
}
static NSInteger randRange(NSInteger lo, NSInteger hi) {  // inclusive
    return lo + (NSInteger)(nextRand() % (uint64_t)(hi - lo + 1));
}

// ---------------------------------------------------------------------------
// Fixture + naive reference
// ---------------------------------------------------------------------------

typedef NS_ENUM(NSInteger, RefRowKind) {
    RefRowHeader,
    RefRowSubgroup,
    RefRowTrack,
    RefRowPadding,
};

struct RefRow {
    RefRowKind kind;
    NSInteger groupIndex;      // owning group (-1 in flat mode)
    NSInteger playlistIndex;   // for Track rows, else -1
    NSInteger subgroupIndex;   // for Subgroup rows, else -1
};

struct Fixture {
    NSInteger itemCount;
    std::vector<NSInteger> groupStarts;     // strictly increasing, first == 0 when non-empty
    std::vector<NSInteger> subgroupStarts;  // strictly increasing playlist indices
    std::vector<NSInteger> paddingRows;     // per group (may be shorter than groups)
    NSInteger style;                        // headerDisplayStyle 0..3
    CGFloat rowHeight;
    CGFloat headerHeight;
};

// Independent formulation: enumerate rows by walking the structure.
static std::vector<RefRow> buildReferenceRows(const Fixture &f) {
    std::vector<RefRow> rows;
    if (f.groupStarts.empty()) {
        for (NSInteger i = 0; i < f.itemCount; i++) {
            rows.push_back({RefRowTrack, -1, i, -1});
        }
        return rows;
    }
    size_t sgCursor = 0;
    for (size_t g = 0; g < f.groupStarts.size(); g++) {
        NSInteger start = f.groupStarts[g];
        NSInteger end = (g + 1 < f.groupStarts.size()) ? f.groupStarts[g + 1] : f.itemCount;
        if (f.style != 3) {
            rows.push_back({RefRowHeader, (NSInteger)g, -1, -1});
        }
        for (NSInteger i = start; i < end; i++) {
            if (sgCursor < f.subgroupStarts.size() && f.subgroupStarts[sgCursor] == i) {
                rows.push_back({RefRowSubgroup, (NSInteger)g, -1, (NSInteger)sgCursor});
                sgCursor++;
            }
            rows.push_back({RefRowTrack, (NSInteger)g, i, -1});
        }
        NSInteger pad = (g < f.paddingRows.size()) ? f.paddingRows[g] : 0;
        for (NSInteger p = 0; p < pad; p++) {
            rows.push_back({RefRowPadding, (NSInteger)g, -1, -1});
        }
    }
    return rows;
}

static NSArray<NSNumber *> *toNumbers(const std::vector<NSInteger> &v) {
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:v.size()];
    for (NSInteger x : v) [a addObject:@(x)];
    return a;
}

// Build a model exactly the way SimPlaylistController feeds the view:
// set inputs, then rebuildPaddingCache, then rebuildSubgroupRowCache.
static PlaylistLayoutModel *buildModel(const Fixture &f) {
    PlaylistLayoutModel *m = [[PlaylistLayoutModel alloc] init];
    m.itemCount = f.itemCount;
    m.headerDisplayStyle = f.style;
    m.rowHeight = f.rowHeight;
    m.headerHeight = f.headerHeight;
    m.groupStarts = toNumbers(f.groupStarts);
    m.subgroupStarts = toNumbers(f.subgroupStarts);

    NSMutableArray<NSString *> *sgHeaders = [NSMutableArray array];
    for (size_t i = 0; i < f.subgroupStarts.size(); i++) {
        [sgHeaders addObject:[NSString stringWithFormat:@"SG%zu", i]];
    }
    m.subgroupHeaders = sgHeaders;

    // subgroupCountPerGroup as the controller computes it: subgroups whose
    // start falls inside each group's playlist range.
    NSMutableArray<NSNumber *> *perGroup = [NSMutableArray array];
    for (size_t g = 0; g < f.groupStarts.size(); g++) {
        NSInteger start = f.groupStarts[g];
        NSInteger end = (g + 1 < f.groupStarts.size()) ? f.groupStarts[g + 1] : f.itemCount;
        NSInteger n = 0;
        for (NSInteger s : f.subgroupStarts) {
            if (s >= start && s < end) n++;
        }
        [perGroup addObject:@(n)];
    }
    m.subgroupCountPerGroup = perGroup;

    m.groupPaddingRows = toNumbers(f.paddingRows);
    [m rebuildPaddingCache];
    [m rebuildSubgroupRowCache];  // documented order: AFTER padding cache
    return m;
}

// The view's search radius.
static const NSInteger kDropRadius = 32;

// Full scan: the closest position to y, the first of equals, where position N is
// valid if row N or row N-1 is a track. An empty list is position 0.
static NSInteger referenceDropPosition(const std::vector<RefRow> &ref,
                                       const std::vector<CGFloat> &refY, CGFloat y) {
    NSInteger best = 0;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (size_t pos = 0; pos <= ref.size(); pos++) {
        bool beforeTrack = pos < ref.size() && ref[pos].kind == RefRowTrack;
        bool afterTrack = pos > 0 && ref[pos - 1].kind == RefRowTrack;
        if (!beforeTrack && !afterTrack) continue;
        CGFloat distance = fabs(y - refY[pos]);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = (NSInteger)pos;
        }
    }
    return best;
}

// ---------------------------------------------------------------------------
// Per-fixture verification
// ---------------------------------------------------------------------------

static void verifyFixture(const Fixture &f, const char *name) {
    g_context = std::string(name) + " style=" + std::to_string(f.style);
    @autoreleasepool {

    PlaylistLayoutModel *m = buildModel(f);
    std::vector<RefRow> ref = buildReferenceRows(f);
    NSInteger refCount = (NSInteger)ref.size();

    CHECK_EQ([m rowCount], refCount, "rowCount");

    // Reference pixel offsets (subgroup rows draw at rowHeight; only group
    // header rows are taller — mirrors heightForRow semantics).
    std::vector<CGFloat> refY(ref.size() + 1, 0);
    for (size_t r = 0; r < ref.size(); r++) {
        CGFloat h = (ref[r].kind == RefRowHeader) ? f.headerHeight : f.rowHeight;
        refY[r + 1] = refY[r] + h;
    }
    CHECK_FLOAT_EQ([m totalContentHeightCached], refY[ref.size()], "totalContentHeightCached");

    // Per-row checks
    for (NSInteger r = 0; r < refCount; r++) {
        const RefRow &row = ref[(size_t)r];

        CHECK_EQ([m isRowGroupHeader:r], (row.kind == RefRowHeader), "isRowGroupHeader");
        CHECK_EQ([m isRowSubgroupHeader:r], (row.kind == RefRowSubgroup), "isRowSubgroupHeader");
        CHECK_EQ([m playlistIndexForRow:r],
                 (row.kind == RefRowTrack) ? row.playlistIndex : -1,
                 "playlistIndexForRow");

        // (A historical off-by-one misclassified the first padding row of each
        // group in style 3; fixed in PlaylistLayoutModel, so the reference
        // expectation now holds unconditionally.)
        CHECK_EQ([m isRowPaddingRow:r], (row.kind == RefRowPadding), "isRowPaddingRow");

        if (row.kind == RefRowTrack) {
            CHECK_EQ([m rowForPlaylistIndex:row.playlistIndex], r, "rowForPlaylistIndex");
        }
        if (row.kind == RefRowSubgroup) {
            NSString *hdr = [m subgroupHeaderForRow:r];
            NSString *want = [NSString stringWithFormat:@"SG%ld", (long)row.subgroupIndex];
            g_checks++;
            if (![hdr isEqualToString:want]) {
                FAIL_AT(__FILE__, __LINE__, "subgroupHeaderForRow(%ld): got %s, expected %s",
                        (long)r, hdr.UTF8String ?: "nil", want.UTF8String);
            }
        }

        // Pixel geometry
        CGFloat wantH = (row.kind == RefRowHeader) ? f.headerHeight : f.rowHeight;
        CHECK_FLOAT_EQ([m heightForRow:r], wantH, "heightForRow");
        CHECK_FLOAT_EQ([m yOffsetForRow:r], refY[(size_t)r], "yOffsetForRow");

        // Hit-testing roundtrip: the midpoint of every row maps back to it
        CHECK_EQ([m rowAtPoint:NSMakePoint(0, refY[(size_t)r] + wantH / 2)], r, "rowAtPoint(mid)");
    }

    // Roundtrip over playlist indices
    for (NSInteger p = 0; p < f.itemCount; p++) {
        NSInteger r = [m rowForPlaylistIndex:p];
        g_checks++;
        if (r < 0 || r >= refCount) {
            FAIL_AT(__FILE__, __LINE__, "rowForPlaylistIndex(%ld) out of range: %ld", (long)p, (long)r);
        } else {
            CHECK_EQ([m playlistIndexForRow:r], p, "roundtrip p->r->p");
        }
    }

    // Group-level queries
    for (size_t g = 0; g < f.groupStarts.size(); g++) {
        // rowForGroupHeader: first row of the group in the walk
        NSInteger firstRowOfGroup = -1;
        CGFloat groupPixelHeight = 0;
        for (size_t r = 0; r < ref.size(); r++) {
            if (ref[r].groupIndex == (NSInteger)g) {
                if (firstRowOfGroup < 0) firstRowOfGroup = (NSInteger)r;
                groupPixelHeight += (ref[r].kind == RefRowHeader) ? f.headerHeight : f.rowHeight;
            }
        }
        CHECK_EQ([m rowForGroupHeader:(NSInteger)g], firstRowOfGroup, "rowForGroupHeader");
        CHECK_FLOAT_EQ([m pixelHeightForGroup:(NSInteger)g], groupPixelHeight, "pixelHeightForGroup");

        NSInteger start = f.groupStarts[g];
        NSInteger end = (g + 1 < f.groupStarts.size()) ? f.groupStarts[g + 1] : f.itemCount;
        NSRange range = [m playlistIndexRangeForGroup:(NSInteger)g];
        CHECK_EQ((NSInteger)range.location, start, "playlistIndexRangeForGroup.location");
        CHECK_EQ((NSInteger)range.length, end - start, "playlistIndexRangeForGroup.length");

        // Rows of this group map into this group
        for (size_t r = 0; r < ref.size(); r++) {
            if (ref[r].groupIndex == (NSInteger)g) {
                CHECK_EQ([m groupIndexForRow:(NSInteger)r], (NSInteger)g, "groupIndexForRow");
            }
        }
    }

    // Subgroup binary searches vs linear count
    for (NSInteger p = 0; p <= f.itemCount; p++) {
        NSInteger naive = 0;
        BOOL hasAt = NO;
        for (NSInteger s : f.subgroupStarts) {
            if (s < p) naive++;
            if (s == p) hasAt = YES;
        }
        CHECK_EQ([m subgroupCountBeforePlaylistIndex:p], naive, "subgroupCountBeforePlaylistIndex");
        CHECK_EQ([m hasSubgroupAtPlaylistIndex:p], hasAt, "hasSubgroupAtPlaylistIndex");
    }

    // Drop mapping: every row inserts before the walk's next track.
    NSInteger nextTrack = -1;
    for (NSInteger r = refCount - 1; r >= 0; r--) {
        if (ref[(size_t)r].kind == RefRowTrack) nextTrack = ref[(size_t)r].playlistIndex;
        CHECK_EQ([m insertionPlaylistIndexForDropRow:r], nextTrack, "insertionPlaylistIndexForDropRow");
    }
    CHECK_EQ([m insertionPlaylistIndexForDropRow:-1], -1, "insertionPlaylistIndexForDropRow(-1)");
    CHECK_EQ([m insertionPlaylistIndexForDropRow:refCount], -1, "insertionPlaylistIndexForDropRow(count)");

    // Drop position: full scan of the walk's positions. On these short header runs
    // the model's radius must not change the answer.
    std::vector<CGFloat> sampleYs = {-5, refY[ref.size()], refY[ref.size()] + 5};
    for (size_t r = 0; r < ref.size(); r++) {
        CGFloat h = refY[r + 1] - refY[r];
        sampleYs.push_back(refY[r]);
        sampleYs.push_back(refY[r] + h / 2);
        sampleYs.push_back(refY[r] + h - 0.5);
    }
    for (CGFloat y : sampleYs) {
        CHECK_EQ([m dropPositionNearY:y radius:kDropRadius], referenceDropPosition(ref, refY, y),
                 "dropPositionNearY");
    }

    // Out-of-range behavior
    CHECK_EQ([m playlistIndexForRow:-1], -1, "playlistIndexForRow(-1)");
    CHECK_EQ([m playlistIndexForRow:refCount], -1, "playlistIndexForRow(count)");
    CHECK_EQ([m rowForPlaylistIndex:-1], -1, "rowForPlaylistIndex(-1)");
    CHECK_EQ([m rowForPlaylistIndex:f.itemCount], -1, "rowForPlaylistIndex(itemCount)");
    CHECK_EQ([m rowAtPoint:NSMakePoint(0, -5)], -1, "rowAtPoint(negative)");
    CHECK_EQ([m rowAtPoint:NSMakePoint(0, refY[ref.size()] + 1)], -1, "rowAtPoint(beyond)");

    }  // autoreleasepool
}

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

// Rows' rows: the offsets run through every row's height in order, and each row's
// top, middle and last half point hit that row, both ways round.
static void verifyRowsRoundTrip(const Fixture &f, const char *name) {
    verifyFixture(f, name);
    g_context = std::string(name) + " rows round trip, style=" + std::to_string(f.style);
    @autoreleasepool {
    PlaylistLayoutModel *m = buildModel(f);
    const NSInteger rows = [m rowCount];
    CGFloat y = 0;
    bool offsets = true;
    bool grows = true;
    bool hits = true;
    for (NSInteger r = 0; r < rows; r++) {
        const CGFloat top = [m yOffsetForRow:r];
        const CGFloat height = [m heightForRow:r];
        if (top != y) offsets = false;
        if (!(height > 0)) grows = false;
        if ([m rowAtPoint:NSMakePoint(0, top)] != r || [m rowAtPoint:NSMakePoint(0, top + height / 2)] != r ||
            [m rowAtPoint:NSMakePoint(0, top + height - 0.5)] != r) {
            hits = false;
        }
        y = top + height;
    }
    CHECK(offsets, "each row's offset is the sum of the rows above it");
    CHECK(grows, "every row has a height, so the offsets only grow");
    CHECK(hits, "rowAtPoint takes a row's top, middle and last half point back to it");
    CHECK_FLOAT_EQ([m totalContentHeightCached], y, "the content height is the last row's end");
    // Each track's row and its offset come back through rowAtPoint, as an anchor's restore reads them.
    bool anchors = true;
    for (NSInteger p = 0; p < f.itemCount; p++) {
        const NSInteger r = [m rowForPlaylistIndex:p];
        if ([m playlistIndexForRow:[m rowAtPoint:NSMakePoint(0, [m yOffsetForRow:r])]] != p) anchors = false;
    }
    CHECK(anchors, "each track's offset hits its own row");
    }
}

static Fixture randomFixture(NSInteger style) {
    Fixture f;
    f.style = style;
    f.rowHeight = 22;
    f.headerHeight = (style == 0) ? 28 : 22 + randRange(0, 12);
    NSInteger groups = randRange(1, 8);
    f.itemCount = 0;
    for (NSInteger g = 0; g < groups; g++) {
        f.groupStarts.push_back(f.itemCount);
        f.itemCount += randRange(1, 8);
        // One padding entry per group — the invariant every controller path
        // maintains (arrays built with one addObject per group). A shorter
        // array is unreachable in production, and cumulativePaddingBeforeGroup's
        // clamp intentionally under-counts there (latent quirk, documented in
        // the testability review).
        f.paddingRows.push_back(randRange(0, 3));
    }
    // Subgroups: probabilistic, including at exact group starts (edge case)
    for (NSInteger i = 0; i < f.itemCount; i++) {
        if ((nextRand() % 5) == 0) {
            f.subgroupStarts.push_back(i);
        }
    }
    return f;
}

int main(void) {
    @autoreleasepool {

    // --- Hand-built edge cases ---
    for (NSInteger style = 0; style <= 3; style++) {
        // Empty playlist
        verifyFixture({0, {}, {}, {}, style, 22, 28}, "empty");
        // Flat mode (items, no groups)
        verifyFixture({7, {}, {}, {}, style, 22, 28}, "flat");
        // Single group, single track
        verifyFixture({1, {0}, {}, {}, style, 22, 28}, "1g1t");
        // Single group with padding
        verifyFixture({2, {0}, {}, {3}, style, 22, 28}, "1g2t-pad3");
        // Subgroup at exact group start (the tricky case)
        verifyFixture({4, {0}, {0}, {1}, style, 22, 28}, "sg-at-group-start");
        // Subgroup mid-group + multiple subgroups
        verifyFixture({8, {0, 4}, {2, 4, 6}, {1, 2}, style, 22, 28}, "sg-mid+boundary");
        // Many small groups, no padding, header taller than row
        verifyFixture({6, {0, 1, 2, 3, 4, 5}, {}, {0, 0, 0, 0, 0, 0}, style, 22, 34}, "6x1");
        // Compact header (headerHeight == rowHeight)
        verifyFixture({5, {0, 2}, {1}, {1, 0}, style, 22, 22}, "compact-header");
    }

    // --- Rows' metrics: a header shorter than the row, no padding, no subgroups ---
    {
        const CGFloat metrics[][2] = {{48, 28}, {40, 25}, {56, 32}};  // display size 1, 0, 2: track, header
        for (const auto &metric : metrics) {
            for (NSInteger style : {(NSInteger)0, (NSInteger)3}) {  // light, none
                verifyRowsRoundTrip({30, {0, 3, 7, 12, 20, 29}, {}, {0, 0, 0, 0, 0, 0}, style, metric[0], metric[1]},
                                    "rows");
                verifyRowsRoundTrip({7, {}, {}, {}, style, metric[0], metric[1]}, "rows-flat");
                verifyRowsRoundTrip({1, {0}, {}, {0}, style, metric[0], metric[1]}, "rows-1g1t");
            }
        }
        seedRng(0x0F05D0E5);
        for (int i = 0; i < 100; i++) {
            Fixture f;
            f.style = (nextRand() % 2) ? 0 : 3;
            f.rowHeight = 48;
            f.headerHeight = 28;
            f.itemCount = 0;
            const NSInteger groups = randRange(1, 30);
            for (NSInteger g = 0; g < groups; g++) {
                f.groupStarts.push_back(f.itemCount);
                f.itemCount += randRange(1, 12);
                f.paddingRows.push_back(0);
            }
            char name[32];
            snprintf(name, sizeof(name), "rows-rand#%d", i);
            verifyRowsRoundTrip(f, name);
        }
    }

    // --- Drop position by hand, where the radius and the geometry matter ---
    {
        g_context = "drop-by-hand";
        // Rows: H T T P H T. Heights 28 and 22: tops 0 28 50 72 94 122, end 144.
        PlaylistLayoutModel *m = buildModel({3, {0, 2}, {}, {1, 0}, 0, 22, 28});
        CHECK_EQ([m dropPositionNearY:-100 radius:kDropRadius], 1, "above the list: before the first track");
        CHECK_EQ([m dropPositionNearY:30 radius:kDropRadius], 1, "at the first track's top");
        CHECK_EQ([m dropPositionNearY:60 radius:kDropRadius], 2, "nearest top of the second track");
        // Position 3 (top 72) follows a track. Position 4 (the next header, top 94)
        // follows padding, so it is not valid and position 5 (top 122) is next.
        CHECK_EQ([m dropPositionNearY:95 radius:kDropRadius], 3, "padding closer to the album end");
        CHECK_EQ([m dropPositionNearY:100 radius:kDropRadius], 5, "header closer to the next track");
        CHECK_EQ([m dropPositionNearY:200 radius:kDropRadius], 6, "below the list: the end");

        // Pinned from the view: with no valid position inside the radius the search
        // falls back to the end of the list. Rows: H T, 100 padding, H T.
        PlaylistLayoutModel *longRun = buildModel({2, {0, 1}, {}, {100, 0}, 0, 22, 28});
        CGFloat midPadding = [longRun yOffsetForRow:52];
        CHECK_EQ([longRun rowCount], 104, "long-run fixture");
        CHECK_EQ([longRun dropPositionNearY:midPadding radius:kDropRadius], 104, "nothing valid in radius: the end");
        CHECK_EQ([longRun dropPositionNearY:midPadding radius:100], 2, "a wider radius finds the album end");

        PlaylistLayoutModel *emptyModel = buildModel({0, {}, {}, {}, 0, 22, 28});
        CHECK_EQ([emptyModel dropPositionNearY:50 radius:kDropRadius], 0, "no rows: position 0");
    }

    // --- Randomized sweep (deterministic seed) ---
    seedRng(0x5EED5EED);
    for (int i = 0; i < 250; i++) {
        Fixture f = randomFixture((NSInteger)(nextRand() % 4));
        char name[32];
        snprintf(name, sizeof(name), "rand#%d", i);
        verifyFixture(f, name);
    }

    TEST_MAIN_END();

    }
}
