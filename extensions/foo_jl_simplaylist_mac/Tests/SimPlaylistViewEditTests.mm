//
//  SimPlaylistViewEditTests.mm
//  foo_simplaylist_mac
//
//  In-place tag editing (S47; SimPlaylistView+Edit.h), window-less as the other view suites are (Tests/ViewFixtures.h), but
//  where the first responder matters, in a window that is never shown.
//  - Which click edits: on the only selected track's text, in a view that had the focus; every column kind in List and Rows;
//    a title's place against its ink; the link, setting and Option table; a drag and a double-click as before; Grid none.
//  - The wait and the request: what cancels each, a late answer, one that never comes.
//  - The field: its place over the cell and after a layout, a width or a scroll; Return, Esc, Tab, undo, a refused text.
//  - Its end: leaving saves, through every way to leave; what the user didn't do saves nothing.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm src/Core/GroupLayout.mm
// TEST_DEPS: src/Core/SimPlaylistSettings.cpp
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/UI/SimPlaylistView+Edit.h"
#import "../src/UI/SimPlaylistView+ListParts.h"
#include "simplaylist/DisplayStyle.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
#include <string>

using namespace fixtures;
using simplaylist::TextPlace;

// "Title 3", "Artist 3", "Album 3", "7", "–", "Codec" for the columns; the title and artist, then "Album 3" and "?" in Rows,
// or nothing with blank.
@interface EditSource : FakeViewDataSource
@property (nonatomic) BOOL blank;
@property (nonatomic, copy) NSArray<NSString *> *cells;  // List's, instead of those
@end

@implementation EditSource
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForIndex:(NSInteger)playlistIndex {
    if (_cells) return _cells;
    const long i = (long)playlistIndex;
    return @[[NSString stringWithFormat:@"Title %ld", i], [NSString stringWithFormat:@"Artist %ld", i],
             [NSString stringWithFormat:@"Album %ld", i], @"7", @"\u2013", @"Codec", @"Composer"];
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    const long i = (long)playlistIndex;
    if (_blank) return @[@"", @"", @"", @"", @""];
    return @[[NSString stringWithFormat:@"Title %ld", i], [NSString stringWithFormat:@"Artist %ld", i],
             [NSString stringWithFormat:@"Album %ld", i], @"?"];
}
@end

typedef void (^Answer)(SimPlaylistTagEdit *);

// The track at an index is index + shift, so a test moves the list by shift. A request is answered at once with "Old",
// unless it waits (later) or there is nothing to edit.
@interface EditDelegate : FakeViewDelegate
@property (nonatomic) NSInteger shift;
@property (nonatomic) BOOL noTag;
@property (nonatomic) BOOL waits;
@property (nonatomic, copy) Answer later;
@property (nonatomic, copy) NSString *placeholder;
@property (nonatomic) BOOL refuses;
@property (nonatomic, copy) NSArray<NSString *> *genres;  // every track's
@property (nonatomic) BOOL draws;  // a drag has something to carry
@property (nonatomic) NSInteger dragAsks;
@property (nonatomic, readonly) NSMutableArray<NSString *> *requests;  // "builtin.title %title% 3"
@property (nonatomic, readonly) NSMutableArray<NSString *> *saves;     // "3 New"
- (SimPlaylistTagEdit *)editAt:(NSInteger)index;
@end

@implementation EditDelegate
- (instancetype)init {
    self = [super init];
    if (self) {
        _requests = [NSMutableArray array];
        _saves = [NSMutableArray array];
    }
    return self;
}
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    return @(playlistIndex + _shift);
}
- (NSString *)playlistView:(SimPlaylistView *)view
             linkKeyOfKind:(BrowserLinks::LinkKind)kind
           atPlaylistIndex:(NSInteger)playlistIndex {
    return @"key";
}
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
                     linkValuesOfKind:(BrowserLinks::LinkKind)kind
                      atPlaylistIndex:(NSInteger)playlistIndex {
    return _genres;
}
- (SimPlaylistTagEdit *)editAt:(NSInteger)index {
    SimPlaylistTagEdit *edit = [[SimPlaylistTagEdit alloc] init];
    edit.text = _placeholder ? @"" : @"Old";
    edit.placeholder = _placeholder;
    edit.fieldName = @"Title";
    edit.trackTitle = @"Song";
    edit.token = @(index + _shift);
    return edit;
}
- (void)playlistView:(SimPlaylistView *)view
    prepareTagEditOfColumnId:(NSString *)columnId
                     pattern:(NSString *)pattern
             atPlaylistIndex:(NSInteger)playlistIndex
                  completion:(Answer)completion {
    [_requests addObject:[NSString stringWithFormat:@"%@ %@ %ld", columnId, pattern, (long)playlistIndex]];
    if (_waits) _later = completion;
    else completion(_noTag ? nil : [self editAt:playlistIndex]);
}
- (BOOL)playlistView:(SimPlaylistView *)view tagEdit:(SimPlaylistTagEdit *)edit isAtPlaylistIndex:(NSInteger)playlistIndex {
    return [edit.token isEqual:@(playlistIndex + _shift)];
}
- (BOOL)playlistView:(SimPlaylistView *)view saveTagEdit:(SimPlaylistTagEdit *)edit text:(NSString *)text {
    [_saves addObject:[NSString stringWithFormat:@"%@ %@", edit.token, text]];
    return !_refuses;
}
- (SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices {
    _dragAsks++;
    return nil;
}
@end

// No real mouse, queue, cursor or press, as the links' suite has it.
@interface EditView : CountingPlaylistView
@property (nonatomic) BOOL buttonsDown;
@property (nonatomic) NSInteger press;  // the event number of the press being handled, -1 for none
@end

@implementation EditView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) _press = -1;
    return self;
}
- (BOOL)links_buttonsDown {
    return _buttonsDown;
}
- (BOOL)links_pressOrKeyQueued {
    return NO;
}
- (void)links_setCursor:(NSCursor *)cursor {
}
- (NSInteger)edit_currentPress {
    return _press;
}
@end

namespace {

const NSSize kVisible = NSMakeSize(700, 300);
const NSAppearanceName kLight = NSAppearanceNameAqua;
const NSTimeInterval kUp = 1000;  // a mouse-up's time, on the events' clock
enum { kTitle, kArtist, kAlbum, kNumber, kDate, kCodec, kComposer };  // the columns

ColumnDefinition *column(NSString *identifier, NSString *pattern, CGFloat width,
                         ColumnAlignment alignment = ColumnAlignmentLeft) {
    ColumnDefinition *made = [ColumnDefinition columnWithName:identifier pattern:pattern width:width alignment:alignment];
    made.identifier = identifier;
    return made;
}

NSArray<ColumnDefinition *> *listColumns(CGFloat titleWidth = 120) {
    return @[
        column(@"builtin.title", @"%title%", titleWidth), column(@"builtin.artist", @"%artist%", 100),
        column(@"builtin.album", @"%album%", 100, ColumnAlignmentCenter),
        column(@"builtin.tracknumber", @"%tracknumber%", 40, ColumnAlignmentRight),
        column(@"builtin.date", @"%date%", 60), column(@"builtin.codec", @"%codec%", 60),
        column(@"custom.1", @"[%composer%]", 80),
    ];
}

// What was dispatched to the main queue up to now has run.
void drainMain() {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        done = YES;
    });
    while (!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
}

struct EditHost {
    HostedView host;
    EditDelegate *delegate = nil;
    NSWindow *window = nil;
    NSView *other = nil;  // another view of the window, which takes the focus

    EditView *view() const { return (EditView *)host.view; }
    simplaylist::EditState &state() const { return view()->_edit; }
    SimPlaylistTagField *field() const { return view()->_edit.field; }
    NSText *editor() const { return field().currentEditor; }

    NSEvent *mouse(NSEventType type, NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1,
                   NSInteger number = 0) const {
        const NSPoint at = window ? [view() convertPoint:point toView:nil]
                                  : NSMakePoint(point.x, view().viewportHeight - (point.y - clipOriginY(host)));
        return [NSEvent mouseEventWithType:type location:at modifierFlags:modifiers timestamp:kUp windowNumber:0 context:nil
                               eventNumber:number clickCount:clicks pressure:1];
    }
    void press(NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1, NSInteger number = 0) const {
        [view() mouseDown:mouse(NSEventTypeLeftMouseDown, point, modifiers, clicks, number)];
    }
    void release(NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        [view() mouseUp:mouse(NSEventTypeLeftMouseUp, point, modifiers, clicks)];
    }
    void click(NSPoint point, NSEventModifierFlags modifiers = 0, NSInteger clicks = 1) const {
        press(point, modifiers, clicks);
        release(point, modifiers, clicks);
    }
    void fire(NSTimeInterval late = 0) const { [view() firePendingLinkAt:kUp + NSEvent.doubleClickInterval + late]; }
    bool waiting() const { return [view() links_waiting]; }
    bool nothingLeft() const { return !waiting() && !view()->_links.monitor && !view()->_links.timer && !state().track; }

    void select(NSInteger index) const { [view() applySelection:[NSIndexSet indexSetWithIndex:(NSUInteger)index]]; }
    NSRect text(NSInteger index, int place) const {
        return view().displayStyle == simplaylist::kDisplayStyleRows
                   ? [view() rows_cellForIndex:index place:place text:nil].text
                   : [view() cellForIndex:index column:place text:nil].text;
    }
    NSPoint middle(NSInteger index, int place) const {
        const NSRect rect = text(index, place);
        return NSMakePoint(NSMidX(rect), NSMidY(rect));
    }
    // The only selected track's text clicked, and the wait over.
    void open(NSInteger index = 3, int place = kTitle) const {
        select(index);
        click(middle(index, place));
        fire();
    }
    void type(NSString *typed) const {
        if (editor()) [(NSTextView *)editor() insertText:typed replacementRange:NSMakeRange(0, editor().string.length)];
        else field().stringValue = typed;
    }
    BOOL command(SEL selector) const {
        return [(id<NSTextFieldDelegate>)view() control:field() textView:(NSTextView *)editor() doCommandBySelector:selector];
    }
    std::string request() const { return delegate.requests.lastObject.UTF8String ?: ""; }
    std::string save() const { return delegate.saves.lastObject.UTF8String ?: ""; }
};

EditHost editHost(bool inWindow = false, const simplaylist::SimPlaylistSettings &s = settings()) {
    EditHost made;
    made.host = hostedView(kVisible, s, [EditView class]);
    made.delegate = [[EditDelegate alloc] init];
    made.host.source = [[EditSource alloc] init];
    made.host.delegate = made.delegate;
    made.host.view.dataSource = made.host.source;
    made.host.view.delegate = made.delegate;
    made.host.view.columns = listColumns();
    [made.host.view applyDisplayLayout:groupedLayout(40, 8)];
    if (inWindow) {
        const NSRect rect = NSMakeRect(0, 0, kVisible.width, kVisible.height);
        made.window = [[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered defer:YES];
        made.window.releasedWhenClosed = NO;
        NSView *content = [[NSView alloc] initWithFrame:rect];
        made.window.contentView = content;
        [content addSubview:made.host.scrollView];
        made.other = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [content addSubview:made.other];
        [made.window makeFirstResponder:made.host.view];
    }
    return made;
}

simplaylist::SimPlaylistSettings rowsSettings() {
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleRows;
    s.rowsGroupHeaders = 1;
    s.nowPlayingShading = NO;  // so the playing row's ink is its text's
    return s;
}

EditHost rowsHost() {
    EditHost made = editHost();
    const simplaylist::SimPlaylistSettings s = rowsSettings();
    made.view().groupColumnWidth = 0;
    [made.view() applySettings:simplaylist::styledViewSettings(s)];
    made.view().rowsColumns = @[column(@"builtin.album", @"%album%", 120), column(@"builtin.bpm", @"%BPM%", 50)];
    const simplaylist::GroupLayout raw = simplaylist::makeGroupLayout(20, 20, {0, 5}, {"Album 0", "Album 1"}, {}, {});
    [made.view() applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), 0)];
    return made;
}

NSEvent *keyEvent(NSString *characters, NSEventModifierFlags modifiers = 0) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers timestamp:kUp
                        windowNumber:0 context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:NO
                             keyCode:0];
}

NSEvent *flagsEvent(NSEventModifierFlags held) {
    return [NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:held timestamp:kUp
                        windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:58];
}

NSEvent *wheelEvent(int points) {
    CGEventRef cg = CGEventCreateScrollWheelEvent(nullptr, kCGScrollEventUnitPixel, 1, points);
    NSEvent *event = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    return event;
}

#pragma mark - Which click edits

void testTheOnlySelectedTrack() {
    EditHost in = editHost();
    const NSPoint title = in.middle(3, kTitle);
    g_context = "a track that isn't selected";
    in.click(title);
    CHECK(!in.waiting(), "its first click only selects it");
    CHECK([in.view().selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndex:3]], "as before");

    g_context = "the only selected track";
    in.press(title);
    CHECK(!in.waiting(), "nothing waits at the press");
    in.release(title);
    CHECK(in.waiting() && in.view()->_links.monitor && in.view()->_links.timer.valid, "the release starts the wait");
    CHECK(!in.view()->_links.pending, "which is no link's");
    in.fire(-0.001);
    CHECK(in.delegate.requests.count == 0 && in.waiting(), "nothing is asked before it is due");
    in.fire();
    CHECK(in.request() == "builtin.title %title% 3", "then the tag is asked for");
    CHECK(in.field() != nil && in.nothingLeft(), "and the field is open");
    CHECK(in.delegate.linksLiveRequests == 0, "with links off, none was asked about");

    g_context = "one of several selected";
    EditHost several = editHost();
    [several.view() applySelection:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)]];
    several.click(several.middle(3, kTitle));
    CHECK(!several.waiting(), "its click selects it alone");

    g_context = "the press that gave the view the focus";
    EditHost focused = editHost();
    focused.select(3);
    focused.view().press = 41;
    [focused.view() becomeFirstResponder];
    focused.press(title, 0, 1, 41);
    focused.release(title);
    CHECK(!focused.waiting(), "only focuses it");
    focused.press(title, 0, 1, 42);
    focused.release(title);
    CHECK(focused.waiting(), "the next one edits");

    g_context = "nothing to edit";
    EditHost none = editHost();
    none.delegate.noTag = YES;
    none.open();
    CHECK(none.delegate.requests.count == 1 && !none.field() && none.nothingLeft(), "asked, answered no, no field");
}

void testDragAndDoubleClick() {
    g_context = "a double-click on the only selected track";
    EditHost in = editHost();
    in.select(3);
    const NSPoint title = in.middle(3, kTitle);
    in.click(title);
    CHECK(in.waiting(), "its first click waits");
    in.press(title, 0, 2);
    in.release(title, 0, 2);
    CHECK(in.nothingLeft(), "the second ends that");
    in.fire();
    CHECK([in.delegate.activations isEqualToArray:@[@3]] && in.delegate.requests.count == 0, "it plays, and edits nothing");

    g_context = "a drag from the only selected track";
    in.press(title);
    [in.view() mouseDragged:in.mouse(NSEventTypeLeftMouseDragged, NSMakePoint(title.x + 20, title.y))];
    CHECK_EQ(in.delegate.dragAsks, 1, "drags");
    in.release(title);
    CHECK(!in.waiting(), "and doesn't edit");

    g_context = "a click that isn't plain, or ends elsewhere";
    for (NSEventModifierFlags held : {NSEventModifierFlagShift, NSEventModifierFlagCommand}) {
        in.select(3);
        in.click(title, held);
        CHECK(!in.waiting(), "a modifier");
    }
    in.select(3);
    in.press(title, NSEventModifierFlagOption);
    in.release(title);
    CHECK(!in.waiting(), "Option let go of before the release");
    in.press(title);
    in.release(in.middle(3, kArtist));
    CHECK(!in.waiting(), "another text");
}

void testEveryColumn() {
    const struct {
        int place;
        const char *request;
    } list[] = {
        {kTitle, "builtin.title %title% 3"},        {kArtist, "builtin.artist %artist% 3"},
        {kAlbum, "builtin.album %album% 3"},        {kNumber, "builtin.tracknumber %tracknumber% 3"},
        {kDate, "builtin.date %date% 3"},           {kCodec, ""},
        {kComposer, "custom.1 [%composer%] 3"},
    };
    for (const auto &row : list) {
        g_context = "List's column " + std::to_string(row.place);
        EditHost in = editHost();
        in.open(3, row.place);
        CHECK(in.request() == row.request, "asks for its tag, a technical one's for none");
        CHECK_EQ(in.field() != nil, *row.request != 0, "and opens");
        if (!in.field()) continue;
        const simplaylist::TextCell cell = [in.view() cellForIndex:3 column:row.place text:nil];
        CHECK_DOUBLE_EQ(NSMidX(in.field().frame), NSMidX(cell.cell), "over the whole cell");
        CHECK(NSWidth(in.field().frame) > NSWidth(cell.cell) && NSWidth(in.field().frame) <= NSWidth(cell.cell) + 8,
              "the border in its margin");
        CHECK_DOUBLE_EQ(NSHeight(in.field().frame), NSHeight(cell.cell) + 4, "2 pt over and under the text");
        CHECK(NSContainsRect([in.view() rectForRow:[in.view() rowForPlaylistIndex:3]], in.field().frame), "within the row");
        CHECK(in.field().font == cell.font && in.field().alignment == cell.alignment, "in its font and alignment");
    }
    const struct {
        int place;
        const char *request;
    } rows[] = {
        {BrowserLinks::kTitleLinePlace, "builtin.title %title% 2"},
        {BrowserLinks::kArtistLinePlace, "builtin.artist [%artist%] 2"},
        {0, "builtin.album %album% 2"},
        {1, "builtin.bpm %BPM% 2"},
    };
    for (const auto &row : rows) {
        g_context = "Rows' place " + std::to_string(row.place);
        EditHost in = rowsHost();
        in.open(2, row.place);
        CHECK(in.request() == row.request, "asks for its tag");
        CHECK(in.field() && NSContainsRect([in.view() rectForRow:[in.view() rowForPlaylistIndex:2]], in.field().frame),
              "and opens in the row");
    }

    g_context = "a lone dash";
    EditHost in = editHost();
    in.select(3);
    const NSRect dash = in.text(3, kDate);
    CHECK(NSWidth(dash) < 12, "is narrow");
    CHECK((bool)[in.view() edit_placeAt:NSMakePoint(NSMinX(dash) + 22, NSMidY(dash))], "but 24 pt take the click");
    CHECK(![in.view() edit_placeAt:NSMakePoint(NSMinX(dash) + 26, NSMidY(dash))], "and no more");
    const NSRect number = in.text(3, kNumber);
    CHECK((bool)[in.view() edit_placeAt:NSMakePoint(NSMaxX(number) - 22, NSMidY(number))], "leftwards for one on the right");
    const NSRect title = in.text(3, kTitle);
    CHECK(![in.view() edit_placeAt:NSMakePoint(NSMaxX(title) + 10, NSMidY(title))], "a wide text takes its own width");
}

// A missing value is drawn as nothing in Rows: the column's slot takes the click.
void testRowsBlankSlot() {
    EditHost in = rowsHost();
    ((EditSource *)in.host.source).blank = YES;
    in.view().rowsColumns = @[column(@"builtin.album", @"%album%", 120), column(@"builtin.bpm", @"%BPM%", 50, ColumnAlignmentRight),
                              column(@"builtin.codec", @"%codec%", 40), column(@"builtin.key", @"%x%", 40)];
    const auto cell = [&](int place) { return [in.view() rows_cellForIndex:2 place:place text:nil]; };
    const auto at = [&](CGFloat x, int place) { return [in.view() edit_placeAt:NSMakePoint(x, NSMidY(cell(place).cell))]; };
    for (int place : {0, 1}) {
        g_context = "Rows' blank slot " + std::to_string(place);
        const NSRect slot = cell(place).cell;
        CHECK(NSIsEmptyRect(cell(place).text) && !NSIsEmptyRect(slot), "has no text, and its room");
        const TextPlace want{2, place};
        CHECK(at(NSMinX(slot) + 1, place) == want && at(NSMidX(slot), place) == want && at(NSMaxX(slot) - 1, place) == want,
              "all of it is hit");
        CHECK(!(at(NSMinX(slot) - 2, place) == want) && !(at(NSMaxX(slot) + 2, place) == want), "and nothing beside it");
        CHECK(![in.view() edit_placeAt:NSMakePoint(NSMidX(slot), NSMinY(slot) - 2)], "nor over its line");
    }
    g_context = "Rows' blank slot of a technical column, and of a Key column with a changed pattern";
    CHECK(!at(NSMidX(cell(2).cell), 2) && !at(NSMidX(cell(3).cell), 3), "none");

    g_context = "Rows' blank slot, clicked";
    in.select(2);
    const NSRect slot = cell(1).cell;
    in.click(NSMakePoint(NSMidX(slot), NSMidY(slot)));
    CHECK(in.waiting(), "waits");
    in.fire();
    CHECK(in.request() == "builtin.bpm %BPM% 2", "asks for its tag");
    CHECK(in.field() && in.field().alignment == NSTextAlignmentRight && in.field().font == cell(1).font,
          "and opens in the slot's alignment and font");
    CHECK_DOUBLE_EQ(NSMidX(in.field().frame), NSMidX(slot), "over the slot");

    g_context = "Rows' blank title and artist";
    EditHost lines = rowsHost();
    ((EditSource *)lines.host.source).blank = YES;
    lines.view().rowsColumns = @[column(@"builtin.album", @"%album%", 120)];
    const NSRect title = [lines.view() rows_cellForIndex:2 place:BrowserLinks::kTitleLinePlace text:nil].cell;
    CHECK(![lines.view() edit_placeAt:NSMakePoint(NSMinX(title) + 5, NSMidY(title))], "take none");
}

void testRowsTitlePlace() {
    g_context = "Rows' title line";
    EditHost in = rowsHost();
    const auto check = [&](const char *what) {
        const NSRect text = [in.view() rows_titleTextRectForIndex:2 text:nil];
        const Bitmap bitmap = drawSlice(in.view(), NSMakeRect(0, 0, 700, 300), kLight);
        const RGBA background = resolved([NSColor controlBackgroundColor], kLight);
        const CGFloat top = std::ceil(NSMinY(text)), bottom = std::floor(NSMaxY(text));
        CHECK(inkCount(bitmap, std::floor(NSMinX(text)), top, std::ceil(NSMaxX(text)), bottom, background, 24) > 20, what);
        CHECK_EQ(inkCount(bitmap, std::ceil(NSMaxX(text)) + 1, top, NSMaxX(text) + 60, bottom, background, 24), 0,
                 "and nothing right of it");
        return NSWidth(text);
    };
    const CGFloat plain = check("the title is drawn there");
    in.view().playingIndex = 2;
    CHECK(check("with its playing mark") > plain + 5, "which counts");
    NSString *title = nil;
    [in.view() rows_titleTextRectForIndex:2 text:&title];
    CHECK([title isEqualToString:@"Title 2"], "but not in the text");
}

void testLinkAndSetting() {
    const struct {
        const char *name;
        bool live, only, edits;  // the setting
        NSEventModifierFlags held;
        const char *outcome;
    } rows[] = {
        {"a link, setting Open", true, true, false, 0, "open"},
        {"with Option", true, true, false, NSEventModifierFlagOption, "edit"},
        {"with Option, not the only one selected", true, false, false, NSEventModifierFlagOption, ""},
        {"not selected", true, false, false, 0, "open"},
        {"a link, setting Edit", true, true, true, 0, "edit"},
        {"with Option, setting Edit", true, true, true, NSEventModifierFlagOption, "open"},
        {"not selected, setting Edit", true, false, true, 0, ""},
        {"no live link, setting Open", false, true, false, 0, "edit"},
        {"no live link, with Option", false, true, false, NSEventModifierFlagOption, "edit"},
        {"no live link, not selected", false, false, false, 0, ""},
    };
    for (const auto &row : rows) {
        g_context = row.name;
        simplaylist::SimPlaylistSettings s = settings();
        s.linkClick = row.edits;
        EditHost in = editHost(false, s);
        in.view().linksOffered = YES;
        in.delegate.linksLive = row.live;
        in.select(row.only ? 3 : 9);
        const NSPoint artist = in.middle(3, kArtist);
        [in.view() mouseMoved:in.mouse(NSEventTypeMouseMoved, artist, 0, 0)];
        CHECK_EQ((bool)in.view()->_links.hover, row.live && !row.edits, "underlined only where a click opens");
        in.click(artist, row.held);
        CHECK_EQ(in.waiting(), *row.outcome != 0, "waits when it does something");
        in.fire();
        const std::string outcome = std::string(in.delegate.navigations.count ? "open" : "") + (in.field() ? "edit" : "");
        CHECK(outcome == row.outcome, "opens the link, edits the tag, or neither");
    }

    g_context = "a heading with clicks set to edit";
    simplaylist::SimPlaylistSettings s = settings();
    s.linkClick = 1;
    EditHost in = editHost(false, s);
    in.view().linksOffered = in.view().showsBrowser = YES;
    in.delegate.linksLive = YES;
    const NSRect heading = [in.view() headingTextRectForGroup:0];
    const NSPoint at = NSMakePoint(NSMidX(heading), NSMidY(heading));
    in.view()->_links.headerKinds[0] = BrowserLinks::LinkKind::Album;
    in.view()->_links.headerGeneration = in.view().layoutGeneration;
    in.click(at, NSEventModifierFlagOption);
    CHECK(!in.waiting(), "Option does nothing there");
    in.click(at);
    in.fire();
    CHECK([in.delegate.navigations isEqualToArray:@[@"album 0"]], "a plain click still opens it");
}

// Date, Genre and BPM (S48) go by the same table.
EditHost tagHost(NSArray<NSString *> *genres, NSString *drawn, bool edits) {
    simplaylist::SimPlaylistSettings s = settings();
    s.linkClick = edits;
    EditHost made = editHost(false, s);
    ((EditSource *)made.host.source).cells = @[@"2001-02-03", drawn, @"128"];
    made.delegate.genres = genres;
    made.view().columns = @[column(@"builtin.date", @"%date%", 100), column(@"builtin.genre", @"%genre%", 200),
                            column(@"builtin.bpm", @"%BPM%", 60, ColumnAlignmentRight)];
    [made.view() clearFormattedValuesCache];
    made.view().linksOffered = YES;
    made.delegate.linksLive = YES;
    return made;
}

void testTagLinks() {
    const struct {
        int place;
        const char *name, *opened, *asked;
    } kinds[] = {
        {0, "Date", "year 3", "builtin.date %date% 3"},
        {1, "Genre", "genre House 3", "builtin.genre %genre% 3"},
        {2, "BPM", "bpm 3", "builtin.bpm %BPM% 3"},
    };
    NSArray<NSString *> *two = @[@"House", @"Techno"];
    // In the first genre, or in the middle of the others' text.
    const auto spot = [](const EditHost &in, int place) {
        const NSRect text = in.text(3, place);
        return NSMakePoint(place == 1 ? NSMinX(text) + 4 : NSMidX(text), NSMidY(text));
    };
    for (const auto &kind : kinds) {
        for (bool edits : {false, true}) {
            for (NSEventModifierFlags held : {(NSEventModifierFlags)0, (NSEventModifierFlags)NSEventModifierFlagOption}) {
                for (bool only : {true, false}) {
                    g_context = std::string(kind.name) + (edits ? ", setting Edit" : ", setting Open") + (held ? ", Option" : "") +
                                (only ? "" : ", not selected");
                    EditHost in = tagHost(two, @"House, Techno", edits);
                    in.select(only ? 3 : 9);
                    in.click(spot(in, kind.place), held);
                    in.fire();
                    const bool opens = edits == (held != 0), asks = !opens && only;
                    CHECK(std::string([in.delegate.navigations.lastObject UTF8String] ?: "") == (opens ? kind.opened : ""),
                          "opens the link");
                    CHECK(in.request() == (asks ? kind.asked : ""), "or edits the tag");
                }
            }
        }
    }

    g_context = "from one genre to another";
    for (bool edits : {false, true}) {
        EditHost in = tagHost(two, @"House, Techno", edits);
        in.select(3);
        const NSRect text = in.text(3, 1);
        for (NSEventModifierFlags held : {(NSEventModifierFlags)0, (NSEventModifierFlags)NSEventModifierFlagOption}) {
            in.press(NSMakePoint(NSMinX(text) + 4, NSMidY(text)), held);
            in.release(NSMakePoint(NSMaxX(text) - 4, NSMidY(text)), held);
            CHECK(!in.waiting(), "neither opens nor edits, though it is one text");
        }
    }

    g_context = "a missing genre";
    EditHost missing = tagHost(@[], @"?", false);
    missing.select(3);
    missing.click(missing.middle(3, 1));
    missing.fire();
    CHECK(missing.request() == "builtin.genre %genre% 3" && missing.delegate.navigations.count == 0, "is no link: a click edits");
}

void testGridHasNone() {
    g_context = "Grid";
    EditHost in = editHost();
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleGrid;
    in.view().groupColumnWidth = 0;
    [in.view() applySettings:simplaylist::styledViewSettings(s)];
    const simplaylist::GroupLayout raw = simplaylist::makeGroupLayout(20, 20, {0, 5}, {"Album 0", "Album 1"}, {}, {});
    [in.view() applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(s), 0)];
    int places = 0;
    for (CGFloat y = 5; y < 300; y += 10) {
        for (CGFloat x = 5; x < 700; x += 20) {
            if ([in.view() edit_placeAt:NSMakePoint(x, y)]) places++;
        }
    }
    CHECK_EQ(places, 0, "nothing to edit anywhere in it");
}

#pragma mark - The wait and the request

void testWhatCancels() {
    struct Case {
        const char *name;
        void (^act)(const EditHost &in);
        bool cancels;
    };
    const Case cases[] = {
        {"a press elsewhere", ^(const EditHost &in) { in.press(in.middle(5, kTitle)); }, true},
        {"a right press", ^(const EditHost &in) {
             [in.view() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, in.middle(3, kTitle))];
         }, true},
        {"a key anywhere", ^(const EditHost &in) { [in.view() pendingLinkSawEvent:keyEvent(@"x")]; }, true},
        {"Command going down", ^(const EditHost &in) {
             [in.view() pendingLinkSawEvent:flagsEvent(NSEventModifierFlagCommand)];
         }, true},
        {"Option released", ^(const EditHost &in) { [in.view() pendingLinkSawEvent:flagsEvent(0)]; }, false},
        {"a scroll", ^(const EditHost &in) { [in.view() scrollWheel:wheelEvent(-12)]; }, true},
        {"a small scroll", ^(const EditHost &in) { [in.view() scrollWheel:wheelEvent(-3)]; }, false},
        {"the focus lost", ^(const EditHost &in) { [in.view() resignFirstResponder]; }, true},
        {"another playlist", ^(const EditHost &in) { [in.view() cancelPendingLink]; }, true},
        {"the tracks moved", ^(const EditHost &in) {
             in.delegate.shift = 1;
             [in.view() tracksMayHaveChanged];
         }, true},
        {"the tracks looked at again, the same", ^(const EditHost &in) { [in.view() tracksMayHaveChanged]; }, false},
        {"other columns", ^(const EditHost &in) { in.view().columns = [listColumns() subarrayWithRange:NSMakeRange(0, 3)]; }, true},
        {"a column's width", ^(const EditHost &in) { in.view().columns = listColumns(150); }, false},
        {"another row size", ^(const EditHost &in) {
             simplaylist::SimPlaylistSettings s = settings();
             s.displaySize = 2;
             [in.view() applySettings:s];
         }, true},
        {"the page hidden", ^(const EditHost &in) { in.host.scrollView.hidden = YES; }, true},
    };
    for (const Case &c : cases) {
        for (bool asked : {false, true}) {
            g_context = std::string(asked ? "while the tag is asked for: " : "in the wait: ") + c.name;
            EditHost in = editHost();
            in.delegate.waits = asked;
            in.select(3);
            in.click(in.middle(3, kTitle));
            if (asked) in.fire();
            CHECK(in.waiting() && in.view()->_links.monitor, "it waits");
            c.act(in);
            CHECK_EQ(in.waiting(), !c.cancels, c.cancels ? "cancelled" : "goes on");
            if (asked) in.delegate.later([in.delegate editAt:3]);
            else in.fire();
            CHECK_EQ(in.field() != nil, !c.cancels, c.cancels ? "and no field opens" : "to the field");
            CHECK(in.nothingLeft(), "with nothing left of the wait");
        }
    }

    g_context = "a held button as the wait ends";
    EditHost in = editHost();
    in.select(3);
    in.click(in.middle(3, kTitle));
    in.view().buttonsDown = YES;
    in.fire();
    CHECK(in.delegate.requests.count == 0 && in.nothingLeft(), "asks for nothing");

    g_context = "no answer";
    EditHost slow = editHost();
    slow.delegate.waits = YES;
    slow.open();
    slow.fire(1.9);
    CHECK(slow.waiting(), "is waited for");
    slow.fire(2.1);
    CHECK(slow.nothingLeft(), "for two seconds");
    slow.delegate.later([slow.delegate editAt:3]);
    CHECK(!slow.field(), "and a later one is dropped");

    g_context = "an answer to an older request";
    EditHost again = editHost();
    again.delegate.waits = YES;
    again.open();
    Answer first = again.delegate.later;
    again.open();
    first([again.delegate editAt:3]);
    CHECK(!again.field() && again.waiting(), "is dropped");
    again.delegate.later([again.delegate editAt:3]);
    CHECK(again.field() != nil, "the newer one's opens the field");
}

#pragma mark - The field

void testTheFieldInItsWindow() {
    @autoreleasepool {
        g_context = "the open field";
        EditHost in = editHost(true);
        in.open();
        CHECK(in.field().hasFocus, "has the focus");
        CHECK([in.editor().string isEqualToString:@"Old"] && in.editor().selectedRange.length == 3, "all its text selected");
        CHECK([in.field().accessibilityLabel isEqualToString:@"Edit Title of Song"], "and a label");
        const NSRect frame = [in.view() convertRect:in.editor().bounds fromView:in.editor()];
        const NSRect inside = NSInsetRect(in.field().frame, 1, 1);
        CHECK(NSMinX(frame) >= NSMinX(inside) && NSMinY(frame) >= NSMinY(inside), "its editor inside the border");
        CHECK_DOUBLE_EQ(NSMinX(frame) + 2, NSMinX(in.text(3, kTitle)), "its text where the cell's is");

        g_context = "typing";
        in.type(@"\"New\" -- it's");
        CHECK([in.editor().string isEqualToString:@"\"New\" -- it's"], "stays as typed");
        NSTextView *editor = (NSTextView *)in.editor();
        CHECK(!editor.automaticQuoteSubstitutionEnabled && !editor.automaticDashSubstitutionEnabled &&
                  !editor.automaticTextReplacementEnabled && !editor.automaticSpellingCorrectionEnabled,
              "with nothing substituted");
        CHECK([in.window performKeyEquivalent:keyEvent(@"z", NSEventModifierFlagCommand)], "Cmd+Z is the field's");
        CHECK([in.editor().string isEqualToString:@"Old"], "and takes the typing back");
        CHECK([in.window performKeyEquivalent:keyEvent(@"z", NSEventModifierFlagCommand | NSEventModifierFlagShift)],
              "Cmd+Shift+Z too");
        CHECK([in.editor().string isEqualToString:@"\"New\" -- it's"], "brings it again");
        [in.window performKeyEquivalent:keyEvent(@"z", NSEventModifierFlagCommand)];
        CHECK([in.window performKeyEquivalent:keyEvent(@"z", NSEventModifierFlagCommand)], "with nothing left to undo, taken");
        CHECK_EQ(in.delegate.undoRequests + in.delegate.redoRequests, 0, "the playlist's undo never asked for");

        g_context = "Tab and line breaks";
        for (SEL selector : {@selector(insertTab:), @selector(insertBacktab:), @selector(insertNewlineIgnoringFieldEditor:),
                             @selector(insertTabIgnoringFieldEditor:), @selector(insertLineBreak:)}) {
            [in.editor() doCommandBySelector:selector];
            CHECK(in.field().hasFocus && [in.editor().string isEqualToString:@"Old"], "do nothing");
        }

        g_context = "Return";
        in.type(@"New");
        const NSInteger focused = in.delegate.firstResponderChanges;
        [in.editor() doCommandBySelector:@selector(insertNewline:)];
        CHECK(in.save() == "3 New" && in.delegate.saves.count == 1, "saves what was typed, once");
        CHECK(!in.field() && in.view().subviews.count == 0, "closes the field");
        CHECK(in.window.firstResponder == in.view(), "and the view has the focus again");
        CHECK_EQ(in.delegate.firstResponderChanges, focused + 1, "told once");
        drainMain();
        CHECK_EQ(in.delegate.saves.count, 1, "nothing more a turn later");

        g_context = "Esc";
        in.open();
        in.type(@"Newer");
        [in.editor() doCommandBySelector:@selector(cancelOperation:)];
        CHECK(!in.field() && in.window.firstResponder == in.view(), "closes it, the view has the focus");
        drainMain();
        CHECK_EQ(in.delegate.saves.count, 1, "and saves nothing");

        g_context = "a refused text";
        in.delegate.refuses = YES;
        in.open();
        in.type(@"4/12");
        [in.editor() doCommandBySelector:@selector(insertNewline:)];
        CHECK(in.save() == "3 4/12" && in.field().hasFocus, "leaves the field open");
        [in.window makeFirstResponder:in.other];
        drainMain();
        CHECK(!in.field() && in.view().subviews.count == 0, "leaving closes it all the same");
        CHECK_EQ(in.delegate.saves.count, 3, "asked once more, and no more");
        [in.window close];
    }
}

void testPlaceholder() {
    g_context = "no tag stored";
    EditHost in = editHost();
    in.delegate.placeholder = @"file name";
    in.open();
    CHECK([in.field().stringValue isEqualToString:@""], "an empty field");
    CHECK([in.field().placeholderString isEqualToString:@"file name"], "with what the cell shows in grey");
    in.command(@selector(insertNewline:));
    CHECK(in.save() == "3 ", "which Return doesn't take for a text");
}

void testLeavingSaves() {
    struct Case {
        const char *name;
        void (^act)(const EditHost &in);
        bool viewFocused;
    };
    const Case cases[] = {
        {"another view focused", ^(const EditHost &in) { [in.window makeFirstResponder:in.other]; }, false},
        {"a click elsewhere in the list", ^(const EditHost &in) {
             in.view().press = 7;  // AppKit gives the view the focus before its -mouseDown:
             [in.window makeFirstResponder:in.view()];
             in.press(in.middle(5, kTitle), 0, 1, 7);
             in.release(in.middle(5, kTitle));
         }, true},
        {"a click on the same track's other text", ^(const EditHost &in) {
             in.view().press = 7;
             [in.window makeFirstResponder:in.view()];
             in.press(in.middle(3, kArtist), 0, 1, 7);
             in.release(in.middle(3, kArtist));
         }, true},
        {"a right-click", ^(const EditHost &in) {
             [in.view() rightMouseDown:in.mouse(NSEventTypeRightMouseDown, in.middle(3, kTitle))];
         }, true},
        {"a drop", ^(const EditHost &in) {
             FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
             info.pasteboard = [NSPasteboard pasteboardWithUniqueName];
             info.location = [in.view() convertPoint:in.middle(5, kTitle) toView:nil];
             [in.view() performDragOperation:info];
             [info.pasteboard releaseGlobally];
         }, true},
        {"another view focused, then another playlist at once", ^(const EditHost &in) {
             [in.window makeFirstResponder:in.other];
             in.delegate.shift = 100;
             [in.view() tracksMayHaveChanged];
             [in.view() closeTagEdit];
         }, false},
    };
    for (const Case &c : cases) {
        @autoreleasepool {
            g_context = std::string("the field left: ") + c.name;
            EditHost in = editHost(true);
            in.open();
            in.type(@"New");
            c.act(in);
            CHECK(!in.field(), "it is closed");
            drainMain();
            CHECK(in.save() == "3 New" && in.delegate.saves.count == 1, "saved once, by its own track");
            CHECK_EQ(in.view().subviews.count, 0, "and gone");
            CHECK_EQ(in.window.firstResponder == in.view(), c.viewFocused, "the focus where the user put it");
            CHECK(!in.waiting(), "with no edit begun by the click that ended it");
            [in.window close];
        }
    }
}

void testWhatClosesWithoutSaving() {
    struct Case {
        const char *name;
        void (^act)(const EditHost &in);
        bool closes;
        bool viewFocused;  // read when it closes
    };
    const Case cases[] = {
        {"another playlist, or the quit", ^(const EditHost &in) { [in.view() closeTagEdit]; }, true, true},
        {"the track moved", ^(const EditHost &in) {
             in.delegate.shift = 1;
             [in.view() tracksMayHaveChanged];
         }, true, true},
        {"the row gone", ^(const EditHost &in) { [in.view() applyDisplayLayout:groupedLayout(2, 2)]; }, true, true},
        {"other columns", ^(const EditHost &in) { in.view().columns = [listColumns() subarrayWithRange:NSMakeRange(0, 3)]; },
         true, true},
        {"another row size", ^(const EditHost &in) {
             simplaylist::SimPlaylistSettings s = settings();
             s.displaySize = 2;
             [in.view() applySettings:s];
         }, true, true},
        {"another style", ^(const EditHost &in) { [in.view() applySettings:simplaylist::styledViewSettings(rowsSettings())]; },
         true, true},
        {"the page hidden", ^(const EditHost &in) { in.host.scrollView.hidden = YES; }, true, false},
        {"out of its window", ^(const EditHost &in) { [in.host.scrollView removeFromSuperview]; }, true, false},
        {"out of its window and back in one turn", ^(const EditHost &in) {
             NSView *scroll = in.host.scrollView, *content = scroll.superview;
             [scroll removeFromSuperview];
             [content addSubview:scroll];
         }, true, false},
        {"hidden and shown in one turn", ^(const EditHost &in) {
             in.host.scrollView.hidden = YES;
             in.host.scrollView.hidden = NO;
         }, true, true},
        {"the same tracks looked at again", ^(const EditHost &in) { [in.view() tracksMayHaveChanged]; }, false, false},
        {"a clicked link's wait dropped", ^(const EditHost &in) { [in.view() cancelPendingLink]; }, false, false},
        {"the same settings again", ^(const EditHost &in) { [in.view() applySettings:settings()]; }, false, false},
        {"playback", ^(const EditHost &in) { in.view().playingIndex = 3; }, false, false},
        {"the window's app in the background", ^(const EditHost &in) {
             [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidResignKeyNotification object:in.window];
         }, false, false},
    };
    for (const Case &c : cases) {
        @autoreleasepool {
            g_context = std::string("with the field open: ") + c.name;
            EditHost in = editHost(true);
            in.open();
            in.type(@"New");
            c.act(in);
            drainMain();
            CHECK_EQ(in.delegate.saves.count, 0, "nothing is saved");
            CHECK_EQ(in.field() == nil, c.closes, c.closes ? "it closes" : "it stays");
            if (c.closes) {
                CHECK_EQ(in.view().subviews.count, 0, "and is gone");
                CHECK_EQ(in.window.firstResponder == in.view(), c.viewFocused, "the view has the focus when it can be seen");
            } else {
                CHECK(in.field().hasFocus && [in.editor().string isEqualToString:@"New"], "with its text");
            }
            [in.window close];
        }
    }
}

void testPlacedAgain() {
    g_context = "a column's new width";
    EditHost in = editHost(true);
    in.open(3, kArtist);
    in.type(@"New");
    const NSRect before = in.field().frame;
    in.view().columns = listColumns(150);
    CHECK_DOUBLE_EQ(NSMinX(in.field().frame), NSMinX(before) + 30, "moves the field with its cell");
    g_context = "the group column's new width";
    in.view().groupColumnWidth = in.view().groupColumnWidth + 20;
    CHECK_DOUBLE_EQ(NSMinX(in.field().frame), NSMinX(before) + 50, "likewise");
    g_context = "a reload with rows above it gone";
    [in.view() applyDisplayLayout:groupedLayout(40, 40)];
    CHECK_DOUBLE_EQ(NSMidY(in.field().frame), NSMidY(in.text(3, kArtist)), "at its track's row");
    [in.view() applyDisplayLayout:groupedLayout(40, 2)];
    CHECK_DOUBLE_EQ(NSMidY(in.field().frame), NSMidY(in.text(3, kArtist)), "wherever that goes");
    g_context = "a scroll";
    const NSRect placed = in.field().frame;
    scrollTo(in.host, 200);
    [in.view() viewportDidMove];
    CHECK(NSEqualRects(in.field().frame, placed), "leaves it in the document");
    CHECK(in.field().hasFocus && [in.editor().string isEqualToString:@"New"], "still being edited, with its text");
    drainMain();
    CHECK_EQ(in.delegate.saves.count, 0, "nothing saved by any of them");

    g_context = "Rows' columns resized";
    EditHost rows = rowsHost();
    rows.open(2, 0);
    const CGFloat x = NSMinX(rows.field().frame);
    rows.view().rowsColumns = @[column(@"builtin.album", @"%album%", 150), column(@"builtin.bpm", @"%BPM%", 50)];
    CHECK_DOUBLE_EQ(NSMinX(rows.field().frame), x - 30, "moves the field with its slot");
    rows.view().rowsColumns = @[column(@"builtin.bpm", @"%BPM%", 50)];
    CHECK(!rows.field(), "other ones close it");

    g_context = "the mouse over links with the field open";
    EditHost links = editHost();
    links.view().linksOffered = YES;
    links.delegate.linksLive = YES;
    [links.view() mouseMoved:links.mouse(NSEventTypeMouseMoved, links.middle(4, kArtist), 0, 0)];
    CHECK((bool)links.view()->_links.hover, "a hovered link");
    links.open();
    CHECK(links.field() && !links.view()->_links.hover, "isn't once it opens");
    [links.view() mouseMoved:links.mouse(NSEventTypeMouseMoved, links.middle(4, kArtist), 0, 0)];
    CHECK(!links.view()->_links.hover, "nor while it is");
}

void testDrawsAsBefore() {
    g_context = "the draw with no field open";
    EditHost in = editHost();
    in.select(3);
    const NSRect slice = NSMakeRect(0, 0, 700, 300);
    const Bitmap before = drawSlice(in.view(), slice, kLight);
    in.click(in.middle(3, kTitle));
    CHECK(drawSlice(in.view(), slice, kLight).bytes == before.bytes, "in the wait");
    in.fire();
    in.command(@selector(cancelOperation:));
    CHECK(!in.field() && drawSlice(in.view(), slice, kLight).bytes == before.bytes, "and after an edit");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testTheOnlySelectedTrack();
        testDragAndDoubleClick();
        testEveryColumn();
        testRowsBlankSlot();
    testRowsTitlePlace();
        testLinkAndSetting();
        testTagLinks();
        testGridHasNone();
        testWhatCancels();
        testTheFieldInItsWindow();
        testPlaceholder();
        testLeavingSaves();
        testWhatClosesWithoutSaving();
        testPlacedAgain();
        testDrawsAsBefore();
    }
    TEST_MAIN_END();
}
