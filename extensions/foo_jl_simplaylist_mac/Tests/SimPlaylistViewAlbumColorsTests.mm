//
//  SimPlaylistViewAlbumColorsTests.mm
//  foo_simplaylist_mac
//
//  Album colors (P13 S1, experimental, off by default), window-less, as the draw tests draw (Tests/ViewFixtures.h): a
//  data source whose covers are real bitmaps in four clearly different colours (red, teal, dark blue, pale yellow), one
//  a group in turn, each carrying the wash and glow Core/ArtWash.h gives it, attached as the art cache's decode attaches
//  it; and the same covers with no wash.
//
//  Off: every byte of List (each header style), Rows, Grid's open block and a glass List is the same with washed covers
//  as with plain ones, the playing and echo rows included; a cover's arrival redraws and marks what it did before.
//  On, in Aqua and DarkAqua: each group's band carries its own cover's wash, worked out to the pixel from the wash and
//  the background: in List and Rows even at the floor alpha (its top, middle and bottom alike) with the cover's glow
//  around the cover (through the round mask, gone past its radius), in Grid's open block falling from the top alpha;
//  across the full width, the group column included, and nothing outside the bands, the glow included: the gap Group
//  Header Spacing leaves above a header, the full Album Spacing rows; the glow keeps the cover's top at the top; a
//  selected row is exactly the selection colour; the playing row's tint goes over the wash; Rows washes each group from
//  its light header's top to its last track's bottom, glowing around its first track's cell; Grid washes the open
//  group's block over its band, and no tile; under glass the wash alone, over transparent pixels; a label over the
//  strongest wash and glow reaches 7:1; the data source is asked once a group a draw; a cover's arrival redraws the
//  visible rect and marks the full width outside it, left and right of the view too in a List scrolled sideways.
//  Renders of List and Rows, light and dark, go to the test build folder as PNGs, for eyes only. Run by
//  Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm src/Core/GroupLayout.mm
// TEST_DEPS: src/Core/SimPlaylistSettings.cpp
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore CoreGraphics
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/Core/ArtWash.h"
#include "simplaylist/ArtColumnMarks.h"
#include "../src/Core/ArtPalette.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../src/Core/CoreNames.h"
#import "../../../shared/UIStyles.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

using namespace fixtures;
namespace palette = simplaylist::palette;
using simplaylist::art::ArtWash;
using simplaylist::art::WashColor;

// Each group's cover in turn, by its first track: covers[(start / groupSize) % covers.count]. Counts the asks per group.
@interface WashCoverSource : FakeViewDataSource
@property (nonatomic, copy) NSArray<NSImage *> *covers;
@property (nonatomic) NSInteger groupSize;
@end

@implementation WashCoverSource
- (NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtIndex:(NSInteger)playlistIndex {
    [self.artAsked addObject:@(playlistIndex)];
    if (_covers.count == 0 || _groupSize <= 0) return nil;
    return _covers[(NSUInteger)(playlistIndex / _groupSize) % _covers.count];
}
@end

// Every rect a redraw is asked for, in order, where the counting view keeps only the last.
@interface MarkRecordingView : CountingPlaylistView
@property (nonatomic, readonly) NSMutableArray<NSValue *> *marks;
@end

@implementation MarkRecordingView
- (void)setNeedsDisplayInRect:(NSRect)rect {
    if (!_marks) _marks = [NSMutableArray array];
    [_marks addObject:[NSValue valueWithRect:rect]];
    [super setNeedsDisplayInRect:rect];
}
@end

namespace {

const NSRect kSlice = NSMakeRect(0, 0, 400, 300);
const NSSize kVisible = NSMakeSize(400, 300);
const CGFloat kRow = 22;
const CGFloat kHeader = 28;
// Right of every column and of the header rule: a row has nothing drawn here but its background.
const CGFloat kEmptyX = 395;

const char *appearanceLabel(NSAppearanceName name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] ? "dark" : "light";
}

struct Cover {
    const char *name;
    int r, g, b;
};
const Cover kCovers[] = {{"red", 220, 40, 40}, {"teal", 0, 128, 128}, {"dark blue", 20, 30, 110}, {"pale yellow", 250, 235, 150}};

// A cover 64 pixels a side, in sRGB: flat, or with its bottom half in a second colour.
NSBitmapImageRep *coverRep(const Cover &c, const Cover *bottom = nullptr) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:64
                                                                    pixelsHigh:64
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    rep = [rep bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    for (int y = 0; y < 64; y++) {
        unsigned char *p = rep.bitmapData + y * rep.bytesPerRow;
        const Cover &row = bottom && y >= 32 ? *bottom : c;
        for (int x = 0; x < 64; x++, p += 4) {
            p[0] = (unsigned char)row.r;
            p[1] = (unsigned char)row.g;
            p[2] = (unsigned char)row.b;
            p[3] = 255;
        }
    }
    return rep;
}

NSImage *imageOf(NSBitmapImageRep *rep) {
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(64, 64)];
    [image addRepresentation:rep];
    return image;
}

// A cover washed as the decode washes it.
NSImage *washedImageOf(NSBitmapImageRep *rep) {
    NSImage *image = imageOf(rep);
    ArtWash wash;
    if (simplaylist::art::washFromImage(rep.CGImage, &wash)) simplaylist::art::attachWash(image, wash);
    return image;
}

// The four covers, washed as the decode washes them, or plain.
NSArray<NSImage *> *covers(bool washed) {
    NSMutableArray<NSImage *> *images = [NSMutableArray array];
    for (const Cover &c : kCovers) {
        NSBitmapImageRep *rep = coverRep(c);
        [images addObject:washed ? washedImageOf(rep) : imageOf(rep)];
    }
    return images;
}

ArtWash washOfCover(NSArray<NSImage *> *images, NSUInteger i) {
    ArtWash wash;
    simplaylist::art::washOf(images[i], &wash);
    return wash;
}

simplaylist::SimPlaylistSettings withColors(simplaylist::SimPlaylistSettings s, bool on) {
    s.albumColors = on;
    return s;
}

// A List host with the covers source, groups of groupSize from 0.
HostedView listHost(const simplaylist::SimPlaylistSettings &s, NSArray<NSImage *> *images, NSInteger items,
                    NSInteger groupSize, NSSize visible = kVisible, const std::vector<int64_t> &padding = {},
                    Class viewClass = Nil) {
    HostedView host = hostedView(visible, s, viewClass);
    WashCoverSource *source = [[WashCoverSource alloc] init];
    source.columnCount = host.source.columnCount;
    source.covers = images;
    source.groupSize = groupSize;
    host.source = source;
    host.view.dataSource = source;
    simplaylist::DisplayLayout layout = groupedLayout(items, groupSize);
    if (!padding.empty()) layout.groupPaddingRows = padding;
    [host.view applyDisplayLayout:layout];
    return host;
}

// The other one's rows as a style's host does it: the group column hidden, the styled settings, the derived layout.
simplaylist::GroupLayout rawGroups(NSInteger groups, NSInteger size) {
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    for (NSInteger g = 0; g < groups; g++) {
        starts.push_back(g * size);
        headers.push_back("Album " + std::to_string(g));
    }
    return simplaylist::makeGroupLayout((size_t)(groups * size), (size_t)(groups * size), starts, headers, {}, {});
}

HostedView styledHost(const simplaylist::SimPlaylistSettings &s, NSArray<NSImage *> *images, NSInteger groups,
                      NSInteger size, NSSize visible = kVisible) {
    HostedView host = hostedView(visible);
    WashCoverSource *source = [[WashCoverSource alloc] init];
    source.columnCount = host.source.columnCount;
    source.covers = images;
    source.groupSize = size;
    host.source = source;
    host.view.dataSource = source;
    host.view.groupColumnWidth = 0;
    [host.view applySettings:simplaylist::styledViewSettings(s)];
    [host.view applyDisplayLayout:simplaylist::deriveDisplayLayout(rawGroups(groups, size), simplaylist::displayPolicy(s), 0)];
    return host;
}

simplaylist::SimPlaylistSettings rowsSettings(bool colors) {
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleRows;
    s.rowsGroupHeaders = 1;
    s.albumColors = colors;
    return s;
}

simplaylist::SimPlaylistSettings gridSettings(bool colors) {
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleGrid;
    s.gridTileSize = 1;
    s.albumColors = colors;
    return s;
}

// The wash's alpha at y in a band from top, height high: topAlpha at the top, straight to floorAlpha 160 points down, or
// at the band's end if nearer, flat after.
double washAlphaAt(const WashColor &c, double top, double height, double y) {
    const double fade = std::min(160.0, height);
    const double t = std::clamp((y - top) / fade, 0.0, 1.0);
    return c.topAlpha + (c.floorAlpha - c.topAlpha) * t;
}

// SourceOver of a straight colour at alpha over an opaque pixel, in 0..255.
RGBA over(double r, double g, double b, double alpha, RGBA under) {
    RGBA out;
    out.r = (int)std::lround(r * 255 * alpha + under.r * (1 - alpha));
    out.g = (int)std::lround(g * 255 * alpha + under.g * (1 - alpha));
    out.b = (int)std::lround(b * 255 * alpha + under.b * (1 - alpha));
    out.a = 255;
    return out;
}

RGBA washedAt(const WashColor &c, double top, double height, double y, RGBA under) {
    return over(c.r, c.g, c.b, washAlphaAt(c, top, height, y), under);
}

// List and Rows: the band even at the floor alpha.
RGBA floorAt(const WashColor &c, RGBA under) {
    return over(c.r, c.g, c.b, c.floorAlpha, under);
}

// The glow's mask at (x, y) for a cover centred at (cx, cy), side points a side: smoothstep from 1 at the centre to 0 at
// 2.25 sides out (a square 4.5 sides across, its circle).
double glowMaskAt(double cx, double cy, double side, double x, double y) {
    const double t = std::max(0.0, 1 - std::hypot(x - cx, y - cy) / (2.25 * side));
    return t * t * (3 - 2 * t);
}

// The floor, then a flat cover's glow, whose cells are all one colour, at the pixel whose top-left is (x, y).
RGBA glowedAt(const WashColor &c, double cx, double cy, double side, double x, double y, RGBA under) {
    const double mask = glowMaskAt(cx, cy, side, x + 0.5, y + 0.5);
    return over(c.glow[0].r, c.glow[0].g, c.glow[0].b, c.glowAlpha * mask, floorAt(c, under));
}

palette::Rgba rgbOf(RGBA p) {
    return palette::Rgba{p.r / 255.0, p.g / 255.0, p.b / 255.0};
}

double hueOf(palette::Rgba c) {
    double h = 0;
    palette::toOKLCh(c, nullptr, nullptr, &h);
    return h;
}

double hueDistance(double a, double b) {
    const double d = std::fabs(a - b);
    return std::min(d, 360 - d);
}

// Whether two draws of one slice have the same bytes in [x0, x1) x [y0, y1), view coordinates.
bool sameRegionBytes(const Bitmap &a, const Bitmap &b, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            const RGBA p = a.at(x, y), q = b.at(x, y);
            if (p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a) return false;
        }
    }
    return true;
}

bool samePixel(RGBA a, RGBA b, int tolerance) {
    return sameRGB(a, b, tolerance) && std::abs(a.a - b.a) <= tolerance;
}

std::string pixelText(RGBA p) {
    char text[64];
    snprintf(text, sizeof text, "(%d, %d, %d, %d)", p.r, p.g, p.b, p.a);
    return text;
}

#define CHECK_PIXEL(got, want, tolerance, what)                                                                  \
    do {                                                                                                         \
        g_checks++;                                                                                              \
        const RGBA chk_g = (got), chk_w = (want);                                                                \
        if (!samePixel(chk_g, chk_w, tolerance)) {                                                               \
            FAIL_AT(__FILE__, __LINE__, "%s: got %s, expected %s", what, pixelText(chk_g).c_str(),              \
                    pixelText(chk_w).c_str());                                                                   \
        }                                                                                                        \
    } while (0)

// The output folder: the test binary's own (build/tests).
std::string g_outDir = ".";

bool writePNG(const Bitmap &bitmap, const std::string &name) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:bitmap.width
                                                                    pixelsHigh:bitmap.height
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:(NSInteger)bitmap.width * 4
                                                                  bitsPerPixel:32];
    rep = [rep bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
    std::memcpy(rep.bitmapData, bitmap.bytes.data(), bitmap.bytes.size());
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    const std::string path = g_outDir + "/" + name;
    return png.length > 0 && [png writeToFile:@(path.c_str()) atomically:YES];
}

#pragma mark - Off

// With the option off, washed covers draw every byte plain ones do: List in each header style and under glass, with a
// selection, the playing row and the echo; Rows; Grid with a group open.
void testOffIsByteIdentical() {
    NSArray<NSImage *> *washed = covers(true);
    NSArray<NSImage *> *plain = covers(false);
    CHECK(simplaylist::art::washOf(washed[0], nullptr) && !simplaylist::art::washOf(plain[0], nullptr),
          "the fixture: washed covers carry a wash, plain ones none");
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (long style : {0L, 1L, 2L, 3L}) {
            for (bool glass : {false, true}) {
                g_context = std::string("off, List style ") + std::to_string(style) + (glass ? " glass, " : ", ") +
                            appearanceLabel(appearance);
                Bitmap bitmaps[2];
                for (int i = 0; i < 2; i++) {
                    HostedView host = listHost(settings(style, glass), i ? washed : plain, 40, 8);
                    [host.view applySelection:[NSIndexSet indexSetWithIndex:2]];
                    host.view.playingIndex = 4;
                    host.view.echoIndex = 9;
                    bitmaps[i] = drawSlice(host.view, kSlice, appearance);
                }
                CHECK(bitmaps[0].bytes == bitmaps[1].bytes, "every byte as with plain covers");
            }
        }
        g_context = std::string("off, Rows, ") + appearanceLabel(appearance);
        Bitmap rows[2];
        for (int i = 0; i < 2; i++) {
            HostedView host = styledHost(rowsSettings(false), i ? washed : plain, 4, 5);
            host.view.playingIndex = 2;
            rows[i] = drawSlice(host.view, kSlice, appearance);
        }
        CHECK(rows[0].bytes == rows[1].bytes, "every byte as with plain covers");
    }
}

// What a cover's arrival redraws and marks with the option off: the art column, as before; with it on, the visible rect
// and the full width outside it, in a List scrolled sideways left and right of the view too. Rows the same with its cell
// column.
void testArrivals() {
    NSArray<NSImage *> *washed = covers(true);
    for (bool on : {false, true}) {
        g_context = std::string("arrivals, List, ") + (on ? "on" : "off");
        HostedView host = listHost(withColors(settings(), on), washed, 40, 8);
        const NSRect column = host.view.artColumnRectInView;
        // Today's: ArtColumnMarks.h's column for the 80-point group column and 64-point covers at scale 1.
        const simplaylist::art::ArtMarkRect today = simplaylist::art::artColumnInView(80, 64, 1, 0, 0, 400, 300);
        const simplaylist::art::ArtColumnOutside outside =
            simplaylist::art::artColumnOutsideView(80, 64, 1, NSHeight(host.view.frame), 0, 0, 400, 300);
        if (on) {
            CHECK(NSEqualRects(column, NSMakeRect(0, 0, 400, 300)), "the visible rect");
        } else {
            CHECK(NSEqualRects(column, NSMakeRect(today.x, today.y, today.width, today.height)),
                  "the art column in view, as before");
        }
        [host.view resetCounts];
        [host.view markArtColumnOutsideView];
        if (on) {
            CHECK_EQ(host.view.redrawRequests, 1, "one rect, below the view");
            CHECK(NSEqualRects(host.view.lastRedrawRect, NSMakeRect(0, 300, 400, NSHeight(host.view.frame) - 300)),
                  "the full width under the view");
        } else {
            CHECK(outside.count >= 1, "the fixture: some of the column outside the view");
            const simplaylist::art::ArtMarkRect last = outside.rects[outside.count > 0 ? outside.count - 1 : 0];
            CHECK_EQ(host.view.redrawRequests, outside.count, "today's marks");
            CHECK(NSEqualRects(host.view.lastRedrawRect, NSMakeRect(last.x, last.y, last.width, last.height)),
                  "the column outside the view, as before");
        }

        g_context = std::string("arrivals, Rows, ") + (on ? "on" : "off");
        HostedView rows = styledHost(rowsSettings(on), washed, 6, 5);
        const NSRect cell = rows.view.artColumnRectInView;
        CHECK(on ? NSEqualRects(cell, NSMakeRect(0, 0, 400, 300)) : (NSWidth(cell) > 0 && NSWidth(cell) < 80),
              on ? "the visible rect" : "the cell column, as before");
        [rows.view resetCounts];
        [rows.view markArtColumnOutsideView];
        CHECK(on ? NSWidth(rows.view.lastRedrawRect) == 400 : NSWidth(rows.view.lastRedrawRect) < 80,
              on ? "the full width under the view" : "the cell column under the view, as before");
    }
    // List scrolled sideways, in a panel narrower than its columns (80 + 150 + 60 points in 200): the marks reach the rows
    // in view left and right of it too. Off, today's column marks, its left part included; on, all of the full width
    // outside the view, so the part of the column left of it is marked as it is with the option off.
    for (bool on : {false, true}) {
        g_context = std::string("arrivals, List scrolled sideways, ") + (on ? "on" : "off");
        HostedView side = listHost(withColors(settings(), on), washed, 40, 8, NSMakeSize(200, 300), {},
                                   [MarkRecordingView class]);
        MarkRecordingView *view = (MarkRecordingView *)side.view;
        const NSSize frame = view.frame.size;
        CHECK(frame.width > 260, "the fixture: columns wider than the panel");
        NSClipView *clip = side.scrollView.contentView;
        [clip scrollToPoint:NSMakePoint(60, 0)];
        [side.scrollView reflectScrolledClipView:clip];
        CHECK(NSEqualRects(view.visibleRect, NSMakeRect(60, 0, 200, 300)), "the fixture: scrolled 60 points right");
        [view.marks removeAllObjects];
        [view markArtColumnOutsideView];
        const simplaylist::art::ArtColumnOutside want =
            on ? simplaylist::art::outsideViewUpTo(frame.width, 1, frame.height, 60, 0, 200, 300)
               : simplaylist::art::artColumnOutsideView(80, 64, 1, frame.height, 60, 0, 200, 300);
        CHECK_EQ((int)view.marks.count, want.count, on ? "the full width's marks" : "today's marks");
        bool same = (int)view.marks.count == want.count;
        bool left = false;
        for (int i = 0; same && i < want.count; i++) {
            const NSRect got = view.marks[(NSUInteger)i].rectValue;
            const simplaylist::art::ArtMarkRect &r = want.rects[i];
            same = NSEqualRects(got, NSMakeRect(r.x, r.y, r.width, r.height));
            left = left || NSEqualRects(got, NSMakeRect(0, 0, 60, 300));
        }
        CHECK(same, on ? "all of the full width outside the view" : "the column outside the view, as before");
        CHECK(left, "the rows in view left of it, the art column there included");
        if (on) {
            bool right = false;
            for (NSValue *v in view.marks) right = right || NSEqualRects(v.rectValue, NSMakeRect(260, 0, frame.width - 260, 300));
            CHECK(right, "and right of it, the wash's band there");
        }
    }

    g_context = "arrivals, List with no group column";
    HostedView bare = listHost(withColors(settings(), true), washed, 40, 8);
    bare.view.groupColumnWidth = 0;
    CHECK(NSWidth(bare.view.artColumnRectInView) < 400, "no art column: no wash, and today's rect");
}

#pragma mark - On

// List, header style 0: groups of 8 under 28-point headers, so group 0's band runs from y 3 (half the 6 points Group
// Header Spacing adds) to 204, group 1's from 207. The 64-point covers sit 6 points under their headers, centred in the
// 80-point group column: group 0's at (8, 34), its centre (40, 66), so its glow reaches 144 points out.
void testListBands() {
    NSArray<NSImage *> *washed = covers(true);
    const double cx = 40, cy = 66, side = 64;
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = appearance == NSAppearanceNameDarkAqua;
        g_context = std::string("List bands, ") + appearanceLabel(appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        HostedView host = listHost(withColors(settings(), true), washed, 40, 8);
        WashCoverSource *source = (WashCoverSource *)host.source;
        [source.artAsked removeAllObjects];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);

        const WashColor red = washOfCover(washed, 0).forAppearance(dark);
        const WashColor teal = washOfCover(washed, 1).forAppearance(dark);
        CHECK_PIXEL(bitmap.at(cx, cy), (RGBA{220, 40, 40, 255}), 2, "the fixture: group 0's cover where the glow centres");
        CHECK(red.glowAlpha > 0 && red.floorAlpha > 0, "the fixture: a floor and a glow");

        // Even at the floor alpha past the glow: its top, its middle and its bottom alike.
        CHECK_PIXEL(bitmap.at(kEmptyX, 3), floorAt(red, background), 2, "group 0's top at the floor");
        CHECK_PIXEL(bitmap.at(kEmptyX, 83), floorAt(red, background), 2, "its middle");
        CHECK_PIXEL(bitmap.at(kEmptyX, 200), floorAt(red, background), 2, "its bottom");
        CHECK(!sameRGB(bitmap.at(kEmptyX, 100), background, 2), "and not the plain fill");
        // Hue: a mix of the wash with a neutral background keeps the cover's hue, near enough.
        const double coverHue = hueOf(palette::Rgba{220 / 255.0, 40 / 255.0, 40 / 255.0});
        CHECK(hueDistance(hueOf(rgbOf(bitmap.at(kEmptyX, 3))), coverHue) < 20, "group 0's band at its cover's hue");
        // Group 1's band, teal, from 207.
        CHECK_PIXEL(bitmap.at(kEmptyX, 208), floorAt(teal, background), 2, "group 1's top");
        const double tealHue = hueOf(palette::Rgba{0, 128 / 255.0, 128 / 255.0});
        CHECK(hueDistance(hueOf(rgbOf(bitmap.at(kEmptyX, 208))), tealHue) < 25, "group 1's band at its own cover's hue");

        // The glow around the cover: through the round mask, strongest beside the cover, gone past its radius.
        CHECK_PIXEL(bitmap.at(76, cy), glowedAt(red, cx, cy, side, 76, cy, background), 4,
                    "beside the cover, in the group column");
        CHECK_PIXEL(bitmap.at(2, 150), glowedAt(red, cx, cy, side, 2, 150, background), 4, "below it, weaker");
        CHECK_PIXEL(bitmap.at(170, 120), glowedAt(red, cx, cy, side, 170, 120, background), 4, "out over the rows");
        CHECK_PIXEL(bitmap.at(190, 66), floorAt(red, background), 2, "past its radius, the floor");
        const RGBA beside = bitmap.at(76, cy), floorPixel = floorAt(red, background);
        CHECK(std::abs(beside.r - background.r) + std::abs(beside.g - background.g) + std::abs(beside.b - background.b) >
                  std::abs(floorPixel.r - background.r) + std::abs(floorPixel.g - background.g) +
                      std::abs(floorPixel.b - background.b) + 6,
              "stronger beside the cover than the floor");
        CHECK(hueDistance(hueOf(rgbOf(beside)), coverHue) < 20, "and at the cover's hue");

        // Nothing outside the bands, the glow included: the gap above each header.
        CHECK_PIXEL(bitmap.at(kEmptyX, 1), background, 0, "above group 0's band: the background");
        CHECK_PIXEL(bitmap.at(kEmptyX, 205), background, 0, "between the bands: the background");
        CHECK_PIXEL(bitmap.at(cx, 1), background, 0, "above the band, within the glow's reach: the background");
        CHECK_PIXEL(bitmap.at(cx, 205), background, 0, "between the bands, within both glows' reach: the background");
        // Across the full width: the group column, below the cover, washed.
        CHECK(!sameRGB(bitmap.at(2, 190), background, 2), "the group column washed");

        // A data source asked once a group a draw: the wash pass, and the covers drawn from what it looked up.
        CHECK_EQ(source.artAsked.count, 2u, "groups 0 and 1, once each");

        // A label over the strongest wash keeps 7:1: the floor with any cell's glow over it at full mask.
        const RGBA label = resolved([NSColor labelColor], appearance);
        for (NSUInteger i = 0; i < 4; i++) {
            const WashColor c = washOfCover(washed, i).forAppearance(dark);
            double worst = 99;
            for (const simplaylist::art::GlowCell &cell : c.glow) {
                const RGBA strongest = over(cell.r, cell.g, cell.b, c.glowAlpha, floorAt(c, background));
                const RGBA ink = over(label.r / 255.0, label.g / 255.0, label.b / 255.0, label.a / 255.0, strongest);
                worst = std::min(worst, jl::contrast(rgbOf(ink), rgbOf(strongest)));
            }
            char what[96];
            snprintf(what, sizeof what, "%s: a label over its strongest wash and glow at 7:1 or more", kCovers[i].name);
            CHECK(worst >= 7.0, what);
        }

        if (appearance == NSAppearanceNameAqua) {
            g_context = "List bands: the plain fill draws no wash";
            HostedView none = listHost(withColors(settings(), true), covers(false), 40, 8);
            const Bitmap plainDraw = drawSlice(none.view, kSlice, appearance);
            CHECK_PIXEL(plainDraw.at(kEmptyX, 150), background, 0, "covers with no wash: the background");
            CHECK_PIXEL(plainDraw.at(76, cy), background, 0, "and no glow");
        }
    }
}

// The glow keeps the cover's top at the top: a cover red above and blue below glows redder beside its top than beside
// its bottom, in the group column left of it.
void testGlowOrientation() {
    const Cover red{"red", 220, 40, 40}, blue{"blue", 30, 60, 200};
    NSArray<NSImage *> *split = @[washedImageOf(coverRep(red, &blue))];
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("glow orientation, ") + appearanceLabel(appearance);
        HostedView host = listHost(withColors(settings(), true), split, 40, 8);
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        const RGBA top = bitmap.at(2, 42), bottom = bitmap.at(2, 90);
        CHECK((top.r - top.b) > (bottom.r - bottom.b) + 3, "redder beside the cover's top, bluer beside its bottom");
    }
}

// The rows over the wash: a selection is exactly the selection colour; the playing row's tint goes over the wash, so it
// differs from the tint alone that the option off draws; the echo too.
void testListRowsOverTheWash() {
    NSArray<NSImage *> *washed = covers(true);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = appearance == NSAppearanceNameDarkAqua;
        g_context = std::string("rows over the wash, ") + appearanceLabel(appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        const RGBA selection = refinedSelection(appearance);
        const RGBA yellow = resolved([NSColor systemYellowColor], appearance);
        Bitmap bitmaps[2];
        for (int on = 0; on < 2; on++) {
            HostedView host = listHost(withColors(settings(), on), washed, 40, 8);
            [host.view applySelection:[NSIndexSet indexSetWithIndex:2]];
            host.view.playingIndex = 4;
            host.view.echoIndex = 6;
            bitmaps[on] = drawSlice(host.view, kSlice, appearance);
        }
        const Bitmap &off = bitmaps[0], &on = bitmaps[1];
        const CGFloat track2 = kHeader + 2 * kRow + kRow / 2, track4 = kHeader + 4 * kRow + kRow / 2;
        const CGFloat track6 = kHeader + 6 * kRow + kRow / 2;
        CHECK_PIXEL(on.at(kEmptyX, track2), selection, 1, "the selection exactly the selection colour");
        CHECK(!sameRGB(on.at(2, track2), background, 2), "its group column beside it washed");

        const WashColor red = washOfCover(washed, 0).forAppearance(dark);
        const RGBA washedUnder = floorAt(red, background);
        const RGBA expected = over(yellow.r / 255.0, yellow.g / 255.0, yellow.b / 255.0, 0.15, washedUnder);
        CHECK_PIXEL(on.at(kEmptyX, track4), expected, 3, "the playing row: its tint over the wash");
        CHECK(off.at(kEmptyX, track4).a < 100, "off: the tint alone, as before (NSRectFill copies)");
        CHECK(!samePixel(on.at(kEmptyX, track4), off.at(kEmptyX, track4), 10), "so the playing row differs from the tint");
        CHECK(on.at(kEmptyX, track6).a == 255 && off.at(kEmptyX, track6).a < 100, "the echo over the wash too");
    }
}

// Inline (style 2): a header row is a plain row and Album Spacing's rows end each group; they stay clear.
void testInlineSpacing() {
    NSArray<NSImage *> *washed = covers(true);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = appearance == NSAppearanceNameDarkAqua;
        g_context = std::string("Inline, ") + appearanceLabel(appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        // Groups of 8 tracks with one spacing row: header 0-22, tracks 22-198, the spacing row 198-220.
        HostedView host = listHost(withColors(settings(2), true), washed, 40, 8, kVisible, {1, 1, 1, 1, 1});
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        const WashColor red = washOfCover(washed, 0).forAppearance(dark);
        CHECK_PIXEL(bitmap.at(kEmptyX, 0), floorAt(red, background), 2, "the band from the header row's top");
        CHECK_PIXEL(bitmap.at(kEmptyX, 196), floorAt(red, background), 2, "to the last track's bottom");
        CHECK_PIXEL(bitmap.at(kEmptyX, 199), background, 0, "the spacing row clear");
        CHECK_PIXEL(bitmap.at(kEmptyX, 219), background, 0, "all of it");
        CHECK(!sameRGB(bitmap.at(kEmptyX, 221), background, 2), "the next group's band from its header row");
    }
}

// The short padding row belongs to the preceding album, the extra header space
// to the following one. Both must draw even when only the boundary is dirty.
void testAlbumInset(long style) {
    NSArray<NSImage *> *washed = covers(true);
    for (long size : {0L, 1L, 2L}) {
        for (NSInteger tracks : {1L, 12L}) {
            for (bool glass : {false, true}) {
                @autoreleasepool {
                    g_context = "Inset, style " + std::to_string(style) + ", size " + std::to_string(size) + ", tracks " + std::to_string(tracks) +
                                (glass ? ", glass" : ", opaque");
                    simplaylist::SimPlaylistSettings s;
                    s.headerStyle = style;
                    s.displaySize = size;
                    s.rowHeight = fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(size));
                    s.headerHeight = simplaylist::groupHeaderHeight(s.rowHeight, style, s.groupHeaderSpacing);
                    s.albumArtSize = 148;
                    s.albumColors = true;
                    s.glass = glass;
                    HostedView host = styledHost(s, washed, 3, tracks, NSMakeSize(400, 200));
                    SimPlaylistView *v = host.view;
                    v.groupColumnWidth = 160;
                    const CGFloat h = s.rowHeight;
                    const CGFloat heading = style == 3 ? 0 : s.headerHeight;
                    const CGFloat cover = style == 2 ? std::round(154 / h) * h
                                                     : heading + (std::ceil(160 / h) + (style == 3)) * h;
                    const CGFloat span = std::max(heading + tracks * h, cover) + 12;
                    const NSInteger header = [v rowForGroupHeader:1];
                    const NSRect pad = [v rectForRow:header - 1];
                    CHECK_DOUBLE_EQ(NSMinY(pad), span - 6, "six points below the lower of cover and tracks");
                    CHECK_DOUBLE_EQ(NSHeight(pad), 6, "short final padding row");
                    CHECK_DOUBLE_EQ(NSMinY([v rectForRow:header]), span, "next header at the boundary");
                    CHECK_DOUBLE_EQ(NSMinY([v rectForRow:[v rowForPlaylistIndex:tracks]]), span + 6 + heading, "six above");
                    CHECK_DOUBLE_EQ(NSHeight(v.bounds), 3 * span, "all insets included in scrolling");
                    CHECK_EQ([v playlistIndexForRow:header - 1], -1, "the inset is not a track");
                    CHECK_EQ([v insertionPlaylistIndexForDropRow:header - 1], tracks, "drop between groups");
                    CHECK_EQ([v rowAtPoint:NSMakePoint(200, span - 1)], header - 1, "hit bottom inset");
                    CHECK_EQ([v rowAtPoint:NSMakePoint(200, span)], header, "hit next header");
                    for (NSInteger row = 0; row < v.rowCount; ++row) {
                        const NSRect r = [v rectForRow:row];
                        CHECK_EQ([v rowAtPoint:NSMakePoint(0, NSMidY(r))], row, "every row round-trips");
                        if (row > 0) CHECK_DOUBLE_EQ(NSMaxY([v rectForRow:row - 1]), NSMinY(r), "no gaps or overlap");
                    }
                    [v applySelection:[NSIndexSet indexSetWithIndex:tracks - 1]];
                    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
                        const Bitmap b = drawSlice(v, NSMakeRect(0, 0, 400, span + 80), appearance);
                        const Bitmap strip = drawSlice(v, NSMakeRect(0, span - 6, 400, 12), appearance);
                        CHECK(sameRegionBytes(b, strip, 0, span - 6, 400, span + 6), "consistent narrow redraw");
                        CHECK_PIXEL(b.at(395, span - 1), b.at(395, 2), 1, "previous tint fills the bottom inset");
                        CHECK_PIXEL(b.at(395, span + 1), b.at(395, span + 15), 1, "next tint fills the top inset");
                        CHECK(!samePixel(b.at(395, span - 1), b.at(395, span + 1), 2), "color changes at the boundary");
                        const CGFloat artTop = span + 6 + (style < 2 ? heading : 0) + (style == 2 ? 3 : 6);
                        CHECK_PIXEL(b.at(106, artTop + 1), (RGBA{0, 128, 128, 255}), 2, "cover below the inset");
                    }

                    // A stored one-row gap and Inset both reserve a final padding row.
                    // Switching in either direction must still update the pixel geometry.
                    for (long spacing : {1L, 0L, 2L, 3L}) {
                        s.inlineSpacing = spacing;
                        [v applySettings:s];
                        [v applyDisplayLayout:simplaylist::deriveDisplayLayout(rawGroups(3, tracks), simplaylist::displayPolicy(s))];
                        const CGFloat expected = spacing == 3 ? span : span - 12 + spacing * h;
                        CHECK_DOUBLE_EQ(NSMinY([v rectForRow:[v rowForGroupHeader:1]]), expected, "live spacing switch");
                    }
                    [v applyDisplayLayout:simplaylist::deriveDisplayLayout(simplaylist::flatLayout(30), simplaylist::displayPolicy(s))];
                    CHECK_DOUBLE_EQ(NSHeight(v.bounds), 30 * h, "ungrouped tracks have no insets");
                }
            }
        }
    }
}

// Glass: no fill of its own, so the wash alone over transparent pixels; nothing outside the bands.
void testGlass() {
    NSArray<NSImage *> *washed = covers(true);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = appearance == NSAppearanceNameDarkAqua;
        g_context = std::string("glass, ") + appearanceLabel(appearance);
        HostedView host = listHost(withColors(settings(0, true), true), washed, 40, 8);
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        const WashColor red = washOfCover(washed, 0).forAppearance(dark);
        const RGBA top = bitmap.at(kEmptyX, 3);
        const double alpha = red.floorAlpha;
        CHECK(std::abs(top.a - (int)std::lround(alpha * 255)) <= 2, "the wash's floor alpha at the band's top");
        CHECK(std::abs(top.r - (int)std::lround(red.r * alpha * 255)) <= 2 &&
                  std::abs(top.g - (int)std::lround(red.g * alpha * 255)) <= 2 &&
                  std::abs(top.b - (int)std::lround(red.b * alpha * 255)) <= 2,
              "its colour, premultiplied");
        CHECK_EQ(bitmap.at(kEmptyX, 1).a, 0, "above the band: transparent");
        CHECK_EQ(bitmap.at(kEmptyX, 205).a, 0, "between the bands: transparent");
    }
}

// Rows: each group washed from its light header's top to its last track's bottom, the length's column and the cell
// included, evenly, glowing around the cell in its first track row; the playing row's tint over it.
void testRows() {
    NSArray<NSImage *> *washed = covers(true);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = appearance == NSAppearanceNameDarkAqua;
        g_context = std::string("Rows, ") + appearanceLabel(appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        HostedView host = styledHost(rowsSettings(true), washed, 6, 5);
        WashCoverSource *source = (WashCoverSource *)host.source;
        host.view.playingIndex = 1;
        [source.artAsked removeAllObjects];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        // Display size 1: 28-point light headers, 48-point tracks. Group 0: 0 to 268, group 1 from 268.
        const double height = [host.view yOffsetForRow:[host.view rowForGroupHeader:1]];
        CHECK_DOUBLE_EQ(height, 28 + 5 * 48.0, "the fixture: group 0 is its header and five tracks");
        const WashColor red = washOfCover(washed, 0).forAppearance(dark);
        const WashColor teal = washOfCover(washed, 1).forAppearance(dark);
        CHECK_PIXEL(bitmap.at(kEmptyX, 2), floorAt(red, background), 2, "from the light header's top");
        CHECK_PIXEL(bitmap.at(kEmptyX, 150), floorAt(red, background), 2, "through its tracks");
        CHECK_PIXEL(bitmap.at(kEmptyX, 266), floorAt(red, background), 2, "to its last track's bottom");
        CHECK_PIXEL(bitmap.at(kEmptyX, 270), floorAt(teal, background), 2, "group 1's own wash from its header");
        CHECK(!sameRGB(bitmap.at(2, 150), background, 2), "the cell's margin washed too");
        // The glow: the first track row's 40-point cell at (6, 32), its centre (26, 52), reaching 90 points out.
        const double cx = 26, cy = 52, side = 40;
        CHECK_PIXEL(bitmap.at(cx, cy), (RGBA{220, 40, 40, 255}), 2, "the fixture: the first track's cell where it centres");
        CHECK_PIXEL(bitmap.at(2, cy), glowedAt(red, cx, cy, side, 2, cy, background), 4, "beside the cell");
        CHECK_PIXEL(bitmap.at(26, 74), glowedAt(red, cx, cy, side, 26, 74, background), 4, "between it and the next");
        CHECK_PIXEL(bitmap.at(2, 150), floorAt(red, background), 2, "past its radius, the floor");
        const RGBA yellow = resolved([NSColor systemYellowColor], appearance);
        const CGFloat playing = 28 + 48 + 24;
        CHECK_PIXEL(bitmap.at(kEmptyX, playing),
                    over(yellow.r / 255.0, yellow.g / 255.0, yellow.b / 255.0, 0.15, floorAt(red, background)), 3,
                    "the playing row's tint over the wash");
        CHECK_EQ(source.artAsked.count, 2u, "groups 0 and 1, once each");
    }
}

// Mouse events as the Grid tests make them: the root's coordinates, which with no window is the scroll view's, unflipped.
NSEvent *mouseEvent(NSEventType type, const HostedView &host, NSPoint viewPoint) {
    const NSPoint root = NSMakePoint(viewPoint.x, host.view.viewportHeight - (viewPoint.y - clipOriginY(host)));
    const bool up = type == NSEventTypeLeftMouseUp;
    return [NSEvent mouseEventWithType:type
                              location:root
                         modifierFlags:0
                             timestamp:0
                          windowNumber:0
                               context:nil
                           eventNumber:0
                            clickCount:1
                              pressure:up ? 0 : 1];
}

// Grid with a group open, the option off: washed covers draw every byte plain ones do.
void testOffGridIsByteIdentical() {
    NSArray<NSImage *> *washed = covers(true);
    NSArray<NSImage *> *plain = covers(false);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("off, Grid with a group open, ") + appearanceLabel(appearance);
        Bitmap bitmaps[2];
        for (int i = 0; i < 2; i++) {
            HostedView host = styledHost(gridSettings(false), i ? washed : plain, 6, 5, NSMakeSize(400, 500));
            const simplaylist::GridRect cover = host.view.grid_layout->coverRect(1);
            const NSPoint point = NSMakePoint(cover.x + cover.width / 2, cover.y + cover.height / 2);
            [host.view mouseDown:mouseEvent(NSEventTypeLeftMouseDown, host, point)];
            [host.view mouseUp:mouseEvent(NSEventTypeLeftMouseUp, host, point)];
            host.view.playingIndex = 7;
            bitmaps[i] = drawSlice(host.view, NSMakeRect(0, 0, 400, 500), appearance);
        }
        CHECK(bitmaps[0].bytes == bitmaps[1].bytes, "every byte as with plain covers");
    }
}

// Grid: the open group's block washed over its band from its top; the tiles as they are.
void testGrid() {
    NSArray<NSImage *> *washed = covers(true);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const bool dark = appearance == NSAppearanceNameDarkAqua;
        g_context = std::string("Grid, ") + appearanceLabel(appearance);
        Bitmap bitmaps[2];
        double blockTop = 0, blockHeight = 0;
        const NSRect slice = NSMakeRect(0, 0, 400, 500);
        for (int on = 0; on < 2; on++) {
            HostedView host = styledHost(gridSettings(on), washed, 6, 5, NSMakeSize(400, 500));
            const simplaylist::GridLayout *grid = host.view.grid_layout;
            const simplaylist::GridRect cover = grid->coverRect(1);
            const NSPoint point = NSMakePoint(cover.x + cover.width / 2, cover.y + cover.height / 2);
            [host.view mouseDown:mouseEvent(NSEventTypeLeftMouseDown, host, point)];
            [host.view mouseUp:mouseEvent(NSEventTypeLeftMouseUp, host, point)];
            CHECK_EQ(host.view.grid_layout->openGroup(), 1, "group 1 open");
            blockTop = host.view.grid_layout->openBlockTop();
            blockHeight = host.view.grid_layout->openBlockHeight();
            bitmaps[on] = drawSlice(host.view, slice, appearance);
        }
        const Bitmap &off = bitmaps[0], &on = bitmaps[1];
        CHECK(blockTop > 0 && blockTop + blockHeight < 500, "the fixture: the block in the slice");
        const WashColor teal = washOfCover(washed, 1).forAppearance(dark);
        // The block's header row (32 points) and its pad (12 points under five 22-point tracks): the click selected the
        // group, so its track rows are the selection's.
        for (double y : {blockTop + 10, blockTop + 32 + 5 * 22 + 6}) {
            CHECK_PIXEL(on.at(kEmptyX, y), washedAt(teal, blockTop, blockHeight, y + 0.5, off.at(kEmptyX, y)), 3,
                        "the block: the open group's wash over its band");
            CHECK(!sameRGB(on.at(kEmptyX, y), off.at(kEmptyX, y), 2), "unlike the band alone");
        }
        const RGBA selection = refinedSelection(appearance);
        CHECK_PIXEL(on.at(kEmptyX, blockTop + 32 + 11), selection, 1, "its selected tracks exactly the selection colour");
        CHECK(sameRegionBytes(on, off, 0, 0, 400, blockTop - 1), "the tiles above it as they are");
    }
}

// Exercise each choice with the same transparent shell backdrop, switching the finish
// in place. A partial redraw must keep the join with the selected row above it.
void testFinishes() {
    NSArray<NSImage *> *washed = covers(true);
    const NSRect slice = NSMakeRect(0, 0, 440, 460);
    for (const auto &choice : simplaylist::kDisplayStyleChoices) {
        for (long size : {0L, 1L, 2L}) {
            for (bool colors : {false, true}) {
                @autoreleasepool {
                    auto s = settings();
                    s.displaySize = size;
                    s.rowHeight = fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(size));
                    s.groupHeaderSpacing = size;
                    s.inlineSpacing = simplaylist_config::kDefaultInlineAlbumSpacing;
                    s.albumArtSize = 110;
                    s.albumColors = colors;
                    s.showGroupDuration = colors;
                    s = simplaylist::applyChoice(s, choice);
                    HostedView host = styledHost(s, washed, 4, 10, slice.size);
                    SimPlaylistView *view = host.view;
                    if (s.displayStyle == simplaylist::kDisplayStyleList) view.groupColumnWidth = 124;
                    view.groupDurations = @[@3210, @960, @2000, @3600];
                    if (s.displayStyle == simplaylist::kDisplayStyleGrid) {
                        const auto tile = view.grid_layout->coverRect(0);
                        const NSPoint p = NSMakePoint(tile.x + 10, tile.y + 10);
                        [view mouseDown:mouseEvent(NSEventTypeLeftMouseDown, host, p)];
                        [view mouseUp:mouseEvent(NSEventTypeLeftMouseUp, host, p)];
                        CHECK_EQ(view.grid_layout->openGroup(), 0, "first album open");
                    }
                    [view applySelection:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]];
                    const NSRect first = [view rectForRow:[view rowForPlaylistIndex:1]];
                    const NSRect second = [view rectForRow:[view rowForPlaylistIndex:2]];
                    const CGFloat x = view.groupColumnWidth + 1;
                    const CGFloat y = NSMinY(first), join = NSMinY(second);
                    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
                        g_context = std::string(choice.title) + ", size " + std::to_string(size) +
                                    (colors ? ", wash, " : ", plain, ") + appearanceLabel(appearance);
                        auto styled = simplaylist::styledViewSettings(s);
                        [view applySettings:styled transparent:YES glassFinish:NO];
                        const Bitmap plain = drawSlice(view, slice, appearance);
                        [view applySettings:styled transparent:YES glassFinish:YES];
                        const Bitmap glass = drawSlice(view, slice, appearance);
                        CHECK(NSEqualRects(first, [view rectForRow:[view rowForPlaylistIndex:1]]), "no reflow");
                        CHECK(!samePixel(plain.at(400, y), glass.at(400, y), 2), "highlight on the first row");
                        CHECK(plain.at(x, y).a < 255, "rounded start");
                        const RGBA fill = refinedSelection(appearance);
                        CHECK_PIXEL(glass.at(x, join - 1), fill, 1, "square join above");
                        CHECK_PIXEL(glass.at(x, join), fill, 1, "square join below");
                        CHECK_PIXEL(glass.at(400, join), fill, 1, "no highlight across the join");
                        CHECK_PIXEL(plain.at(400, join), fill, 1, "same solid selection without the finish");
                        CHECK(glass.at(x, NSMaxY(second) - 1).a < 255, "rounded end");
                        if (s.displayStyle == simplaylist::kDisplayStyleGrid) {
                            const auto tile = view.grid_layout->coverRect(0);
                            CHECK(samePixel(plain.at(tile.x + 12, tile.y + 12), glass.at(tile.x + 12, tile.y + 12), 1)
                                      == (choice.gridTileSize != 2), "only large tiles receive a reflection");
                            CHECK(samePixel(plain.at(tile.x + tile.width / 2, tile.y + tile.height / 2), glass.at(tile.x + tile.width / 2, tile.y + tile.height / 2), 1),
                                  "the reflection leaves the artwork centre unchanged");
                        } else if (s.displayStyle == simplaylist::kDisplayStyleRows) {
                            CHECK(sameRegionBytes(plain, glass, 6, y + 4, 38, y + 36), "no reflection on thumbnails");
                        } else {
                            const double coverTop = choice.headerStyle < 2 ? s.headerHeight + 12 : choice.headerStyle == 2 ? 9 : 12;
                            CHECK(!samePixel(plain.at(20, coverTop + 10), glass.at(20, coverTop + 10), 1),
                                  "a large list sleeve has an upper glint");
                        }
                        const Bitmap partial = drawSlice(view, second, appearance);
                        CHECK_PIXEL(partial.at(x, join), fill, 1, "join survives a partial redraw");
                    }
                }
            }
        }
    }
}

// One-track albums are shorter than most covers. Exercise the padding, the
// artwork's position in a wider column and the caption's limited room.
void testSingleTrackCovers() {
    NSArray<NSImage *> *washed = covers(true);
    for (long style : {0L, 1L, 2L, 3L}) {
        for (long side : {40L, 64L, 148L, 300L}) {
            for (long spacing : {0L, 1L, 2L, 3L}) {
                @autoreleasepool {
                    g_context = "single, style " + std::to_string(style) + ", art " + std::to_string(side) +
                                ", spacing " + std::to_string(spacing);
                    auto s = settings(style, true);
                    s.albumArtSize = side;
                    s.inlineSpacing = spacing;
                    s.groupHeaderSpacing = spacing % 3;
                    s.headerHeight = simplaylist::groupHeaderHeight(s.rowHeight, style, s.groupHeaderSpacing);
                    s.showGroupDuration = true;
                    HostedView host = styledHost(s, washed, 2, 1, NSMakeSize(600, 400));
                    SimPlaylistView *view = host.view;
                    view.groupColumnWidth = side + 32;
                    view.groupDurations = @[@180, @240];
                    const double top = (spacing == 3 ? 6 : 0) + (style < 2 ? s.headerHeight + 6 : style == 2 ? 3 : 6);
                    const double x = view.groupColumnWidth / 2;
                    const double next = NSMinY([view rectForRow:[view rowForGroupHeader:1]]);
                    const Bitmap bitmap = drawSlice(view, NSMakeRect(0, 0, 600, next), NSAppearanceNameDarkAqua);
                    CHECK_PIXEL(bitmap.at(x, top + side / 2), (RGBA{220, 40, 40, 255}), 1, "cover centred");
                    if (style == 1) {
                        CHECK_EQ(opaqueCount(bitmap, 0, 0, 15, top - 6), 0, "heading follows actual art inset");
                        CHECK(opaqueCount(bitmap, 16, 0, 66, top - 6) > 20, "heading over the cover");
                    }
                    if (spacing == 1 || spacing == 2) {
                        CHECK_EQ(opaqueCount(bitmap, 0, next - spacing * s.rowHeight, 600, next), 0,
                                 "art and highlights stay out of the empty rows");
                    }
                    if (style == 3) {
                        CHECK(opaqueCount(bitmap, 0, top + side + 3, view.groupColumnWidth, next) > 10, "caption fits");
                        id<NSViewToolTipOwner> owner = view;
                        NSString *tip = [owner view:view stringForToolTip:0 point:NSMakePoint(x, top + 5) userData:nullptr];
                        CHECK([tip containsString:@"Album 0"] && [tip containsString:@"3:00"], "full caption on hover");
                    }
                }
            }
        }
    }
}

#pragma mark - Renders

// For eyes: List (header style 0, groups of 6, a selection, the playing row) and Rows with the four covers and the option
// on, light and dark, as PNGs in the test build folder. Opaque, as a panel with no glass draws.
void writeRenders() {
    g_context = "renders";
    NSArray<NSImage *> *washed = covers(true);
    const NSSize size = NSMakeSize(520, 720);
    const NSRect slice = NSMakeRect(0, 0, size.width, size.height);
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const std::string suffix = std::string("-") + appearanceLabel(appearance) + ".png";
        HostedView list = listHost(withColors(settings(), true), washed, 48, 6, size);
        [list.view applySelection:[NSIndexSet indexSetWithIndex:8]];
        list.view.playingIndex = 2;
        CHECK(writePNG(drawSlice(list.view, slice, appearance), "album-colors-list" + suffix), "List written");
        HostedView inlineList = listHost(withColors(settings(2), true), washed, 48, 6, size, {1, 1, 1, 1, 1, 1, 1, 1});
        CHECK(writePNG(drawSlice(inlineList.view, slice, appearance), "album-colors-list-inline" + suffix), "Inline written");
        HostedView rows = styledHost(rowsSettings(true), washed, 8, 3, size);
        [rows.view applySelection:[NSIndexSet indexSetWithIndex:4]];
        rows.view.playingIndex = 1;
        CHECK(writePNG(drawSlice(rows.view, slice, appearance), "album-colors-rows" + suffix), "Rows written");
    }
    printf("    renders in %s/album-colors-*.png\n", g_outDir.c_str());
}

}  // namespace

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        startAppKitWithNoWindow();
        if (argc > 0) {
            const std::string self = argv[0];
            const size_t slash = self.rfind('/');
            if (slash != std::string::npos) g_outDir = self.substr(0, slash);
        }
        testOffIsByteIdentical();
        testArrivals();
        testListBands();
        testGlowOrientation();
        testListRowsOverTheWash();
        testInlineSpacing();
        for (long style : {0L, 1L, 2L, 3L}) testAlbumInset(style);
        testGlass();
        testRows();
        testOffGridIsByteIdentical();
        testGrid();
        testFinishes();
        testSingleTrackCovers();
        writeRenders();
    }
    TEST_MAIN_END();
}
