//
//  SimPlaylistViewListGoldenTests.mm
//  foo_simplaylist_mac
//
//  List's view geometry and input, pinned before phase 6 adds display styles beside it (p6-design Y2, D182). The
//  layouts are real deriveDisplayLayout output for the policy displayPolicy() makes of the settings: a flat list, groups
//  with subgroups with hideSingle off and on, and a window with estimated groups around it (K 8), each at header styles
//  0-3, display sizes 0-2 and art 64 and 154, in the window-less host of Tests/ViewFixtures.h. 96 cases, two FNV-1a 64
//  checksums each:
//  - geometry: rowCount; rectForRow, the row-to-index maps and insertionPlaylistIndexForDropRow for every row up to
//    2,000, then sampled; rowAtPoint at each sampled row's edges and in a sweep of y; rowForPlaylistIndex for every
//    index up to 2,000, then sampled; the group header rows; the document size, artPixels and configuredArtSize; at
//    sampled scroll positions in the hosted scroll view, anchorIndex:offset:, offsetOfPlaylistIndex:, the visible rect,
//    artColumnRectInView and dropRowForInfo: through the fake NSDraggingInfo; and the viewport's scrolls by index.
//  - input: the selection, focus and scroll after each event, for synthesized keys
//    (arrows, Page, Home and End with and without Shift; Return, Space, Q, Delete,
//    Cmd+A) and mouse events sent straight to mouseDown: and mouseUp: with no window: on a group header, the group
//    column and track rows, with Cmd, Shift, a double-click and Ctrl. A plain click is checked to select its track, so
//    the mouse is known to reach the view.
//  - art at 2x: with no window the scale is given as 1, so the geometry checksum has artPixels and
//    artColumnRectInView at a backing scale of 1 only. A third checksum per case takes them again, at the geometry
//    checksum's scroll positions, from a test-only subclass whose artScale is 2, as on a Retina display.
//  Each checksum is compared with the tables below, recorded on c624231's product code; a mismatch names the case. They
//  pin List: re-recording them takes a logged decision (p6-design C1). SPL_GOLDEN_RECORD=1 prints the tables instead of
//  comparing them; SPL_GOLDEN_DUMP=<case> prints the lines a case's input checksum is taken over. Header styles 0 and 1
//  share every checksum, as their rows are the same and only the header's text moves; a flat list's don't change with
//  the header style but for style 2's cover size. Run by Scripts/build.sh.
//
// TEST_LIBS: panel
//

#import "HostedView.h"
#import "TestHarness.h"
#import "../../../shared/UIStyles.h"

#include <algorithm>
#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

using namespace fixtures;

namespace {

// "-" for none, else "a-b,c" with each range's last index.
NSString *rangesOf(NSIndexSet *set) {
    NSMutableString *text = [NSMutableString string];
    [set enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        if (text.length > 0) [text appendString:@","];
        if (range.length == 1) {
            [text appendFormat:@"%lu", (unsigned long)range.location];
        } else {
            [text appendFormat:@"%lu-%lu", (unsigned long)range.location, (unsigned long)(NSMaxRange(range) - 1)];
        }
    }];
    return text.length > 0 ? text : @"-";
}

}  // namespace

// The view's next responder: a key the view passes up goes into the same log, and no further (so no NSBeep).
@interface PassedUpRecorder : NSResponder
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@end

@implementation PassedUpRecorder
- (void)keyDown:(NSEvent *)event {
    [_log addObject:[NSString stringWithFormat:@"passedUp %u", (unsigned)event.keyCode]];
}
@end

namespace {

#pragma mark - The checksum

struct Fnv1a {
    uint64_t value = 14695981039346656037ull;

    void bytes(const void *data, size_t count) {
        const uint8_t *p = static_cast<const uint8_t *>(data);
        for (size_t i = 0; i < count; i++) {
            value ^= p[i];
            value *= 1099511628211ull;
        }
    }
    void integer(long long v) { bytes(&v, sizeof v); }
    // Exact, bit for bit, but -0 and 0 are one value.
    void real(double v) {
        if (v == 0) v = 0;
        uint64_t bits = 0;
        std::memcpy(&bits, &v, sizeof bits);
        bytes(&bits, sizeof bits);
    }
    void rect(NSRect r) {
        real(r.origin.x);
        real(r.origin.y);
        real(r.size.width);
        real(r.size.height);
    }
    void text(NSString *s) {
        const char *utf8 = s.UTF8String;
        bytes(utf8, std::strlen(utf8));
        const char newline = '\n';
        bytes(&newline, 1);
    }
};

#pragma mark - The cases

const NSSize kVisible = NSMakeSize(500, 320);
const CGFloat kBaseGroupColumn = 80;  // The default; art 154 widens it to 166, as the loader's fit does.

// Group sizes in turn: short groups get padding rows for the cover, long ones none.
const NSInteger kGroupSizes[] = {1, 2, 3, 5, 8, 12, 20, 4, 6, 9, 15, 2, 30, 7, 1, 10, 3, 11};
const size_t kGroupSizeCount = sizeof(kGroupSizes) / sizeof(kGroupSizes[0]);

// Groups from begin to end, the last cut at end, as detection gives them for that range. Subgroups by group number in
// turn: none; one at the group's start (a single subgroup, which hideSingle hides); two, at the start and the middle;
// two from the second track on, as with the first subgroup's header off.
simplaylist::GroupLayout detectedGroups(size_t itemCount, NSInteger begin, NSInteger end) {
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    std::vector<int64_t> subgroupStarts;
    std::vector<std::string> subgroupHeaders;
    size_t g = 0;
    for (NSInteger start = begin; start < end; g++) {
        const NSInteger size = std::min(kGroupSizes[g % kGroupSizeCount], end - start);
        starts.push_back(start);
        headers.push_back("Album " + std::to_string(g));
        std::vector<NSInteger> subgroups;
        switch (g % 4) {
            case 1:
                subgroups = {start};
                break;
            case 2:
                if (size >= 2) {
                    subgroups = {start, start + size / 2};
                } else {
                    subgroups = {start};
                }
                break;
            case 3:
                if (size >= 4) subgroups = {start + 1, start + size / 2};
                break;
            default:
                break;
        }
        for (size_t k = 0; k < subgroups.size(); k++) {
            subgroupStarts.push_back(subgroups[k]);
            subgroupHeaders.push_back("Disc " + std::to_string(k + 1));
        }
        start += size;
    }
    simplaylist::GroupLayout raw =
        simplaylist::makeGroupLayout(itemCount, (size_t)end, starts, headers, subgroupStarts, subgroupHeaders);
    raw.detectedBegin = (size_t)begin;
    return raw;
}

struct Kind {
    const char *name;
    simplaylist::GroupLayout raw;
    bool hideSingle;
    size_t estimatedK;
};

std::vector<Kind> kinds() {
    return {
        {"flat", simplaylist::flatLayout(3000), false, 0},
        {"grouped", detectedGroups(3000, 0, 3000), false, 0},
        {"grouped-hide1", detectedGroups(3000, 0, 3000), true, 0},
        // Detection covered [1500, 2100) of 4,000: estimated groups of 8 around it.
        {"window", detectedGroups(4000, 1500, 2100), false, 8},
    };
}

struct Case {
    std::string name;
    simplaylist::SimPlaylistSettings settings;
    simplaylist::DisplayLayout display;
    CGFloat groupColumnWidth = 0;
};

// The settings as the loader works them out for these choices, the rest at their defaults.
simplaylist::SimPlaylistSettings caseSettings(long headerStyle, long displaySize, double art, bool hideSingle) {
    simplaylist::SimPlaylistSettings s;
    s.displaySize = displaySize;
    s.inlineSpacing = headerStyle < 2 ? 0 : 1;  // Golden captures predate Inset.
    s.headerStyle = headerStyle;
    s.rowHeight = fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(displaySize));
    s.headerHeight = simplaylist::groupHeaderHeight(s.rowHeight, headerStyle, s.groupHeaderSpacing);
    s.albumArtSize = art;
    s.hideSingleSubgroup = hideSingle;
    return s;
}

std::vector<Case> allCases() {
    std::vector<Case> cases;
    for (const Kind &kind : kinds()) {
        for (long headerStyle = 0; headerStyle <= 3; headerStyle++) {
            for (long displaySize = 0; displaySize <= 2; displaySize++) {
                for (double art : {64.0, 154.0}) {
                    Case c;
                    char name[96];
                    std::snprintf(name, sizeof name, "%s/h%ld/d%ld/a%d", kind.name, headerStyle, displaySize, (int)art);
                    c.name = name;
                    c.settings = caseSettings(headerStyle, displaySize, art, kind.hideSingle);
                    c.display = simplaylist::deriveDisplayLayout(kind.raw, simplaylist::displayPolicy(c.settings),
                                                                 kind.estimatedK);
                    c.groupColumnWidth = (CGFloat)simplaylist::groupColumnWidthFittingArt(kBaseGroupColumn, art);
                    cases.push_back(c);
                }
            }
        }
    }
    return cases;
}

// A view as its panel sets one up, with a recorder of what it passes up.
struct LoggedHost {
    HostedView host;
    NSMutableArray<NSString *> *log = [NSMutableArray array];
    PassedUpRecorder *passedUp = nil;
};

LoggedHost loggedHost(const Case &c, double scale = 1) {
    LoggedHost logged;
    logged.host = hostedView(kVisible, c.settings, nil, scale);
    logged.passedUp = [[PassedUpRecorder alloc] init];
    logged.passedUp.log = logged.log;
    logged.host.view.nextResponder = logged.passedUp;
    logged.host.view.groupColumnWidth = c.groupColumnWidth;
    [logged.host.view applyDisplayLayout:c.display];
    return logged;
}

// The host's selection.
std::string chosen() { return panel_fixture::chosen(0); }

// Every one of [0, min(count, dense)), then every stride-th, and the last.
std::vector<NSInteger> sampled(NSInteger count, NSInteger dense, NSInteger stride) {
    std::vector<NSInteger> values;
    for (NSInteger i = 0; i < count && i < dense; i++) values.push_back(i);
    for (NSInteger i = dense; i < count; i += stride) values.push_back(i);
    if (count > dense && values.back() != count - 1) values.push_back(count - 1);
    return values;
}

// Where the viewport is read, down a list whose clip can go to maxY: the top, off whole points, a quarter, a half, three
// quarters, the end and past it.
std::vector<CGFloat> scrollPositions(CGFloat maxY) {
    return {0, 0.5, 37.25, maxY * 0.25, maxY * 0.5 + 0.75, maxY * 0.75 + 11, maxY - 1, maxY, maxY + 100};
}

// A point in the view, as the root view has it: with no window that's the scroll view, unflipped.
NSPoint rootPointFor(const HostedView &host, NSPoint viewPoint) {
    return NSMakePoint(viewPoint.x, host.view.viewportHeight - (viewPoint.y - clipOriginY(host)));
}

#pragma mark - Geometry

uint64_t geometryChecksum(const Case &c) {
    LoggedHost logged = loggedHost(c);
    const HostedView &host = logged.host;
    SimPlaylistPanelList *view = host.view;
    Fnv1a h;
    const std::string before = chosen();

    const NSInteger rows = view.rowCount;
    const NSInteger items = view.itemCount;
    const NSInteger groups = (NSInteger)view.at.rows().groupStarts().size();
    h.integer(rows);
    h.integer(items);
    h.integer(groups);
    h.real(view.frame.size.width);
    h.real(view.frame.size.height);
    h.real(view.viewportHeight);
    h.integer(view.artPixels);
    h.real([view configuredArtSize]);

    for (NSInteger row : sampled(rows, 2000, 37)) {
        const NSRect rect = [view rectForRow:row];
        h.rect(rect);
        h.real([view yOffsetForRow:row]);
        h.integer([view playlistIndexForRow:row]);
        h.integer([view isRowGroupHeader:row]);
        h.integer([view groupIndexForRow:row]);
        h.integer([view insertionPlaylistIndexForDropRow:row]);
        h.integer([view rowAtPoint:NSMakePoint(5, NSMinY(rect))]);
        h.integer([view rowAtPoint:NSMakePoint(5, NSMaxY(rect) - 0.25)]);
    }
    for (NSInteger row : {(NSInteger)-1, rows}) {
        h.rect([view rectForRow:row]);
        h.real([view yOffsetForRow:row]);
        h.integer([view playlistIndexForRow:row]);
        h.integer([view insertionPlaylistIndexForDropRow:row]);
    }

    // rowAtPoint across the whole height and past both ends, in about 1,500 steps.
    const CGFloat total = NSMaxY([view rectForRow:rows - 1]);
    const CGFloat step = std::max((CGFloat)13.25, (total + 46) / 1500);
    for (CGFloat y = -6; y < total + 40; y += step) h.integer([view rowAtPoint:NSMakePoint(5, y)]);

    for (NSInteger index : sampled(items, 2000, 31)) h.integer([view rowForPlaylistIndex:index]);
    h.integer([view rowForPlaylistIndex:-1]);
    h.integer([view rowForPlaylistIndex:items]);
    for (NSInteger g : sampled(groups, 500, 7)) {
        h.integer([view rowForGroupHeader:g]);
        h.integer([view isGroupDetected:g]);
    }

    // The viewport, at scroll positions down the list.
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    const CGFloat viewport = view.viewportHeight;
    const CGFloat maxY = view.frame.size.height - viewport;
    const NSInteger probes[] = {0, items / 3, items - 1};
    for (CGFloat y : scrollPositions(maxY)) {
        scrollTo(host, y);
        h.real(clipOriginY(host));
        h.rect(view.visibleRect);
        h.rect(view.artColumnRectInView);
        NSInteger anchorIndex = -7;
        double anchorOffset = 0.25;
        const BOOL found = [view anchorIndex:&anchorIndex offset:&anchorOffset];
        h.integer(found);
        h.integer(anchorIndex);
        h.real(anchorOffset);
        for (NSInteger index : probes) {
            double offset = 0.25;
            h.integer([view offsetOfPlaylistIndex:index offset:&offset]);
            h.real(offset);
        }
        // A drag over the visible rows, every 7.5 points.
        for (CGFloat dy = 0; dy < viewport; dy += 7.5) {
            const NSPoint viewPoint = NSMakePoint(c.groupColumnWidth + 30, clipOriginY(host) + dy);
            info.location = rootPointFor(host, viewPoint);
            const NSInteger dropRow = [view dropRowForInfo:info];
            h.integer(dropRow);
            h.integer([view insertionPlaylistIndexForDropRow:dropRow]);
        }
    }
    // The root point is where the view's own conversion puts it, or the drags and clicks are somewhere else.
    {
        scrollTo(host, maxY * 0.5 + 0.75);
        const NSPoint viewPoint = NSMakePoint(c.groupColumnWidth + 30, clipOriginY(host) + 101);
        const NSPoint back = [view convertPoint:rootPointFor(host, viewPoint) fromView:nil];
        CHECK(back.x == viewPoint.x && back.y == viewPoint.y, "a root point converts back to the view point it came from");
    }

    // Scrolls by playlist index, each read back from the clip.
    const NSInteger targets[] = {0, items / 2, items - 1, [view playlistIndexForRow:rows / 3]};
    for (NSInteger index : targets) {
        for (CGFloat offset : {(CGFloat)0, (CGFloat)-10.5, (CGFloat)15}) {
            [view scrollToPlaylistIndex:index pixelOffset:offset];
            h.real(clipOriginY(host));
        }
        [view scrollPlaylistIndexToCenter:index];
        h.real(clipOriginY(host));
    }
    scrollTo(host, 0);
    [view scrollRowToVisible:[view rowForPlaylistIndex:items / 2]];
    h.real(clipOriginY(host));
    [view scrollRowToVisible:0];
    h.real(clipOriginY(host));
    for (CGFloat y : {(CGFloat)-5, (CGFloat)123.5, maxY + 5}) {
        [view scrollViewportToY:y];
        h.real(clipOriginY(host));
    }

    CHECK(logged.log.count == 0 && chosen() == before, "geometry alone changes nothing");
    return h.value;
}

#pragma mark - Art at 2x

// What the backing scale moves, at 2x: artPixels, and artColumnRectInView at the geometry checksum's scroll positions, with
// configuredArtSize, which doesn't move with it, to say which cover size they're for.
uint64_t art2xChecksum(const Case &c) {
    LoggedHost logged = loggedHost(c, 2);
    const HostedView &host = logged.host;
    SimPlaylistPanelList *view = host.view;
    CHECK(logged.host.window().scale() == 2, "the 2x view's art scale is 2");
    const LoggedHost plain = loggedHost(c);
    CHECK(view.artPixels > plain.host.view.artPixels, "a cover at 2x asks for more pixels than at 1x");
    Fnv1a h;
    h.integer(view.artPixels);
    h.real([view configuredArtSize]);
    const CGFloat maxY = view.frame.size.height - view.viewportHeight;
    for (CGFloat y : scrollPositions(maxY)) {
        scrollTo(host, y);
        h.real(clipOriginY(host));
        h.rect(view.artColumnRectInView);
    }
    CHECK(logged.log.count == 0, "the art's geometry passes nothing up");
    return h.value;
}

#pragma mark - Input

NSEvent *keyEvent(unichar character, unsigned short keyCode, NSEventModifierFlags modifiers) {
    NSString *characters = [NSString stringWithCharacters:&character length:1];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:modifiers
                           timestamp:0
                        windowNumber:0
                             context:nil
                          characters:characters
         charactersIgnoringModifiers:characters
                           isARepeat:NO
                             keyCode:keyCode];
}

NSEvent *mouseEvent(NSEventType type, NSPoint rootPoint, NSEventModifierFlags modifiers, NSInteger clickCount) {
    return [NSEvent mouseEventWithType:type
                              location:rootPoint
                         modifierFlags:modifiers
                             timestamp:0
                          windowNumber:0
                               context:nil
                           eventNumber:0
                            clickCount:clickCount
                              pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
}

struct Key {
    const char *label;
    unichar character;
    unsigned short keyCode;
    NSEventModifierFlags modifiers;
};

const NSEventModifierFlags kShift = NSEventModifierFlagShift;
const NSEventModifierFlags kCmd = NSEventModifierFlagCommand;
const NSEventModifierFlags kCtrl = NSEventModifierFlagControl;
const NSEventModifierFlags kArrow = NSEventModifierFlagFunction | NSEventModifierFlagNumericPad;
const NSEventModifierFlags kFunction = NSEventModifierFlagFunction;

const Key kDown = {"Down", NSDownArrowFunctionKey, 125, kArrow};
const Key kShiftDown = {"Shift+Down", NSDownArrowFunctionKey, 125, kArrow | kShift};
const Key kUp = {"Up", NSUpArrowFunctionKey, 126, kArrow};
const Key kShiftUp = {"Shift+Up", NSUpArrowFunctionKey, 126, kArrow | kShift};
const Key kLeft = {"Left", NSLeftArrowFunctionKey, 123, kArrow};
const Key kRight = {"Right", NSRightArrowFunctionKey, 124, kArrow};
const Key kPageDown = {"PageDown", NSPageDownFunctionKey, 121, kFunction};
const Key kShiftPageDown = {"Shift+PageDown", NSPageDownFunctionKey, 121, kFunction | kShift};
const Key kPageUp = {"PageUp", NSPageUpFunctionKey, 116, kFunction};
const Key kShiftPageUp = {"Shift+PageUp", NSPageUpFunctionKey, 116, kFunction | kShift};
const Key kHome = {"Home", NSHomeFunctionKey, 115, kFunction};
const Key kShiftHome = {"Shift+Home", NSHomeFunctionKey, 115, kFunction | kShift};
const Key kEnd = {"End", NSEndFunctionKey, 119, kFunction};
const Key kShiftEnd = {"Shift+End", NSEndFunctionKey, 119, kFunction | kShift};
const Key kReturn = {"Return", '\r', 36, 0};
const Key kSpace = {"Space", ' ', 49, 0};
const Key kQ = {"Q", 'q', 12, 0};
const Key kDelete = {"Delete", NSDeleteCharacter, 51, 0};
const Key kCmdA = {"Cmd+A", 'a', 0, kCmd};

struct InputRun {
    LoggedHost logged;
    const Case *c = nullptr;

    SimPlaylistPanelList *view() const { return logged.host.view; }
    NSMutableArray<NSString *> *log() const { return logged.log; }

    // What the view holds after an event, logged after whatever the event told the delegate.
    void after(NSString *what) {
        [log() addObject:[NSString stringWithFormat:@"%@ -> selection %@ focus %ld scroll %.17g", what,
                                                    rangesOf(view().selectedIndices), (long)view().focusIndex,
                                                    (double)clipOriginY(logged.host)]];
    }

    void key(const Key &k) {
        [view() keyDown:keyEvent(k.character, k.keyCode, k.modifiers)];
        hosted::haveTracks((size_t)view().itemCount);   // the rows are the case's, whatever Delete took from the playlist
        after([NSString stringWithUTF8String:k.label]);
    }

    void press(const char *label, NSPoint viewPoint, NSEventModifierFlags modifiers, NSInteger clickCount) {
        const NSPoint root = rootPointFor(logged.host, viewPoint);
        [view() mouseDown:mouseEvent(NSEventTypeLeftMouseDown, root, modifiers, clickCount)];
        after([NSString stringWithFormat:@"%s down %ld at %.17g,%.17g", label, (long)clickCount, (double)viewPoint.x,
                                         (double)viewPoint.y]);
        [view() mouseUp:mouseEvent(NSEventTypeLeftMouseUp, root, modifiers, clickCount)];
        after([NSString stringWithFormat:@"%s up %ld", label, (long)clickCount]);
    }

    void click(const char *label, NSPoint viewPoint, NSEventModifierFlags modifiers = 0) {
        press(label, viewPoint, modifiers, 1);
    }

    void doubleClick(const char *label, NSPoint viewPoint) {
        press(label, viewPoint, 0, 1);
        press(label, viewPoint, 0, 2);
    }

    // The clicks of one round, on the rows wholly in view at that scroll.
    void mouseRound(CGFloat scrollY, bool checkPlainClick) {
        scrollTo(logged.host, scrollY);
        after(@"scroll");
        const CGFloat top = clipOriginY(logged.host);
        const CGFloat bottom = top + view().viewportHeight;
        std::vector<NSInteger> tracks;
        std::vector<NSInteger> headers;
        NSInteger row = [view() rowAtPoint:NSMakePoint(5, top)];
        if (row < 0) row = 0;
        for (; row < view().rowCount; row++) {
            const NSRect rect = [view() rectForRow:row];
            if (NSMinY(rect) >= bottom) break;
            if (NSMinY(rect) < top || NSMaxY(rect) > bottom) continue;
            if ([view() playlistIndexForRow:row] >= 0) tracks.push_back(row);
            if ([view() isRowGroupHeader:row]) headers.push_back(row);
        }
        if (tracks.empty()) {
            [log() addObject:@"no track in view"];
            return;
        }
        const CGFloat contentX = c->groupColumnWidth + 40;
        const CGFloat columnX = c->groupColumnWidth / 2;
        auto at = [&](CGFloat x, NSInteger r) { return NSMakePoint(x, NSMidY([view() rectForRow:r])); };
        auto track = [&](size_t k) { return tracks[k % tracks.size()]; };

        click("track", at(contentX, track(0)));
        if (checkPlainClick) {
            const NSInteger index = [view() playlistIndexForRow:track(0)];
            CHECK([view().selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndex:(NSUInteger)index]],
                  "a plain click with no window selects the track clicked");
        }
        click("Cmd track", at(contentX, track(2)), kCmd);
        click("Shift track", at(contentX, track(4)), kShift);
        click("track in the selection", at(contentX, track(2)));
        doubleClick("double track", at(contentX, track(1)));
        click("Ctrl track", at(contentX, track(3)), kCtrl);
        if (!headers.empty()) {
            const NSInteger header = headers.front();
            click("Ctrl header", at(contentX, header), kCtrl);
            click("header", at(contentX, header));
            click("Cmd header", at(contentX, header), kCmd);
            click("Shift header", at(contentX, header), kShift);
            doubleClick("double header", at(contentX, header));
        } else {
            [log() addObject:@"no header in view"];
        }
        click("Shift column", at(columnX, track(4)), kShift);
        click("column", at(columnX, track(0)));
        click("Cmd column", at(columnX, track(3)), kCmd);
        doubleClick("double column", at(columnX, track(1)));
    }
};

uint64_t inputChecksum(const Case &c) {
    InputRun run;
    run.logged = loggedHost(c);
    int menus = 0;
    panel_fixture::g_onMenu = [&](NSMenu *) { menus++; };
    panel_fixture::state().log.clear();
    run.c = &c;

    for (const Key &k : {kDown, kDown, kShiftDown, kShiftDown, kUp, kShiftUp, kLeft, kRight, kPageDown, kShiftPageDown,
                         kPageUp, kShiftPageUp, kPageDown, kPageDown, kEnd, kShiftHome, kHome, kShiftEnd, kHome, kDown,
                         kReturn, kSpace, kQ, kDelete, kCmdA, kQ, kDelete, kShiftDown, kReturn}) {
        run.key(k);
    }

    SimPlaylistPanelList *view = run.view();
    const NSInteger middle = [view rowForPlaylistIndex:view.itemCount / 2];
    run.mouseRound(0, true);
    run.mouseRound(std::max((CGFloat)0, [run.view() yOffsetForRow:middle] - 40), false);

    for (const Key &k : {kShiftDown, kShiftDown, kReturn, kQ, kDelete, kSpace, kShiftPageUp}) run.key(k);

    // What the run has to have reached, or its checksum pins less than it says.
    NSInteger passedUp = 0;
    for (NSString *line in run.log()) if ([line hasPrefix:@"passedUp "]) passedUp++;
    const auto asked = [&](const char *call) {
        return std::any_of(panel_fixture::state().log.begin(), panel_fixture::state().log.end(),
                           [&](const std::string &line) { return line.starts_with(call); });
    };
    CHECK(asked("select "), "the run changed the host's selection");
    CHECK(asked("play "), "something was activated");
    CHECK(menus > 0, "Ctrl+click asked for the menu");
    CHECK(asked("queue ") && asked("remove ") && std::count(panel_fixture::state().log.begin(), panel_fixture::state().log.end(), "play") > 0, "Q, Delete and Space reached the host");
    CHECK(passedUp == 2, "Left and Right went up the responder chain");

    // For a mismatch: SPL_GOLDEN_DUMP=<case> prints what the input checksum is taken over.
    const char *dump = std::getenv("SPL_GOLDEN_DUMP");
    const bool dumping = dump && c.name == dump;
    Fnv1a h;
    for (NSString *line in run.log()) {
        if (![line containsString:@" -> selection "]) continue;
        h.text(line);
        if (dumping) printf("%s\n", line.UTF8String);
    }
    panel_fixture::g_onMenu = nullptr;
    return h.value;
}

#pragma mark - The table

struct Recorded {
    const char *name;
    uint64_t geometry;
    uint64_t input;
};

// Recorded with SPL_GOLDEN_RECORD=1 on c624231. Both tables' grouped and
// window h3 cases updated for separate caption and spacing rows (DEVLOG, 2026-12-16).
const Recorded kRecorded[] = {
    {"flat/h0/d0/a64", 0x55bf22b4610322acull, 0x12d6984c8d97f804ull},
    {"flat/h0/d0/a154", 0xa7d8d046aabc9e75ull, 0x85c313ddfcd57c94ull},
    {"flat/h0/d1/a64", 0xe8d75e53fdb1e5aaull, 0x61e7fcdc1307e9b5ull},
    {"flat/h0/d1/a154", 0x6db436f4b18bf633ull, 0x67226ccb27099515ull},
    {"flat/h0/d2/a64", 0xe30dbca89ba617bdull, 0x109fad51a67ea0d2ull},
    {"flat/h0/d2/a154", 0xb8faaafb3777c280ull, 0x81ee5d0e2f802b64ull},
    {"flat/h1/d0/a64", 0x55bf22b4610322acull, 0x12d6984c8d97f804ull},
    {"flat/h1/d0/a154", 0xa7d8d046aabc9e75ull, 0x85c313ddfcd57c94ull},
    {"flat/h1/d1/a64", 0xe8d75e53fdb1e5aaull, 0x61e7fcdc1307e9b5ull},
    {"flat/h1/d1/a154", 0x6db436f4b18bf633ull, 0x67226ccb27099515ull},
    {"flat/h1/d2/a64", 0xe30dbca89ba617bdull, 0x109fad51a67ea0d2ull},
    {"flat/h1/d2/a154", 0xb8faaafb3777c280ull, 0x81ee5d0e2f802b64ull},
    {"flat/h2/d0/a64", 0x6bfe05958b98d7ffull, 0x12d6984c8d97f804ull},
    {"flat/h2/d0/a154", 0xb64eaab12e14674cull, 0x85c313ddfcd57c94ull},
    {"flat/h2/d1/a64", 0xf86a59f8aa3334c4ull, 0x61e7fcdc1307e9b5ull},
    {"flat/h2/d1/a154", 0xd1f99157bb5b5fe0ull, 0x67226ccb27099515ull},
    {"flat/h2/d2/a64", 0x5bf73f1e902209dbull, 0x109fad51a67ea0d2ull},
    {"flat/h2/d2/a154", 0xfeff0c69c824d979ull, 0x81ee5d0e2f802b64ull},
    {"flat/h3/d0/a64", 0x55bf22b4610322acull, 0x12d6984c8d97f804ull},
    {"flat/h3/d0/a154", 0xa7d8d046aabc9e75ull, 0x85c313ddfcd57c94ull},
    {"flat/h3/d1/a64", 0xe8d75e53fdb1e5aaull, 0x61e7fcdc1307e9b5ull},
    {"flat/h3/d1/a154", 0x6db436f4b18bf633ull, 0x67226ccb27099515ull},
    {"flat/h3/d2/a64", 0xe30dbca89ba617bdull, 0x109fad51a67ea0d2ull},
    {"flat/h3/d2/a154", 0xb8faaafb3777c280ull, 0x81ee5d0e2f802b64ull},
    {"grouped/h0/d0/a64", 0x72e24defe89fbc92ull, 0x0fb31a5dd785ab20ull},
    {"grouped/h0/d0/a154", 0x362c52d54a02e4c0ull, 0xe5b36b567b379238ull},
    {"grouped/h0/d1/a64", 0xd1b518e3f3635043ull, 0xf3228fb7d79c9740ull},
    {"grouped/h0/d1/a154", 0x66c36398181d1583ull, 0x680a3f9d9f0f1c65ull},
    {"grouped/h0/d2/a64", 0x6e8d7f4b39065c74ull, 0x96bfe64dbb6fd743ull},
    {"grouped/h0/d2/a154", 0x05823070e7364e9full, 0x8f42e6fd99cc02d7ull},
    {"grouped/h1/d0/a64", 0x72e24defe89fbc92ull, 0x0fb31a5dd785ab20ull},
    {"grouped/h1/d0/a154", 0x362c52d54a02e4c0ull, 0xe5b36b567b379238ull},
    {"grouped/h1/d1/a64", 0xd1b518e3f3635043ull, 0xf3228fb7d79c9740ull},
    {"grouped/h1/d1/a154", 0x66c36398181d1583ull, 0x680a3f9d9f0f1c65ull},
    {"grouped/h1/d2/a64", 0x6e8d7f4b39065c74ull, 0x96bfe64dbb6fd743ull},
    {"grouped/h1/d2/a154", 0x05823070e7364e9full, 0x8f42e6fd99cc02d7ull},
    {"grouped/h2/d0/a64", 0x97fbd4e5b431102dull, 0x0b3228bac8fd1fc9ull},
    {"grouped/h2/d0/a154", 0xf87d74ae07c4d876ull, 0x149c63643c82850eull},
    {"grouped/h2/d1/a64", 0x7535025c743a4f0dull, 0xf93dce37545e7d9aull},
    {"grouped/h2/d1/a154", 0x07494b39e59b5a77ull, 0x81fed14d848b4862ull},
    {"grouped/h2/d2/a64", 0x02fb8560f6e7752eull, 0x6a06249ce6f0efe3ull},
    {"grouped/h2/d2/a154", 0xcdf3bb754e11a358ull, 0x002265cbc251fe02ull},
    {"grouped/h3/d0/a64", 0x53a54d48385a5d6cull, 0x2e331256418f0200ull},
    {"grouped/h3/d0/a154", 0x5d74ef14c23d03f3ull, 0xee24c4fbcd27340eull},
    {"grouped/h3/d1/a64", 0x08ea76f408ef2daaull, 0x5a66afedd920ebebull},
    {"grouped/h3/d1/a154", 0x05b077a4470728bcull, 0x2d403af919c370bcull},
    {"grouped/h3/d2/a64", 0x694909edb8459c73ull, 0xf4dea7ee37c51de8ull},
    {"grouped/h3/d2/a154", 0x4d291cff06f21ae9ull, 0x23f00a576224fc67ull},
    {"grouped-hide1/h0/d0/a64", 0x03fcdf24b7359535ull, 0x822e65e18442969full},
    {"grouped-hide1/h0/d0/a154", 0xb413bb869f2f1304ull, 0x2a289c8483005082ull},
    {"grouped-hide1/h0/d1/a64", 0xd57a56ba999d3121ull, 0xecd09c31b9e13b49ull},
    {"grouped-hide1/h0/d1/a154", 0xca8d8d22b17f225full, 0x315627f9a66957e6ull},
    {"grouped-hide1/h0/d2/a64", 0x8331b4978576ebfcull, 0x0b57e274e1d1da10ull},
    {"grouped-hide1/h0/d2/a154", 0xb369ffd049ef430aull, 0xd335132c40f79fb7ull},
    {"grouped-hide1/h1/d0/a64", 0x03fcdf24b7359535ull, 0x822e65e18442969full},
    {"grouped-hide1/h1/d0/a154", 0xb413bb869f2f1304ull, 0x2a289c8483005082ull},
    {"grouped-hide1/h1/d1/a64", 0xd57a56ba999d3121ull, 0xecd09c31b9e13b49ull},
    {"grouped-hide1/h1/d1/a154", 0xca8d8d22b17f225full, 0x315627f9a66957e6ull},
    {"grouped-hide1/h1/d2/a64", 0x8331b4978576ebfcull, 0x0b57e274e1d1da10ull},
    {"grouped-hide1/h1/d2/a154", 0xb369ffd049ef430aull, 0xd335132c40f79fb7ull},
    {"grouped-hide1/h2/d0/a64", 0x43fe63abb33e2d3aull, 0x61951d998c0628efull},
    {"grouped-hide1/h2/d0/a154", 0x2356fe31fc4b0e77ull, 0x15bc4c3c346cdd42ull},
    {"grouped-hide1/h2/d1/a64", 0xb0e8edeba942657cull, 0x87be342fb7812933ull},
    {"grouped-hide1/h2/d1/a154", 0xaa352cb9f25ad954ull, 0x96c1b94897bb2d98ull},
    {"grouped-hide1/h2/d2/a64", 0x966a1073ab99394bull, 0xe529e76eb0956d9cull},
    {"grouped-hide1/h2/d2/a154", 0x34719bd01a96c979ull, 0x9b8d1c14e0407a4bull},
    {"grouped-hide1/h3/d0/a64", 0x7d60985ae24d9021ull, 0xa2cd5293b4ee6643ull},
    {"grouped-hide1/h3/d0/a154", 0x2b7dc93ddf4911b3ull, 0xffb892cd263222c4ull},
    {"grouped-hide1/h3/d1/a64", 0x34e2b0d7452cdab9ull, 0xd28c60e7f90badbdull},
    {"grouped-hide1/h3/d1/a154", 0x848a12b280354d56ull, 0xc0cc15c37ace72d5ull},
    {"grouped-hide1/h3/d2/a64", 0x68314aafa7730126ull, 0xe5bb25bad195b7a0ull},
    {"grouped-hide1/h3/d2/a154", 0x07f9239376ad45e0ull, 0x72aa43276e6350bfull},
    {"window/h0/d0/a64", 0x3f6eac75a315468bull, 0x45477e3f9ff997ceull},
    {"window/h0/d0/a154", 0xccebabeb6e8e135dull, 0xe6ea36cb0f191284ull},
    {"window/h0/d1/a64", 0x23a750daf45a44b8ull, 0x0bb454d2bc3f298dull},
    {"window/h0/d1/a154", 0x0e116bf6991c99bcull, 0xe69534080d708552ull},
    {"window/h0/d2/a64", 0x6146f6ad6ef5b832ull, 0x3a308e8fbda8720eull},
    {"window/h0/d2/a154", 0xb2d6587cfc16d97full, 0xff7aa874ed893523ull},
    {"window/h1/d0/a64", 0x3f6eac75a315468bull, 0x45477e3f9ff997ceull},
    {"window/h1/d0/a154", 0xccebabeb6e8e135dull, 0xe6ea36cb0f191284ull},
    {"window/h1/d1/a64", 0x23a750daf45a44b8ull, 0x0bb454d2bc3f298dull},
    {"window/h1/d1/a154", 0x0e116bf6991c99bcull, 0xe69534080d708552ull},
    {"window/h1/d2/a64", 0x6146f6ad6ef5b832ull, 0x3a308e8fbda8720eull},
    {"window/h1/d2/a154", 0xb2d6587cfc16d97full, 0xff7aa874ed893523ull},
    {"window/h2/d0/a64", 0x62af64cbe0989528ull, 0x19e4162110b1ec62ull},
    {"window/h2/d0/a154", 0x8cbb64258f252668ull, 0x0e11df1da60f2d71ull},
    {"window/h2/d1/a64", 0x472fb4b08e1dda46ull, 0xe5a55a8d063369f4ull},
    {"window/h2/d1/a154", 0xe682eea2464ad3c2ull, 0x66aa3a5b9c76a1baull},
    {"window/h2/d2/a64", 0x79a0c0679ac3fa48ull, 0x6037557facc10602ull},
    {"window/h2/d2/a154", 0x0bbf6eca0097423aull, 0x0ae88dc914aadbbaull},
    {"window/h3/d0/a64", 0xace9ee3c7b11b566ull, 0x9101e10886e81d28ull},
    {"window/h3/d0/a154", 0x82750e14e24fd6f6ull, 0xd94b2ee46cfabb4aull},
    {"window/h3/d1/a64", 0x4122bb335e36410aull, 0x7707b15b4d63720aull},
    {"window/h3/d1/a154", 0x6ed8f0dc65d57648ull, 0x0d3c663ca1be9252ull},
    {"window/h3/d2/a64", 0x090b27cbcb4ae7a0ull, 0x2c70e93476bc8e05ull},
    {"window/h3/d2/a154", 0x21365ecc0487dbe1ull, 0x6e19d2dc2c3b870full},
};

// The art at 2x, a row per case. Recorded with SPL_GOLDEN_RECORD=1 on c624231's product code, compiled from its sources
// with this suite. Re-recording takes a logged decision.
struct Recorded2x {
    const char *name;
    uint64_t art;
};

const Recorded2x kRecorded2x[] = {
    {"flat/h0/d0/a64", 0x1e207ed881cf38b5ull},
    {"flat/h0/d0/a154", 0x4720b0bdc8a71b3dull},
    {"flat/h0/d1/a64", 0x168c861724af0f5dull},
    {"flat/h0/d1/a154", 0xc38d799a482fad35ull},
    {"flat/h0/d2/a64", 0xe7b7221d624af125ull},
    {"flat/h0/d2/a154", 0x25f6d868effcd5fdull},
    {"flat/h1/d0/a64", 0x1e207ed881cf38b5ull},
    {"flat/h1/d0/a154", 0x4720b0bdc8a71b3dull},
    {"flat/h1/d1/a64", 0x168c861724af0f5dull},
    {"flat/h1/d1/a154", 0xc38d799a482fad35ull},
    {"flat/h1/d2/a64", 0xe7b7221d624af125ull},
    {"flat/h1/d2/a154", 0x25f6d868effcd5fdull},
    {"flat/h2/d0/a64", 0x37a2294f7fbfd120ull},
    {"flat/h2/d0/a154", 0x6bab336992925c34ull},
    {"flat/h2/d1/a64", 0x5ac6e98d7d096c9bull},
    {"flat/h2/d1/a154", 0x2cdff8f3d5a6f238ull},
    {"flat/h2/d2/a64", 0x84ab4c968698250full},
    {"flat/h2/d2/a154", 0x528eaf6038d26424ull},
    {"flat/h3/d0/a64", 0x1e207ed881cf38b5ull},
    {"flat/h3/d0/a154", 0x4720b0bdc8a71b3dull},
    {"flat/h3/d1/a64", 0x168c861724af0f5dull},
    {"flat/h3/d1/a154", 0xc38d799a482fad35ull},
    {"flat/h3/d2/a64", 0xe7b7221d624af125ull},
    {"flat/h3/d2/a154", 0x25f6d868effcd5fdull},
    {"grouped/h0/d0/a64", 0x51fac325c0f45929ull},
    {"grouped/h0/d0/a154", 0xdef905a75a107a35ull},
    {"grouped/h0/d1/a64", 0xab64dac2a93f887dull},
    {"grouped/h0/d1/a154", 0x2a81fce790821985ull},
    {"grouped/h0/d2/a64", 0xea17e58e00f4a2ddull},
    {"grouped/h0/d2/a154", 0x744ae8669d345db5ull},
    {"grouped/h1/d0/a64", 0x51fac325c0f45929ull},
    {"grouped/h1/d0/a154", 0xdef905a75a107a35ull},
    {"grouped/h1/d1/a64", 0xab64dac2a93f887dull},
    {"grouped/h1/d1/a154", 0x2a81fce790821985ull},
    {"grouped/h1/d2/a64", 0xea17e58e00f4a2ddull},
    {"grouped/h1/d2/a154", 0x744ae8669d345db5ull},
    {"grouped/h2/d0/a64", 0x7355154fd64b8d3cull},
    {"grouped/h2/d0/a154", 0xed65a6a6ac1f8f34ull},
    {"grouped/h2/d1/a64", 0x2a742a3345529087ull},
    {"grouped/h2/d1/a154", 0xdd76c7bf24f10ba8ull},
    {"grouped/h2/d2/a64", 0x4fe954ad160691b3ull},
    {"grouped/h2/d2/a154", 0x79e4080427234a78ull},
    {"grouped/h3/d0/a64", 0x8fadc3bd33973565ull},
    {"grouped/h3/d0/a154", 0x9882c9a98f46364dull},
    {"grouped/h3/d1/a64", 0x5a2e4ab33b8ed11dull},
    {"grouped/h3/d1/a154", 0xd5babbf741e2c155ull},
    {"grouped/h3/d2/a64", 0xf4534a93bb55712dull},
    {"grouped/h3/d2/a154", 0xbc032c15f695c61dull},
    {"grouped-hide1/h0/d0/a64", 0xd731bbcdb7843905ull},
    {"grouped-hide1/h0/d0/a154", 0x1b17b9e39039a595ull},
    {"grouped-hide1/h0/d1/a64", 0x3956d65c0b9493e1ull},
    {"grouped-hide1/h0/d1/a154", 0xde5f4dacfb1cbc45ull},
    {"grouped-hide1/h0/d2/a64", 0x403ce5ffd9d47c99ull},
    {"grouped-hide1/h0/d2/a154", 0x8aaa5d8d02731735ull},
    {"grouped-hide1/h1/d0/a64", 0xd731bbcdb7843905ull},
    {"grouped-hide1/h1/d0/a154", 0x1b17b9e39039a595ull},
    {"grouped-hide1/h1/d1/a64", 0x3956d65c0b9493e1ull},
    {"grouped-hide1/h1/d1/a154", 0xde5f4dacfb1cbc45ull},
    {"grouped-hide1/h1/d2/a64", 0x403ce5ffd9d47c99ull},
    {"grouped-hide1/h1/d2/a154", 0x8aaa5d8d02731735ull},
    {"grouped-hide1/h2/d0/a64", 0x0b387bab996a3d6cull},
    {"grouped-hide1/h2/d0/a154", 0x4ea564fb4e6e120cull},
    {"grouped-hide1/h2/d1/a64", 0xac7a99abd698864full},
    {"grouped-hide1/h2/d1/a154", 0x2e1785e330955484ull},
    {"grouped-hide1/h2/d2/a64", 0xe4559ac558a78373ull},
    {"grouped-hide1/h2/d2/a154", 0x0e1a6b03b2b9d250ull},
    {"grouped-hide1/h3/d0/a64", 0x6e3364f41a94d499ull},
    {"grouped-hide1/h3/d0/a154", 0x9d510561065d3e65ull},
    {"grouped-hide1/h3/d1/a64", 0x2e953738032ad0a9ull},
    {"grouped-hide1/h3/d1/a154", 0xe9ed0870c9518605ull},
    {"grouped-hide1/h3/d2/a64", 0xec432fff3ff2598dull},
    {"grouped-hide1/h3/d2/a154", 0x0299a62c8e603a81ull},
    {"window/h0/d0/a64", 0xb4d1ff2bc2d0a27dull},
    {"window/h0/d0/a154", 0x9de12cdb449b0c05ull},
    {"window/h0/d1/a64", 0xc1dd87f2d00c895dull},
    {"window/h0/d1/a154", 0x13b7f84688c8572dull},
    {"window/h0/d2/a64", 0x7f676c95d96ead79ull},
    {"window/h0/d2/a154", 0x09365926999024a1ull},
    {"window/h1/d0/a64", 0xb4d1ff2bc2d0a27dull},
    {"window/h1/d0/a154", 0x9de12cdb449b0c05ull},
    {"window/h1/d1/a64", 0xc1dd87f2d00c895dull},
    {"window/h1/d1/a154", 0x13b7f84688c8572dull},
    {"window/h1/d2/a64", 0x7f676c95d96ead79ull},
    {"window/h1/d2/a154", 0x09365926999024a1ull},
    {"window/h2/d0/a64", 0x74d182e80b3ddb18ull},
    {"window/h2/d0/a154", 0x1740ecced1a1fbc0ull},
    {"window/h2/d1/a64", 0x9bca638480752e83ull},
    {"window/h2/d1/a154", 0x341251a7fbed86f4ull},
    {"window/h2/d2/a64", 0xf3a25401ea0f9c93ull},
    {"window/h2/d2/a154", 0x9f475d7616a22ce8ull},
    {"window/h3/d0/a64", 0xfb5c79e5fce2475dull},
    {"window/h3/d0/a154", 0xb849fe97793a8381ull},
    {"window/h3/d1/a64", 0x05364b074b15722dull},
    {"window/h3/d1/a154", 0xff36884ac362484dull},
    {"window/h3/d2/a64", 0x050fb148dc3b7de9ull},
    {"window/h3/d2/a154", 0xd44a7c8fefcc5c81ull},
};

bool recording() {
    const char *value = std::getenv("SPL_GOLDEN_RECORD");
    return value && std::strcmp(value, "1") == 0;
}

}  // namespace

int main() {
    @autoreleasepool {
        startHostedViews();
        const std::vector<Case> cases = allCases();
        const bool record = recording();
        CHECK_EQ(cases.size(), 96, "4 layouts x 4 header styles x 3 display sizes x 2 art sizes");
        if (record) printf("const Recorded kRecorded[] = {\n");
        size_t compared = 0;
        std::vector<uint64_t> art2x;
        for (const Case &c : cases) {
            g_context = c.name;
            const uint64_t geometry = geometryChecksum(c);
            const uint64_t input = inputChecksum(c);
            art2x.push_back(art2xChecksum(c));
            if (record) {
                printf("    {\"%s\", 0x%016" PRIx64 "ull, 0x%016" PRIx64 "ull},\n", c.name.c_str(), geometry, input);
                continue;
            }
            const Recorded *recorded = nullptr;
            for (const Recorded &r : kRecorded) {
                if (c.name == r.name) recorded = &r;
            }
            if (!recorded) {
                FAIL_AT(__FILE__, __LINE__, "not in the table: geometry 0x%016" PRIx64 ", input 0x%016" PRIx64,
                        geometry, input);
                continue;
            }
            compared++;
            g_checks += 2;
            if (geometry != recorded->geometry) {
                FAIL_AT(__FILE__, __LINE__, "List's geometry moved: got 0x%016" PRIx64 ", recorded 0x%016" PRIx64,
                        geometry, recorded->geometry);
            }
            if (input != recorded->input) {
                FAIL_AT(__FILE__, __LINE__, "List's input moved: got 0x%016" PRIx64 ", recorded 0x%016" PRIx64, input,
                        recorded->input);
            }
        }
        if (record) printf("};\nconst Recorded2x kRecorded2x[] = {\n");
        size_t compared2x = 0;
        for (size_t i = 0; i < cases.size(); i++) {
            const Case &c = cases[i];
            g_context = c.name + " at 2x";
            if (record) {
                printf("    {\"%s\", 0x%016" PRIx64 "ull},\n", c.name.c_str(), art2x[i]);
                continue;
            }
            const Recorded2x *recorded = nullptr;
            for (const Recorded2x &r : kRecorded2x) {
                if (c.name == r.name) recorded = &r;
            }
            if (!recorded) {
                FAIL_AT(__FILE__, __LINE__, "not in the 2x table: art 0x%016" PRIx64, art2x[i]);
                continue;
            }
            compared2x++;
            g_checks++;
            if (art2x[i] != recorded->art) {
                FAIL_AT(__FILE__, __LINE__, "List's art at 2x moved: got 0x%016" PRIx64 ", recorded 0x%016" PRIx64,
                        art2x[i], recorded->art);
            }
        }
        g_context = "the table";
        if (record) {
            printf("};\nRecorded %zu cases at 1x and 2x, compared none.\n", cases.size());
        } else {
            CHECK_EQ(compared, cases.size(), "every case is in the table");
            CHECK_EQ(sizeof(kRecorded) / sizeof(kRecorded[0]), cases.size(), "and the table has no other");
            CHECK_EQ(compared2x, cases.size(), "every case is in the 2x table");
            CHECK_EQ(sizeof(kRecorded2x) / sizeof(kRecorded2x[0]), cases.size(), "and the 2x table has no other");
        }
    }
    TEST_MAIN_END();
}
