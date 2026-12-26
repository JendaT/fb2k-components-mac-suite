//
//  SimPlaylistHeaderBarTests.mm
//  foo_simplaylist_mac
//
//  The column header bar draws with no window, no SDK and no controller: three columns (100, 150 and 80 points) after
//  an 80-point group column, -drawRect: straight into a bitmap inside performAsCurrentDrawingAppearance
//  (Tests/ViewFixtures.h) from the plan of core's model, in light and dark, with glass off and on. Pixel probes at points no text reaches: a cell's
//  interior, the divider at each column's edge and the group column's, the bottom border, the text in the first cell
//  and a hovered cell. Written before F2a and F2b move SimPlaylist's colours onto shared/UIStyles.h roles, so every
//  colour the bar draws has to come out as it did. NSRectFill copies, so a fill holds its colour alone, premultiplied,
//  with nothing of what was under it. Not checked: the top highlight's value, which reads NSApp's appearance through
//  isDarkMode() and not the appearance drawn with. Where the resize handles are: core/simplaylist/tests/HeaderBarModelTests.cpp.
//
//  The header sort (p9-design P9-7, N14), with no pixel golden: a render with no indicator is the render after an indicator
//  is set and cleared, byte for byte; the indicator changes pixels only inside its own cell, in light and dark, whichever
//  column it marks, and none when it names no shown column. And a short heading where the full one doesn't fit.
//
//  What a press, a drag and the pointer do is core's (HeaderBarModelTests), and how the events reach it is
//  SimPlaylistPanelInputTests'.
//
// TEST_DEPS: src/UI/SimPlaylistHeaderBar.mm src/Core/ColumnDefinition.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacText.mm
// TEST_FRAMEWORKS: AppKit QuartzCore
//

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistHeaderBar.h"
#include "../../../shared/mac/Bridge.h"
#include "../../../shared/mac/Services.h"
#include "common/UiMetrics.h"
#include "simplaylist/HeaderBarModel.h"

#include <algorithm>
#include <set>
#include <string>

using namespace fixtures;

// The header as a panel has it: core's model of these columns, and the drawing of its plan.
@interface HeaderView : NSView
@property (nonatomic, copy) NSArray<ColumnDefinition *> *columns;
@property (nonatomic) CGFloat groupColumnWidth;
@property (nonatomic) BOOL glassBackground, glassFinish, sortIndicatorDescending;
@property (nonatomic, copy) NSString *sortIndicatorIdentifier;
@property (nonatomic, strong) NSNumber *pointer;   // where it is over the header, nil: elsewhere
@end
@implementation HeaderView
- (BOOL)isFlipped {
    return YES;
}
- (void)drawRect:(NSRect)dirtyRect {
    struct Quiet final : jl::simplaylist::HeaderEvents {
        void groupResized(double) override {}
        void groupResizeEnded(double) override {}
        void columnResized(int, double) override {}
        void columnResizeEnded(int) override {}
        void columnMoved(int, int) override {}
        void clicked(int) override {}
        void menuWanted(int, jl::Point) override {}
        void redraw() override {}
        void cursor(jl::Cursor) override {}
        void toolTip(std::string) override {}
    } quiet;
    constexpr auto size = fb2k_ui::SizeVariant::Normal;
    jl::simplaylist::HeaderMetrics metrics;
    metrics.height = NSHeight(self.bounds);
    metrics.chevron = jl::size(SimPlaylistSortChevron(_sortIndicatorDescending).size);
    metrics.font = {.role = jl::FontRole::Header, .size = jl::ui::headerFontSize(jl::ui::SizeVariant::Normal)};
    jl::simplaylist::HeaderBarModel model(metrics, quiet);
    jl::simplaylist::HeaderState state;
    for (ColumnDefinition *column in _columns) {
        const jl::Align align = column.alignment == ColumnAlignmentRight    ? jl::Align::Right
                                : column.alignment == ColumnAlignmentCenter ? jl::Align::Centre
                                                                            : jl::Align::Left;
        state.columns.push_back({jl::str(column.identifier), jl::str(column.name), jl::str(column.shortHeading), column.width, align});
    }
    state.groupWidth = _groupColumnWidth;
    state.sortId = jl::str(_sortIndicatorIdentifier);
    state.sortDescending = _sortIndicatorDescending;
    model.setState(state);
    if (_pointer) model.hover(jl::Point{_pointer.doubleValue, 14});
    const auto fonts = jl::makeTextMeasurer();
    SimPlaylistDrawHeader(model.plan(jl::size(self.bounds.size), 1, jl::rect(dirtyRect), *fonts), self.bounds, size,
                          fb2k_ui::AccentMode::None, _glassBackground, _glassFinish);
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

HeaderView *makeBar(bool glass) {
    HeaderView *bar = [[HeaderView alloc] initWithFrame:kSlice];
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
            HeaderView *bar = makeBar(glass);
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

// A hovered cell is filled with labelColor at 0.06 over the background, and only that cell.
void testHoveredCell() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (bool glass : {false, true}) {
            g_context = std::string("hover, ") + appearanceLabel(appearance) + (glass ? ", glass" : ", opaque");
            HeaderView *bar = makeBar(glass);
            bar.pointer = @250;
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

// makeBar's columns with ids, as a panel's have them.
HeaderView *makeSortBar(bool glass) {
    HeaderView *bar = makeBar(glass);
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
            HeaderView *bar = makeSortBar(glass);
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
    HeaderView *bar = makeBar(false);
    const Bitmap plain = drawSlice(bar, kSlice, NSAppearanceNameAqua);
    bar.sortIndicatorIdentifier = @"name:Title";
    const std::set<int> changed = differingColumns(drawSlice(bar, kSlice, NSAppearanceNameAqua), plain);
    CHECK(!changed.empty() && *changed.begin() >= 180 && *changed.rbegin() < 329, "drawn in that column's cell");
}

// A heading that doesn't fit draws as its short one, if there is one.
void testShortHeading() {
    ColumnDefinition *duration = [ColumnDefinition columnWithName:@"Duration" pattern:@"%length%" width:44 alignment:ColumnAlignmentLeft];
    duration.identifier = @"builtin.duration";
    NSString *shorter = duration.shortHeading;
    g_context = "short heading";
    CHECK(shorter.length > 0 && ![shorter isEqualToString:duration.name], "the column has one");
    const auto drawn = [](ColumnDefinition *column) {
        HeaderView *bar = makeBar(false);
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
            HeaderView *bar = makeBar(true);
            const Bitmap plain = drawSlice(bar, kSlice, NSAppearanceNameDarkAqua);
            bar.glassFinish = YES;
            const Bitmap glass = drawSlice(bar, kSlice, NSAppearanceNameDarkAqua);
            CHECK(glass.at(40, 2).a > plain.at(40, 2).a, "finish adds a highlight");
            CHECK(glass.at(40, 2).a > glass.at(40, 24).a, "highlight fades downward");
        }
        testHoveredCell();
        testSortIndicator();
        testShortHeading();
    }
    TEST_MAIN_END();
}
