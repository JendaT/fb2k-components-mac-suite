//
//  SimPlaylistHeaderBarTests.mm
//  foo_simplaylist_mac
//
//  The column header bar draws with no window, no SDK and no controller: three columns (100, 150 and 80 points) after
//  an 80-point group column, -drawRect: straight into a bitmap inside performAsCurrentDrawingAppearance
//  (Tests/ViewFixtures.h), in light and dark, with glass off and on. Pixel probes at points no text reaches: a cell's
//  interior, the divider at each column's edge and the group column's, the bottom border, the text in the first cell
//  and a hovered cell. Written before F2a and F2b move SimPlaylist's colours onto shared/UIStyles.h roles, so every
//  colour the bar draws has to come out as it did. NSRectFill copies, so a fill holds its colour alone, premultiplied,
//  with nothing of what was under it. Not checked: the top highlight's value, which reads NSApp's appearance through
//  isDarkMode() and not the appearance drawn with. Then a table of what -resizeHandleAtX: finds, through a test-only
//  category, with and without a locked column.
//
//  The header sort (p9-design P9-7, N14), with no pixel golden: a render with no indicator is the render after an indicator
//  is set and cleared, byte for byte; the indicator changes pixels only inside its own cell, in light and dark, whichever
//  column it marks, and none when it names no shown column; and the click table through real NSEvents to mouseDown:,
//  mouseDragged: and mouseUp:: still and 3 points of travel a click, 5 points none, a double click one click, a drag that
//  comes back to its column none, a Ctrl-click the menu and no click, a press on the divider a resize and no click.
//
//  What the bar tells its delegate, as a log: a column dropped before another, at the end and at the start; the group
//  column's width kept in 40 to 300; and what new columns do to a gesture. The tooltip under the pointer, and a short
//  heading where the full one doesn't fit.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistHeaderBar.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacText.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistHeaderBar.h"

#include <algorithm>
#include <functional>
#include <initializer_list>
#include <set>
#include <string>
#include <utility>
#include <vector>

using namespace fixtures;

// The bar's hit test, private to it: kGroupColumn (-2) for the group column's handle, -1 for none, else the column.
@interface SimPlaylistHeaderBar (TestAccess)
- (NSInteger)resizeHandleAtX:(CGFloat)x;
@end

// What the bar tells its delegate: each click's column, and each menu's.
@interface HeaderBarRecorder : NSObject <SimPlaylistHeaderBarDelegate>
@property (nonatomic) std::vector<NSInteger> clicks;
@property (nonatomic) std::vector<NSInteger> menus;
@property (nonatomic) int resizeEnds;
@property (nonatomic) NSInteger lastResizeEndColumn;
@property (nonatomic) std::vector<std::pair<NSInteger, CGFloat>> resizes;  // each tick: column, width
@property (nonatomic) std::string log;  // every call, as words and numbers
@end

@implementation HeaderBarRecorder
- (void)note:(const char *)what a:(double)a b:(double)b {
    char text[64];
    std::snprintf(text, sizeof text, "%s%s %g %g", _log.empty() ? "" : ", ", what, a, b);
    _log += text;
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex {
    _clicks.push_back(columnIndex);
    [self note:"click" a:columnIndex b:0];
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuForColumn:(NSInteger)columnIndex atScreenPoint:(NSPoint)screenPoint {
    _menus.push_back(columnIndex);
    [self note:"menu" a:columnIndex b:0];
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex {
    _resizeEnds++;
    _lastResizeEndColumn = columnIndex;
    [self note:"widthEnd" a:columnIndex b:0];
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeColumn:(NSInteger)columnIndex toWidth:(CGFloat)newWidth {
    _resizes.push_back({columnIndex, newWidth});
    [self note:"width" a:columnIndex b:newWidth];
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didReorderColumnFrom:(NSInteger)fromIndex to:(NSInteger)toIndex {
    [self note:"move" a:fromIndex b:toIndex];
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth {
    [self note:"group" a:newWidth b:0];
}
- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth {
    [self note:"groupEnd" a:finalWidth b:0];
}
@end

namespace {

// Normal size: a 28-point bar. Columns from x 80: 80-180, 180-330 and 330-410, each with its divider in its last
// point column, from y 5 to 23. The bottom border is y 27; the top highlight, y 0, is left alone.
const CGFloat kBarWidth = 500;
const CGFloat kBarHeight = 28;
const NSRect kSlice = NSMakeRect(0, 0, kBarWidth, kBarHeight);
const CGFloat kMidY = 14;
// Clear of each cell's title and clear of its divider: nothing drawn here but the cell's background, or its hover.
const CGFloat kCell0InteriorX = 170;
const CGFloat kCell1InteriorX = 320;
const CGFloat kCell2InteriorX = 340;  // Time is right-aligned.
// The divider at each edge: the group column's, then each column's.
const CGFloat kDividerXs[] = {79, 179, 329, 409};
const CGFloat kBottomBorderY = kBarHeight - 1;

const char *appearanceLabel(NSAppearanceName name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] ? "dark" : "light";
}

SimPlaylistHeaderBar *makeBar(bool glass) {
    SimPlaylistHeaderBar *bar = [[SimPlaylistHeaderBar alloc] initWithFrame:kSlice];
    bar.headerSize = fb2k_ui::SizeVariant::Normal;
    bar.accentMode = fb2k_ui::AccentMode::None;
    bar.glassBackground = glass;
    bar.groupColumnWidth = 80;
    bar.columns = @[
        [ColumnDefinition columnWithName:@"Artist" pattern:@"%artist%" width:100 alignment:ColumnAlignmentLeft],
        [ColumnDefinition columnWithName:@"Title" pattern:@"%title%" width:150 alignment:ColumnAlignmentLeft],
        [ColumnDefinition columnWithName:@"Time" pattern:@"%length%" width:80 alignment:ColumnAlignmentRight]
    ];
    return bar;
}

// A colour as NSRectFill leaves it in the bitmap: premultiplied, alpha included.
RGBA copied(RGBA c) {
    return {(int)std::lround(c.r * c.a / 255.0), (int)std::lround(c.g * c.a / 255.0),
            (int)std::lround(c.b * c.a / 255.0), c.a};
}

// A translucent rule or hover must not cut a hole in the underlying material.
RGBA overBackground(RGBA foreground, RGBA background) {
    const RGBA top = copied(foreground);
    const double remain = 1 - top.a / 255.0;
    return {top.r + (int)std::lround(background.r * remain), top.g + (int)std::lround(background.g * remain),
            top.b + (int)std::lround(background.b * remain), top.a + (int)std::lround(background.a * remain)};
}

RGBA withAlpha(RGBA c, double alpha) {
    c.a = (int)std::lround(255 * alpha);
    return c;
}

bool sameRGBA(RGBA a, RGBA b, int tolerance) {
    return sameRGB(a, b, tolerance) && std::abs(a.a - b.a) <= tolerance;
}

// What a cell's interior holds: the background opaque, or with glass nothing, unless the system asks for less
// transparency, which gets the background at 0.8.
RGBA interior(NSAppearanceName appearance, bool glass) {
    const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
    if (!glass) return background;
    if (fb2k_ui::shouldReduceTransparency()) return copied(withAlpha(background, 0.8));
    return RGBA{};
}

// Pixels in [x0, x1) x [y0, y1) more than tolerance from expected in any channel, alpha included.
int inkAgainst(const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, RGBA expected, int tolerance) {
    int count = 0;
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            if (!sameRGBA(bitmap.at(x, y), expected, tolerance)) count++;
        }
    }
    return count;
}

int maxAlpha(const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    int most = 0;
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            most = std::max(most, bitmap.at(x, y).a);
        }
    }
    return most;
}

// The background, the dividers, the bottom border and the first cell's text, in light and dark, glass off and on.
void testDrawing() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (bool glass : {false, true}) {
            g_context = std::string("bar, ") + appearanceLabel(appearance) + (glass ? ", glass" : ", opaque");
            SimPlaylistHeaderBar *bar = makeBar(glass);
            const Bitmap bitmap = drawSlice(bar, kSlice, appearance);
            const RGBA inside = interior(appearance, glass);
            const RGBA separator = overBackground(resolved([NSColor separatorColor], appearance), inside);

            if (!glass) {
                const RGBA cell = bitmap.at(kCell0InteriorX, kMidY);
                CHECK(sameRGB(cell, inside, 1) && cell.a == 255, "a cell's interior is controlBackgroundColor, opaque");
            } else if (fb2k_ui::shouldReduceTransparency()) {
                CHECK(sameRGBA(bitmap.at(kCell0InteriorX, kMidY), inside, 2),
                      "with Reduce transparency on, a cell's interior is controlBackgroundColor at 0.8");
            } else {
                CHECK(bitmap.at(kCell0InteriorX, kMidY).a == 0, "a cell's interior is left transparent");
            }
            CHECK(sameRGBA(bitmap.at(kCell2InteriorX, kMidY), inside, 2), "and so is the last cell's");
            CHECK(sameRGBA(bitmap.at(450, kMidY), inside, 2), "and the bar right of the columns");
            CHECK(sameRGBA(bitmap.at(40, kMidY), inside, 2), "and the bar over the group column");

            for (CGFloat x : kDividerXs) {
                const std::string at = " at x " + std::to_string((int)x);
                CHECK(sameRGBA(bitmap.at(x, kMidY), separator, 2), ("a divider in separatorColor" + at).c_str());
                CHECK(sameRGBA(bitmap.at(x - 1, kMidY), inside, 2), ("one point wide" + at).c_str());
                CHECK(sameRGBA(bitmap.at(x, 3), inside, 2), ("starting below the top" + at).c_str());
            }

            for (CGFloat x : {(CGFloat)40, (CGFloat)170, (CGFloat)320, (CGFloat)450}) {
                const std::string at = " at x " + std::to_string((int)x);
                CHECK(sameRGBA(bitmap.at(x, kBottomBorderY), separator, 2),
                      ("the bottom border in separatorColor" + at).c_str());
            }
            CHECK(sameRGBA(bitmap.at(kCell0InteriorX, kBottomBorderY - 1), inside, 2), "one point high");

            // The title "Artist" from x 84, centred in the bar.
            CHECK(inkAgainst(bitmap, 84, 5, 150, 23, inside, 24) > 20, "the first cell's title draws");
            CHECK(inkAgainst(bitmap, 84, 1, 176, 4, inside, 2) == 0, "with nothing above it");
            if (glass && !fb2k_ui::shouldReduceTransparency()) {
                // Over nothing, the title's most opaque pixel is the text colour's alpha: about 140 for
                // secondaryLabelColor in dark, against labelColor's 217.
                const int textAlpha = resolved([NSColor secondaryLabelColor], appearance).a;
                const int most = maxAlpha(bitmap, 84, 5, 150, 23);
                CHECK(std::abs(most - textAlpha) <= 20, "and its ink is secondaryLabelColor's");
            }
        }
    }
}

NSEvent *mouseAt(NSEventType type, CGFloat x, NSInteger clickCount, NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:type
                              location:NSMakePoint(x, kMidY)
                         modifierFlags:flags
                             timestamp:0
                          windowNumber:0
                               context:nil
                           eventNumber:0
                            clickCount:clickCount
                              pressure:1.0];
}

// A hovered cell is filled with labelColor at 0.06 over the background, and only that cell.
void testHoveredCell() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (bool glass : {false, true}) {
            g_context = std::string("hover, ") + appearanceLabel(appearance) + (glass ? ", glass" : ", opaque");
            SimPlaylistHeaderBar *bar = makeBar(glass);
            [bar mouseMoved:mouseAt(NSEventTypeMouseMoved, 250, 0, 0)];
            const Bitmap bitmap = drawSlice(bar, kSlice, appearance);
            const RGBA inside = interior(appearance, glass);
            const RGBA hover = overBackground(withAlpha(resolved([NSColor labelColor], appearance), 0.06), inside);

            CHECK(sameRGBA(bitmap.at(kCell1InteriorX, kMidY), hover, 2), "the hovered cell is labelColor at 0.06");
            CHECK(sameRGBA(bitmap.at(kCell1InteriorX, 3), hover, 2), "from its top");
            CHECK(sameRGBA(bitmap.at(181, kMidY), hover, 2), "from its left edge");
            CHECK(sameRGBA(bitmap.at(kCell0InteriorX, kMidY), inside, 2), "the cell before it isn't");
            CHECK(sameRGBA(bitmap.at(kCell2InteriorX, kMidY), inside, 2), "nor the cell after it");
        }
    }
}

struct HandleRow {
    CGFloat x;
    NSInteger handle;
};

void checkHandles(SimPlaylistHeaderBar *bar, std::initializer_list<HandleRow> rows) {
    for (const HandleRow &row : rows) {
        const std::string what = "resizeHandleAtX: " + std::to_string(row.x);
        CHECK_EQ([bar resizeHandleAtX:row.x], row.handle, what.c_str());
    }
}

// Each handle is 6 points wide, centred on its edge: the group column's first, then each column's.
void testResizeHandles() {
    SimPlaylistHeaderBar *bar = makeBar(false);

    g_context = "handles";
    checkHandles(bar, {{0, -1},     {76.9, -1}, {77, -2},  {80, -2},  {83, -2},   {83.1, -1}, {120, -1},
                       {176.9, -1}, {177, 0},   {180, 0},  {183, 0},  {183.1, -1}, {326.9, -1}, {327, 1},
                       {333, 1},    {333.1, -1}, {407, 2}, {410, 2},  {413, 2},   {413.1, -1}, {499, -1}});

    g_context = "handles, scrolled 20 points";
    [bar setScrollOffset:20];
    checkHandles(bar, {{56.9, -1}, {57, -2}, {63, -2}, {63.1, -1}, {157, 0}, {163, 0}, {307, 1}, {393, 2},
                       {393.1, -1}});
    [bar setScrollOffset:0];

    g_context = "handles, a 10-point decoration gutter";
    bar.decorationGutterWidth = 10;
    checkHandles(bar, {{80, -2}, {86, -1}, {187, 0}, {190, 0}, {193, 0}, {183, -1}, {340, 1}, {420, 2}, {423.1, -1}});
    bar.decorationGutterWidth = 0;

    g_context = "handles, no group column";
    bar.groupColumnWidth = 0;
    checkHandles(bar, {{0, -1}, {3, -1}, {97, 0}, {103, 0}, {247, 1}, {327, 2}, {333.1, -1}});
}

// A locked column (ColumnFitter's fill column) keeps its handle, which drags the next column (mouseDown:); as the last
// column it has none. Its neighbours' and the group column's are where they were.
void testLockedColumn() {
    SimPlaylistHeaderBar *bar = makeBar(false);

    g_context = "locked column, none";
    CHECK_EQ(bar.lockedColumnIndex, -1, "no column is locked by default");

    g_context = "locked column 1";
    bar.lockedColumnIndex = 1;
    checkHandles(bar, {{326.9, -1}, {327, 1}, {330, 1}, {333, 1}, {333.1, -1}, {176.9, -1}, {177, 0}, {180, 0}, {183, 0}, {183.1, -1},
                       {406.9, -1}, {407, 2}, {410, 2}, {413, 2}, {413.1, -1}, {76.9, -1}, {77, -2}, {80, -2},
                       {83, -2}, {83.1, -1}});

    g_context = "locked column 0";
    bar.lockedColumnIndex = 0;
    checkHandles(bar, {{177, 0}, {180, 0}, {183, 0}, {77, -2}, {83, -2}, {327, 1}, {333, 1}, {407, 2}, {413, 2}});

    g_context = "locked column 2, the last";
    bar.lockedColumnIndex = 2;
    checkHandles(bar, {{407, -1}, {410, -1}, {413, -1}, {80, -2}, {180, 0}, {327, 1}, {330, 1}, {333, 1}});

    g_context = "locked column 1, scrolled 20 points";
    bar.lockedColumnIndex = 1;
    [bar setScrollOffset:20];
    checkHandles(bar, {{306.9, -1}, {307, 1}, {310, 1}, {313, 1}, {57, -2}, {63, -2}, {157, 0}, {163, 0}, {387, 2},
                       {393, 2}});
    [bar setScrollOffset:0];

    g_context = "unlocked again";
    bar.lockedColumnIndex = -1;
    checkHandles(bar, {{177, 0}, {330, 1}, {410, 2}, {80, -2}});
}

// makeBar's columns with ids, as a panel's have them.
SimPlaylistHeaderBar *makeSortBar(bool glass) {
    SimPlaylistHeaderBar *bar = makeBar(glass);
    NSArray<NSString *> *ids = @[@"builtin.artist", @"builtin.title", @"builtin.duration"];
    for (NSUInteger i = 0; i < bar.columns.count; i++) bar.columns[i].identifier = ids[i];
    return bar;
}

bool sameBitmap(const Bitmap &a, const Bitmap &b) {
    return a.width == b.width && a.height == b.height && a.bytes == b.bytes;
}

// The x of every pixel column where the two differ.
std::set<int> differingColumns(const Bitmap &a, const Bitmap &b) {
    std::set<int> columns;
    for (int y = 0; y < a.height; y++) {
        for (int x = 0; x < a.width; x++) {
            const size_t at = ((size_t)y * (size_t)a.width + (size_t)x) * 4;
            if (std::equal(a.bytes.begin() + (std::ptrdiff_t)at, a.bytes.begin() + (std::ptrdiff_t)at + 4,
                           b.bytes.begin() + (std::ptrdiff_t)at)) {
                continue;
            }
            columns.insert(x);
        }
    }
    return columns;
}

// The chevron: no indicator draws as before, byte for byte, and an indicator only inside its own cell.
void testSortIndicator() {
    struct Cell {
        NSString *identifier;
        CGFloat left;
        CGFloat right;  // its divider's x, which stays as it was
    };
    const Cell cells[] = {{@"builtin.artist", 80, 179}, {@"builtin.title", 180, 329}, {@"builtin.duration", 330, 409}};
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (bool glass : {false, true}) {
            const std::string label = std::string(appearanceLabel(appearance)) + (glass ? ", glass" : ", opaque");
            g_context = "indicator, " + label;
            SimPlaylistHeaderBar *bar = makeSortBar(glass);
            CHECK(bar.sortIndicatorIdentifier == nil, "none by default");
            const Bitmap plain = drawSlice(bar, kSlice, appearance);

            bar.sortIndicatorIdentifier = @"builtin.title";
            bar.sortIndicatorDescending = YES;
            bar.sortIndicatorIdentifier = nil;
            bar.sortIndicatorDescending = NO;
            CHECK(sameBitmap(drawSlice(bar, kSlice, appearance), plain), "set and cleared: today's pixels, byte for byte");

            bar.sortIndicatorIdentifier = @"builtin.nothing_shown";
            CHECK(sameBitmap(drawSlice(bar, kSlice, appearance), plain), "a key no shown column has: today's pixels");

            for (const Cell &cell : cells) {
                for (BOOL descending : {NO, YES}) {
                    g_context = "indicator on " + std::string(cell.identifier.UTF8String) +
                                (descending ? ", descending, " : ", ascending, ") + label;
                    bar.sortIndicatorIdentifier = cell.identifier;
                    bar.sortIndicatorDescending = descending;
                    const std::set<int> changed = differingColumns(drawSlice(bar, kSlice, appearance), plain);
                    CHECK(!changed.empty(), "the chevron draws");
                    const bool inside = !changed.empty() && *changed.begin() >= cell.left && *changed.rbegin() < cell.right;
                    CHECK(inside, "only inside its cell, left of its divider");
                    // 8 points, 4 from the trailing edge: the chevron's pixels near the cell's right, and the title's cut
                    // (12 points) may truncate it sooner, so a change can reach back from there.
                    CHECK(!changed.empty() && *changed.rbegin() >= cell.right - 16, "at the trailing edge");
                }
            }
            g_context = "indicator, down and up differ, " + label;
            bar.sortIndicatorIdentifier = @"builtin.title";
            bar.sortIndicatorDescending = NO;
            const Bitmap up = drawSlice(bar, kSlice, appearance);
            bar.sortIndicatorDescending = YES;
            CHECK(!sameBitmap(drawSlice(bar, kSlice, appearance), up), "chevron.down isn't chevron.up");
        }
    }

    g_context = "indicator, an id-less column by its name";
    SimPlaylistHeaderBar *bar = makeBar(false);
    CHECK([[SimPlaylistHeaderBar sortKeyForColumn:bar.columns[1]] isEqualToString:@"name:Title"], "the key is name:<name>");
    const Bitmap plain = drawSlice(bar, kSlice, NSAppearanceNameAqua);
    bar.sortIndicatorIdentifier = @"name:Title";
    const std::set<int> changed = differingColumns(drawSlice(bar, kSlice, NSAppearanceNameAqua), plain);
    CHECK(!changed.empty() && *changed.begin() >= 180 && *changed.rbegin() < 329, "drawn in that column's cell");
}

// One press: down at x, dragged through each of moves, up at the last (x with no moves).
void press(SimPlaylistHeaderBar *bar, CGFloat x, std::initializer_list<CGFloat> moves, NSInteger clickCount = 1,
           NSEventModifierFlags flags = 0) {
    [bar mouseDown:mouseAt(NSEventTypeLeftMouseDown, x, clickCount, flags)];
    CGFloat last = x;
    for (CGFloat move : moves) {
        [bar mouseDragged:mouseAt(NSEventTypeLeftMouseDragged, move, clickCount, flags)];
        last = move;
    }
    [bar mouseUp:mouseAt(NSEventTypeLeftMouseUp, last, clickCount, flags)];
}

std::string clicksText(const std::vector<NSInteger> &clicks) {
    std::string out;
    for (NSInteger click : clicks) out += (out.empty() ? "" : " ") + std::to_string(click);
    return out.empty() ? "none" : out;
}

void testClicks() {
    struct Row {
        const char *what;
        std::function<void(SimPlaylistHeaderBar *)> drive;
        const char *clicks;
        const char *menus;
    };
    const Row rows[] = {
        {"still", [](SimPlaylistHeaderBar *bar) { press(bar, 250, {}); }, "1", "none"},
        {"3 points of travel", [](SimPlaylistHeaderBar *bar) { press(bar, 250, {251.5, 253}); }, "1", "none"},
        {"5 points of travel", [](SimPlaylistHeaderBar *bar) { press(bar, 250, {252, 255}); }, "none", "none"},
        {"5 points out and back", [](SimPlaylistHeaderBar *bar) { press(bar, 250, {255, 250}); }, "none", "none"},
        {"a double click",
         [](SimPlaylistHeaderBar *bar) {
             press(bar, 250, {}, 1);
             press(bar, 250, {}, 2);
         },
         "1", "none"},
        {"a drag far and back to its column", [](SimPlaylistHeaderBar *bar) { press(bar, 250, {300, 380, 260, 250}); },
         "none", "none"},
        {"a Ctrl-click", [](SimPlaylistHeaderBar *bar) { press(bar, 250, {}, 1, NSEventModifierFlagControl); }, "none",
         "1"},
        {"the first column", [](SimPlaylistHeaderBar *bar) { press(bar, 120, {}); }, "0", "none"},
        {"right of the columns", [](SimPlaylistHeaderBar *bar) { press(bar, 450, {}); }, "none", "none"},
        {"on a divider: a resize", [](SimPlaylistHeaderBar *bar) { press(bar, 180, {}); }, "none", "none"},
        {"two clicks", [](SimPlaylistHeaderBar *bar) {
             press(bar, 250, {});
             press(bar, 360, {});
         },
         "1 2", "none"},
    };
    for (const Row &row : rows) {
        g_context = std::string("click: ") + row.what;
        SimPlaylistHeaderBar *bar = makeSortBar(false);
        HeaderBarRecorder *recorder = [[HeaderBarRecorder alloc] init];
        bar.delegate = recorder;
        row.drive(bar);
        CHECK(clicksText(recorder.clicks) == row.clicks, ("clicks: " + clicksText(recorder.clicks)).c_str());
        CHECK(clicksText(recorder.menus) == row.menus, ("menus: " + clicksText(recorder.menus)).c_str());
    }

    g_context = "click: a resize ends as before";
    SimPlaylistHeaderBar *bar = makeSortBar(false);
    HeaderBarRecorder *recorder = [[HeaderBarRecorder alloc] init];
    bar.delegate = recorder;
    press(bar, 180, {190});
    CHECK_EQ(recorder.resizeEnds, 1, "the resize's end");
    CHECK(recorder.clicks.empty(), "and no click");
}

// A drag of a divider resizes the column left of it; the locked column's divider resizes the column right of it,
// narrower as the pointer goes right, and never under 40 points. Column 2 is 80 points wide, 330-410.
void testResizeDrags() {
    struct Row {
        const char *what;
        NSInteger locked;
        std::initializer_list<CGFloat> moves;
        NSInteger column;
        std::vector<CGFloat> widths;
    };
    const Row rows[] = {
        {"unlocked: column 1 by its right edge", -1, {350, 300}, 1, {170, 120}},
        {"locked column 1: column 2 by its left edge", 1, {350, 300}, 2, {60, 110}},
        {"locked column 1: column 2 kept at 40", 1, {400}, 2, {40}},
    };
    for (const Row &row : rows) {
        g_context = std::string("resize drag: ") + row.what;
        SimPlaylistHeaderBar *bar = makeSortBar(false);
        bar.lockedColumnIndex = row.locked;
        HeaderBarRecorder *recorder = [[HeaderBarRecorder alloc] init];
        bar.delegate = recorder;
        press(bar, 330, row.moves);
        CHECK_EQ(recorder.resizes.size(), row.widths.size(), "one resize a move");
        for (size_t i = 0; i < recorder.resizes.size() && i < row.widths.size(); i++) {
            CHECK_EQ(recorder.resizes[i].first, row.column, "the column resized");
            CHECK_DOUBLE_EQ(recorder.resizes[i].second, row.widths[i], "its width");
        }
        CHECK_EQ(recorder.resizeEnds, 1, "one end");
        CHECK_EQ(recorder.lastResizeEndColumn, row.column, "for that column");
        CHECK(recorder.clicks.empty(), "and no click");
    }
}

// The whole log of a gesture: what is told, and in which order.
void testGestureLog() {
    struct Row {
        const char *what;
        CGFloat from;
        std::initializer_list<CGFloat> moves;
        const char *log;
    };
    const Row rows[] = {
        {"the first column before the last", 120, {200, 350}, "move 0 2"},
        {"onto the column after it: nowhere", 120, {200}, ""},
        {"past the last column", 120, {460}, "move 0 3"},
        {"the last column past itself", 350, {460}, ""},
        {"left of the columns", 350, {200, 10}, "move 2 0"},
        {"one to the left", 250, {120}, "move 1 0"},
        {"the group column", 80, {100, 20, 900, 90}, "group 100 0, group 40 0, group 300 0, group 90 0, groupEnd 80 0"},
        {"a column to its least", 180, {60}, "width 0 40, widthEnd 0 0"},
        {"beside everything", 450, {460}, ""},
    };
    for (const Row &row : rows) {
        g_context = std::string("gesture: ") + row.what;
        SimPlaylistHeaderBar *bar = makeSortBar(false);
        HeaderBarRecorder *recorder = [[HeaderBarRecorder alloc] init];
        bar.delegate = recorder;
        press(bar, row.from, row.moves);
        CHECK(recorder.log == row.log, recorder.log.c_str());
    }

    g_context = "gesture: a right click beside the columns";
    SimPlaylistHeaderBar *bar = makeSortBar(false);
    HeaderBarRecorder *recorder = [[HeaderBarRecorder alloc] init];
    bar.delegate = recorder;
    [bar rightMouseDown:mouseAt(NSEventTypeRightMouseDown, 450, 1, 0)];
    [bar rightMouseDown:mouseAt(NSEventTypeRightMouseDown, 350, 1, 0)];
    CHECK(recorder.log == "menu -1 0, menu 2 0", recorder.log.c_str());
}

// Setting the columns, the same ones too, ends a column's resize and a drag, and leaves the group column's resize.
void testColumnsReplacedInAGesture() {
    for (bool same : {true, false}) {
        for (CGFloat from : {(CGFloat)180, (CGFloat)120, (CGFloat)80}) {
            g_context = "columns replaced, pressed at " + std::to_string((int)from) + (same ? ", the same ones" : "");
            SimPlaylistHeaderBar *bar = makeSortBar(false);
            HeaderBarRecorder *recorder = [[HeaderBarRecorder alloc] init];
            bar.delegate = recorder;
            [bar mouseDown:mouseAt(NSEventTypeLeftMouseDown, from, 1, 0)];
            bar.columns = same ? bar.columns : @[bar.columns[1], bar.columns[2]];
            [bar mouseDragged:mouseAt(NSEventTypeLeftMouseDragged, 350, 1, 0)];
            [bar mouseUp:mouseAt(NSEventTypeLeftMouseUp, 350, 1, 0)];
            CHECK(recorder.log == (from == 80 ? "group 300 0, groupEnd 80 0" : ""), recorder.log.c_str());
        }
    }
}

void testToolTip() {
    g_context = "tooltip";
    SimPlaylistHeaderBar *bar = makeSortBar(false);
    const auto at = [&](CGFloat x) {
        [bar mouseMoved:mouseAt(NSEventTypeMouseMoved, x, 0, 0)];
        return std::string(bar.toolTip.UTF8String ?: "none");
    };
    CHECK(at(250) == "Title", "the column's name");
    CHECK(at(120) == "Artist", "the next one's");
    CHECK(at(450) == "none", "none beside the columns");
    CHECK(at(250) == "Title", "again");
    bar.columns = bar.columns;
    CHECK(bar.toolTip == nil, "none once the columns are set");
    CHECK(at(250) == "Title", "until the pointer moves");
    [bar mouseExited:mouseAt(NSEventTypeMouseMoved, 250, 0, 0)];
    CHECK(bar.toolTip == nil, "none outside");
}

// A heading that doesn't fit draws as its short one, if there is one.
void testShortHeading() {
    ColumnDefinition *duration = [ColumnDefinition columnWithName:@"Duration" pattern:@"%length%" width:44 alignment:ColumnAlignmentLeft];
    duration.identifier = @"builtin.duration";
    NSString *shorter = duration.shortHeading;
    g_context = "short heading";
    CHECK(shorter.length > 0 && ![shorter isEqualToString:duration.name], "the column has one");
    const auto drawn = [](ColumnDefinition *column) {
        SimPlaylistHeaderBar *bar = makeBar(false);
        bar.columns = @[column];
        return drawSlice(bar, kSlice, NSAppearanceNameAqua);
    };
    ColumnDefinition *named = [ColumnDefinition columnWithName:shorter pattern:@"%length%" width:44 alignment:ColumnAlignmentLeft];
    CHECK(sameBitmap(drawn(duration), drawn(named)), "in a narrow column");
    duration.width = named.width = 120;
    CHECK(!sameBitmap(drawn(duration), drawn(named)), "the full one in a wide column");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testDrawing();
        {
            g_context = "glass over a shell header";
            SimPlaylistHeaderBar *bar = makeBar(true);
            const Bitmap plain = drawSlice(bar, kSlice, NSAppearanceNameDarkAqua);
            bar.glassFinish = YES;
            const Bitmap glass = drawSlice(bar, kSlice, NSAppearanceNameDarkAqua);
            CHECK(glass.at(40, 2).a > plain.at(40, 2).a, "finish adds a highlight");
            CHECK(glass.at(40, 2).a > glass.at(40, 24).a, "highlight fades downward");
        }
        testHoveredCell();
        testResizeHandles();
        testLockedColumn();
        testSortIndicator();
        testClicks();
        testResizeDrags();
        testGestureLog();
        testColumnsReplacedInAGesture();
        testToolTip();
        testShortHeading();
    }
    TEST_MAIN_END();
}
