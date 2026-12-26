//
//  SimPlaylistViewNavigateTests.mm
//  foo_simplaylist_mac
//
//  The Artist and Album links (unified-search design S43, K6; SimPlaylistView+Links.h), window-less as the other view
//  suites are (Tests/ViewFixtures.h), apart from the cover case, which needs a window to hit-test in and never shows it.
//  - Where a link is: the drawn text alone, for each alignment and cut by its column; the ink of a draw lies in it, so the
//    draw and the hit test agree; none over an empty key, an empty text or "?"; Rows' artist line and its columns (K3), none
//    for one a narrow panel leaves out; List's headings in every header style and Rows', in a panel showing the Browser only.
//  - Hover: the underline's pixels under the hovered text and nowhere else, only its own rects redrawn, the cursor set by
//    the mouse's move and by its entry; nothing under a view on top; links that come and go with the delegate's answer; a
//    header's kind asked once, by a mouse move or a main-queue turn after a scroll or a reload, never in that pass; none
//    during a drag, nor once the page was hidden, until the mouse moves; with no link to reach, AppKit's own cursor.
//  - Clicks: a plain one navigates once due and not before; a drag, a modifier, a release elsewhere and a double-click
//    don't; what cancels the wait does, up to its very end, and what doesn't count doesn't; the press selects as before.
//  - Date, Genre and BPM (S48): each genre of a cell found where it is drawn, by alignment, with the playing mark and cut by
//    its column; the comma; the underline under one alone; a cell's genres asked once; from one genre to another no click.
//  - The right-clicked track in List and Rows (SimPlaylistViewGridTests has Grid's).
//  - Links off: the same bytes drawn, no question asked, no tracking area. Grid has none.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/UI/SimPlaylistView+Links.h"
#import "../src/UI/SimPlaylistView+ListParts.h"
#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
#include <objc/runtime.h>
#include <string>
#include <vector>

using namespace fixtures;
using BrowserLinks::LinkKind;

// Title, Artist, Album and a custom column, each track's values "Title 3", "Artist 3", "Album 3" and "Other 3", unless a
// test sets a column's text for every track. Rows' text has the same artist, and for its columns rowsTexts.
@interface LinkSource : FakeViewDataSource
@property (nonatomic, copy) NSArray<NSString *> *rowsTexts;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSArray<NSString *> *cells;  // instead of all of the above in List
@end

@implementation LinkSource
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForIndex:(NSInteger)playlistIndex {
    [self.valuesAsked addObject:@(playlistIndex)];
    if (_cells) return _cells;
    const long i = (long)playlistIndex;
    return @[[NSString stringWithFormat:@"Title %ld", i], _artist ?: [NSString stringWithFormat:@"Artist %ld", i],
             _album ?: [NSString stringWithFormat:@"Album %ld", i], [NSString stringWithFormat:@"Other %ld", i]];
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    const long i = (long)playlistIndex;
    return [@[[NSString stringWithFormat:@"Title %ld", i], _artist ?: [NSString stringWithFormat:@"Artist %ld", i]]
        arrayByAddingObjectsFromArray:_rowsTexts ?: @[@"3:21"]];
}
@end

// Every track has a key unless noKeys, every header is headerKind; a press gets its index as its track, so a double-click
// has one to play.
@interface LinkDelegate : FakeViewDelegate
@property (nonatomic) BOOL noKeys;
@property (nonatomic) LinkKind headerKind;
@property (nonatomic, readonly) NSMutableArray<NSValue *> *headerRanges;
@property (nonatomic, copy) NSArray<NSString *> *genres;  // every track's
@end

@implementation LinkDelegate
- (instancetype)init {
    self = [super init];
    if (self) _headerRanges = [NSMutableArray array];
    return self;
}
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    return @(playlistIndex);
}
- (NSString *)playlistView:(SimPlaylistView *)view linkKeyOfKind:(LinkKind)kind atPlaylistIndex:(NSInteger)playlistIndex {
    self.linkKeyRequests++;
    return _noKeys ? @"" : [NSString stringWithFormat:@"key %ld", (long)playlistIndex];
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
                     linkValuesOfKind:(LinkKind)kind
                      atPlaylistIndex:(NSInteger)playlistIndex {
    self.linkValueRequests++;
    return _genres;
}
- (LinkKind)playlistView:(SimPlaylistView *)view linkKindForGroupRange:(NSRange)range {
    self.headerKindRequests++;
    [_headerRanges addObject:[NSValue valueWithRange:range]];
    return _headerKind;
}
@end

// The wait's end reads no real mouse and no real queue, and the cursor it would set is counted instead.
@interface LinkView : CountingPlaylistView
@property (nonatomic) BOOL buttonsDown;
@property (nonatomic) BOOL queued;
@property (nonatomic, copy) void (^duringQueueLook)(void);  // what the look at the queue runs on main
@property (nonatomic) NSInteger cursorSets;
@property (nonatomic) BOOL hand;
@end

@implementation LinkView
- (BOOL)links_buttonsDown {
    return _buttonsDown;
}
- (BOOL)links_pressOrKeyQueued {
    if (_duringQueueLook) _duringQueueLook();
    return _queued;
}
- (void)links_setCursor:(NSCursor *)cursor {
    _cursorSets++;
    _hand = cursor == NSCursor.pointingHandCursor;
}
@end

namespace {

const NSSize kVisible = NSMakeSize(600, 300);
const NSRect kSlice = NSMakeRect(0, 0, 600, 300);
const NSAppearanceName kLight = NSAppearanceNameAqua;
const NSInteger kArtist = 1, kAlbum = 2, kOther = 3;  // the columns
const NSTimeInterval kUp = 1000;                      // a mouse-up's time, on the events' clock

ColumnDefinition *column(NSString *identifier, NSString *pattern, CGFloat width, ColumnAlignment alignment) {
    ColumnDefinition *made = [ColumnDefinition columnWithName:identifier pattern:pattern width:width alignment:alignment];
    made.identifier = identifier;
    return made;
}

struct LinkHost {
    HostedView host;
    LinkSource *source = nil;
    LinkDelegate *delegate = nil;

    LinkView *view() const { return (LinkView *)host.view; }

    // A point of the view in the root's coordinates, which with no window is the scroll view's, unflipped (D135).
    NSPoint root(NSPoint point) const {
        return NSMakePoint(point.x, host.view.viewportHeight - (point.y - clipOriginY(host)));
    }
    NSEvent *mouse(NSEventType type, NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1,
                   NSTimeInterval at = kUp) const {
        return [NSEvent mouseEventWithType:type
                                  location:root(point)
                             modifierFlags:modifiers
                                 timestamp:at
                              windowNumber:0
                                   context:nil
                               eventNumber:0
                                clickCount:clicks
                                  pressure:1];
    }
    void move(NSPoint point) const { [view() mouseMoved:mouse(NSEventTypeMouseMoved, point, 0, 0)]; }
    void press(NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        [view() mouseDown:mouse(NSEventTypeLeftMouseDown, point, modifiers, clicks)];
    }
    void release(NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        [view() mouseUp:mouse(NSEventTypeLeftMouseUp, point, modifiers, clicks)];
    }
    void click(NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        press(point, modifiers, clicks);
        release(point, modifiers, clicks);
    }
    // The wait's end, late or early by that much.
    void fire(NSTimeInterval late = 0) const {
        [view() firePendingLinkAt:kUp + NSEvent.doubleClickInterval + late];
    }
    bool waiting() const { return (bool)view()->_links.pending; }
    NSRect cell(NSInteger index, NSInteger col) const { return [view() cellTextRectForIndex:index column:col text:nil]; }
    NSPoint cellMiddle(NSInteger index, NSInteger col) const {
        const NSRect rect = cell(index, col);
        return NSMakePoint(NSMidX(rect), NSMidY(rect));
    }
    NSPoint headingMiddle(NSInteger group) const {
        const NSRect rect = view().displayStyle == simplaylist::kDisplayStyleRows ? [view() rows_headingTextRectForGroup:group]
                                                                                  : [view() headingTextRectForGroup:group];
        return NSMakePoint(NSMidX(rect), NSMidY(rect));
    }
    NSUInteger navigations() const { return delegate.navigations.count; }
    std::string lastNavigation() const { return delegate.navigations.lastObject.UTF8String ?: ""; }
};

LinkHost linkHost(const simplaylist::SimPlaylistSettings &s = settings(), bool showsBrowser = true) {
    LinkHost made;
    made.host = hostedView(kVisible, s, [LinkView class]);
    made.source = [[LinkSource alloc] init];
    made.delegate = [[LinkDelegate alloc] init];
    made.delegate.linksLive = YES;
    made.delegate.headerKind = LinkKind::Album;
    made.host.source = made.source;
    made.host.delegate = made.delegate;
    made.host.view.dataSource = made.source;
    made.host.view.delegate = made.delegate;
    made.host.view.columns = @[
        column(@"builtin.title", @"%title%", 120, ColumnAlignmentLeft),
        column(@"builtin.artist", @"[%artist%]", 120, ColumnAlignmentLeft),
        column(@"builtin.album", @"[%album%]", 120, ColumnAlignmentRight),
        column(@"custom.1", @"%composer%", 100, ColumnAlignmentLeft),
    ];
    [made.host.view applyDisplayLayout:groupedLayout(40, 8)];
    made.host.view.linksOffered = YES;
    made.host.view.showsBrowser = showsBrowser;
    return made;
}

LinkHost rowsHost(bool showsBrowser = true) {
    LinkHost made = linkHost(settings(), showsBrowser);
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleRows;
    s.rowsGroupHeaders = 1;
    made.host.view.groupColumnWidth = 0;
    [made.host.view applySettings:simplaylist::styledViewSettings(s)];
    const simplaylist::GroupLayout raw = simplaylist::makeGroupLayout(20, 20, {0, 5}, {"Album 0", "Album 1"}, {}, {});
    [made.host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), 0)];
    return made;
}

// What was dispatched to the main queue up to now has run.
void drainMain() {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        done = YES;
    });
    while (!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
}

#pragma mark - Where a link is

void testTheTextAlone() {
    for (ColumnAlignment alignment : {ColumnAlignmentLeft, ColumnAlignmentCenter, ColumnAlignmentRight}) {
        g_context = "a cell's link, alignment " + std::to_string((long)alignment);
        LinkHost in = linkHost();
        in.host.view.columns = @[column(@"builtin.title", @"%title%", 120, ColumnAlignmentLeft),
                                 column(@"builtin.artist", @"[%artist%]", 160, alignment)];
        const NSRect text = in.cell(3, kArtist);
        const CGFloat left = 80 + 120 + 4, right = left + 160 - 8;  // the cell's, past the group column and the title
        CHECK(NSWidth(text) > 20 && NSWidth(text) < 100, "the text's width, not the cell's");
        CHECK(NSMinX(text) >= left && NSMaxX(text) <= right, "inside the cell");
        if (alignment == ColumnAlignmentLeft) CHECK_DOUBLE_EQ(NSMinX(text), left, "at its left");
        if (alignment == ColumnAlignmentRight) CHECK_DOUBLE_EQ(NSMaxX(text), right, "at its right");
        if (alignment == ColumnAlignmentCenter) CHECK_DOUBLE_EQ(NSMidX(text), (left + right) / 2, "in its middle");

        // The draw's ink lies where the hit test says.
        const Bitmap bitmap = drawSlice(in.view(), kSlice, kLight);
        const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
        const CGFloat top = std::ceil(NSMinY(text)), bottom = std::floor(NSMaxY(text));
        CHECK(inkCount(bitmap, std::floor(NSMinX(text)), top, std::ceil(NSMaxX(text)), bottom, background, 24) > 20,
              "the text is drawn there");
        CHECK_EQ(inkCount(bitmap, left, top, std::floor(NSMinX(text)) - 1, bottom, background, 24), 0, "nothing left of it");
        CHECK_EQ(inkCount(bitmap, std::ceil(NSMaxX(text)) + 1, top, right, bottom, background, 24), 0, "nor right of it");

        in.move(NSMakePoint(NSMidX(text), NSMidY(text)));
        CHECK(in.view()->_links.hover.kind == LinkKind::Artist, "the text links");
        CHECK_EQ(in.view()->_links.hover.index, 3, "by its track");
        const CGFloat empty = alignment == ColumnAlignmentRight ? left + 2 : right - 2;
        in.move(NSMakePoint(empty, NSMidY(text)));
        CHECK(!in.view()->_links.hover, "the cell's empty part doesn't");
    }
    g_context = "a text its column cuts";
    LinkHost cut = linkHost();
    cut.source.artist = [@"" stringByPaddingToLength:300 withString:@"wide " startingAtIndex:0];
    [cut.view() clearFormattedValuesCache];
    CHECK_DOUBLE_EQ(NSWidth(cut.cell(3, kArtist)), 112, "as wide as the cell's text place and no wider");
}

void testWhichTextLinks() {
    LinkHost in = linkHost();
    g_context = "which columns link";
    in.move(in.cellMiddle(3, kAlbum));
    CHECK(in.view()->_links.hover.kind == LinkKind::Album, "Album links to the album");
    in.move(in.cellMiddle(3, 0));
    CHECK(!in.view()->_links.hover, "Title doesn't link");
    const NSInteger asked = in.delegate.linkKeyRequests;
    in.move(in.cellMiddle(3, kOther));
    CHECK(!in.view()->_links.hover, "nor does a custom column of another field");
    CHECK_EQ(in.delegate.linkKeyRequests, asked, "and no key is asked for it");

    g_context = "no name, no link";
    in.delegate.noKeys = YES;
    in.move(in.cellMiddle(3, kArtist));
    CHECK(!in.view()->_links.hover, "an empty key");
    in.delegate.noKeys = NO;
    in.source.artist = @"?";
    [in.view() clearFormattedValuesCache];
    in.move(in.cellMiddle(3, kArtist));
    CHECK(!in.view()->_links.hover, "a missing field's ?");
    in.source.artist = @"";
    [in.view() clearFormattedValuesCache];
    CHECK(NSIsEmptyRect(in.cell(3, kArtist)), "an empty text has no place");
    in.move(NSMakePoint(80 + 120 + 10, NSMidY(in.cell(3, kAlbum))));
    CHECK(!in.view()->_links.hover, "and no link");
}

void testRowsArtistLine() {
    g_context = "Rows' artist line";
    LinkHost in = rowsHost();
    const NSRect text = [in.view() rows_artistTextRectForIndex:2 text:nil];
    CHECK(NSWidth(text) > 20 && NSWidth(text) < 120, "the artist's width");
    const Bitmap bitmap = drawSlice(in.view(), kSlice, kLight);
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    CHECK(inkCount(bitmap, std::floor(NSMinX(text)), std::ceil(NSMinY(text)), std::ceil(NSMaxX(text)),
                   std::floor(NSMaxY(text)), background, 24) > 20,
          "drawn there");
    in.move(NSMakePoint(NSMidX(text), NSMidY(text)));
    CHECK(in.view()->_links.hover.kind == LinkKind::Artist && in.view()->_links.hover.index == 2, "links to the artist");
    in.move(NSMakePoint(NSMidX(text), NSMinY(text) - 6));
    CHECK(!in.view()->_links.hover, "the title above it doesn't");
    in.move(NSMakePoint(NSMaxX(text) + 20, NSMidY(text)));
    CHECK(!in.view()->_links.hover, "nor the line's empty part");
    in.move(NSMakePoint(20, NSMidY(text)));
    CHECK(!in.view()->_links.hover, "nor the cover");

    g_context = "Rows' heading";
    in.move(in.headingMiddle(1));
    CHECK(in.view()->_links.hover.kind == LinkKind::Album, "links by its group's kind");
    CHECK_EQ(in.view()->_links.hover.index, 5, "from the group's first track");
    LinkHost plain = rowsHost(false);
    plain.move(plain.headingMiddle(1));
    CHECK(!plain.view()->_links.hover, "and not in a panel that doesn't show the Browser");
}

// The columns of a Rows row (K3): Album at the middle of the slot's height, an empty one of codec, and a custom artist one.
// 600 wide, so the slots end at 592: 100, then 60, then 120.
void testRowsColumns() {
    g_context = "Rows' columns";
    LinkHost in = rowsHost();
    in.source.rowsTexts = @[@"Album name", @"FLAC", @"Artist name"];
    in.view().rowsColumns = @[column(@"builtin.album", @"%album%", 120, ColumnAlignmentLeft),
                              column(@"builtin.codec", @"%codec%", 60, ColumnAlignmentLeft),
                              column(@"custom.1", @"[%artist%]", 100, ColumnAlignmentRight)];
    const NSRect album = [in.view() rows_columnTextRectForIndex:2 column:0 text:nil];
    CHECK_DOUBLE_EQ(NSMinX(album), 592 - 100 - 12 - 60 - 12 - 120, "at its slot's left");
    CHECK(NSWidth(album) > 20 && NSWidth(album) < 110, "the text's width, not the slot's");
    const Bitmap before = drawSlice(in.view(), kSlice, kLight);
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    CHECK(inkCount(before, std::floor(NSMinX(album)), std::ceil(NSMinY(album)), std::ceil(NSMaxX(album)),
                   std::floor(NSMaxY(album)), background, 24) > 20,
          "drawn there");
    in.move(NSMakePoint(NSMidX(album), NSMidY(album)));
    CHECK(in.view()->_links.hover.kind == LinkKind::Album && in.view()->_links.hover.index == 2, "links to the album");
    CHECK_EQ(in.view()->_links.hover.place, 0, "by the column's index among the shown ones");
    const Bitmap hovered = drawSlice(in.view(), kSlice, kLight);
    int outside = 0, inside = 0;
    for (CGFloat y = 0; y < 300; y++) {
        for (CGFloat x = 0; x < 600; x++) {
            if (sameRGB(hovered.at(x, y), before.at(x, y), 0)) continue;
            (NSPointInRect(NSMakePoint(x, y), NSInsetRect(album, -2, -2)) ? inside : outside)++;
        }
    }
    CHECK(inside > 10 && outside == 0, "underlined, and nothing else drawn differently");

    in.move(NSMakePoint(NSMaxX(album) + 8, NSMidY(album)));
    CHECK(!in.view()->_links.hover, "its slot's empty part doesn't link");
    in.move(NSMakePoint(592 - 100 - 12 - 50, NSMidY(album)));
    CHECK(!in.view()->_links.hover, "nor a column of another field");
    const NSRect custom = [in.view() rows_columnTextRectForIndex:2 column:2 text:nil];
    CHECK_DOUBLE_EQ(NSMaxX(custom), 592, "a right-aligned text at its slot's right");
    in.move(NSMakePoint(NSMidX(custom), NSMidY(custom)));
    CHECK(in.view()->_links.hover.kind == LinkKind::Artist && in.view()->_links.hover.place == 2,
          "a custom column that is the artist does");
    const NSRect line = [in.view() rows_artistTextRectForIndex:2 text:nil];
    in.move(NSMakePoint(NSMidX(line), NSMidY(line)));
    CHECK_EQ(in.view()->_links.hover.place, BrowserLinks::kArtistLinePlace, "and the artist line as before");

    g_context = "Rows' columns, a changed set";
    in.move(NSMakePoint(NSMidX(album), NSMidY(album)));
    CHECK((bool)in.view()->_links.hover, "hovered");
    in.view().rowsColumns = @[column(@"builtin.codec", @"%codec%", 60, ColumnAlignmentLeft)];
    CHECK(!in.view()->_links.hover, "the place it had is another column's now");

    g_context = "Rows' columns, a dropped one";
    in.source.rowsTexts = @[@"Album name", @"FLAC"];
    in.view().rowsColumns = @[column(@"builtin.album", @"%album%", 400, ColumnAlignmentLeft),
                              column(@"builtin.codec", @"%codec%", 60, ColumnAlignmentLeft)];
    CHECK(NSIsEmptyRect([in.view() rows_columnTextRectForIndex:2 column:0 text:nil]), "has no place");
    int links = 0;
    for (CGFloat x = 250; x < 600; x += 2) {
        in.move(NSMakePoint(x, NSMidY(album)));
        if (in.view()->_links.hover) links++;
    }
    CHECK_EQ(links, 0, "and no link anywhere right of the text block");
}

void testListHeadings() {
    for (long style = 0; style <= 3; style++) {
        g_context = "a heading in header style " + std::to_string(style);
        LinkHost in = linkHost(settings(style));
        in.view().groupColumnWidth = 160;
        const NSRect text = [in.view() headingTextRectForGroup:0];
        CHECK(NSWidth(text) > 15 && NSHeight(text) > 8, "has a place");
        const Bitmap bitmap = drawSlice(in.view(), kSlice, kLight);
        const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
        CHECK(inkCount(bitmap, std::floor(NSMinX(text)), std::ceil(NSMinY(text)), std::ceil(NSMaxX(text)),
                       std::floor(NSMaxY(text)), background, 24) > 15,
              "where it is drawn");
        in.move(NSMakePoint(NSMidX(text), NSMidY(text)));
        CHECK(in.view()->_links.hover.kind == LinkKind::Album && in.view()->_links.hover.index == 0, "links");
        in.move(NSMakePoint(NSMaxX(text) + 6, NSMidY(text)));
        CHECK(!in.view()->_links.hover, "past the text it doesn't");

        LinkHost plain = linkHost(settings(style), false);
        plain.view().groupColumnWidth = 160;
        plain.move(plain.headingMiddle(0));
        CHECK(!plain.view()->_links.hover, "nor in a panel that doesn't show the Browser");
        CHECK_EQ(plain.delegate.headerKindRequests, 0, "whose headings' kinds are never asked for");
        plain.move(plain.cellMiddle(3, kArtist));
        CHECK(plain.view()->_links.hover.kind == LinkKind::Artist, "while its cells link");
    }
}

#pragma mark - Date, Genre and BPM (S48)

const NSInteger kFirst = 0, kSecond = 1;  // the Genre column, first or after the title

// List with one Genre column, first or second, of that width; every track has these genres, drawn as foobar2000 does.
LinkHost genreHost(NSArray<NSString *> *genres, CGFloat width, ColumnAlignment alignment, NSInteger place) {
    simplaylist::SimPlaylistSettings s = settings();
    s.nowPlayingShading = NO;  // so the playing row's ink is its text's
    LinkHost made = linkHost(s);
    NSString *drawn = [genres componentsJoinedByString:@", "];
    made.delegate.genres = genres;
    made.source.cells = place == kFirst ? @[drawn] : @[@"Title", drawn];
    ColumnDefinition *genre = column(@"builtin.genre", @"%genre%", width, alignment);
    made.view().columns = place == kFirst ? @[genre] : @[column(@"builtin.title", @"%title%", 120, ColumnAlignmentLeft), genre];
    [made.view() clearFormattedValuesCache];
    return made;
}

std::vector<NSRange> rangesOf(NSArray<NSString *> *genres) {
    std::vector<NSRange> out;
    NSUInteger at = 0;
    for (NSString *genre in genres) {
        out.push_back(NSMakeRange(at, genre.length));
        at += genre.length + 2;
    }
    return out;
}

std::string hovered(const LinkHost &in) {
    const BrowserLinks::Link &link = in.view()->_links.hover;
    return link ? link.kind == LinkKind::Genre ? link.value : "not a genre" : "";
}

const CGFloat kLineEdge = 2;  // how far past the text its underline may reach: within what a hover redraws

// How many columns of pixels in a rect have an underline that a draw before hadn't: where two draws differ.
int changedColumns(const Bitmap &a, const Bitmap &b, CGFloat from, CGFloat to, NSRect rows) {
    int columns = 0;
    for (CGFloat x = std::floor(from); x < std::ceil(to); x++) {
        for (CGFloat y = std::floor(NSMinY(rows)); y < std::ceil(NSMaxY(rows)); y++) {
            if (sameRGB(a.at(x, y), b.at(x, y), 0)) continue;
            columns++;
            break;
        }
    }
    return columns;
}

void testDateAndBpm() {
    g_context = "Date and BPM";
    LinkHost in = linkHost();
    in.source.cells = @[@"Title", @"2001-02-03", @"128"];
    in.view().columns = @[column(@"builtin.title", @"%title%", 120, ColumnAlignmentLeft),
                          column(@"builtin.date", @"%date%", 120, ColumnAlignmentLeft),
                          column(@"builtin.bpm", @"%BPM%", 100, ColumnAlignmentRight)];
    [in.view() clearFormattedValuesCache];
    in.move(in.cellMiddle(3, 1));
    CHECK(in.view()->_links.hover.kind == LinkKind::Year && in.view()->_links.hover.value.empty(), "a date links to its year");
    CHECK(in.view()->_links.hoverRange().location == NSNotFound, "the whole text");
    in.click(in.cellMiddle(3, 1));
    in.fire();
    CHECK(in.lastNavigation() == "year 3", "and goes there");
    const NSRect bpm = in.cell(3, 2);
    in.move(NSMakePoint(NSMidX(bpm), NSMidY(bpm)));
    CHECK(in.view()->_links.hover.kind == LinkKind::Bpm, "a BPM links");
    in.move(NSMakePoint(NSMinX(bpm) - 6, NSMidY(bpm)));
    CHECK(!in.view()->_links.hover, "but not the cell left of the number");
    in.click(in.cellMiddle(3, 2));
    in.fire();
    CHECK(in.lastNavigation() == "bpm 3", "and goes there");
    in.delegate.noKeys = YES;
    in.move(in.cellMiddle(4, 1));
    CHECK(!in.view()->_links.hover, "a date with no year doesn't link");

    g_context = "Date in Rows";
    LinkHost rows = rowsHost();
    rows.source.rowsTexts = @[@"2001", @"128"];
    rows.view().rowsColumns = @[column(@"builtin.date", @"%date%", 100, ColumnAlignmentLeft),
                                column(@"builtin.bpm", @"%BPM%", 60, ColumnAlignmentRight)];
    [rows.view() clearFormattedValuesCache];
    for (NSInteger i : {0, 1}) {
        const NSRect text = [rows.view() rows_columnTextRectForIndex:2 column:i text:nil];
        rows.click(NSMakePoint(NSMidX(text), NSMidY(text)));
        rows.fire();
        CHECK(rows.lastNavigation() == (i == 0 ? "year 2" : "bpm 2"), "links there too");
    }
}

void testGenres() {
    NSArray<NSString *> *three = @[@"House", @"Drum & Bass", @"\u00C9lectro"];
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    for (ColumnAlignment alignment : {ColumnAlignmentLeft, ColumnAlignmentCenter, ColumnAlignmentRight}) {
        for (NSInteger place : {kFirst, kSecond}) {
            g_context = "three genres, alignment " + std::to_string((long)alignment) + ", column " + std::to_string((long)place);
            LinkHost in = genreHost(three, 300, alignment, place);
            in.view().playingIndex = 3;  // its mark is before the first column's text
            const std::vector<NSRect> parts = [in.view() cellPartRectsForIndex:3 column:place ranges:rangesOf(three)];
            const NSRect text = in.cell(3, place);
            CHECK(NSMinX(parts[0]) >= NSMinX(text) - 1 && NSMaxX(parts[2]) <= NSMaxX(text) + 1, "in the text");
            CHECK((NSMinX(parts[0]) > NSMinX(text) + 5) == (place == kFirst), "past the playing mark, when there is one");
            CHECK(NSMaxX(parts[0]) < NSMinX(parts[1]) && NSMaxX(parts[1]) < NSMinX(parts[2]), "one after another");
            for (size_t i = 0; i < 3; i++) {
                const NSRect part = parts[i];
                [in.view() links_mouseGone];  // the row is selected from the click before on
                const Bitmap plain = drawSlice(in.view(), kSlice, kLight);
                in.move(NSMakePoint(NSMidX(part), NSMidY(part)));
                CHECK(hovered(in) == three[i].UTF8String, "each is a link of its own");
                CHECK(inkCount(plain, std::floor(NSMinX(part)), std::ceil(NSMinY(part)), std::ceil(NSMaxX(part)),
                               std::floor(NSMaxY(part)), background, 24) > 15,
                      "drawn there");
                const Bitmap lined = drawSlice(in.view(), kSlice, kLight);
                CHECK(changedColumns(plain, lined, NSMinX(part), NSMaxX(part), part) > NSWidth(part) * 0.8, "underlined");
                CHECK_EQ(changedColumns(plain, lined, 0, NSMinX(part) - kLineEdge, kSlice) +
                             changedColumns(plain, lined, NSMaxX(part) + kLineEdge, 600, kSlice),
                         0, "and nothing else is");
                in.click(NSMakePoint(NSMidX(part), NSMidY(part)));
                in.fire();
                CHECK(in.lastNavigation() == std::string("genre ") + three[i].UTF8String + " 3", "goes to that one");
            }
            const CGFloat gap = (NSMaxX(parts[0]) + NSMinX(parts[1])) / 2;
            in.move(NSMakePoint(gap - 1, NSMidY(text)));
            CHECK(hovered(in) == "House", "the comma is the nearer one's: left");
            in.move(NSMakePoint(gap + 1, NSMidY(text)));
            CHECK(hovered(in) == "Drum & Bass", "right");
        }
    }

    g_context = "genres in Rows";
    for (ColumnAlignment alignment : {ColumnAlignmentLeft, ColumnAlignmentRight}) {
        LinkHost in = rowsHost();
        in.delegate.genres = three;
        in.source.rowsTexts = @[[three componentsJoinedByString:@", "]];
        in.view().rowsColumns = @[column(@"builtin.genre", @"%genre%", 260, alignment)];
        [in.view() clearFormattedValuesCache];
        const std::vector<NSRect> parts = [in.view() rows_columnPartRectsForIndex:2 column:0 ranges:rangesOf(three)];
        const Bitmap plain = drawSlice(in.view(), kSlice, kLight);
        in.move(NSMakePoint(NSMidX(parts[1]), NSMidY(parts[1])));
        CHECK(hovered(in) == "Drum & Bass", "each is a link");
        const Bitmap lined = drawSlice(in.view(), kSlice, kLight);
        CHECK(changedColumns(plain, lined, NSMinX(parts[1]), NSMaxX(parts[1]), parts[1]) > NSWidth(parts[1]) * 0.8, "underlined");
        CHECK_EQ(changedColumns(plain, lined, 0, NSMinX(parts[1]) - kLineEdge, kSlice) +
                     changedColumns(plain, lined, NSMaxX(parts[1]) + kLineEdge, 600, kSlice),
                 0, "and nothing else is");
    }
}

void testGenresCut() {
    NSArray<NSString *> *genres = @[@"House", @"Techno", @"Ambient"];
    for (ColumnAlignment alignment : {ColumnAlignmentLeft, ColumnAlignmentCenter, ColumnAlignmentRight}) {
        g_context = "genres their column cuts, alignment " + std::to_string((long)alignment);
        LinkHost wide = genreHost(genres, 300, alignment, kSecond);
        const std::vector<NSRect> whole = [wide.view() cellPartRectsForIndex:3 column:kSecond ranges:rangesOf(genres)];
        const CGFloat start = NSMinX(wide.cell(3, kSecond));
        // As wide as the first and most of the second.
        const CGFloat width = std::floor(NSMidX(whole[1]) - start) + 8 + 14;
        LinkHost in = genreHost(genres, width, alignment, kSecond);
        const std::vector<NSRect> parts = [in.view() cellPartRectsForIndex:3 column:kSecond ranges:rangesOf(genres)];
        const NSRect cell = in.cell(3, kSecond);
        CHECK(!NSIsEmptyRect(parts[0]) && !NSIsEmptyRect(parts[1]), "two are seen");
        CHECK_DOUBLE_EQ(NSMaxX(parts[1]), NSMaxX(cell), "the cut one up to the edge");
        CHECK(NSIsEmptyRect(parts[2]), "the hidden one isn't");
        std::string seen;
        for (CGFloat x = NSMinX(cell) + 1; x < NSMaxX(cell); x += 1) {
            in.move(NSMakePoint(x, NSMidY(cell)));
            if (hovered(in) != seen.substr(seen.rfind(' ') + 1)) seen += " " + hovered(in);
        }
        CHECK(seen == " House Techno", "and has no link anywhere");
    }
    g_context = "a column with room for nothing";
    LinkHost none = genreHost(genres, 12, ColumnAlignmentLeft, kSecond);
    for (const NSRect &part : [none.view() cellPartRectsForIndex:3 column:kSecond ranges:rangesOf(genres)]) {
        CHECK(NSWidth(part) <= 4, "no wider than its cell");
    }
}

void testWhichGenres() {
    g_context = "a repeated genre";
    LinkHost twice = genreHost(@[@"House", @"House"], 300, ColumnAlignmentLeft, kSecond);
    const std::vector<NSRect> parts = [twice.view() cellPartRectsForIndex:3 column:kSecond ranges:rangesOf(@[@"House", @"House"])];
    twice.move(NSMakePoint(NSMidX(parts[0]), NSMidY(parts[0])));
    CHECK(NSEqualRanges(twice.view()->_links.hoverRange(), NSMakeRange(0, 5)), "the first is underlined where it is");
    twice.move(NSMakePoint(NSMidX(parts[1]), NSMidY(parts[1])));
    CHECK(NSEqualRanges(twice.view()->_links.hoverRange(), NSMakeRange(7, 5)), "and the second where that is");

    g_context = "a drawn text that isn't the tag's";
    LinkHost other = genreHost(@[@"House", @"Techno"], 300, ColumnAlignmentLeft, kSecond);
    for (NSArray<NSString *> *tags in @[@[@"House"], @[@"House; Techno"], @[@"house", @"techno"], @[]]) {
        other.delegate.genres = tags;
        [other.view() clearFormattedValuesCache];
        other.move(other.cellMiddle(3, kSecond));
        CHECK(hovered(other).empty(), "no link");
    }
    g_context = "a missing genre";
    LinkHost missing = genreHost(@[@"?"], 300, ColumnAlignmentLeft, kSecond);
    missing.move(missing.cellMiddle(3, kSecond));
    CHECK(hovered(missing).empty(), "no link");

    g_context = "moves in one cell";
    LinkHost in = genreHost(@[@"House", @"Techno"], 300, ColumnAlignmentLeft, kSecond);
    const NSRect cell = in.cell(3, kSecond);
    for (int i = 0; i < 20; i++) in.move(NSMakePoint(NSMinX(cell) + 1 + i * (NSWidth(cell) - 2) / 20, NSMidY(cell)));
    CHECK_EQ(in.delegate.linkValueRequests, 1, "read the track once");
    CHECK_EQ(in.delegate.linkKeyRequests, 0, "and ask for no key");
    in.move(in.cellMiddle(4, kSecond));
    CHECK_EQ(in.delegate.linkValueRequests, 2, "the next cell's once more");
    [in.view() clearFormattedValuesCache];
    in.move(in.cellMiddle(4, kSecond));
    CHECK_EQ(in.delegate.linkValueRequests, 3, "and again after an edit of tags");
}

// A tag edit made elsewhere, the mouse still over the cell: the genre under it is underlined, not the old one's place.
void testGenresChangedUnderTheMouse() {
    g_context = "genres changed under the mouse";
    LinkHost in = genreHost(@[@"House", @"Techno"], 300, ColumnAlignmentLeft, kSecond);
    const auto become = [&](NSArray<NSString *> *genres) {
        in.delegate.genres = genres;
        in.source.cells = @[@"Title", [genres componentsJoinedByString:@", "]];
        [in.view() clearFormattedValuesCache];
        drainMain();
    };
    const NSRect cell = in.cell(3, kSecond);
    in.move(NSMakePoint(NSMinX(cell) + 4, NSMidY(cell)));
    CHECK(hovered(in) == "House" && NSEqualRanges(in.view()->_links.hoverRange(), NSMakeRange(0, 5)), "the first");
    become(@[@"Drum & Bass", @"House"]);
    CHECK(hovered(in) == "Drum & Bass", "the one there now");
    CHECK(NSEqualRanges(in.view()->_links.hoverRange(), NSMakeRange(0, 11)), "underlined whole");
    become(@[]);
    CHECK(hovered(in).empty() && !in.view().hand, "none, and no hand, once they are gone");

    become(@[@"House"]);
    CHECK(hovered(in).empty(), "with no genre hovered nothing is looked at again");
    in.move(NSMakePoint(NSMinX(cell) + 4, NSMidY(cell)));
    [in.view() links_mouseGone];
    become(@[@"Techno"]);
    CHECK(hovered(in).empty(), "nor with the mouse elsewhere");
}

void testFromGenreToGenre() {
    g_context = "from one genre to another";
    NSArray<NSString *> *two = @[@"House", @"Techno"];
    LinkHost in = genreHost(two, 300, ColumnAlignmentLeft, kSecond);
    const std::vector<NSRect> parts = [in.view() cellPartRectsForIndex:3 column:kSecond ranges:rangesOf(two)];
    const NSPoint house = NSMakePoint(NSMidX(parts[0]), NSMidY(parts[0])), techno = NSMakePoint(NSMidX(parts[1]), NSMidY(parts[1]));
    in.press(house);
    in.release(techno);
    CHECK(!in.waiting(), "no wait");
    in.press(house);
    in.release(NSMakePoint(NSMaxX(parts[1]) + 10, NSMidY(parts[1])));
    CHECK(!in.waiting(), "nor to the cell's empty part");
    in.press(house);
    in.release(NSMakePoint(house.x + 2, house.y));
    CHECK(in.waiting(), "on the same one it waits");
}

#pragma mark - Hover

void testHoverDraws() {
    g_context = "the hovered text's underline";
    LinkHost in = linkHost();
    const NSRect text = in.cell(3, kArtist);
    const Bitmap before = drawSlice(in.view(), kSlice, kLight);
    [in.view() resetCounts];
    in.move(NSMakePoint(NSMidX(text), NSMidY(text)));
    CHECK_EQ(in.view().redrawRequests, 1, "one redraw");
    CHECK(NSContainsRect(in.view().lastRedrawRect, text) && NSWidth(in.view().lastRedrawRect) < NSWidth(text) + 10 &&
              NSHeight(in.view().lastRedrawRect) < NSHeight(text) + 10,
          "of the text's own rect");
    const Bitmap hovered = drawSlice(in.view(), kSlice, kLight);
    const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
    // An underline is a row of pixels inked from one end of the text to the other; glyphs leave gaps.
    const auto fullRows = [&](const Bitmap &bitmap) {
        int rows = 0;
        for (CGFloat y = std::floor(NSMinY(text)); y < std::ceil(NSMaxY(text)); y++) {
            const CGFloat x0 = std::ceil(NSMinX(text)) + 1, x1 = std::floor(NSMaxX(text)) - 1;
            if (inkCount(bitmap, x0, y, x1, y + 1, background, 12) == (int)(x1 - x0)) rows++;
        }
        return rows;
    };
    CHECK_EQ(fullRows(before), 0, "no line under it before");
    CHECK(fullRows(hovered) >= 1, "a line under it while hovered");
    in.move(NSMakePoint(NSMidX(text) + 2, NSMidY(text)));
    CHECK_EQ(in.view().redrawRequests, 1, "a move inside it redraws nothing");
    in.move(in.cellMiddle(4, kArtist));
    CHECK_EQ(in.view().redrawRequests, 3, "another link: the old rect and the new");
    [in.view() mouseExited:in.mouse(NSEventTypeMouseMoved, NSZeroPoint)];
    CHECK_EQ(in.view().redrawRequests, 4, "the mouse gone: that rect");
    CHECK(drawSlice(in.view(), kSlice, kLight).bytes == before.bytes, "and the same draw as before");

    g_context = "a heading's and an artist line's underline";
    in.move(in.headingMiddle(0));
    CHECK(drawSlice(in.view(), kSlice, kLight).bytes != before.bytes, "a List heading");
    LinkHost rows = rowsHost();
    const Bitmap plain = drawSlice(rows.view(), kSlice, kLight);
    const NSRect artist = [rows.view() rows_artistTextRectForIndex:2 text:nil];
    rows.move(NSMakePoint(NSMidX(artist), NSMidY(artist)));
    const Bitmap lined = drawSlice(rows.view(), kSlice, kLight);
    CHECK(lined.bytes != plain.bytes, "Rows' artist line");
    rows.move(rows.headingMiddle(1));
    const Bitmap headed = drawSlice(rows.view(), kSlice, kLight);
    CHECK(headed.bytes != plain.bytes && headed.bytes != lined.bytes, "Rows' heading");
}

void testCursor() {
    g_context = "the cursor";
    LinkHost in = linkHost();
    in.move(in.cellMiddle(3, 0));
    CHECK_EQ(in.view().cursorSets, 0, "no link, no link before: not set");
    in.move(in.cellMiddle(3, kArtist));
    CHECK(in.view().cursorSets == 1 && in.view().hand, "a move onto a link: the hand");
    in.move(in.cellMiddle(4, kArtist));
    CHECK_EQ(in.view().cursorSets, 1, "the next link: the hand is there");
    in.move(in.cellMiddle(4, 0));
    CHECK(in.view().cursorSets == 2 && !in.view().hand, "off it: the arrow");
    [in.view() cursorUpdate:in.mouse(NSEventTypeMouseMoved, in.cellMiddle(3, kAlbum))];
    CHECK(in.view().cursorSets == 3 && in.view().hand, "an entry over a link: the hand");
    [in.view() cursorUpdate:in.mouse(NSEventTypeMouseMoved, in.cellMiddle(3, 0))];
    CHECK(in.view().cursorSets == 4 && !in.view().hand, "an entry elsewhere: the arrow, whatever it was");
}

// Runs body with NSView's own -cursorUpdate: replaced, and gives how often the view passed an event on to it.
int cursorUpdatesPassedOn(void (^body)(void)) {
    __block int passed = 0;
    Method method = class_getInstanceMethod([NSView class], @selector(cursorUpdate:));
    const IMP counting = imp_implementationWithBlock(^(id, NSEvent *) {
        passed++;
    });
    const IMP before = method_setImplementation(method, counting);
    body();
    method_setImplementation(method, before);
    imp_removeBlock(counting);
    return passed;
}

void testCursorWithNoLinks() {
    g_context = "an entry with no element to reach";
    LinkHost in = linkHost();
    in.delegate.linksLive = NO;
    NSEvent *entry = in.mouse(NSEventTypeMouseMoved, in.cellMiddle(3, kArtist));
    const auto passedOn = [&] {
        return cursorUpdatesPassedOn(^{
            [in.view() cursorUpdate:entry];
        });
    };
    CHECK_EQ(passedOn(), 1, "is AppKit's, as without links");
    CHECK_EQ(in.view().cursorSets, 0, "no cursor set here");
    in.delegate.linksLive = YES;
    CHECK_EQ(passedOn(), 0, "with one it is the link's");
    CHECK(in.view().cursorSets == 1 && in.view().hand, "the hand");
    in.delegate.linksLive = NO;
    CHECK_EQ(passedOn(), 1, "the last one gone: AppKit's again");
    CHECK(!in.view().hand, "with no hand left");
    in.view().linksOffered = NO;
    CHECK_EQ(passedOn(), 1, "and with links off");
}

void testDragHasNoHover() {
    g_context = "a drag begun on a hovered link";
    LinkHost in = linkHost();
    const NSPoint artist = in.cellMiddle(3, kArtist);
    in.move(artist);
    in.press(artist);
    CHECK((bool)in.view()->_links.hover && in.view().hand, "hovered at the press");
    [in.view() mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(artist.x + 20, artist.y))];
    CHECK(!in.view()->_links.hover && !in.view().hand, "no underline and no hand from its start");
    // The fixture gives nothing to drag, so no session began: on as in one.
    [in.view() setIsDragging:YES];
    const NSInteger sets = in.view().cursorSets;
    scrollTo(in.host, 20);
    [in.view() viewportDidMove];
    CHECK(!in.view()->_links.hover, "a scroll in it: none");
    in.move(in.cellMiddle(5, kArtist));
    CHECK(!in.view()->_links.hover, "a move: none");
    [in.view() reloadData];
    drainMain();
    CHECK(!in.view()->_links.hover, "a reload: none a turn later");
    NSEvent *entry = in.mouse(NSEventTypeMouseMoved, in.cellMiddle(5, kArtist));
    CHECK_EQ(cursorUpdatesPassedOn(^{
                 [in.view() cursorUpdate:entry];
             }), 1, "an entry is AppKit's");
    CHECK_EQ(in.view().cursorSets, sets, "and no cursor was set");
    [in.view() setIsDragging:NO];
    in.move(in.cellMiddle(5, kArtist));
    CHECK(in.view()->_links.hover.index == 5 && in.view().hand, "over, the next move links");
}

void testHiddenUnderTheMouse() {
    g_context = "the page hidden under the mouse";
    LinkHost in = linkHost();
    in.move(in.cellMiddle(3, kArtist));
    CHECK((bool)in.view()->_links.hover && in.view().hand, "hovered");
    in.host.scrollView.hidden = YES;
    CHECK(!in.view()->_links.hover && !in.view().hand, "no underline, the arrow back");
    in.host.scrollView.hidden = NO;
    [in.view() viewportDidMove];
    [in.view() reloadData];
    drainMain();
    CHECK(!in.view()->_links.hover, "shown again: none until the mouse moves");
    in.move(in.cellMiddle(3, kArtist));
    CHECK((bool)in.view()->_links.hover, "then it links");
}

void testUnderAnotherView() {
    g_context = "under another view";
    @autoreleasepool {
        LinkHost in = linkHost();
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kVisible.width, kVisible.height)
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered
                                                           defer:YES];
        window.releasedWhenClosed = NO;
        NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kVisible.width, kVisible.height)];
        window.contentView = content;
        [content addSubview:in.host.scrollView];
        const NSPoint at = [in.view() convertPoint:in.cellMiddle(3, kArtist) toView:nil];
        const auto event = [&](NSEventType type) {
            return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:kUp windowNumber:0 context:nil
                                   eventNumber:0 clickCount:1 pressure:1];
        };
        [in.view() mouseMoved:event(NSEventTypeMouseMoved)];
        CHECK(in.view()->_links.hover.kind == LinkKind::Artist && in.view().hand, "alone in the window it links");
        NSView *cover = [[NSView alloc] initWithFrame:content.bounds];
        [content addSubview:cover];
        in.host.scrollView.alphaValue = 0;
        const NSInteger sets = in.view().cursorSets;
        [in.view() mouseMoved:event(NSEventTypeMouseMoved)];
        CHECK(!in.view()->_links.hover, "covered, it has no hover");
        CHECK_EQ(cursorUpdatesPassedOn(^{
                     [in.view() cursorUpdate:event(NSEventTypeMouseMoved)];
                 }), 0, "an entry isn't passed on either");
        CHECK_EQ(in.view().cursorSets, sets, "and leaves the cursor to the view on top");
        [in.view() mouseDown:event(NSEventTypeLeftMouseDown)];
        CHECK(!in.view()->_links.pressed, "nor does a press there record a link");
        [in.view() mouseUp:event(NSEventTypeLeftMouseUp)];
        CHECK(!in.waiting(), "so nothing waits");

        g_context = "out of its window";
        cover.hidden = YES;
        [in.view() mouseDown:event(NSEventTypeLeftMouseDown)];
        [in.view() mouseUp:event(NSEventTypeLeftMouseUp)];
        CHECK(in.waiting(), "a click waits");
        [in.host.scrollView removeFromSuperview];
        CHECK(!in.waiting() && !in.view()->_links.monitor, "until the view leaves its window");
        [window close];
    }
}

void testLinksComeAndGo() {
    g_context = "links follow the element";
    LinkHost in = linkHost();
    in.delegate.linksLive = NO;
    in.move(in.cellMiddle(3, kArtist));
    CHECK(!in.view()->_links.hover, "none registered yet");
    CHECK_EQ(in.delegate.linkKeyRequests, 0, "and no track formatted");
    CHECK_EQ(in.view().cursorSets, 0, "nor a cursor set");
    in.click(in.cellMiddle(3, kArtist));
    CHECK(!in.waiting(), "a click goes nowhere");
    in.delegate.linksLive = YES;
    in.move(in.cellMiddle(3, kArtist));
    CHECK((bool)in.view()->_links.hover, "one registered since: at the next move");
    in.delegate.linksLive = NO;
    in.move(in.cellMiddle(3, kArtist));
    CHECK(!in.view()->_links.hover && !in.view().hand, "the last one gone: no hover, the arrow back");
    in.delegate.linksLive = YES;
    in.click(in.cellMiddle(3, kArtist));
    in.delegate.linksLive = NO;
    in.fire();
    CHECK_EQ(in.navigations(), 0, "gone during the wait: nothing");
    CHECK(!in.waiting(), "and nothing waits on");
}

void testHeaderKinds() {
    g_context = "a heading's kind";
    LinkHost in = linkHost();
    in.move(in.headingMiddle(0));
    in.move(in.cellMiddle(3, 0));
    in.move(in.headingMiddle(0));
    CHECK_EQ(in.delegate.headerKindRequests, 1, "asked once");
    CHECK(NSEqualRanges(in.delegate.headerRanges.lastObject.rangeValue, NSMakeRange(0, 8)), "with the group's tracks");

    g_context = "a reload under the mouse";
    [in.view() reloadData];
    CHECK_EQ(in.delegate.headerKindRequests, 1, "asks nothing in its own pass");
    CHECK(!in.view()->_links.hover, "and shows no link");
    drainMain();
    CHECK_EQ(in.delegate.headerKindRequests, 2, "but a main-queue turn later");
    CHECK((bool)in.view()->_links.hover, "which links again");

    g_context = "a scroll under the mouse";
    LinkHost scrolled = linkHost();
    const NSPoint heading = scrolled.headingMiddle(1);
    scrolled.move(NSMakePoint(heading.x, heading.y - 40));
    CHECK_EQ(scrolled.delegate.headerKindRequests, 0, "above the heading");
    scrollTo(scrolled.host, 40);
    [scrolled.view() viewportDidMove];
    CHECK_EQ(scrolled.delegate.headerKindRequests, 0, "the heading comes under it: not asked in that pass");
    CHECK(!scrolled.view()->_links.hover, "no link yet");
    scrollTo(scrolled.host, 41);
    [scrolled.view() viewportDidMove];
    drainMain();
    CHECK_EQ(scrolled.delegate.headerKindRequests, 1, "one ask a turn later for both steps");
    CHECK_EQ(scrolled.view()->_links.hover.index, 8, "and the link");
    scrollTo(scrolled.host, 80);
    [scrolled.view() viewportDidMove];
    CHECK(scrolled.view()->_links.hover.place != BrowserLinks::kHeaderPlace, "scrolled away: gone in that pass");
    scrollTo(scrolled.host, 40);
    [scrolled.view() viewportDidMove];
    CHECK(scrolled.view()->_links.hover.index == 8, "back: from the kinds there are");
    CHECK_EQ(scrolled.delegate.headerKindRequests, 1, "with no ask");

    g_context = "a group over the limit";
    LinkHost large = linkHost();
    [large.view() applyDisplayLayout:groupedLayout(402, 201)];
    large.move(large.headingMiddle(0));
    CHECK(!large.view()->_links.hover, "has no link");
    CHECK_EQ(large.delegate.headerKindRequests, 0, "and isn't asked for");
}

#pragma mark - Clicks

void testAPlainClick() {
    g_context = "a plain click";
    LinkHost in = linkHost();
    const NSPoint artist = in.cellMiddle(3, kArtist);
    in.press(artist);
    CHECK([in.view().selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndex:3]], "selects at the press");
    CHECK(!in.waiting(), "nothing waits at the press");
    in.release(artist);
    CHECK(in.waiting() && in.view()->_links.monitor && in.view()->_links.timer.valid, "its release starts the wait");
    CHECK_EQ(in.navigations(), 0, "and goes nowhere yet");
    in.fire(-0.001);
    CHECK_EQ(in.navigations(), 0, "nor just before the interval has passed");
    CHECK(in.waiting() && in.view()->_links.timer.valid, "the rest is waited for");
    in.fire();
    CHECK_EQ(in.navigations(), 1, "once due it goes");
    CHECK(in.lastNavigation() == "artist 3", "to the track's artist");
    CHECK(!in.waiting() && !in.view()->_links.monitor && !in.view()->_links.timer, "and nothing is left of the wait");
    in.fire();
    CHECK_EQ(in.navigations(), 1, "once");
    in.click(in.cellMiddle(5, kAlbum));
    in.fire();
    CHECK(in.lastNavigation() == "album 5", "the album's cell: to the album");

    g_context = "a heading's click";
    in.move(in.headingMiddle(1));
    in.click(in.headingMiddle(1));
    CHECK([in.view().selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(8, 8)]],
          "selects the group as before");
    in.fire();
    CHECK(in.lastNavigation() == "album 8", "and goes from its first track");

    g_context = "Rows' artist line";
    LinkHost rows = rowsHost();
    const NSRect line = [rows.view() rows_artistTextRectForIndex:2 text:nil];
    rows.click(NSMakePoint(NSMidX(line), NSMidY(line)));
    rows.fire();
    CHECK(rows.lastNavigation() == "artist 2", "to the artist");
}

void testNoNavigation() {
    LinkHost in = linkHost();
    const NSPoint artist = in.cellMiddle(3, kArtist);
    g_context = "a modifier held";
    for (NSEventModifierFlags held : {NSEventModifierFlagCommand, NSEventModifierFlagShift, NSEventModifierFlagOption}) {
        in.click(artist, held);
        CHECK(!in.waiting(), "no link waits (Option edits the tag: SimPlaylistViewEditTests)");
    }
    in.click(artist, NSEventModifierFlagCapsLock);
    CHECK(in.waiting(), "Caps Lock doesn't count");
    [in.view() cancelPendingLink];
    g_context = "released elsewhere";
    in.press(artist);
    in.release(in.cellMiddle(4, kArtist));
    CHECK(!in.waiting(), "another link: no wait");
    in.press(artist);
    in.release(in.cellMiddle(3, 0));
    CHECK(!in.waiting(), "no link: no wait");
    in.press(in.cellMiddle(3, 0));
    in.release(artist);
    CHECK(!in.waiting(), "pressed off it: no wait");
    g_context = "a drag";
    in.press(artist);
    [in.view() mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(artist.x + 2, artist.y))];
    CHECK((bool)in.view()->_links.pressed, "short of the threshold it is still a click");
    [in.view() mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(artist.x + 20, artist.y))];
    CHECK(!in.view()->_links.pressed, "past it, it isn't");
    in.release(artist);
    CHECK(!in.waiting(), "no wait");
    in.fire();
    CHECK_EQ(in.navigations(), 0, "none of them went anywhere");
}

void testADoubleClick() {
    g_context = "a double-click on a link";
    LinkHost in = linkHost();
    const NSPoint artist = in.cellMiddle(3, kArtist);
    in.click(artist);
    CHECK(in.waiting(), "the first click waits");
    in.press(artist, 0, 2);
    CHECK(!in.waiting() && !in.view()->_links.monitor, "the second press cancels it");
    in.release(artist, 0, 2);
    CHECK(!in.waiting(), "its release starts none");
    in.fire();
    CHECK_EQ(in.navigations(), 0, "it goes nowhere");
    CHECK([in.delegate.activations isEqualToArray:@[@3]], "and plays the track, as on any other text");
}

void testWhatCancels() {
    const unichar down = NSDownArrowFunctionKey;
    NSString *arrow = [NSString stringWithCharacters:&down length:1];
    NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:kUp
                                windowNumber:0 context:nil characters:arrow charactersIgnoringModifiers:arrow isARepeat:NO
                                     keyCode:125];
    const auto flags = [](NSEventModifierFlags held) {
        return [NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:held timestamp:kUp
                            windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:55];
    };
    const auto wheel = [](int points) {
        CGEventRef cg = CGEventCreateScrollWheelEvent(nullptr, kCGScrollEventUnitPixel, 1, points);
        NSEvent *event = [NSEvent eventWithCGEvent:cg];
        CFRelease(cg);
        return event;
    };
    struct Case {
        const char *name;
        void (^act)(const LinkHost &in);
        bool cancels;
    };
    const Case cases[] = {
        {"a press elsewhere in the panel", ^(const LinkHost &in) { in.press(in.cellMiddle(5, 0)); }, true},
        {"a right press", ^(const LinkHost &in) {
             [in.view() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, in.cellMiddle(5, 0))];
         }, true},
        {"another button's press, anywhere", ^(const LinkHost &in) {
             [in.view() pendingLinkSawEvent:in.mouse(NSEventTypeOtherMouseDown, NSZeroPoint)];
         }, true},
        {"a key in the panel", ^(const LinkHost &in) { [in.view() keyDown:key]; }, true},
        {"a key anywhere", ^(const LinkHost &in) { [in.view() pendingLinkSawEvent:key]; }, true},
        {"Command going down", ^(const LinkHost &in) {
             [in.view() pendingLinkSawEvent:flags(NSEventModifierFlagCommand)];
         }, true},
        {"Caps Lock", ^(const LinkHost &in) { [in.view() pendingLinkSawEvent:flags(NSEventModifierFlagCapsLock)]; }, false},
        {"a button and a key let go", ^(const LinkHost &in) {
             [in.view() pendingLinkSawEvent:in.mouse(NSEventTypeLeftMouseUp, NSZeroPoint, NSEventModifierFlagCommand)];
             [in.view() pendingLinkSawEvent:[NSEvent keyEventWithType:NSEventTypeKeyUp location:NSZeroPoint modifierFlags:0
                                                            timestamp:kUp windowNumber:0 context:nil characters:@"x"
                                          charactersIgnoringModifiers:@"x" isARepeat:NO keyCode:7]];
         }, false},
        {"the focus lost", ^(const LinkHost &in) { [in.view() resignFirstResponder]; }, true},
        {"the playlist changed", ^(const LinkHost &in) { [in.view() cancelPendingLink]; }, true},
        {"links off", ^(const LinkHost &in) { in.view().linksOffered = NO; }, true},
        {"a scroll past a drag's threshold", ^(const LinkHost &in) { [in.view() scrollWheel:wheel(-12)]; }, true},
        {"a scroll short of it", ^(const LinkHost &in) { [in.view() scrollWheel:wheel(-3)]; }, false},
        {"the mouse moving", ^(const LinkHost &in) { in.move(in.cellMiddle(6, kAlbum)); }, false},
        {"a held button as it ends", ^(const LinkHost &in) { in.view().buttonsDown = YES; }, true},
        {"a press queued as it ends", ^(const LinkHost &in) { in.view().queued = YES; }, true},
    };
    for (const Case &c : cases) {
        g_context = std::string("in the wait: ") + c.name;
        LinkHost in = linkHost();
        in.click(in.cellMiddle(3, kArtist));
        CHECK(in.waiting(), "it waits");
        c.act(in);
        in.fire();
        CHECK_EQ(in.navigations(), c.cancels ? 0 : 1, c.cancels ? "cancelled" : "still goes");
        CHECK(!in.waiting() && !in.view()->_links.monitor && !in.view()->_links.timer, "and nothing is left of it");
    }
    g_context = "a scroll in small steps";
    LinkHost in = linkHost();
    in.click(in.cellMiddle(3, kArtist));
    [in.view() scrollWheel:wheel(-3)];
    CHECK(in.waiting(), "the first doesn't cancel");
    [in.view() scrollWheel:wheel(-3)];
    CHECK(!in.waiting(), "together they do");

    g_context = "an edit that comes while the wait's end looks at the queue";
    LinkHost last = linkHost();
    last.click(last.cellMiddle(3, kArtist));
    LinkView *view = last.view();
    __weak LinkView *weakView = view;
    view.duringQueueLook = ^{
        [weakView cancelPendingLink];
    };
    last.fire();
    CHECK_EQ(last.navigations(), 0, "cancels it");
    CHECK(!last.waiting() && !view->_links.monitor && !view->_links.timer, "and nothing is left of it");
    view.duringQueueLook = nil;
    last.click(last.cellMiddle(3, kArtist));
    last.fire();
    CHECK_EQ(last.navigations(), 1, "the next click goes");

    g_context = "an event the monitor hands on";
    LinkHost seen = linkHost();
    seen.click(seen.cellMiddle(3, kArtist));
    seen.view()->_links.insideMonitor = true;
    [seen.view() pendingLinkSawEvent:key];
    seen.view()->_links.insideMonitor = false;
    CHECK(!seen.waiting(), "cancels at once");
    CHECK(seen.view()->_links.monitor != nil, "the monitor isn't removed from inside its own block");
    drainMain();
    CHECK(!seen.view()->_links.monitor, "but a turn later");
}

#pragma mark - The right-clicked track

void testRightClickedTrack() {
    g_context = "the right-clicked track";
    LinkHost in = linkHost();
    const auto clicked = [&](NSPoint point) {
        in.delegate.lastClickedIndex = -2;
        [in.view() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, point)];
        return in.delegate.lastClickedIndex;
    };
    CHECK_EQ(clicked(in.cellMiddle(3, 0)), 3, "a row's");
    [in.view() applySelection:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 4)]];
    CHECK_EQ(clicked(in.cellMiddle(4, 0)), 4, "a row's inside a selection of several");
    CHECK_EQ(in.view().selectedIndices.count, 4, "which it keeps");
    CHECK_EQ(clicked(in.headingMiddle(1)), 8, "a header: its group's first");
    CHECK_EQ(clicked(NSMakePoint(40, NSMidY([in.view() rectForRow:[in.view() rowForPlaylistIndex:12]]))), 8,
             "the group column: likewise");
    CHECK_EQ(clicked(NSMakePoint(300, NSMaxY([in.view() rectForRow:[in.view() rowCount] - 1]) + 20)), -1, "empty space: none");
    LinkHost rows = rowsHost();
    const NSRect line = [rows.view() rows_artistTextRectForIndex:2 text:nil];
    [rows.view() rightMouseDown:rows.mouse(NSEventTypeRightMouseDown, NSMakePoint(NSMidX(line), NSMidY(line)))];
    CHECK_EQ(rows.delegate.lastClickedIndex, 2, "Rows: the row's");
    [rows.view() rightMouseDown:rows.mouse(NSEventTypeRightMouseDown, rows.headingMiddle(1))];
    CHECK_EQ(rows.delegate.lastClickedIndex, 5, "and a header's group's first");
}

#pragma mark - Off, and Grid

void testLinksOff() {
    g_context = "links off";
    LinkHost in = linkHost();
    in.view().linksOffered = NO;
    in.delegate.linksLiveRequests = 0;
    const NSUInteger areas = in.view().trackingAreas.count;
    LinkHost other = linkHost();
    CHECK_EQ(other.view().trackingAreas.count, areas + 1, "on, one tracking area more");
    const Bitmap off = drawSlice(in.view(), kSlice, kLight);
    in.move(in.cellMiddle(3, kArtist));
    in.click(in.cellMiddle(3, kArtist));
    in.fire();
    [in.view() viewportDidMove];
    [in.view() reloadData];
    drainMain();
    CHECK_EQ(in.delegate.linksLiveRequests, 0, "nothing asked");
    CHECK_EQ(in.delegate.linkKeyRequests + in.delegate.headerKindRequests, 0, "no track formatted");
    CHECK_EQ(in.view().cursorSets, 0, "no cursor set");
    CHECK_EQ(in.navigations(), 0, "and nowhere gone");
    [in.view() applySelection:[NSIndexSet indexSet]];
    CHECK(drawSlice(in.view(), kSlice, kLight).bytes == off.bytes, "drawn as before");
    CHECK(drawSlice(other.view(), kSlice, kLight).bytes == off.bytes, "and as with links on and nothing hovered");

    g_context = "links turned off over one";
    other.move(other.cellMiddle(3, kArtist));
    other.view().linksOffered = NO;
    CHECK(!other.view()->_links.hover && !other.view().hand, "no hover, the arrow back");
}

void testGridHasNone() {
    g_context = "Grid";
    LinkHost in = linkHost();
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleGrid;
    in.view().groupColumnWidth = 0;
    [in.view() applySettings:simplaylist::styledViewSettings(s)];
    const simplaylist::GroupLayout raw = simplaylist::makeGroupLayout(20, 20, {0, 5}, {"Album 0", "Album 1"}, {}, {});
    [in.view() applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), 0)];
    for (CGFloat y = 5; y < 300; y += 10) {
        for (CGFloat x = 5; x < 600; x += 20) {
            in.move(NSMakePoint(x, y));
            if (!in.view()->_links.hover) continue;
            CHECK(false, "no link anywhere in it");
            return;
        }
    }
    CHECK_EQ(in.delegate.linkKeyRequests + in.delegate.headerKindRequests, 0, "and no track formatted");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testTheTextAlone();
        testWhichTextLinks();
        testRowsArtistLine();
        testRowsColumns();
        testListHeadings();
        testDateAndBpm();
        testGenres();
        testGenresCut();
        testWhichGenres();
        testFromGenreToGenre();
        testGenresChangedUnderTheMouse();
        testHoverDraws();
        testCursor();
        testCursorWithNoLinks();
        testDragHasNoHover();
        testHiddenUnderTheMouse();
        testUnderAnotherView();
        testLinksComeAndGo();
        testHeaderKinds();
        testAPlainClick();
        testNoNavigation();
        testADoubleClick();
        testWhatCancels();
        testRightClickedTrack();
        testLinksOff();
        testGridHasNone();
    }
    TEST_MAIN_END();
}
