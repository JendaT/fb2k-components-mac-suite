//
//  EstimatedLayoutTests.mm
//  foo_simplaylist_mac
//
//  A window shown with estimated groups around it. P4 of the speed design, over real detection and
//  the real model, seeded so a failure comes back the same. Then what goes by those rows: a keyboard
//  move, a drop, what the art plan is given, a duration's number.
//
//  The view's own guards (a header's draw, the art loop, a click) need the host, so they aren't here.
//  What they ask of the model is: which group is detected, and that a row of an estimated group that
//  holds no track maps to no track.
//

// TEST_DEPS: src/Core/GroupLayout.mm src/Core/DetectionCore.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm

#import <Foundation/Foundation.h>
#import "../src/Core/DetectionCore.h"
#include "simplaylist/GroupPadding.h"
#include "../src/Core/CoreNames.h"
#import "../src/Core/PlaylistLayoutModel.h"
#import "../src/Core/PlaylistSelectionModel.h"
#import "TestHarness.h"
#include "FakeTrackSource.h"

#include <algorithm>
#include <random>
#include <string>
#include <vector>

using namespace simplaylist;

namespace {

// Into a model that's up, in -applyDisplayLayout:'s order.
void applyTo(PlaylistLayoutModel *model, const DisplayLayout &d) {
    model.itemCount = (NSInteger)d.itemCount;
    model.groupStarts = d.groupStarts;
    model.groupPaddingRows = d.groupPaddingRows;
    model.subgroupStarts = d.subgroupStarts;
    model.subgroupHeaders = d.subgroupHeaders;
    model.subgroupCountPerGroup = d.subgroupCountPerGroup;
    model.detectedGroupRange = d.detectedGroups;
    [model rebuildPaddingCache];
    [model rebuildSubgroupRowCache];
}

PlaylistLayoutModel *modelOf(const DisplayLayout &d, const DisplayPolicy &p) {
    PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
    model.rowHeight = p.rowHeight;
    model.headerHeight = p.rowHeight + 6;
    model.headerDisplayStyle = p.headerStyle;
    applyTo(model, d);
    return model;
}

CGFloat yOfTrack(PlaylistLayoutModel *model, NSInteger index) {
    return [model yOffsetForRow:[model rowForPlaylistIndex:index]];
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

NSArray<NSNumber *> *startsIn(NSArray<NSNumber *> *starts, size_t begin, size_t end) {
    NSMutableArray<NSNumber *> *inside = [NSMutableArray array];
    for (NSNumber *start in starts) {
        if ((size_t)start.integerValue >= begin && (size_t)start.integerValue < end) [inside addObject:start];
    }
    return inside;
}

// What's shown of the window against the whole list's layout, under one policy.
void checkWindowAgainstFull(const GroupLayout &window, const GroupLayout &full, const DisplayPolicy &p, size_t k) {
    const DisplayLayout shown = deriveDisplayLayout(window, p, k);
    const DisplayLayout whole = deriveDisplayLayout(full, p, k);
    const NSInteger itemCount = (NSInteger)window.itemCount;
    const NSInteger begin = (NSInteger)window.detectedBegin;
    const NSInteger end = (NSInteger)window.detectedEnd;
    const NSRange real = shown.detectedGroups;
    const NSUInteger groups = shown.groupStarts.count;

    CHECK_EQ(real.length, window.groupStarts.count, "the window's groups are the detected ones");
    CHECK(NSMaxRange(real) <= groups, "and they're among what's shown");
    CHECK_EQ(shown.groupHeaders.count, groups, "a header per group");
    CHECK_EQ(shown.groupPaddingRows.count, groups, "padding per group");
    CHECK_EQ(shown.subgroupCountPerGroup.count, groups, "a subgroup count per group");

    // Starts: strictly increasing, in range, from 0.
    CHECK_EQ(shown.groupStarts[0].integerValue, 0, "the first start is 0");
    for (NSUInteger g = 0; g < groups; g++) {
        if (g > 0) CHECK(shown.groupStarts[g - 1].integerValue < shown.groupStarts[g].integerValue, "starts increase");
        CHECK(shown.groupStarts[g].integerValue < itemCount, "starts are in the list");
    }

    const size_t usedK = std::clamp(k, kMinEstimatedGroupSize, kMaxEstimatedGroupSize);
    const long estimatedPadding =
        paddingRowsForGroup((long)usedK, 0, p.albumArtSize, p.rowHeight, p.headerStyle, p.inlineSpacingRows);

    // The real groups as detection and the full layout have them, the rest estimated.
    const NSUInteger firstInFull = [full.groupStarts indexOfObject:@(begin)];
    CHECK(firstInFull != NSNotFound, "the window starts on a group of the whole list");
    if (firstInFull == NSNotFound) return;
    NSString *estimatedHeader = nil;
    for (NSUInteger g = 0; g < groups; g++) {
        if (NSLocationInRange(g, real)) {
            const NSUInteger inFull = firstInFull + (g - real.location);
            CHECK_EQ(shown.groupStarts[g].integerValue, whole.groupStarts[inFull].integerValue, "a real group's start");
            CHECK([shown.groupHeaders[g] isEqualToString:whole.groupHeaders[inFull]], "a real group's header");
            CHECK_EQ(shown.groupPaddingRows[g].integerValue, whole.groupPaddingRows[inFull].integerValue, "a real group's padding");
            CHECK_EQ(shown.subgroupCountPerGroup[g].integerValue, whole.subgroupCountPerGroup[inFull].integerValue,
                     "a real group's subgroups");
        } else {
            if (!estimatedHeader) estimatedHeader = shown.groupHeaders[g];
            CHECK(shown.groupHeaders[g] == estimatedHeader, "one shared object for every estimated header");
            CHECK_EQ(shown.groupHeaders[g].length, 0, "no text");
            CHECK_EQ(shown.subgroupCountPerGroup[g].integerValue, 0, "no subgroups");
            CHECK_EQ(shown.groupPaddingRows[g].integerValue, estimatedPadding, "padding from the real function");
        }
    }
    checkArray(shown.subgroupStarts, startsIn(whole.subgroupStarts, window.detectedBegin, window.detectedEnd),
               "subgroups are the whole list's, in the window");

    PlaylistLayoutModel *model = modelOf(shown, p);
    PlaylistLayoutModel *wholeModel = modelOf(whole, p);

    // Row mapping is exact, whichever group a track is in.
    NSInteger lastRow = -1;
    for (NSInteger i = 0; i < itemCount; i++) {
        const NSInteger row = [model rowForPlaylistIndex:i];
        CHECK_EQ([model playlistIndexForRow:row], i, "a track's row is that track's");
        CHECK(row > lastRow, "rows ascend");
        lastRow = row;
        const NSInteger group = [model groupIndexForRow:row];
        const BOOL inWindow = i >= begin && i < end;
        CHECK_EQ([model isGroupDetected:group], inWindow, "a track is in a detected group if it's in the window");
        if (inWindow) {
            const NSRange range = [model playlistIndexRangeForGroup:group];
            const NSRange wholeRange = [wholeModel playlistIndexRangeForGroup:firstInFull + ((NSUInteger)group - real.location)];
            CHECK(NSEqualRanges(range, wholeRange), "a click on it selects what it would in the full layout");
        }
    }

    // Every row is a track's or none's, and each track has one.
    NSInteger tracksSeen = 0;
    const NSInteger rows = [model rowCount];
    for (NSInteger row = 0; row < rows; row++) {
        const NSInteger index = [model playlistIndexForRow:row];
        if (index >= 0) {
            tracksSeen++;
            CHECK(![model isRowPaddingRow:row] && ![model isRowGroupHeader:row], "a track's row isn't a padding or header row");
        }
    }
    CHECK_EQ(tracksSeen, itemCount, "a row per track");

    // Inside the window every distance is the full layout's, with what's above its first track and
    // below its last.
    const CGFloat base = yOfTrack(model, begin);
    const CGFloat wholeBase = yOfTrack(wholeModel, begin);
    for (NSInteger i = begin; i < end; i++) {
        CHECK_FLOAT_EQ(yOfTrack(model, i) - base, yOfTrack(wholeModel, i) - wholeBase, "a distance in the window");
    }
    CHECK_FLOAT_EQ([model yOffsetForRow:[model rowForGroupHeader:(NSInteger)real.location]] - base,
                   [wholeModel yOffsetForRow:[wholeModel rowForGroupHeader:(NSInteger)firstInFull]] - wholeBase,
                   "up to the first group's header");
    if (end < itemCount) {
        CHECK_FLOAT_EQ([model yOffsetForRow:[model rowForGroupHeader:(NSInteger)NSMaxRange(real)]] - base,
                       [wholeModel yOffsetForRow:[wholeModel rowForGroupHeader:(NSInteger)(firstInFull + real.length)]] - wholeBase,
                       "down past the last group's padding");
    }
}

// What goes by row mapping, over whatever's estimated in this display.
void checkRowUsers(const DisplayLayout &shown, const DisplayPolicy &p) {
    PlaylistLayoutModel *model = modelOf(shown, p);
    const NSInteger itemCount = (NSInteger)shown.itemCount;
    const NSInteger rows = [model rowCount];
    if (itemCount == 0) return;

    // Up and down, one track at a time, over headers and padding.
    PlaylistSelectionModel *selection = [[PlaylistSelectionModel alloc] initWithLayout:model];
    [selection selectPlaylistIndex:0 extendFromAnchor:NO];
    for (NSInteger i = 1; i < itemCount; i++) {
        const NSInteger row = [selection moveFocusBy:1 extendSelection:NO];
        CHECK_EQ(selection.focusIndex, i, "down goes to the next track");
        CHECK_EQ(row, [model rowForPlaylistIndex:i], "and that's the row to scroll to");
        CHECK_EQ(selection.selectedIndices.count, 1, "selecting it alone");
    }
    for (NSInteger i = itemCount - 2; i >= 0; i--) {
        [selection moveFocusBy:-1 extendSelection:NO];
        CHECK_EQ(selection.focusIndex, i, "up goes to the track before");
    }

    // Shift, across as many groups as it takes.
    [selection selectPlaylistIndex:0 extendFromAnchor:NO];
    const NSInteger reach = MIN(itemCount - 1, (NSInteger)40);
    for (NSInteger i = 0; i < reach; i++) [selection moveFocusBy:1 extendSelection:YES];
    CHECK_EQ(selection.selectedIndices.count, reach + 1, "shift selects every track between");
    CHECK([selection.selectedIndices containsIndexesInRange:NSMakeRange(0, (NSUInteger)reach + 1)], "those tracks");

    // A page lands on a track, however many header and padding rows that is.
    [selection selectPlaylistIndex:0 extendFromAnchor:NO];
    for (NSInteger step = 0; step < 50; step++) {
        const NSInteger row = [selection moveFocusBy:17 extendSelection:NO];
        if (row < 0) break;
        CHECK_EQ([model playlistIndexForRow:row], selection.focusIndex, "a page down lands on a track");
    }

    // A drop on any row goes before the next track, and past the last one appends.
    NSInteger nextTrack = -1;
    std::vector<NSInteger> nextTrackAt((size_t)rows);
    for (NSInteger row = rows - 1; row >= 0; row--) {
        const NSInteger index = [model playlistIndexForRow:row];
        if (index >= 0) nextTrack = index;
        nextTrackAt[(size_t)row] = nextTrack;
    }
    for (NSInteger row = 0; row < rows; row++) {
        CHECK_EQ([model insertionPlaylistIndexForDropRow:row], nextTrackAt[(size_t)row], "a drop goes before the next track");
    }

    // A position on a track's top is that track's.
    for (NSInteger i = 0; i < itemCount; i++) {
        const NSInteger row = [model rowForPlaylistIndex:i];
        CHECK_EQ([model dropPositionNearY:[model yOffsetForRow:row] radius:32], row, "a drop at a track's top");
    }

    // On a blank band it's the group below, or the end of the list.
    const NSUInteger groups = shown.groupStarts.count;
    for (NSUInteger g = 0; g < groups; g++) {
        if ([model isGroupDetected:(NSInteger)g]) continue;
        const NSInteger header = [model rowForGroupHeader:(NSInteger)g];
        const NSInteger start = shown.groupStarts[g].integerValue;
        if (p.headerStyle != 3) {
            CHECK_EQ([model playlistIndexForRow:header], -1, "an estimated header's row maps to no track");
            if (g > 0) {
                const NSInteger position = [model dropPositionNearY:[model yOffsetForRow:header] + p.rowHeight / 2 radius:32];
                CHECK_EQ([model insertionPlaylistIndexForDropRow:position], start, "a drop on a blank header");
            }
        }
        const NSRange tracks = [model playlistIndexRangeForGroup:(NSInteger)g];
        const NSInteger lastTrackRow = [model rowForPlaylistIndex:(NSInteger)NSMaxRange(tracks) - 1];
        if (lastTrackRow + 1 < rows && [model isRowPaddingRow:lastTrackRow + 1]) {
            const NSInteger position = [model dropPositionNearY:[model yOffsetForRow:lastTrackRow + 1] + p.rowHeight / 2 radius:32];
            const NSInteger below = (NSInteger)NSMaxRange(tracks) < itemCount ? (NSInteger)NSMaxRange(tracks) : -1;
            CHECK_EQ([model insertionPlaylistIndexForDropRow:position], below, "a drop on blank padding");
        }
    }
}

DisplayPolicy policyOf(long style, bool hideSingle, double art, double rowHeight) {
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
std::vector<NSUInteger> artPlanAsks(NSRange groups, NSRange visible) {
    std::vector<NSUInteger> asks;
    for (NSUInteger g = visible.location; g < NSMaxRange(visible); g++) asks.push_back(g);
    for (NSUInteger g = NSMaxRange(visible); g < NSMaxRange(groups); g++) asks.push_back(g);
    for (NSUInteger g = visible.location; g > groups.location; g--) asks.push_back(g - 1);
    return asks;
}

}  // namespace

int main() {
    @autoreleasepool {
        g_context = "a window, by hand";
        {
            // Groups at 10 and 14 of 30, ending at 18. Art 64, row 22: 4 rows at least, above the tracks.
            GroupLayout window = makeGroupLayout(30, 18, @[@10, @14], @[@"A", @"B"], @[@14], @[@"Disc 2"]);
            window.detectedBegin = 10;

            DisplayLayout d = deriveDisplayLayout(window, policyOf(0, false, 64, 22), 2);
            checkArray(d.groupStarts, @[@0, @2, @4, @6, @8, @10, @14, @18, @20, @22, @24, @26, @28], "a group every 2 tracks around them");
            checkArray(d.groupHeaders, @[@"", @"", @"", @"", @"", @"A", @"B", @"", @"", @"", @"", @"", @""], "headers");
            checkArray(d.groupPaddingRows, @[@3, @3, @3, @3, @3, @1, @1, @3, @3, @3, @3, @3, @3], "one spacing row after each real or estimated group");
            checkArray(d.subgroupCountPerGroup, @[@0, @0, @0, @0, @0, @0, @1, @0, @0, @0, @0, @0, @0], "subgroups only in real groups");
            checkArray(d.subgroupStarts, @[@14], "the subgroup");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(5, 2)), "the two real groups");
            CHECK(d.groupHeaders[0] == d.groupHeaders[12], "one shared object");
            CHECK_EQ(d.itemCount, 30, "the whole list");

            // Style 2: art covers 3 rows, a group of 2 has 3 content rows, so only the spacing.
            d = deriveDisplayLayout(window, policyOf(2, false, 64, 22), 2);
            CHECK_EQ(d.groupPaddingRows[0].integerValue, 1, "inline: the spacing");

            // Style 3: 4 cover rows minus 2 tracks, plus 1 caption and 1 spacing row.
            d = deriveDisplayLayout(window, policyOf(3, false, 64, 22), 2);
            CHECK_EQ(d.groupPaddingRows[0].integerValue, 4, "under the art");

            // hideSingle takes B's lone subgroup, and estimated groups change nothing about that.
            d = deriveDisplayLayout(window, policyOf(0, true, 64, 22), 2);
            CHECK_EQ(d.subgroupStarts.count, 0, "a single subgroup hidden");
            CHECK_EQ(d.subgroupHeaders.count, 0, "with its header");
            CHECK_EQ(d.subgroupCountPerGroup[6].integerValue, 0, "and its count");
            CHECK_EQ(d.subgroupCountPerGroup.count, 13, "still one per group");
        }

        g_context = "edges of a window";
        {
            const DisplayPolicy p = policyOf(0, false, 64, 22);

            GroupLayout top = makeGroupLayout(10, 4, @[@0], @[@"A"], @[], @[]);
            DisplayLayout d = deriveDisplayLayout(top, p, 3);
            checkArray(d.groupStarts, @[@0, @4, @7], "at the top: nothing before it");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 1)), "first");

            GroupLayout bottom = makeGroupLayout(10, 10, @[@6], @[@"A"], @[], @[]);
            bottom.detectedBegin = 6;
            d = deriveDisplayLayout(bottom, p, 4);
            checkArray(d.groupStarts, @[@0, @4, @6], "at the bottom: nothing after it, and the last estimated is short");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(2, 1)), "last");

            GroupLayout one = makeGroupLayout(10, 9, @[@1], @[@"A"], @[], @[]);
            one.detectedBegin = 1;
            d = deriveDisplayLayout(one, p, 8);
            checkArray(d.groupStarts, @[@0, @1, @9], "one track before and one after, shorter than K");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(1, 1)), "in the middle");
            CHECK_EQ([modelOf(d, p) playlistIndexForRow:[modelOf(d, p) rowForPlaylistIndex:9]], 9, "the last track");

            GroupLayout atMultiple = makeGroupLayout(20, 12, @[@8], @[@"A"], @[], @[]);
            atMultiple.detectedBegin = 8;
            d = deriveDisplayLayout(atMultiple, p, 4);
            checkArray(d.groupStarts, @[@0, @4, @8, @12, @16], "a start where the next estimated one would be isn't doubled");

            GroupLayout noTracks = makeGroupLayout(20, 8, @[@8], @[@"A"], @[], @[]);
            noTracks.detectedBegin = 8;
            d = deriveDisplayLayout(noTracks, p, 4);
            checkArray(d.groupStarts, @[@0, @4, @8, @9, @13, @17], "an end at its own last start can't repeat that start");
        }

        g_context = "what K does";
        {
            const DisplayPolicy p = policyOf(0, false, 64, 22);
            GroupLayout window = makeGroupLayout(200, 110, @[@100], @[@"A"], @[], @[]);
            window.detectedBegin = 100;

            DisplayLayout d = deriveDisplayLayout(window, p);
            CHECK_EQ(d.groupStarts[1].integerValue, (NSInteger)kDefaultEstimatedGroupSize, "no K takes the default");
            CHECK_EQ(d.groupStarts[0].integerValue, 0, "so it still starts at 0");
            CHECK(d.groupStarts.lastObject.integerValue > 110, "and estimates what's after it too");

            d = deriveDisplayLayout(window, p, 1);
            CHECK_EQ(d.groupStarts[1].integerValue, 2, "a K under 2 is 2");
            d = deriveDisplayLayout(window, p, 1000);
            CHECK_EQ(d.groupStarts[1].integerValue, 64, "a K over 64 is 64");

            GroupLayout top = makeGroupLayout(200, 110, @[@0, @50], @[@"A", @"B"], @[], @[]);
            d = deriveDisplayLayout(top, p);
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 2)), "a window at the top has its groups first");
            CHECK_EQ(d.groupStarts.count, 2 + 12, "and no K makes a group of 8 of the rest");
            const long lastPadding = paddingRowsForGroup(60, 0, 64, 22, 0, 1);
            CHECK_EQ(d.groupPaddingRows[1].integerValue, lastPadding, "its last group's padding counts what's detected");
            PlaylistLayoutModel *topModel = modelOf(d, p);
            CHECK(NSEqualRanges([topModel playlistIndexRangeForGroup:1], NSMakeRange(50, 60)), "and its rows end where detection did");

            d = deriveDisplayLayout(top, p, 10);
            CHECK_EQ(d.groupStarts.count, 2 + 9, "with K the rest goes by K");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 2)), "its groups first");

            GroupLayout full = makeGroupLayout(200, 200, @[@0, @50], @[@"A", @"B"], @[], @[]);
            d = deriveDisplayLayout(full, p, 10);
            CHECK(d.groupStarts == full.groupStarts, "a full layout has nothing to estimate: its own starts");
            CHECK(d.groupHeaders == full.groupHeaders, "its own headers");
            CHECK(d.subgroupStarts == full.subgroupStarts, "its own subgroups");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 2)), "all of them");

            d = deriveDisplayLayout(flatLayout(7), p, 10);
            CHECK_EQ(d.groupStarts.count, 0, "a flat layout stays flat");
            CHECK_EQ(d.groupPaddingRows.count, 0, "with no padding");
            CHECK(NSEqualRanges(d.detectedGroups, NSMakeRange(0, 0)), "and no groups");
            CHECK_EQ([modelOf(d, p) rowCount], 7, "every row a track");

            d = deriveDisplayLayout(flatLayout(0), p, 10);
            CHECK_EQ(d.groupStarts.count, 0, "nothing stays nothing");
        }

        g_context = "estimateGroupSize";
        {
            GroupLayout small = makeGroupLayout(100, 30, @[@10, @20], @[@"A", @"B"], @[], @[]);
            small.detectedBegin = 10;
            CHECK_EQ(estimateGroupSize(std::nullopt, small), 8, "no last layout, few groups: 8");
            CHECK_EQ(estimateGroupSize(4.7, small), 5, "the last layout's, rounded");
            CHECK_EQ(estimateGroupSize(1.0, small), 2, "not under 2");
            CHECK_EQ(estimateGroupSize(5000.0, small), 64, "not over 64");
            CHECK_EQ(estimateGroupSize(1e300, small), 64, "whatever it is");
            CHECK_EQ(estimateGroupSize(0.0, small), 8, "a last layout with nothing to say");
            CHECK_EQ(estimateGroupSize(NAN, small), 8, "not a number");
            CHECK_EQ(estimateGroupSize(INFINITY, small), 8, "not finite");

            NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
            NSMutableArray<NSString *> *headers = [NSMutableArray array];
            for (NSInteger g = 0; g < 8; g++) {
                [starts addObject:@(100 + g * 12)];
                [headers addObject:@"x"];
            }
            GroupLayout eight = makeGroupLayout(1000, 196, starts, headers, @[], @[]);
            eight.detectedBegin = 100;
            CHECK_EQ(estimateGroupSize(std::nullopt, eight), 12, "8 groups: the window's own average");
            CHECK_EQ(estimateGroupSize(3.0, eight), 3, "and the last layout's still wins");

            GroupLayout seven = makeGroupLayout(1000, 184, [starts subarrayWithRange:NSMakeRange(0, 7)],
                                                [headers subarrayWithRange:NSMakeRange(0, 7)], @[], @[]);
            seven.detectedBegin = 100;
            CHECK_EQ(estimateGroupSize(std::nullopt, seven), 8, "7 groups aren't enough to go by");
            CHECK_EQ(estimateGroupSize(std::nullopt, flatLayout(100)), 8, "a flat layout has none");
        }

        g_context = "detected groups in the model";
        {
            PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
            CHECK_EQ(model.detectedGroupRange.location, 0, "all of them unless set");
            CHECK_EQ(model.detectedGroupRange.length, NSIntegerMax, "all of them unless set");
            CHECK([model isGroupDetected:0], "the first");
            CHECK([model isGroupDetected:1000000], "any");
            CHECK(![model isGroupDetected:-1], "no group isn't");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(3, 4)], NSMakeRange(3, 4)), "unchanged");

            model.detectedGroupRange = NSMakeRange(5, 3);
            CHECK(![model isGroupDetected:4], "before");
            CHECK([model isGroupDetected:5], "first");
            CHECK([model isGroupDetected:7], "last");
            CHECK(![model isGroupDetected:8], "after");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(6, 1)], NSMakeRange(6, 1)), "inside");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(0, 7)], NSMakeRange(5, 2)), "over the start");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(7, 9)], NSMakeRange(7, 1)), "over the end");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(0, 20)], NSMakeRange(5, 3)), "all round");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(0, 2)], NSMakeRange(5, 0)), "above: empty at the start");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(10, 2)], NSMakeRange(8, 0)), "below: empty at the end");
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(0, 0)], NSMakeRange(5, 0)), "nothing above");
            model.detectedGroupRange = NSMakeRange(0, 0);
            CHECK(NSEqualRanges([model detectedPartOfGroupRange:NSMakeRange(4, 2)], NSMakeRange(0, 0)), "none detected");
        }

        g_context = "what the art plan is given";
        {
            // Empty at a detected end, and not NSIntersectionRange's {0, 0}, or a plan's walk from
            // the view's end to the overscan's would go from group 0.
            std::mt19937 rng(17);
            for (int trial = 0; trial < 2000; trial++) {
                PlaylistLayoutModel *model = [[PlaylistLayoutModel alloc] init];
                const NSUInteger groupCount = 1 + rng() % 40;
                const NSUInteger detectedBegin = rng() % groupCount;
                const NSUInteger detectedLength = 1 + rng() % (groupCount - detectedBegin);
                model.detectedGroupRange = NSMakeRange(detectedBegin, detectedLength);
                const NSUInteger groupsBegin = rng() % groupCount;
                const NSUInteger groupsLength = 1 + rng() % (groupCount - groupsBegin);
                const NSUInteger visibleBegin = groupsBegin + rng() % groupsLength;
                const NSUInteger visibleLength = 1 + rng() % (groupsBegin + groupsLength - visibleBegin);
                const NSRange plainGroups = NSMakeRange(groupsBegin, groupsLength);
                const NSRange groups = [model detectedPartOfGroupRange:plainGroups];
                const NSRange visible = [model detectedPartOfGroupRange:NSMakeRange(visibleBegin, visibleLength)];
                CHECK(groups.location <= visible.location && NSMaxRange(visible) <= NSMaxRange(groups), "the view is inside the overscan");

                std::vector<NSUInteger> asks = artPlanAsks(groups, visible);
                std::sort(asks.begin(), asks.end());
                CHECK(std::adjacent_find(asks.begin(), asks.end()) == asks.end(), "no group asked for twice");
                std::vector<NSUInteger> wanted;
                for (NSUInteger g = groupsBegin; g < groupsBegin + groupsLength; g++) {
                    if ([model isGroupDetected:(NSInteger)g]) wanted.push_back(g);
                }
                CHECK(asks == wanted, "every detected group in reach, and no estimated one");
            }
        }

        g_context = "a duration's number";
        {
            NSArray<NSNumber *> *durations = @[@100.5, @200.5];
            CHECK(displayGroupDurations(durations, NSMakeRange(0, 2), 2) == durations, "nothing estimated: the same object");
            checkArray(displayGroupDurations(durations, NSMakeRange(2, 2), 5), @[@0, @0, @100.5, @200.5, @0], "a window's, as the view numbers groups");
            checkArray(displayGroupDurations(durations, NSMakeRange(0, 2), 3), @[@100.5, @200.5, @0], "at the top");
            checkArray(displayGroupDurations(durations, NSMakeRange(1, 2), 3), @[@0, @100.5, @200.5], "at the bottom");
            CHECK(displayGroupDurations(durations, NSMakeRange(1, 1), 3) == nil, "too many: they'd land on the wrong headers");
            CHECK(displayGroupDurations(@[@1], NSMakeRange(1, 2), 3) == nil, "too few");
            CHECK(displayGroupDurations(durations, NSMakeRange(2, 2), 3) == nil, "past the end");
            CHECK_EQ(displayGroupDurations(@[], NSMakeRange(0, 0), 0).count, 0, "no groups");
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
                    for (long style = 0; style <= 3; style++) {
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

        g_context = "keyboard and drop";
        {
            std::mt19937 rng(9);
            const Tracks tracks = randomTracks(rng, 300);
            const GroupSpec spec = specOf(true, true);
            for (long style = 0; style <= 3; style++) {
                for (bool hideSingle : {false, true}) {
                    const DisplayPolicy p = policyOf(style, hideSingle, 154, 22);
                    for (size_t target : {(size_t)0, (size_t)150, (size_t)299}) {
                        FakeSource source(tracks);
                        const GroupLayoutPtr window = detectWindow(source, spec, target, 30, 30);
                        for (size_t k : {(size_t)2, (size_t)8}) {
                            g_context = "keyboard and drop, style " + std::to_string(style) + ", target " + std::to_string(target);
                            checkRowUsers(deriveDisplayLayout(*window, p, k), p);
                        }
                    }
                }
            }
        }

        // A click and a drop that a correction lands in the middle of. Albums of 10 against a K of 3, so
        // every row of the window has another number after it, and what's held on screen is the track.
        g_context = "across a correction";
        {
            Tracks tracks(1000);
            for (size_t i = 0; i < tracks.size(); i++) {
                tracks[i].header = "Album " + std::to_string(i / 10);
                tracks[i].length = 200;
            }
            const GroupSpec spec = specOf(false, true);
            const DisplayPolicy p = policyOf(0, false, 0, 22);
            FakeSource windowSource(tracks);
            const GroupLayoutPtr window = detectWindow(windowSource, spec, 805, 30, 30);
            FakeSource wholeSource(tracks);
            const GroupLayoutPtr whole = detectFull(wholeSource, spec, nullptr);
            PlaylistLayoutModel *model = modelOf(deriveDisplayLayout(*window, p, 3), p);
            PlaylistSelectionModel *selection = [[PlaylistSelectionModel alloc] initWithLayout:model];

            constexpr NSInteger kTrack = 805;
            constexpr CGFloat kIntoRow = 3;
            [selection addIndexesInRange:NSMakeRange(800, 10)];
            [selection pressPlaylistIndex:kTrack track:@"the pressed track"];
            [selection holdClickOnPress];
            const NSInteger rowAtPress = [model rowForPlaylistIndex:kTrack];
            const NSInteger dropRowBefore = [model dropPositionNearY:yOfTrack(model, kTrack) + kIntoRow radius:32];
            CHECK_EQ([model insertionPlaylistIndexForDropRow:dropRowBefore], kTrack, "before: a drop goes before the track");

            applyTo(model, deriveDisplayLayout(*whole, p));
            CHECK([model rowForPlaylistIndex:kTrack] != rowAtPress, "the correction renumbers it");
            CHECK([model playlistIndexForRow:rowAtPress] != kTrack, "so its old row is another place");

            CHECK([selection commitHeldClick], "the mouse comes up");
            CHECK_EQ(selection.selectedIndices.count, 1, "one track");
            CHECK([selection.selectedIndices containsIndex:kTrack], "the one that was under the mouse");
            CHECK_EQ(selection.pressedPlaylistIndex, kTrack, "and a double-click's track is that one, not its old row's");
            CHECK([model rowForPlaylistIndex:selection.pressedPlaylistIndex] != rowAtPress, "found at its row now");

            const NSInteger dropRowAfter = [model dropPositionNearY:yOfTrack(model, kTrack) + kIntoRow radius:32];
            CHECK_EQ([model insertionPlaylistIndexForDropRow:dropRowAfter], kTrack, "asked again, a drop goes where the mouse is");
            CHECK([model insertionPlaylistIndexForDropRow:dropRowBefore] != kTrack, "the row from before would go elsewhere");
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
            CHECK(d.groupStarts.count > 24000, "as many groups as K 2 makes");
            PlaylistLayoutModel *model = modelOf(d, p);
            for (NSInteger i = 48900; i < 49100; i++) {
                CHECK_EQ([model playlistIndexForRow:[model rowForPlaylistIndex:i]], i, "row mapping, deep");
            }
            CHECK_EQ([model playlistIndexForRow:[model rowForPlaylistIndex:0]], 0, "the first track");
            CHECK_EQ([model playlistIndexForRow:[model rowForPlaylistIndex:49999]], 49999, "the last track");
            const NSInteger row = [model rowForPlaylistIndex:49000];
            CHECK([model isGroupDetected:[model groupIndexForRow:row]], "the target's group is real");
        }
    }
    TEST_MAIN_END();
}
