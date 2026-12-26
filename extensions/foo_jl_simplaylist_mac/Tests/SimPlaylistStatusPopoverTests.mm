//
//  SimPlaylistStatusPopoverTests.mm
//  foo_simplaylist_mac
//
//  The status pill's popover (p9s-design section 4, S4; D9, D10) with no window and no SDK: its rows from a provider's
//  items (glyph, title, detail, progress, the time line with the clock in en_GB and UTC at a fixed now, the bar, what
//  VoiceOver reads), the message with no items, the cap at 100 rows with "and N more", its size, the table's set-up
//  (no header, no selection, 36-point rows), a reload that keeps the scroll offset, a row's cell drawn into a bitmap in
//  light and dark (the state's glyph colour, the bar, the text's columns), the clock text, the open flag and the
//  delegate's one close per open through a test subclass that opens with no window, AppKit's popover refusing to open
//  with none, and a weak delegate. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistStatusPopover.mm src/UI/SimPlaylistStatusPill.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacText.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistStatusPopover.h"
#import "../../../shared/UIStyles.h"

#include <algorithm>
#include <string>
#include <vector>

using namespace fixtures;
using simplaylist::status::Item;
using simplaylist::status::State;

// What the popover tells its delegate.
@interface PopoverRecorder : NSObject <SimPlaylistStatusPopoverDelegate>
@property (nonatomic) NSInteger closes;
@end

@implementation PopoverRecorder
- (void)statusPopoverDidClose:(SimPlaylistStatusPopover *)popover {
    _closes++;
}
@end

// AppKit's part replaced, as there is no window to show a popover in: the rest is the class's own.
@interface WindowlessPopover : SimPlaylistStatusPopover
@property (nonatomic) NSInteger presents;
@property (nonatomic) NSInteger dismisses;
@end

@implementation WindowlessPopover
- (BOOL)canPresentRelativeToView:(NSView *)view {
    return !view.isHiddenOrHasHiddenAncestor;
}
- (void)presentRelativeToView:(NSView *)view {
    _presents++;
}
- (void)dismiss {
    _dismisses++;
}
@end

@interface SimPlaylistStatusPopover (TestAccess)
- (void)popoverDidClose:(NSNotification *)notification;
@end

namespace {

// 2026-11-23 14:30:00 UTC, and times on that day and the day before, in epoch ms.
const int64_t kNowMs = 1795444200000;
const int64_t kAt1403 = kNowMs - 27 * 60 * 1000;
const int64_t kAt1405m10 = kAt1403 + (2 * 60 + 10) * 1000;
const int64_t kYesterday2359 = kNowMs - (14 * 60 + 31) * 60 * 1000;

SimPlaylistStatusPopover *fixedPopover(Class popoverClass = Nil) {
    SimPlaylistStatusPopover *popover = [[(popoverClass ?: [SimPlaylistStatusPopover class]) alloc] init];
    popover.locale = [NSLocale localeWithLocaleIdentifier:@"en_GB"];
    popover.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    popover.fixedNow = [NSDate dateWithTimeIntervalSince1970:kNowMs / 1000.0];
    return popover;
}

Item item(const char *title, State state, const char *detail = "", uint32_t done = 0, uint32_t total = 0,
          int64_t startedMs = 0, int64_t endedMs = 0) {
    Item i;
    i.title = title;
    i.detail = detail;
    i.state = state;
    i.done = done;
    i.total = total;
    i.startedMs = startedMs;
    i.endedMs = endedMs;
    return i;
}

std::vector<Item> numbered(size_t count, const char *prefix = "Operation") {
    std::vector<Item> items;
    for (size_t i = 0; i < count; i++) {
        items.push_back(item((std::string(prefix) + " " + std::to_string(i)).c_str(), State::Queued));
    }
    return items;
}

bool same(NSString *a, NSString *b) {
    return [a isEqualToString:b];
}

std::string text(NSString *s) {
    return s.UTF8String ?: "";
}

const char *appearanceLabel(NSAppearanceName name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] ? "dark" : "light";
}

void testEmpty() {
    g_context = "no items";
    SimPlaylistStatusPopover *popover = fixedPopover();
    CHECK_EQ(popover.rows.count, 1, "one row to start with");
    CHECK(popover.rows[0].message, "a message");
    CHECK(same(popover.rows[0].title, @"No operations to show."), "that says there's nothing");
    CHECK(same(popover.rows[0].accessibilityText, @"No operations to show."), "and VoiceOver reads it");
    CHECK(NSEqualSizes(popover.contentSize, NSMakeSize(340, 48)), "340 wide, one row's 36 and 12");
    [popover setItems:{}];
    CHECK_EQ(popover.rows.count, 1, "set empty: the same");
    CHECK(same(popover.rows[0].title, @"No operations to show."), "the message");
    CHECK_EQ(popover.tableView.numberOfRows, 1, "the table has its row");
}

void testRows() {
    g_context = "rows";
    SimPlaylistStatusPopover *popover = fixedPopover();
    [popover setItems:{
        item("Scanning", State::Running, "Music/Inbox", 3, 10, kAt1403),
        item("Import", State::Queued),
        item("Tagging", State::Succeeded, "12 files", 12, 12, kAt1403, kAt1405m10),
        item("Dry run", State::Failed, "Timed out", 0, 0, kYesterday2359 - 65000, kYesterday2359),
        item("Waiting", State::Running),
    }];
    NSArray<SimPlaylistStatusRow *> *rows = popover.rows;
    CHECK_EQ(rows.count, 5, "one row an item, in the provider's order");
    CHECK(NSEqualSizes(popover.contentSize, NSMakeSize(340, 5 * 36 + 12)), "rows x 36 + 12");

    SimPlaylistStatusRow *running = rows[0];
    CHECK(!running.message, "an item's row");
    CHECK(same(running.glyph, @"◐"), "running: circle left half");
    CHECK(same(running.title, @"Scanning") && same(running.detail, @"Music/Inbox"), "title and detail");
    CHECK(same(running.progress, @"3/10"), ("progress: " + text(running.progress)).c_str());
    CHECK(same(running.time, @"Started 14:03"), ("the start's clock time: " + text(running.time)).c_str());
    CHECK_FLOAT_EQ(running.barFraction, 0.3, "a bar at 3/10");
    CHECK(same(running.accessibilityText, @"Scanning, Music/Inbox, Running, 3/10, Started 14:03"),
          ("title, detail, state, progress, time: " + text(running.accessibilityText)).c_str());

    SimPlaylistStatusRow *queued = rows[1];
    CHECK(same(queued.glyph, @"○"), "queued: circle open");
    CHECK(same(queued.time, @"Queued"), "no time: the state word");
    CHECK(queued.progress.length == 0, "no total: no progress");
    CHECK(queued.barFraction < 0, "and no bar");
    CHECK(same(queued.accessibilityText, @"Import, Queued"), ("said once: " + text(queued.accessibilityText)).c_str());

    SimPlaylistStatusRow *done = rows[2];
    CHECK(same(done.glyph, @"✓"), "succeeded: check");
    CHECK(same(done.time, @"Done 14:05 · 2:10"), ("the end and the duration: " + text(done.time)).c_str());
    CHECK_FLOAT_EQ(done.barFraction, 1.0, "a full bar");

    SimPlaylistStatusRow *failed = rows[3];
    CHECK(same(failed.glyph, @"✕"), "failed: cross");
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_GB"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    formatter.dateStyle = NSDateFormatterShortStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    NSString *yesterday = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:kYesterday2359 / 1000.0]];
    CHECK(same(failed.time, [NSString stringWithFormat:@"Failed %@ · 1:05", yesterday]),
          ("not today: the date too: " + text(failed.time)).c_str());
    CHECK([failed.time containsString:@"22/11/2026"] && [failed.time containsString:@"23:59"], "the day before, 23:59");

    CHECK(same(rows[4].time, @"Running"), "running with no start: the state word");
    CHECK(same(rows[4].accessibilityText, @"Waiting, Running"), "said once");
}

void testCap() {
    g_context = "100 rows at most";
    SimPlaylistStatusPopover *popover = fixedPopover();
    [popover setItems:numbered(100)];
    CHECK_EQ(popover.rows.count, 100, "100 items: 100 rows");
    CHECK(!popover.rows.lastObject.message, "all of them items");
    CHECK_DOUBLE_EQ(popover.contentSize.height, 360, "360 high at most");
    [popover setItems:numbered(101)];
    CHECK_EQ(popover.rows.count, 100, "101: still 100 rows");
    CHECK(same(popover.rows[98].title, @"Operation 98"), "99 items");
    CHECK(popover.rows.lastObject.message, "then a message");
    CHECK(same(popover.rows.lastObject.title, @"and 2 more"), "for the other 2");
    [popover setItems:numbered(150)];
    CHECK(same(popover.rows.lastObject.title, @"and 51 more"), "150: and 51 more");
    CHECK(same(popover.rows.lastObject.accessibilityText, @"and 51 more"), "read as it shows");
    CHECK_EQ(popover.tableView.numberOfRows, 100, "the table's rows");
    [popover setItems:numbered(9)];
    CHECK_DOUBLE_EQ(popover.contentSize.height, 9 * 36 + 12, "and back down");
    CHECK(NSEqualSizes(popover.scrollView.frame.size, popover.contentSize), "the content takes the size");
}

void testTable() {
    g_context = "table";
    SimPlaylistStatusPopover *popover = fixedPopover();
    NSTableView *table = popover.tableView;
    CHECK(table.headerView == nil, "no header");
    CHECK_DOUBLE_EQ(table.rowHeight, 36, "36-point rows");
    CHECK_EQ(table.selectionHighlightStyle, NSTableViewSelectionHighlightStyleNone, "no selection highlight");
    CHECK(![table.delegate tableView:table shouldSelectRow:0], "and no row can be selected");
    CHECK(table.enclosingScrollView == popover.scrollView, "in the popover's scroll view");
    CHECK(!popover.scrollView.drawsBackground, "which draws no background over the popover's");
    CHECK(table.dataSource == (id)popover && table.delegate == (id)popover, "the popover feeds it");
}

void testReloadKeepsOffset() {
    g_context = "reload";
    SimPlaylistStatusPopover *popover = fixedPopover();
    [popover setItems:numbered(50)];
    NSTableView *table = popover.tableView;
    CHECK_EQ(table.numberOfRows, 50, "50 rows");
    CHECK_DOUBLE_EQ(NSHeight(table.frame), 50 * 36, "the document's height");
    NSClipView *clip = popover.scrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, 300)];
    [popover.scrollView reflectScrolledClipView:clip];
    CHECK_DOUBLE_EQ(clip.bounds.origin.y, 300, "scrolled to 300");
    [popover setItems:numbered(50, "Renamed")];
    CHECK_DOUBLE_EQ(clip.bounds.origin.y, 300, "a refresh keeps the scroll offset");
    NSView *cell = [table.delegate tableView:table viewForTableColumn:table.tableColumns[0] row:10];
    CHECK(same(cell.accessibilityLabel, @"Renamed 10, Queued"), ("with the new rows: " + text(cell.accessibilityLabel)).c_str());
}

void testCells() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("cells, ") + appearanceLabel(appearance);
        SimPlaylistStatusPopover *popover = fixedPopover();
        [popover setItems:{
            item("Tagging", State::Succeeded, "12 files", 12, 12, kAt1403, kAt1405m10),
            item("Dry run", State::Failed, "Timed out"),
            item("Import", State::Queued, "Waiting for the scan"),
        }];
        NSTableView *table = popover.tableView;
        auto cellAt = [&](NSInteger row) {
            NSView *cell = [table.delegate tableView:table viewForTableColumn:table.tableColumns[0] row:row];
            [cell setFrameSize:NSMakeSize(340, 36)];
            return cell;
        };
        NSView *done = cellAt(0);
        CHECK(done.isAccessibilityElement, "a row is an element");
        CHECK(same(done.accessibilityLabel, @"Tagging, 12 files, Done, 12/12, Done 14:05 · 2:10"),
              ("labelled as its row: " + text(done.accessibilityLabel)).c_str());

        // Over nothing: the popover draws the background. The glyph's 16-point slot from x 12; the title and the detail
        // from x 34; the right column ending 12 in; the bar 2 above the bottom, from 12 to 328.
        const Bitmap doneBits = drawSlice(done, NSMakeRect(0, 0, 340, 36), appearance);
        const RGBA green = resolved([NSColor systemGreenColor], appearance);
        int greenGlyph = 0;
        for (CGFloat y = 4; y < 32; y++) {
            for (CGFloat x = 12; x < 28; x++) greenGlyph += sameRGB(doneBits.at(x, y), green, 40) ? 1 : 0;
        }
        CHECK(greenGlyph > 3, "succeeded: a green glyph");
        CHECK(opaqueCount(doneBits, 34, 2, 120, 16) > 30, "the title");
        CHECK(opaqueCount(doneBits, 34, 17, 120, 31) > 20, "the detail under it");
        CHECK(opaqueCount(doneBits, 240, 2, 328, 31) > 30, "the right column");
        CHECK(opaqueCount(doneBits, 329, 0, 340, 36) == 0, "nothing in the right inset");
        CHECK(sameRGB(doneBits.at(100, 33), green, 3) && doneBits.at(100, 33).a > 250, "a full green bar");
        CHECK(opaqueCount(doneBits, 0, 35, 340, 36) == 0, "under it, nothing");

        const Bitmap failedBits = drawSlice(cellAt(1), NSMakeRect(0, 0, 340, 36), appearance);
        const RGBA red = resolved([NSColor systemRedColor], appearance);
        int redGlyph = 0;
        for (CGFloat y = 4; y < 32; y++) {
            for (CGFloat x = 12; x < 28; x++) redGlyph += sameRGB(failedBits.at(x, y), red, 40) ? 1 : 0;
        }
        CHECK(redGlyph > 3, "failed: a red glyph");
        CHECK(opaqueCount(failedBits, 12, 32, 328, 34) == 0, "no total: no bar");

        const Bitmap queuedBits = drawSlice(cellAt(2), NSMakeRect(0, 0, 340, 36), appearance);
        CHECK(opaqueCount(queuedBits, 34, 17, 200, 31) > 20, "a queued row's detail");

        g_context = std::string("message cell, ") + appearanceLabel(appearance);
        [popover setItems:{}];
        NSView *message = cellAt(0);
        const Bitmap messageBits = drawSlice(message, NSMakeRect(0, 0, 340, 36), appearance);
        CHECK(opaqueCount(messageBits, 100, 8, 240, 28) > 30, "the message in the middle");
        CHECK(opaqueCount(messageBits, 0, 0, 60, 36) == 0, "not from the left");
        CHECK(same(message.accessibilityLabel, @"No operations to show."), "read as it shows");

        const Bitmap again = drawSlice(message, NSMakeRect(0, 0, 340, 36), appearance);
        CHECK(again.bytes == messageBits.bytes, "the same bytes twice");
    }
}

void testClockText() {
    g_context = "clock";
    SimPlaylistStatusPopover *popover = fixedPopover();
    CHECK(same([popover clockText:kAt1403], @"14:03"), "today: the time");
    CHECK([[popover clockText:kYesterday2359] containsString:@"22/11/2026"], "the day before: its date too");
    popover.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"];
    CHECK(same([popover clockText:kAt1403], @"23:03"), "in the time zone set");
    popover.locale = nil;
    popover.timeZone = nil;
    CHECK(popover.locale != nil && popover.timeZone != nil, "nil puts back the user's and the system's");
}

void testShowAndClose() {
    g_context = "AppKit's popover, no window";
    {
        SimPlaylistStatusPopover *popover = fixedPopover();
        PopoverRecorder *recorder = [[PopoverRecorder alloc] init];
        popover.delegate = recorder;
        NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 20)];
        CHECK(![popover showRelativeToView:view], "a view in no window: not shown");
        CHECK(!popover.shown, "not open");
        [popover close];
        CHECK_EQ(recorder.closes, 0, "and a close says nothing");
    }

    g_context = "open and close";
    WindowlessPopover *popover = (WindowlessPopover *)fixedPopover([WindowlessPopover class]);
    PopoverRecorder *recorder = [[PopoverRecorder alloc] init];
    popover.delegate = recorder;
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 80, 20)];
    CHECK([popover showRelativeToView:view], "shown");
    CHECK(popover.shown, "open");
    CHECK([popover showRelativeToView:view], "shown again: still open");
    CHECK_EQ(popover.presents, 1, "shown once");
    [popover close];
    CHECK(!popover.shown, "closed");
    CHECK_EQ(popover.dismisses, 1, "dismissed");
    CHECK_EQ(recorder.closes, 1, "the delegate told");
    [popover popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:nil]];
    CHECK_EQ(recorder.closes, 1, "AppKit's notice after it changes nothing");
    [popover close];
    CHECK_EQ(popover.dismisses, 1, "closed already: nothing");

    g_context = "AppKit closes it";
    [popover showRelativeToView:view];
    [popover popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:nil]];
    CHECK(!popover.shown, "closed");
    CHECK_EQ(recorder.closes, 2, "told once");
    CHECK_EQ(popover.dismisses, 1, "nothing dismissed by hand");

    g_context = "hidden view";
    view.hidden = YES;
    CHECK(![popover showRelativeToView:view], "a hidden view: not shown");

    g_context = "weak delegate";
    __weak PopoverRecorder *weakRecorder = nil;
    @autoreleasepool {
        PopoverRecorder *other = [[PopoverRecorder alloc] init];
        weakRecorder = other;
        popover.delegate = other;
    }
    CHECK(weakRecorder == nil, "the popover doesn't keep its delegate");
    CHECK(popover.delegate == nil, "it reads nil");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testEmpty();
        testRows();
        testCap();
        testTable();
        testReloadKeepsOffset();
        testCells();
        testClockText();
        testShowAndClose();
    }
    TEST_MAIN_END();
}
