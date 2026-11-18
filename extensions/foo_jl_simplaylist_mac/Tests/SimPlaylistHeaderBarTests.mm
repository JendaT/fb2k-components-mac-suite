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
//  category, with and without a locked column. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistHeaderBar.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistHeaderBar.h"

#include <algorithm>
#include <initializer_list>
#include <string>

using namespace fixtures;

// The bar's hit test, private to it: kGroupColumn (-2) for the group column's handle, -1 for none, else the column.
@interface SimPlaylistHeaderBar (TestAccess)
- (NSInteger)resizeHandleAtX:(CGFloat)x;
@end

namespace {

// Normal size: a 28-point bar. Columns from x 80: 80-180, 180-330 and 330-410, each with its divider in its last
// point column, from y 5 to 23. The bottom border is y 27; the top highlight, y 0, is left alone.
const CGFloat kBarWidth = 500;
const CGFloat kBarHeight = 28;
const NSRect kSlice = NSMakeRect(0, 0, kBarWidth, kBarHeight);
const CGFloat kMidY = 14;
// Right of each cell's title and clear of its divider: nothing drawn here but the cell's background, or its hover.
const CGFloat kCell0InteriorX = 170;
const CGFloat kCell1InteriorX = 320;
const CGFloat kCell2InteriorX = 400;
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
            const RGBA separator = copied(resolved([NSColor separatorColor], appearance));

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

// A hovered cell is filled with labelColor at 0.06, copied, and only that cell.
void testHoveredCell() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (bool glass : {false, true}) {
            g_context = std::string("hover, ") + appearanceLabel(appearance) + (glass ? ", glass" : ", opaque");
            SimPlaylistHeaderBar *bar = makeBar(glass);
            [bar setValue:@1 forKey:@"hoveredColumn"];
            const Bitmap bitmap = drawSlice(bar, kSlice, appearance);
            const RGBA inside = interior(appearance, glass);
            const RGBA hover = copied(withAlpha(resolved([NSColor labelColor], appearance), 0.06));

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

// A locked column (ColumnFitter's fill column) has no handle; its neighbours' and the group column's are where they were.
void testLockedColumn() {
    SimPlaylistHeaderBar *bar = makeBar(false);

    g_context = "locked column, none";
    CHECK_EQ(bar.lockedColumnIndex, -1, "no column is locked by default");

    g_context = "locked column 1";
    bar.lockedColumnIndex = 1;
    checkHandles(bar, {{327, -1}, {330, -1}, {333, -1}, {176.9, -1}, {177, 0}, {180, 0}, {183, 0}, {183.1, -1},
                       {406.9, -1}, {407, 2}, {410, 2}, {413, 2}, {413.1, -1}, {76.9, -1}, {77, -2}, {80, -2},
                       {83, -2}, {83.1, -1}});

    g_context = "locked column 0";
    bar.lockedColumnIndex = 0;
    checkHandles(bar, {{177, -1}, {180, -1}, {183, -1}, {77, -2}, {83, -2}, {327, 1}, {333, 1}, {407, 2}, {413, 2}});

    g_context = "locked column 2, the last";
    bar.lockedColumnIndex = 2;
    checkHandles(bar, {{407, -1}, {410, -1}, {413, -1}, {80, -2}, {180, 0}, {327, 1}, {330, 1}, {333, 1}});

    g_context = "locked column 1, scrolled 20 points";
    bar.lockedColumnIndex = 1;
    [bar setScrollOffset:20];
    checkHandles(bar, {{307, -1}, {310, -1}, {313, -1}, {57, -2}, {63, -2}, {157, 0}, {163, 0}, {387, 2}, {393, 2}});
    [bar setScrollOffset:0];

    g_context = "unlocked again";
    bar.lockedColumnIndex = -1;
    checkHandles(bar, {{177, 0}, {330, 1}, {410, 2}, {80, -2}});
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testDrawing();
        testHoveredCell();
        testResizeHandles();
        testLockedColumn();
    }
    TEST_MAIN_END();
}
