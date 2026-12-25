//
//  LayoutModelTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for LayoutModel (the pure sparse-group geometry model).
//
//  Strategy: an independent NAIVE REFERENCE builds the row structure explicitly
//  (walk groups -> emit header/subgroup/track/padding rows) and every model
//  query is checked against it. The reference is a different formulation from
//  the model's O(log n) arithmetic, so agreement across randomized fixtures is
//  strong evidence of correctness. Roundtrip invariants are asserted on top.
//
//  The Rows style's metrics (p6-design D171, Y6): a header shorter than the row
//  (28 against 48 at display size 1, 25/40 and 32/56 at the others), with no
//  padding and no subgroups as the styled derive gives, light (header style 0)
//  and none (3). Every row's offset is the sum of the rows above it, offsets
//  only grow, and rowAtPoint takes each row's top, middle and last half point
//  back to that row. Tests only: LayoutModel is unchanged.
//



#include "simplaylist/LayoutModel.h"
#include "TestHarness.h"

#include <cfloat>
#include <cmath>
#include <string>
#include <vector>

using namespace jl::simplaylist;

// Deterministic PRNG (seeded) so failures are reproducible.
static uint64_t g_rngState = 0;
static void seedRng(uint64_t seed) { g_rngState = seed ? seed : 1; }
static uint64_t nextRand(void) {
    g_rngState ^= g_rngState << 13;
    g_rngState ^= g_rngState >> 7;
    g_rngState ^= g_rngState << 17;
    return g_rngState;
}
static int64_t randRange(int64_t lo, int64_t hi) {  // inclusive
    return lo + (int64_t)(nextRand() % (uint64_t)(hi - lo + 1));
}

// ---------------------------------------------------------------------------
// Fixture + naive reference
// ---------------------------------------------------------------------------

enum RefRowKind {
    RefRowHeader,
    RefRowSubgroup,
    RefRowTrack,
    RefRowPadding,
};

struct RefRow {
    RefRowKind kind;
    int64_t groupIndex;      // owning group (-1 in flat mode)
    int64_t playlistIndex;   // for Track rows, else -1
    int64_t subgroupIndex;   // for Subgroup rows, else -1
};

struct Fixture {
    int64_t itemCount;
    std::vector<int64_t> groupStarts;     // strictly increasing, first == 0 when non-empty
    std::vector<int64_t> subgroupStarts;  // strictly increasing playlist indices
    std::vector<int64_t> paddingRows;     // per group (may be shorter than groups)
    int64_t style;                        // headerDisplayStyle 0..3
    double rowHeight;
    double headerHeight;
};

// Independent formulation: enumerate rows by walking the structure.
static std::vector<RefRow> buildReferenceRows(const Fixture &f) {
    std::vector<RefRow> rows;
    if (f.groupStarts.empty()) {
        for (int64_t i = 0; i < f.itemCount; i++) {
            rows.push_back({RefRowTrack, -1, i, -1});
        }
        return rows;
    }
    size_t sgCursor = 0;
    for (size_t g = 0; g < f.groupStarts.size(); g++) {
        int64_t start = f.groupStarts[g];
        int64_t end = (g + 1 < f.groupStarts.size()) ? f.groupStarts[g + 1] : f.itemCount;
        if (f.style != 3) {
            rows.push_back({RefRowHeader, (int64_t)g, -1, -1});
        }
        for (int64_t i = start; i < end; i++) {
            if (sgCursor < f.subgroupStarts.size() && f.subgroupStarts[sgCursor] == i) {
                rows.push_back({RefRowSubgroup, (int64_t)g, -1, (int64_t)sgCursor});
                sgCursor++;
            }
            rows.push_back({RefRowTrack, (int64_t)g, i, -1});
        }
        int64_t pad = (g < f.paddingRows.size()) ? f.paddingRows[g] : 0;
        for (int64_t p = 0; p < pad; p++) {
            rows.push_back({RefRowPadding, (int64_t)g, -1, -1});
        }
    }
    return rows;
}

// Build a model exactly the way SimPlaylistController feeds the view:
// set inputs, then rebuildPaddingCache, then rebuildSubgroupRowCache.
static LayoutModel buildModel(const Fixture &f) {
    LayoutModel m;
    m.itemCount = f.itemCount;
    m.setHeaderDisplayStyle(f.style);
    m.rowHeight = f.rowHeight;
    m.headerHeight = f.headerHeight;
    m.setGroupStarts(f.groupStarts);
    m.setSubgroupStarts(f.subgroupStarts);

    std::vector<std::string> sgHeaders;
    for (size_t i = 0; i < f.subgroupStarts.size(); i++) sgHeaders.push_back("SG" + std::to_string(i));
    m.subgroupHeaders = sgHeaders;

    // subgroupCountPerGroup as the controller computes it: subgroups whose
    // start falls inside each group's playlist range.
    std::vector<int64_t> perGroup;
    for (size_t g = 0; g < f.groupStarts.size(); g++) {
        int64_t start = f.groupStarts[g];
        int64_t end = (g + 1 < f.groupStarts.size()) ? f.groupStarts[g + 1] : f.itemCount;
        int64_t n = 0;
        for (int64_t s : f.subgroupStarts) {
            if (s >= start && s < end) n++;
        }
        perGroup.push_back(n);
    }
    m.subgroupCountPerGroup = perGroup;

    m.setGroupPaddingRows(f.paddingRows);
    m.rebuildPaddingCache();
    m.rebuildSubgroupRowCache();  // documented order: AFTER padding cache
    return m;
}

// The view's search radius.
static const int64_t kDropRadius = 32;

// Full scan: the closest position to y, the first of equals, where position N is
// valid if row N or row N-1 is a track. An empty list is position 0.
static int64_t referenceDropPosition(const std::vector<RefRow> &ref,
                                       const std::vector<double> &refY, double y) {
    int64_t best = 0;
    double bestDistance = DBL_MAX;
    for (size_t pos = 0; pos <= ref.size(); pos++) {
        bool beforeTrack = pos < ref.size() && ref[pos].kind == RefRowTrack;
        bool afterTrack = pos > 0 && ref[pos - 1].kind == RefRowTrack;
        if (!beforeTrack && !afterTrack) continue;
        double distance = fabs(y - refY[pos]);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = (int64_t)pos;
        }
    }
    return best;
}

// ---------------------------------------------------------------------------
// Per-fixture verification
// ---------------------------------------------------------------------------

static void verifyFixture(const Fixture &f, const char *name) {
    g_context = std::string(name) + " style=" + std::to_string(f.style);
    {

    const LayoutModel m = buildModel(f);
    std::vector<RefRow> ref = buildReferenceRows(f);
    int64_t refCount = (int64_t)ref.size();

    CHECK_EQ(m.rowCount(), refCount, "rowCount");

    // Reference pixel offsets (subgroup rows draw at rowHeight; only group
    // header rows are taller — mirrors heightForRow semantics).
    std::vector<double> refY(ref.size() + 1, 0);
    for (size_t r = 0; r < ref.size(); r++) {
        double h = (ref[r].kind == RefRowHeader) ? f.headerHeight : f.rowHeight;
        refY[r + 1] = refY[r] + h;
    }
    CHECK_FLOAT_EQ(m.totalContentHeight(), refY[ref.size()], "totalContentHeightCached");

    // Per-row checks
    for (int64_t r = 0; r < refCount; r++) {
        const RefRow &row = ref[(size_t)r];

        CHECK_EQ(m.isRowGroupHeader(r), (row.kind == RefRowHeader), "isRowGroupHeader");
        CHECK_EQ(m.isRowSubgroupHeader(r), (row.kind == RefRowSubgroup), "isRowSubgroupHeader");
        CHECK_EQ(m.playlistIndexForRow(r),
                 (row.kind == RefRowTrack) ? row.playlistIndex : -1,
                 "playlistIndexForRow");

        // (A historical off-by-one misclassified the first padding row of each
        // group in style 3; fixed in LayoutModel, so the reference
        // expectation now holds unconditionally.)
        CHECK_EQ(m.isRowPaddingRow(r), (row.kind == RefRowPadding), "isRowPaddingRow");

        if (row.kind == RefRowTrack) {
            CHECK_EQ(m.rowForPlaylistIndex(row.playlistIndex), r, "rowForPlaylistIndex");
        }
        if (row.kind == RefRowSubgroup) {
            const auto subgroup = m.subgroupAtRow(r);
            const std::string hdr = subgroup ? m.subgroupHeaders[*subgroup] : "none";
            const std::string want = "SG" + std::to_string(row.subgroupIndex);
            g_checks++;
            if (hdr != want) {
                FAIL_AT(__FILE__, __LINE__, "subgroupAtRow(%lld): got %s, expected %s", (long long)r, hdr.c_str(), want.c_str());
            }
        }

        // Pixel geometry
        double wantH = (row.kind == RefRowHeader) ? f.headerHeight : f.rowHeight;
        CHECK_FLOAT_EQ(m.heightForRow(r), wantH, "heightForRow");
        CHECK_FLOAT_EQ(m.yOffsetForRow(r), refY[(size_t)r], "yOffsetForRow");

        // Hit-testing roundtrip: the midpoint of every row maps back to it
        CHECK_EQ(m.rowAtY(refY[(size_t)r] + wantH / 2), r, "rowAtPoint(mid)");
    }

    // Roundtrip over playlist indices
    for (int64_t p = 0; p < f.itemCount; p++) {
        int64_t r = m.rowForPlaylistIndex(p);
        g_checks++;
        if (r < 0 || r >= refCount) {
            FAIL_AT(__FILE__, __LINE__, "rowForPlaylistIndex(%lld) out of range: %lld", (long long)p, (long long)r);
        } else {
            CHECK_EQ(m.playlistIndexForRow(r), p, "roundtrip p->r->p");
        }
    }

    // Group-level queries
    for (size_t g = 0; g < f.groupStarts.size(); g++) {
        // rowForGroupHeader: first row of the group in the walk
        int64_t firstRowOfGroup = -1;
        double groupPixelHeight = 0;
        for (size_t r = 0; r < ref.size(); r++) {
            if (ref[r].groupIndex == (int64_t)g) {
                if (firstRowOfGroup < 0) firstRowOfGroup = (int64_t)r;
                groupPixelHeight += (ref[r].kind == RefRowHeader) ? f.headerHeight : f.rowHeight;
            }
        }
        CHECK_EQ(m.rowForGroupHeader((int64_t)g), firstRowOfGroup, "rowForGroupHeader");
        CHECK_FLOAT_EQ(m.pixelHeightForGroup((int64_t)g), groupPixelHeight, "pixelHeightForGroup");

        int64_t start = f.groupStarts[g];
        int64_t end = (g + 1 < f.groupStarts.size()) ? f.groupStarts[g + 1] : f.itemCount;
        const auto range = m.playlistIndexRangeForGroup((int64_t)g).value_or(IndexRange{});
        CHECK_EQ(range.begin, start, "playlistIndexRangeForGroup.location");
        CHECK_EQ(range.end - range.begin, end - start, "playlistIndexRangeForGroup.length");

        // Rows of this group map into this group
        for (size_t r = 0; r < ref.size(); r++) {
            if (ref[r].groupIndex == (int64_t)g) {
                CHECK_EQ(m.groupIndexForRow((int64_t)r), (int64_t)g, "groupIndexForRow");
            }
        }
    }

    // Subgroup binary searches vs linear count
    for (int64_t p = 0; p <= f.itemCount; p++) {
        int64_t naive = 0;
        bool hasAt = false;
        for (int64_t s : f.subgroupStarts) {
            if (s < p) naive++;
            if (s == p) hasAt = true;
        }
        CHECK_EQ(m.subgroupCountBeforePlaylistIndex(p), naive, "subgroupCountBeforePlaylistIndex");
        CHECK_EQ(m.hasSubgroupAtPlaylistIndex(p), hasAt, "hasSubgroupAtPlaylistIndex");
    }

    // Drop mapping: every row inserts before the walk's next track.
    int64_t nextTrack = -1;
    for (int64_t r = refCount - 1; r >= 0; r--) {
        if (ref[(size_t)r].kind == RefRowTrack) nextTrack = ref[(size_t)r].playlistIndex;
        CHECK_EQ(m.insertionPlaylistIndexForDropRow(r), nextTrack, "insertionPlaylistIndexForDropRow");
    }
    CHECK_EQ(m.insertionPlaylistIndexForDropRow(-1), -1, "insertionPlaylistIndexForDropRow(-1)");
    CHECK_EQ(m.insertionPlaylistIndexForDropRow(refCount), -1, "insertionPlaylistIndexForDropRow(count)");

    // Drop position: full scan of the walk's positions. On these short header runs
    // the model's radius must not change the answer.
    std::vector<double> sampleYs = {-5, refY[ref.size()], refY[ref.size()] + 5};
    for (size_t r = 0; r < ref.size(); r++) {
        double h = refY[r + 1] - refY[r];
        sampleYs.push_back(refY[r]);
        sampleYs.push_back(refY[r] + h / 2);
        sampleYs.push_back(refY[r] + h - 0.5);
    }
    for (double y : sampleYs) {
        CHECK_EQ(m.dropPositionNearY(y, kDropRadius), referenceDropPosition(ref, refY, y),
                 "dropPositionNearY");
    }

    // Out-of-range behavior
    CHECK_EQ(m.playlistIndexForRow(-1), -1, "playlistIndexForRow(-1)");
    CHECK_EQ(m.playlistIndexForRow(refCount), -1, "playlistIndexForRow(count)");
    CHECK_EQ(m.rowForPlaylistIndex(-1), -1, "rowForPlaylistIndex(-1)");
    CHECK_EQ(m.rowForPlaylistIndex(f.itemCount), -1, "rowForPlaylistIndex(itemCount)");
    CHECK_EQ(m.rowAtY(-5), -1, "rowAtPoint(negative)");
    CHECK_EQ(m.rowAtY(refY[ref.size()] + 1), -1, "rowAtPoint(beyond)");

    }
}

// ---------------------------------------------------------------------------
// Fixtures
// ---------------------------------------------------------------------------

// Rows' rows: the offsets run through every row's height in order, and each row's
// top, middle and last half point hit that row, both ways round.
static void verifyRowsRoundTrip(const Fixture &f, const char *name) {
    verifyFixture(f, name);
    g_context = std::string(name) + " rows round trip, style=" + std::to_string(f.style);
    {
    const LayoutModel m = buildModel(f);
    const int64_t rows = m.rowCount();
    double y = 0;
    bool offsets = true;
    bool grows = true;
    bool hits = true;
    for (int64_t r = 0; r < rows; r++) {
        const double top = m.yOffsetForRow(r);
        const double height = m.heightForRow(r);
        if (top != y) offsets = false;
        if (!(height > 0)) grows = false;
        if (m.rowAtY(top) != r || m.rowAtY(top + height / 2) != r ||
            m.rowAtY(top + height - 0.5) != r) {
            hits = false;
        }
        y = top + height;
    }
    CHECK(offsets, "each row's offset is the sum of the rows above it");
    CHECK(grows, "every row has a height, so the offsets only grow");
    CHECK(hits, "rowAtPoint takes a row's top, middle and last half point back to it");
    CHECK_FLOAT_EQ(m.totalContentHeight(), y, "the content height is the last row's end");
    // Each track's row and its offset come back through rowAtPoint, as an anchor's restore reads them.
    bool anchors = true;
    for (int64_t p = 0; p < f.itemCount; p++) {
        const int64_t r = m.rowForPlaylistIndex(p);
        if (m.playlistIndexForRow(m.rowAtY(m.yOffsetForRow(r))) != p) anchors = false;
    }
    CHECK(anchors, "each track's offset hits its own row");
    }
}

static Fixture randomFixture(int64_t style) {
    Fixture f;
    f.style = style;
    f.rowHeight = 22;
    f.headerHeight = (style == 0) ? 28 : 22 + randRange(0, 12);
    int64_t groups = randRange(1, 8);
    f.itemCount = 0;
    for (int64_t g = 0; g < groups; g++) {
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
    for (int64_t i = 0; i < f.itemCount; i++) {
        if ((nextRand() % 5) == 0) {
            f.subgroupStarts.push_back(i);
        }
    }
    return f;
}

int main(void) {
    {

    // --- Hand-built edge cases ---
    for (int64_t style = 0; style <= 3; style++) {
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
        const double metrics[][2] = {{48, 28}, {40, 25}, {56, 32}};  // display size 1, 0, 2: track, header
        for (const auto &metric : metrics) {
            for (int64_t style : {(int64_t)0, (int64_t)3}) {  // light, none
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
            const int64_t groups = randRange(1, 30);
            for (int64_t g = 0; g < groups; g++) {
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
        const LayoutModel m = buildModel({3, {0, 2}, {}, {1, 0}, 0, 22, 28});
        CHECK_EQ(m.dropPositionNearY(-100, kDropRadius), 1, "above the list: before the first track");
        CHECK_EQ(m.dropPositionNearY(30, kDropRadius), 1, "at the first track's top");
        CHECK_EQ(m.dropPositionNearY(60, kDropRadius), 2, "nearest top of the second track");
        // Position 3 (top 72) follows a track. Position 4 (the next header, top 94)
        // follows padding, so it is not valid and position 5 (top 122) is next.
        CHECK_EQ(m.dropPositionNearY(95, kDropRadius), 3, "padding closer to the album end");
        CHECK_EQ(m.dropPositionNearY(100, kDropRadius), 5, "header closer to the next track");
        CHECK_EQ(m.dropPositionNearY(200, kDropRadius), 6, "below the list: the end");

        // Pinned from the view: with no valid position inside the radius the search
        // falls back to the end of the list. Rows: H T, 100 padding, H T.
        const LayoutModel longRun = buildModel({2, {0, 1}, {}, {100, 0}, 0, 22, 28});
        double midPadding = longRun.yOffsetForRow(52);
        CHECK_EQ(longRun.rowCount(), 104, "long-run fixture");
        CHECK_EQ(longRun.dropPositionNearY(midPadding, kDropRadius), 104, "nothing valid in radius: the end");
        CHECK_EQ(longRun.dropPositionNearY(midPadding, 100), 2, "a wider radius finds the album end");

        const LayoutModel emptyModel = buildModel({0, {}, {}, {}, 0, 22, 28});
        CHECK_EQ(emptyModel.dropPositionNearY(50, kDropRadius), 0, "no rows: position 0");
    }

    // --- An input changed with no rebuild since: header rows follow it, subgroup rows and padding are the last rebuild's ---
    {
        const auto headerRows = [](const LayoutModel &m) {
            std::vector<int64_t> rows;
            for (size_t g = 0; g < m.groupStarts().size(); g++) rows.push_back(m.rowForGroupHeader((int64_t)g));
            return rows;
        };
        const auto indexes = [](const LayoutModel &m) {
            std::vector<int64_t> all;
            for (int64_t row = 0; row < m.rowCount(); row++) all.push_back(m.playlistIndexForRow(row));
            return all;
        };
        using Rows = std::vector<int64_t>;
        const LayoutModel built = buildModel({12, {0, 5}, {8}, {1, 2}, 0, 20, 30});

        g_context = "stale: style and inset";
        LayoutModel m = built;
        CHECK(headerRows(m) == Rows({0, 7}), "as built");
        m.setHeaderDisplayStyle(3);
        CHECK(headerRows(m) == Rows({0, 6}), "no header rows");
        CHECK(indexes(m) == Rows({0, 1, 2, 3, 4, -1, 5, 6, 7, 8, 9, -1, 10, 11, -1, -1}), "the subgroup's row where it was");
        m.setAlbumInset(6);
        CHECK(headerRows(m) == Rows({0, 7}), "an inset brings them back");
        CHECK(indexes(m) == Rows({-1, 0, 1, 2, 3, 4, -1, -1, 5, 6, 7, -1, 8, 9, 10, 11, -1, -1}), "every row as built");
        m.setAlbumInset(0);
        CHECK(headerRows(m) == Rows({0, 6}), "and none takes them away");

        g_context = "stale: more groups";
        m = built;
        m.itemCount = 14;
        m.setGroupStarts({0, 5, 9});
        CHECK_EQ(m.cumulativePaddingBeforeGroup(2), 1, "a group past the padding has the last one's");
        CHECK_EQ(m.cumulativePaddingBeforeGroup(5), 1, "however far past");
        CHECK(headerRows(m) == Rows({0, 7, 13}), "its header row goes by that");
        CHECK(indexes(m) == Rows({-1, 0, 1, 2, 3, 4, -1, -1, 5, 6, 7, -1, 8, -1, 9, 10, 11, 12, 13, -1, -1}), "every row");

        g_context = "stale: fewer groups";
        m = built;
        m.setGroupStarts({0});
        CHECK(indexes(m) == Rows({-1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, -1, 10, 11, -1, -1, -1}),
              "the subgroup's row is found in a group that didn't have it");

        g_context = "stale: more subgroups";
        m = buildModel({9, {0, 3, 6}, {7}, {0, 0, 0}, 0, 20, 30});
        CHECK(indexes(m) == Rows({-1, 0, 1, 2, -1, 3, 4, 5, -1, 6, -1, 7, 8}), "as built");
        m.setSubgroupStarts({0, 1, 2, 7});
        CHECK(headerRows(m) == Rows({0, 7, 11}), "header rows count them");
        CHECK(indexes(m) == Rows({-1, 0, 1, 2, -1, -1, -1, -1, 3, 4, -1, -1, 6, 7, 8, -1}),
              "the old subgroup's row is found in the group now there");
    }

    // --- Randomized sweep (deterministic seed) ---
    seedRng(0x5EED5EED);
    for (int i = 0; i < 250; i++) {
        Fixture f = randomFixture((int64_t)(nextRand() % 4));
        char name[32];
        snprintf(name, sizeof(name), "rand#%d", i);
        verifyFixture(f, name);
    }

    TEST_MAIN_END();

    }
}
