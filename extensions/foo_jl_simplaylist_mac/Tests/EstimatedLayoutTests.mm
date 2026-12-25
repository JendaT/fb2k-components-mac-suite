//
//  EstimatedLayoutTests.mm
//  foo_simplaylist_mac
//
//  A window shown with estimated groups around it. P4 of the speed design, over real detection and
//  the real model, seeded so a failure comes back the same. Then what the art plan is given and a
//  duration's number. What goes by those rows, a keyboard move and a drop, needs the selection and is in
//  the component's EstimatedRowUsersTests.mm.
//
//  The view's own guards (a header's draw, the art loop, a click) need the host, so they aren't here.
//  What they ask of the model is: which group is detected, and that a row of an estimated group that
//  holds no track maps to no track.
//


// TEST_DEPS: src/Core/GroupLayout.mm src/Core/DetectionCore.mm src/Core/LayoutModel.cpp

#include "../src/Core/DetectionCore.h"
#include "simplaylist/GroupPadding.h"
#include "../src/Core/CoreNames.h"
#include "../src/Core/LayoutModel.h"
#include "TestHarness.h"
#include "simplaylist/tests/CheckList.h"
#include "FakeTrackSource.h"

#include <algorithm>
#include <random>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

LayoutModel modelOf(const DisplayLayout &d, const DisplayPolicy &p) {
    LayoutModel model;
    model.rowHeight = p.rowHeight;
    model.headerHeight = p.rowHeight + 6;
    model.setHeaderDisplayStyle(p.headerStyle);
    model.setLayout(d);
    model.rebuildPaddingCache();
    model.rebuildSubgroupRowCache();
    return model;
}

double yOfTrack(const LayoutModel &model, int64_t index) {
    return model.yOffsetForRow(model.rowForPlaylistIndex(index));
}

// Albums of 1 to 24 tracks, a third of them on more than one disc.
Tracks randomTracks(std::mt19937 &rng, size_t count) {
    Tracks tracks;
    tracks.reserve(count);
    for (size_t album = 0; tracks.size() < count; album++) {
        const size_t size = 1 + rng() % 24;
        const size_t discs = rng() % 3 == 0 ? 2 + rng() % 2 : 1;
        for (size_t t = 0; t < size && tracks.size() < count; t++) {
            Track track;
            track.header = "Album " + std::to_string(album);
            track.subgroup = "Disc " + std::to_string(1 + t * discs / size);
            track.length = 100 + (double)(rng() % 200);
            tracks.push_back(track);
        }
    }
    return tracks;
}

std::vector<int64_t> startsIn(const SharedList<int64_t> &starts, size_t begin, size_t end) {
    std::vector<int64_t> inside;
    for (int64_t start : starts) {
        if ((size_t)start >= begin && (size_t)start < end) inside.push_back(start);
    }
    return inside;
}

// What's shown of the window against the whole list's layout, under one policy.
void checkWindowAgainstFull(const GroupLayout &window, const GroupLayout &full, const DisplayPolicy &p, size_t k) {
    const DisplayLayout shown = deriveDisplayLayout(window, p, k);
    const DisplayLayout whole = deriveDisplayLayout(full, p, k);
    const int64_t itemCount = (int64_t)window.itemCount;
    const int64_t begin = (int64_t)window.detectedBegin;
    const int64_t end = (int64_t)window.detectedEnd;
    const IndexRange real = shown.detectedGroups;
    const size_t groups = shown.groupStarts.size();

    CHECK_EQ(real.end - real.begin, window.groupStarts.size(), "the window's groups are the detected ones");
    CHECK(real.end <= groups, "and they're among what's shown");
    CHECK_EQ(shown.groupHeaders.size(), groups, "a header per group");
    CHECK_EQ(shown.groupPaddingRows.size(), groups, "padding per group");
    CHECK_EQ(shown.subgroupCountPerGroup.size(), groups, "a subgroup count per group");

    // Starts: strictly increasing, in range, from 0.
    CHECK_EQ(shown.groupStarts[0], 0, "the first start is 0");
    for (size_t g = 0; g < groups; g++) {
        if (g > 0) CHECK(shown.groupStarts[g - 1] < shown.groupStarts[g], "starts increase");
        CHECK(shown.groupStarts[g] < itemCount, "starts are in the list");
    }

    const size_t usedK = std::clamp(k, kMinEstimatedGroupSize, kMaxEstimatedGroupSize);
    const int64_t estimatedPadding =
        paddingRowsForGroup((int64_t)usedK, 0, p.albumArtSize, p.rowHeight, p.headerStyle, p.inlineSpacingRows);

    // The real groups as detection and the full layout have them, the rest estimated.
    const size_t firstInFull =
        (size_t)(std::find(full.groupStarts.begin(), full.groupStarts.end(), begin) - full.groupStarts.begin());
    CHECK(firstInFull < full.groupStarts.size(), "the window starts on a group of the whole list");
    if (firstInFull >= full.groupStarts.size()) return;
    const std::string *estimatedHeader = nullptr;
    for (size_t g = 0; g < groups; g++) {
        if (g >= real.begin && g < real.end) {
            const size_t inFull = firstInFull + (g - real.begin);
            CHECK_EQ(shown.groupStarts[g], whole.groupStarts[inFull], "a real group's start");
            CHECK(shown.groupHeaders[g] == whole.groupHeaders[inFull], "a real group's header");
            CHECK_EQ(shown.groupPaddingRows[g], whole.groupPaddingRows[inFull], "a real group's padding");
            CHECK_EQ(shown.subgroupCountPerGroup[g], whole.subgroupCountPerGroup[inFull],
                     "a real group's subgroups");
        } else {
            if (!estimatedHeader) estimatedHeader = &shown.groupHeaders[g];
            CHECK(shown.groupHeaders[g] == *estimatedHeader, "one text for every estimated header");
            CHECK_EQ(shown.groupHeaders[g].size(), 0, "no text");
            CHECK_EQ(shown.subgroupCountPerGroup[g], 0, "no subgroups");
            CHECK_EQ(shown.groupPaddingRows[g], estimatedPadding, "padding from the real function");
        }
    }
    checkList(shown.subgroupStarts, startsIn(whole.subgroupStarts, window.detectedBegin, window.detectedEnd),
               "subgroups are the whole list's, in the window");

    const LayoutModel model = modelOf(shown, p);
    const LayoutModel wholeModel = modelOf(whole, p);

    // Row mapping is exact, whichever group a track is in.
    int64_t lastRow = -1;
    for (int64_t i = 0; i < itemCount; i++) {
        const int64_t row = model.rowForPlaylistIndex(i);
        CHECK_EQ(model.playlistIndexForRow(row), i, "a track's row is that track's");
        CHECK(row > lastRow, "rows ascend");
        lastRow = row;
        const int64_t group = model.groupIndexForRow(row);
        const bool inWindow = i >= begin && i < end;
        CHECK_EQ(model.isGroupDetected(group), inWindow, "a track is in a detected group if it's in the window");
        if (inWindow) {
            const auto range = model.playlistIndexRangeForGroup(group);
            const auto wholeRange = wholeModel.playlistIndexRangeForGroup((int64_t)firstInFull + (group - (int64_t)real.begin));
            CHECK(range && range == wholeRange, "a click on it selects what it would in the full layout");
        }
    }

    // Every row is a track's or none's, and each track has one.
    int64_t tracksSeen = 0;
    const int64_t rows = model.rowCount();
    for (int64_t row = 0; row < rows; row++) {
        const int64_t index = model.playlistIndexForRow(row);
        if (index >= 0) {
            tracksSeen++;
            CHECK(!model.isRowPaddingRow(row) && !model.isRowGroupHeader(row), "a track's row isn't a padding or header row");
        }
    }
    CHECK_EQ(tracksSeen, itemCount, "a row per track");

    // Inside the window every distance is the full layout's, with what's above its first track and
    // below its last.
    const double base = yOfTrack(model, begin);
    const double wholeBase = yOfTrack(wholeModel, begin);
    for (int64_t i = begin; i < end; i++) {
        CHECK_FLOAT_EQ(yOfTrack(model, i) - base, yOfTrack(wholeModel, i) - wholeBase, "a distance in the window");
    }
    CHECK_FLOAT_EQ(model.yOffsetForRow(model.rowForGroupHeader((int64_t)real.begin)) - base,
                   wholeModel.yOffsetForRow(wholeModel.rowForGroupHeader((int64_t)firstInFull)) - wholeBase,
                   "up to the first group's header");
    if (end < itemCount) {
        CHECK_FLOAT_EQ(model.yOffsetForRow(model.rowForGroupHeader((int64_t)real.end)) - base,
                       wholeModel.yOffsetForRow(wholeModel.rowForGroupHeader((int64_t)(firstInFull + real.end - real.begin))) - wholeBase,
                       "down past the last group's padding");
    }
}

DisplayPolicy policyOf(int64_t style, bool hideSingle, double art, double rowHeight) {
    DisplayPolicy p;
    p.hideSingleSubgroup = hideSingle;
    p.albumArtSize = art;
    p.rowHeight = rowHeight;
    p.headerStyle = style;
    p.inlineSpacingRows = 1;
    return p;
}

// The row provider's three loops over what the view gives its art plan (SimPlaylistRowProvider.mm,
// playlistView:prepareArtForGroupRange:).
std::vector<size_t> artPlanAsks(IndexRange groups, IndexRange visible) {
    std::vector<size_t> asks;
    for (size_t g = visible.begin; g < visible.end; g++) asks.push_back(g);
    for (size_t g = visible.end; g < groups.end; g++) asks.push_back(g);
    for (size_t g = visible.begin; g > groups.begin; g--) asks.push_back(g - 1);
    return asks;
}

}  // namespace

int main() {
    {
        g_context = "a window, by hand";
        {
            // Groups at 10 and 14 of 30, ending at 18. Art 64, row 22: 4 rows at least, above the tracks.
            GroupLayout window = makeGroupLayout(30, 18, {10, 14}, {"A", "B"}, {14}, {"Disc 2"});
            window.detectedBegin = 10;

            DisplayLayout d = deriveDisplayLayout(window, policyOf(0, false, 64, 22), 2);
            checkList(d.groupStarts, {0, 2, 4, 6, 8, 10, 14, 18, 20, 22, 24, 26, 28}, "a group every 2 tracks around them");
            checkList(d.groupHeaders, {"", "", "", "", "", "A", "B", "", "", "", "", "", ""}, "headers");
            checkList(d.groupPaddingRows, {3, 3, 3, 3, 3, 1, 1, 3, 3, 3, 3, 3, 3}, "one spacing row after each real or estimated group");
            checkList(d.subgroupCountPerGroup, {0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0}, "subgroups only in real groups");
            checkList(d.subgroupStarts, {14}, "the subgroup");
            CHECK((d.detectedGroups == IndexRange{5, 7}), "the two real groups");
            CHECK(d.groupHeaders[0] == d.groupHeaders[12], "one text");
            CHECK_EQ(d.itemCount, 30, "the whole list");

            // Style 2: art covers 3 rows, a group of 2 has 3 content rows, so only the spacing.
            d = deriveDisplayLayout(window, policyOf(2, false, 64, 22), 2);
            CHECK_EQ(d.groupPaddingRows[0], 1, "inline: the spacing");

            // Style 3: 4 cover rows minus 2 tracks, plus 1 caption and 1 spacing row.
            d = deriveDisplayLayout(window, policyOf(3, false, 64, 22), 2);
            CHECK_EQ(d.groupPaddingRows[0], 4, "under the art");

            // hideSingle takes B's lone subgroup, and estimated groups change nothing about that.
            d = deriveDisplayLayout(window, policyOf(0, true, 64, 22), 2);
            CHECK_EQ(d.subgroupStarts.size(), 0, "a single subgroup hidden");
            CHECK_EQ(d.subgroupHeaders.size(), 0, "with its header");
            CHECK_EQ(d.subgroupCountPerGroup[6], 0, "and its count");
            CHECK_EQ(d.subgroupCountPerGroup.size(), 13, "still one per group");
        }

        g_context = "edges of a window";
        {
            const DisplayPolicy p = policyOf(0, false, 64, 22);

            GroupLayout top = makeGroupLayout(10, 4, {0}, {"A"}, {}, {});
            DisplayLayout d = deriveDisplayLayout(top, p, 3);
            checkList(d.groupStarts, {0, 4, 7}, "at the top: nothing before it");
            CHECK((d.detectedGroups == IndexRange{0, 1}), "first");

            GroupLayout bottom = makeGroupLayout(10, 10, {6}, {"A"}, {}, {});
            bottom.detectedBegin = 6;
            d = deriveDisplayLayout(bottom, p, 4);
            checkList(d.groupStarts, {0, 4, 6}, "at the bottom: nothing after it, and the last estimated is short");
            CHECK((d.detectedGroups == IndexRange{2, 3}), "last");

            GroupLayout one = makeGroupLayout(10, 9, {1}, {"A"}, {}, {});
            one.detectedBegin = 1;
            d = deriveDisplayLayout(one, p, 8);
            checkList(d.groupStarts, {0, 1, 9}, "one track before and one after, shorter than K");
            CHECK((d.detectedGroups == IndexRange{1, 2}), "in the middle");
            CHECK_EQ(modelOf(d, p).playlistIndexForRow(modelOf(d, p).rowForPlaylistIndex(9)), 9, "the last track");

            GroupLayout atMultiple = makeGroupLayout(20, 12, {8}, {"A"}, {}, {});
            atMultiple.detectedBegin = 8;
            d = deriveDisplayLayout(atMultiple, p, 4);
            checkList(d.groupStarts, {0, 4, 8, 12, 16}, "a start where the next estimated one would be isn't doubled");

            GroupLayout noTracks = makeGroupLayout(20, 8, {8}, {"A"}, {}, {});
            noTracks.detectedBegin = 8;
            d = deriveDisplayLayout(noTracks, p, 4);
            checkList(d.groupStarts, {0, 4, 8, 9, 13, 17}, "an end at its own last start can't repeat that start");
        }

        g_context = "what K does";
        {
            const DisplayPolicy p = policyOf(0, false, 64, 22);
            GroupLayout window = makeGroupLayout(200, 110, {100}, {"A"}, {}, {});
            window.detectedBegin = 100;

            DisplayLayout d = deriveDisplayLayout(window, p);
            CHECK_EQ(d.groupStarts[1], (int64_t)kDefaultEstimatedGroupSize, "no K takes the default");
            CHECK_EQ(d.groupStarts[0], 0, "so it still starts at 0");
            CHECK(d.groupStarts.back() > 110, "and estimates what's after it too");

            d = deriveDisplayLayout(window, p, 1);
            CHECK_EQ(d.groupStarts[1], 2, "a K under 2 is 2");
            d = deriveDisplayLayout(window, p, 1000);
            CHECK_EQ(d.groupStarts[1], 64, "a K over 64 is 64");

            GroupLayout top = makeGroupLayout(200, 110, {0, 50}, {"A", "B"}, {}, {});
            d = deriveDisplayLayout(top, p);
            CHECK((d.detectedGroups == IndexRange{0, 2}), "a window at the top has its groups first");
            CHECK_EQ(d.groupStarts.size(), 2 + 12, "and no K makes a group of 8 of the rest");
            const int64_t lastPadding = paddingRowsForGroup(60, 0, 64, 22, 0, 1);
            CHECK_EQ(d.groupPaddingRows[1], lastPadding, "its last group's padding counts what's detected");
            const LayoutModel topModel = modelOf(d, p);
            CHECK((topModel.playlistIndexRangeForGroup(1) == IndexRange{50, 110}), "and its rows end where detection did");

            d = deriveDisplayLayout(top, p, 10);
            CHECK_EQ(d.groupStarts.size(), 2 + 9, "with K the rest goes by K");
            CHECK((d.detectedGroups == IndexRange{0, 2}), "its groups first");

            GroupLayout full = makeGroupLayout(200, 200, {0, 50}, {"A", "B"}, {}, {});
            d = deriveDisplayLayout(full, p, 10);
            CHECK(d.groupStarts == full.groupStarts, "a full layout has nothing to estimate: its own starts");
            CHECK(d.groupHeaders == full.groupHeaders, "its own headers");
            CHECK(d.subgroupStarts == full.subgroupStarts, "its own subgroups");
            CHECK((d.detectedGroups == IndexRange{0, 2}), "all of them");

            d = deriveDisplayLayout(flatLayout(7), p, 10);
            CHECK_EQ(d.groupStarts.size(), 0, "a flat layout stays flat");
            CHECK_EQ(d.groupPaddingRows.size(), 0, "with no padding");
            CHECK((d.detectedGroups == IndexRange{0, 0}), "and no groups");
            CHECK_EQ(modelOf(d, p).rowCount(), 7, "every row a track");

            d = deriveDisplayLayout(flatLayout(0), p, 10);
            CHECK_EQ(d.groupStarts.size(), 0, "nothing stays nothing");
        }

        g_context = "estimateGroupSize";
        {
            GroupLayout small = makeGroupLayout(100, 30, {10, 20}, {"A", "B"}, {}, {});
            small.detectedBegin = 10;
            CHECK_EQ(estimateGroupSize(std::nullopt, small), 8, "no last layout, few groups: 8");
            CHECK_EQ(estimateGroupSize(4.7, small), 5, "the last layout's, rounded");
            CHECK_EQ(estimateGroupSize(1.0, small), 2, "not under 2");
            CHECK_EQ(estimateGroupSize(5000.0, small), 64, "not over 64");
            CHECK_EQ(estimateGroupSize(1e300, small), 64, "whatever it is");
            CHECK_EQ(estimateGroupSize(0.0, small), 8, "a last layout with nothing to say");
            CHECK_EQ(estimateGroupSize(NAN, small), 8, "not a number");
            CHECK_EQ(estimateGroupSize(INFINITY, small), 8, "not finite");

            std::vector<int64_t> starts;
            std::vector<std::string> headers;
            for (int64_t g = 0; g < 8; g++) {
                starts.push_back((100 + g * 12));
                headers.push_back("x");
            }
            GroupLayout eight = makeGroupLayout(1000, 196, starts, headers, {}, {});
            eight.detectedBegin = 100;
            CHECK_EQ(estimateGroupSize(std::nullopt, eight), 12, "8 groups: the window's own average");
            CHECK_EQ(estimateGroupSize(3.0, eight), 3, "and the last layout's still wins");

            GroupLayout seven = makeGroupLayout(1000, 184, std::vector<int64_t>(starts.begin(), starts.begin() + 7),
                                                std::vector<std::string>(7, "x"));
            seven.detectedBegin = 100;
            CHECK_EQ(estimateGroupSize(std::nullopt, seven), 8, "7 groups aren't enough to go by");
            CHECK_EQ(estimateGroupSize(std::nullopt, flatLayout(100)), 8, "a flat layout has none");
        }

        g_context = "detected groups in the model";
        {
            LayoutModel model;
            CHECK_EQ(model.detectedGroups.begin, 0, "all of them unless set");
            CHECK(model.detectedGroups.end == SIZE_MAX, "all of them unless set");
            CHECK(model.isGroupDetected(0), "the first");
            CHECK(model.isGroupDetected(1000000), "any");
            CHECK(!model.isGroupDetected(-1), "no group isn't");
            CHECK((model.detectedPartOf({3, 7}) == IndexRange{3, 7}), "unchanged");

            model.detectedGroups = {5, 8};
            CHECK(!model.isGroupDetected(4), "before");
            CHECK(model.isGroupDetected(5), "first");
            CHECK(model.isGroupDetected(7), "last");
            CHECK(!model.isGroupDetected(8), "after");
            CHECK((model.detectedPartOf({6, 7}) == IndexRange{6, 7}), "inside");
            CHECK((model.detectedPartOf({0, 7}) == IndexRange{5, 7}), "over the start");
            CHECK((model.detectedPartOf({7, 16}) == IndexRange{7, 8}), "over the end");
            CHECK((model.detectedPartOf({0, 20}) == IndexRange{5, 8}), "all round");
            CHECK((model.detectedPartOf({0, 2}) == IndexRange{5, 5}), "above: empty at the start");
            CHECK((model.detectedPartOf({10, 12}) == IndexRange{8, 8}), "below: empty at the end");
            CHECK((model.detectedPartOf({0, 0}) == IndexRange{5, 5}), "nothing above");
            model.detectedGroups = {0, 0};
            CHECK((model.detectedPartOf({4, 6}) == IndexRange{0, 0}), "none detected");
        }

        g_context = "what the art plan is given";
        {
            // Empty at a detected end, and not {0, 0}, or a plan's walk from
            // the view's end to the overscan's would go from group 0.
            std::mt19937 rng(17);
            for (int trial = 0; trial < 2000; trial++) {
                LayoutModel model;
                const size_t groupCount = 1 + rng() % 40;
                const size_t detectedBegin = rng() % groupCount;
                const size_t detectedLength = 1 + rng() % (groupCount - detectedBegin);
                model.detectedGroups = {detectedBegin, detectedBegin + detectedLength};
                const size_t groupsBegin = rng() % groupCount;
                const size_t groupsLength = 1 + rng() % (groupCount - groupsBegin);
                const size_t visibleBegin = groupsBegin + rng() % groupsLength;
                const size_t visibleLength = 1 + rng() % (groupsBegin + groupsLength - visibleBegin);
                const IndexRange plainGroups{groupsBegin, groupsBegin + groupsLength};
                const IndexRange groups = model.detectedPartOf(plainGroups);
                const IndexRange visible = model.detectedPartOf({visibleBegin, visibleBegin + visibleLength});
                CHECK(groups.begin <= visible.begin && visible.end <= groups.end, "the view is inside the overscan");

                std::vector<size_t> asks = artPlanAsks(groups, visible);
                std::sort(asks.begin(), asks.end());
                CHECK(std::adjacent_find(asks.begin(), asks.end()) == asks.end(), "no group asked for twice");
                std::vector<size_t> wanted;
                for (size_t g = groupsBegin; g < groupsBegin + groupsLength; g++) {
                    if (model.isGroupDetected((int64_t)g)) wanted.push_back(g);
                }
                CHECK(asks == wanted, "every detected group in reach, and no estimated one");
            }
        }

        g_context = "a duration's number";
        {
            const SharedList<double> durations = {100.5, 200.5};
            CHECK(displayGroupDurations(durations, {0, 2}, 2)->same(durations), "nothing estimated: the same list");
            checkList(*displayGroupDurations(durations, {2, 4}, 5), {0, 0, 100.5, 200.5, 0}, "a window's, as the view numbers groups");
            checkList(*displayGroupDurations(durations, {0, 2}, 3), {100.5, 200.5, 0}, "at the top");
            checkList(*displayGroupDurations(durations, {1, 3}, 3), {0, 100.5, 200.5}, "at the bottom");
            CHECK(displayGroupDurations(durations, {1, 2}, 3) == std::nullopt, "too many: they'd land on the wrong headers");
            CHECK(displayGroupDurations({1}, {1, 3}, 3) == std::nullopt, "too few");
            CHECK(displayGroupDurations(durations, {2, 4}, 3) == std::nullopt, "past the end");
            CHECK_EQ(displayGroupDurations({}, {0, 0}, 0)->size(), 0, "no groups");
        }

        g_context = "P4";
        {
            std::mt19937 rng(4);
            const size_t counts[] = {1, 2, 5, 40, 150, 400};
            for (size_t count : counts) {
                const Tracks tracks = randomTracks(rng, count);
                for (bool showFirst : {true, false}) {
                    const GroupSpec spec = specOf(true, showFirst);
                    FakeSource fullSource(tracks);
                    const GroupLayoutPtr full = detectFull(fullSource, spec, nullptr);
                    for (int64_t style = 0; style <= 3; style++) {
                        for (bool hideSingle : {false, true}) {
                            const double art = (rng() % 2) ? 64 : 154;
                            const double rowHeight = (rng() % 2) ? 22 : 18.5;
                            const DisplayPolicy p = policyOf(style, hideSingle, art, rowHeight);

                            struct Reach { size_t target, before, after; };
                            std::vector<Reach> reaches = {{0, 0, 0}, {count - 1, 0, 0}, {count / 2, 64, 30}};
                            for (int r = 0; r < 3; r++) {
                                reaches.push_back({rng() % count, (size_t)(rng() % 70), (size_t)(rng() % 70)});
                            }
                            for (const Reach &reach : reaches) {
                                FakeSource windowSource(tracks);
                                const GroupLayoutPtr window = detectWindow(windowSource, spec, reach.target, reach.before, reach.after);
                                const size_t ks[] = {2, 5, 64, estimateGroupSize(std::nullopt, *window)};
                                const size_t k = ks[rng() % 4];
                                g_context = "P4, " + std::to_string(count) + " tracks, style " + std::to_string(style) +
                                            ", target " + std::to_string(reach.target) + ", K " + std::to_string(k);
                                checkWindowAgainstFull(*window, *full, p, k);
                            }
                        }
                    }
                }
            }
        }

        g_context = "a long list";
        {
            Tracks tracks(50000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = "Album " + std::to_string(i / 7);
                tracks[i].length = 200;
            }
            const GroupSpec spec = specOf(false, true);
            const DisplayPolicy p = policyOf(2, false, 154, 22);
            FakeSource source(tracks);
            const GroupLayoutPtr window = detectWindow(source, spec, 49000, 64, 100);
            const DisplayLayout d = deriveDisplayLayout(*window, p, 2);
            CHECK(d.groupStarts.size() > 24000, "as many groups as K 2 makes");
            const LayoutModel model = modelOf(d, p);
            for (int64_t i = 48900; i < 49100; i++) {
                CHECK_EQ(model.playlistIndexForRow(model.rowForPlaylistIndex(i)), i, "row mapping, deep");
            }
            CHECK_EQ(model.playlistIndexForRow(model.rowForPlaylistIndex(0)), 0, "the first track");
            CHECK_EQ(model.playlistIndexForRow(model.rowForPlaylistIndex(49999)), 49999, "the last track");
            const int64_t row = model.rowForPlaylistIndex(49000);
            CHECK(model.isGroupDetected(model.groupIndexForRow(row)), "the target's group is real");
        }
    }
    TEST_MAIN_END();
}
