//
//  PlaylistLayoutModelTests.mm
//  foo_simplaylist_mac
//
//  The layout model as AppKit code asks it, over LayoutModel (its own tests have the arithmetic): the lists go in as
//  arrays or as a whole layout and come out as arrays, "none" is NSNotFound or nil, and an array over a list reads as any other.
//

// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import "../src/Core/GroupLists.h"
#import "../src/Core/PlaylistLayoutModel.h"
#import "TestHarness.h"

using namespace simplaylist;

namespace {

// 12 tracks in groups of 5 and 7, the second with a subgroup at 8 and two rows of padding.
PlaylistLayoutModel *arraysIn() {
    PlaylistLayoutModel *m = [[PlaylistLayoutModel alloc] init];
    m.rowHeight = 20;
    m.headerHeight = 30;
    m.itemCount = 12;
    m.groupStarts = @[@0, @5];
    m.groupPaddingRows = @[@0, @2];
    m.subgroupStarts = @[@8];
    m.subgroupHeaders = @[@"Disc 2"];
    m.subgroupCountPerGroup = @[@0, @1];
    [m rebuildPaddingCache];
    [m rebuildSubgroupRowCache];
    return m;
}

void checkAnswers(PlaylistLayoutModel *m) {
    // Header, 5 tracks, header, 3 tracks, subgroup header, 4 tracks, 2 padding rows.
    CHECK_EQ([m rowCount], 17, "every row");
    CHECK_EQ([m totalRowsInGroup:1], 11, "a group's rows");
    CHECK_EQ([m cumulativePaddingBeforeGroup:1], 0, "padding before");
    CHECK_EQ([m groupIndexForRow:7], 1, "a row's group");
    CHECK_EQ([m rowForGroupHeader:1], 6, "a header's row");
    CHECK([m isRowGroupHeader:6] && ![m isRowGroupHeader:7], "header rows");
    CHECK([m isRowPaddingRow:15] && ![m isRowPaddingRow:14], "padding rows");
    CHECK_EQ([m playlistIndexForRow:11], 8, "a row's track");
    CHECK_EQ([m playlistIndexForRow:6], -1, "a header has none");
    CHECK_EQ([m rowForPlaylistIndex:8], 11, "a track's row");
    CHECK(NSEqualRanges([m playlistIndexRangeForGroup:1], NSMakeRange(5, 7)), "a group's tracks");
    CHECK([m playlistIndexRangeForGroup:2].location == NSNotFound, "no such group");
    CHECK_EQ([m subgroupCountBeforePlaylistIndex:9], 1, "subgroups before");
    CHECK([m hasSubgroupAtPlaylistIndex:8] && ![m hasSubgroupAtPlaylistIndex:7], "a subgroup's track");
    CHECK([m isRowSubgroupHeader:10] && ![m isRowSubgroupHeader:9], "subgroup rows");
    CHECK([[m subgroupHeaderForRow:10] isEqualToString:@"Disc 2"], "its text");
    CHECK([m subgroupHeaderForRow:9] == nil, "none on a track");
    CHECK_EQ([m rowForSubgroupAtPlaylistIndex:8], 10, "a subgroup's row");
    CHECK_DOUBLE_EQ([m heightForRow:0], 30, "a header's height");
    CHECK_DOUBLE_EQ([m yOffsetForRow:7], 160, "a row's place");
    CHECK_DOUBLE_EQ([m totalContentHeightCached], 360, "all of it");
    CHECK_DOUBLE_EQ([m pixelHeightForGroup:0], 130, "a group's height");
    CHECK_EQ([m rowAtPoint:NSMakePoint(999, 165)], 7, "a point's row, by y alone");
    CHECK_EQ([m dropPositionNearY:0 radius:5], 1, "a drop goes before a track");
    CHECK_EQ([m insertionPlaylistIndexForDropRow:6], 5, "over a header, before its first track");
    CHECK_EQ([m insertionPlaylistIndexForDropRow:17], -1, "past the end, appended");
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "arrays in";
            PlaylistLayoutModel *m = arraysIn();
            checkAnswers(m);
            CHECK([m.groupStarts isEqualToArray:(@[@0, @5])], "starts");
            CHECK([m.groupPaddingRows isEqualToArray:(@[@0, @2])], "padding");
            CHECK([m.subgroupStarts isEqualToArray:@[@8]], "subgroup starts");
            CHECK([m.subgroupHeaders isEqualToArray:@[@"Disc 2"]], "subgroup headers");
            CHECK([m.subgroupCountPerGroup isEqualToArray:(@[@0, @1])], "subgroup counts");
            CHECK([m isGroupDetected:1], "all detected unless set");
            m.detectedGroupRange = NSMakeRange(1, 1);
            CHECK(NSEqualRanges(m.detectedGroupRange, NSMakeRange(1, 1)), "the range set");
            CHECK(![m isGroupDetected:0] && [m isGroupDetected:1], "the range asked");
            CHECK(NSEqualRanges([m detectedPartOfGroupRange:NSMakeRange(0, 2)], NSMakeRange(1, 1)), "and cut to");
        }
        {
            g_context = "a layout in";
            DisplayLayout d;
            d.itemCount = 12;
            d.groupStarts = {0, 5};
            d.groupHeaders = {"A", "B"};
            d.groupPaddingRows = {0, 2};
            d.subgroupStarts = {8};
            d.subgroupHeaders = {"Disc 2"};
            d.subgroupCountPerGroup = {0, 1};
            d.detectedGroups = {0, 2};
            PlaylistLayoutModel *m = [[PlaylistLayoutModel alloc] init];
            m.rowHeight = 20;
            m.headerHeight = 30;
            [m setDisplayLayout:d];
            [m rebuildPaddingCache];
            [m rebuildSubgroupRowCache];
            checkAnswers(m);
            CHECK_EQ(m.itemCount, 12, "the count");
            CHECK(NSEqualRanges(m.detectedGroupRange, NSMakeRange(0, 2)), "the detected groups");
        }
        {
            g_context = "an array over a list";
            NSArray<NSNumber *> *numbers = nil;
            {
                const SharedList<int64_t> list = {3, 1, 2};
                numbers = arrayOf(list);
            }
            CHECK_EQ(numbers.count, 3, "outlives the list it came from");
            CHECK([numbers isEqualToArray:(@[@3, @1, @2])] && [(@[@3, @1, @2]) isEqualToArray:numbers], "equal to a plain one");
            CHECK([numbers containsObject:@1] && ![numbers containsObject:@9], "searched");
            NSInteger sum = 0;
            for (NSNumber *n in numbers) sum = sum * 10 + n.integerValue;
            CHECK_EQ(sum, 312, "enumerated in order");
            CHECK([[numbers copy] isEqualToArray:numbers], "copied");
            bool threw = false;
            @try {
                (void)numbers[3];
            } @catch (NSException *) {
                threw = true;
            }
            CHECK(threw, "past the end throws, as any array does");
            NSArray<NSString *> *texts = arrayOf(SharedList<std::string>{"M\xc3\xa1j", "\xff", ""});
            CHECK([texts isEqualToArray:(@[@"M\u00e1j", @"", @""])], "texts, one that isn't UTF-8 empty");
            NSArray<NSString *> *marked = arrayOf(SharedList<std::string>{"\xEF\xBB\xBFx", "\xEF\xBB\xBF"});
            CHECK_EQ(marked[0].length, 2, "a byte order mark in a text stays");
            CHECK([marked[0] characterAtIndex:0] == 0xFEFF && [marked[0] characterAtIndex:1] == 'x', "in front of the rest");
            CHECK_EQ(marked[1].length, 1, "and one alone");
            CHECK(textList(marked) == SharedList<std::string>({"\xEF\xBB\xBFx", "\xEF\xBB\xBF"}), "and back");
            CHECK_EQ(arrayOf(SharedList<double>{}).count, 0, "none");
            CHECK(indexList(numbers) == SharedList<int64_t>({3, 1, 2}) && indexList(nil).empty(), "and back");
            CHECK(textList(@[@"M\u00e1j"]) == SharedList<std::string>({"M\xc3\xa1j"}), "texts and back");
            CHECK(secondsList(@[@1.5]) == SharedList<double>({1.5}), "seconds and back");
        }
    }
    TEST_MAIN_END();
}
