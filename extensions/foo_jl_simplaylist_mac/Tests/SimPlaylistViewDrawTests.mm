//
//  SimPlaylistViewDrawTests.mm
//  foo_simplaylist_mac
//
//  The view draws a model slice with no window, no SDK and no controller: a fake data source (T<i> in every column, no
//  art), a borderless NSScrollView host, and -drawRect: straight into a bitmap inside performAsCurrentDrawingAppearance
//  (Tests/ViewFixtures.h). Pixel probes, not an image compare, so fonts and antialiasing may differ between OS
//  versions: the group column, a selected row and the playing row in light and dark, each header style and one with
//  glass, an empty playlist's text with no fill, the drop indicator set through -draggingUpdated:, what a drag
//  between two playlists says it will do and between the Browser and another (S43, K1), how many rows the
//  data source is asked for, that List asks for no Rows text and the cache clear empties Rows' text cache, and the
//  same bytes twice. A host-side selection write (-applySelection:) tells the delegate nothing. The echo (W17): -1 draws
//  as before it existed; at a row the playing fill at half its alpha and the first column's mark, unlike a plain row and
//  unlike the playing row, which wins on its own row; with shading off the mark alone. The first draw's signal to the
//  delegate (p9s-design S5): once in the view's life, an empty list's first draw included. Header style 3's badges
//  (p9s-design G2): with decorations on, its draw asks for the detected groups its rows and their overscan meet, once a
//  draw, and draws each badge under its cover; styles 0, 1 and 2, decorations off, no group column or no groups ask for
//  none, and decorations off draws a plain view's bytes. Written before B8b
//  split the view's one protocol into a data source and a delegate: each now has its own fake, and the assertions are
//  as they were. No focus ring: it needs the view to be its window's first responder. Art is at scale 1, as a view with
//  no window has it. Run by Scripts/build.sh.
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
#import "../src/UI/SimPlaylistDragItem.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistView+Styles.h"
#import "../src/Core/DecorationStore.h"

#include <algorithm>
#include <set>
#include <string>

using namespace fixtures;

// The decoration cache as the row provider keeps it, by hand: a group's badge, "GGGG" in pure green, only once a draw has
// asked for its group to be prepared (prepareDecorationsForGroupRange:); the group ranges and row ranges asked for, in
// order, and each group whose badge a draw looked up.
@interface ListGroupDecorationSource : FakeViewDataSource
@property (nonatomic, readonly) NSMutableArray<NSValue *> *groupRanges;
@property (nonatomic, readonly) NSMutableArray<NSValue *> *rowRanges;
@property (nonatomic, readonly) NSMutableIndexSet *prepared;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *badgesAsked;
- (void)forget;
@end

@implementation ListGroupDecorationSource
- (instancetype)init {
    self = [super init];
    if (self) {
        _groupRanges = [NSMutableArray array];
        _rowRanges = [NSMutableArray array];
        _prepared = [NSMutableIndexSet indexSet];
        _badgesAsked = [NSMutableArray array];
    }
    return self;
}
- (void)forget {
    [_groupRanges removeAllObjects];
    [_rowRanges removeAllObjects];
    [_prepared removeAllIndexes];
    [_badgesAsked removeAllObjects];
}
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange {
    [_rowRanges addObject:[NSValue valueWithRange:rowRange]];
}
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForGroupRange:(NSRange)groupRange {
    [_groupRanges addObject:[NSValue valueWithRange:groupRange]];
    [_prepared addIndexesInRange:groupRange];
}
- (GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroup:(NSInteger)groupIndex {
    [_badgesAsked addObject:@(groupIndex)];
    if (![_prepared containsIndex:(NSUInteger)groupIndex]) return nil;
    GroupDecoration *decoration = [[GroupDecoration alloc] init];
    decoration.badgeText = @"GGGG";
    decoration.badgeRGBA = 0x00FF00FF;
    return decoration;
}
@end

// A window that is key or not as the test says, never shown, and a view that takes it for its own.
@interface KeyedWindow : NSWindow
@property (nonatomic) BOOL key;
@end
@implementation KeyedWindow
- (BOOL)isKeyWindow {
    return _key;
}
@end
@interface KeyedView : CountingPlaylistView
@property (nonatomic, strong) KeyedWindow *keyed;
@end
@implementation KeyedView
- (NSWindow *)window {
    return _keyed ?: super.window;
}
@end

// Every row tinted in opaque green.
@interface TintSource : FakeViewDataSource
@end
@implementation TintSource
- (RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForIndex:(NSInteger)index {
    RowDecoration *decoration = [[RowDecoration alloc] init];
    decoration.tintRGBA = 0x00FF00FF;
    return decoration;
}
@end

// The view's own drag state, for a drag between two views with no session.
@interface SimPlaylistView (DragStartForTests)
- (void)installDragStart:(SimPlaylistDragStart *)start;
@end

namespace {

// The fixture's geometry, as the defaults give it: 22-point rows, 28-point headers in styles 0 and 1 (22 in style 2),
// an 80-point group column, columns ending at 290, and a 64-point cover 8 points in.
const NSSize kVisible = NSMakeSize(400, 300);
const NSRect kSlice = NSMakeRect(0, 0, 400, 300);
const CGFloat kGroupColumn = 80;
const CGFloat kRow = 22;
const CGFloat kHeader = 28;
// Right of every column and inside the content area: a track row has nothing drawn here but its background.
const CGFloat kEmptyX = 395;

// Style 0, groups of 8: group 0's header is y 0-28 and track i's row is y 28 + 22i, so track 2 is y 72-94 and track 4
// is y 116-138. Group 1's header starts at 204.
CGFloat trackMidY(NSInteger track) {
    return kHeader + kRow * (CGFloat)track + kRow / 2;
}

const char *appearanceLabel(NSAppearanceName name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] ? "dark" : "light";
}

// The group column's background, a selected row's content area with its group column left unselected, and the playing
// row's tint, in light and dark. The selection and the playing track are written as the host writes them.
void testGroupColumnSelectionAndPlaying() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("rows, ") + appearanceLabel(appearance);
        HostedView host = hostedView(kVisible);
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        [host.view applySelection:[NSIndexSet indexSetWithIndex:2]];
        host.view.playingIndex = 4;
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);

        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        const RGBA selection = refinedSelection(appearance);
        CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(5)), background, 1), "an unselected track row is the background");
        CHECK(bitmap.at(kEmptyX, trackMidY(5)).a == 255, "and opaque");
        // Below the cover (y 34-98) and left of it: nothing but the column's fill.
        CHECK(sameRGB(bitmap.at(2, 150), background, 1), "the group column is filled with the background");
        CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(2)), selection, 1),
              "the selected track's content area is in selectedBackgroundColor()");
        CHECK(sameRGB(bitmap.at(2, trackMidY(2)), background, 1), "and its group column is left unselected");

        // NSRectFill copies, so the content area holds the tint alone: 15% yellow, premultiplied, and none of the
        // background under it. What's behind the layer shows through.
        const RGBA yellow = resolved([NSColor systemYellowColor], appearance);
        const RGBA playing = bitmap.at(kEmptyX, trackMidY(4));
        const RGBA tint = {(int)std::lround(yellow.r * 0.15), (int)std::lround(yellow.g * 0.15),
                           (int)std::lround(yellow.b * 0.15), (int)std::lround(255 * 0.15)};
        CHECK(sameRGB(playing, tint, 2) && std::abs(playing.a - tint.a) <= 2,
              "the playing track's content area carries the yellow tint");
        CHECK(sameRGB(bitmap.at(2, trackMidY(4)), background, 1), "and its group column doesn't");
    }
}

// A selected row in a window that isn't key: the system's grey fill as it is, and its text. In the key one as with none.
void testSelectionByWindow() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        for (const BOOL key : {YES, NO}) {
            g_context = std::string(key ? "key window, " : "another window, ") + appearanceLabel(appearance);
            HostedView host = hostedView(kVisible, settings(), KeyedView.class);
            KeyedWindow *window = [[KeyedWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10)
                                                                 styleMask:NSWindowStyleMaskBorderless
                                                                   backing:NSBackingStoreBuffered
                                                                     defer:YES];
            window.releasedWhenClosed = NO;
            window.key = key;
            [(KeyedView *)host.view setKeyed:window];
            [host.view applyDisplayLayout:groupedLayout(40, 8)];
            [host.view applySelection:[NSIndexSet indexSetWithIndex:2]];
            const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
            const RGBA fill = key ? refinedSelection(appearance)
                                  : resolved([NSColor unemphasizedSelectedContentBackgroundColor], appearance);
            CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(2)), fill, 1), "the fill");
            const RGBA wanted = resolved(key ? [NSColor selectedMenuItemTextColor] : [NSColor unemphasizedSelectedTextColor], appearance);
            int like = 0;
            for (CGFloat y = trackMidY(2) - 8; y < trackMidY(2) + 8; y++) {
                for (CGFloat x = kGroupColumn; x < 290; x++) like += sameRGB(bitmap.at(x, y), wanted, 60);
            }
            CHECK(like > 5, "the text");
        }
    }
}

// Find's fill goes over a decoration's tint, and the playing row's takes the place of both.
void testFillsOverATint() {
    const NSAppearanceName appearance = NSAppearanceNameAqua;
    g_context = "fills over a tint";
    HostedView host = hostedView(kVisible);
    TintSource *source = [[TintSource alloc] init];
    host.view.dataSource = source;
    host.view.decorationsEnabled = YES;
    [host.view applyDisplayLayout:groupedLayout(40, 8)];
    host.view.playingIndex = 4;
    [host.view setFindMatches:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(4, 3)] current:6];
    const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
    const RGBA find = resolved([NSColor findHighlightColor], appearance), yellow = resolved([NSColor systemYellowColor], appearance);
    const auto over = [&](double alpha) {
        return RGBA{(int)std::lround(find.r * alpha), (int)std::lround(find.g * alpha + 255 * (1 - alpha)),
                    (int)std::lround(find.b * alpha), 255};
    };
    CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(3)), {0, 255, 0, 255}, 1), "the tint");
    CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(5)), over(0.28), 3), "a match");
    CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(6)), over(0.55), 3), "the current one, stronger");
    const RGBA playing = bitmap.at(kEmptyX, trackMidY(4));
    CHECK(sameRGB(playing, {(int)std::lround(yellow.r * 0.15), (int)std::lround(yellow.g * 0.15), (int)std::lround(yellow.b * 0.15), 0}, 2) &&
              std::abs(playing.a - 38) <= 2, "the playing row holds its own fill alone");
}

// Whether two draws of one slice have the same bytes in [x0, x1) x [y0, y1), view coordinates.
bool sameRegion(const Bitmap &a, const Bitmap &b, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            const RGBA p = a.at(x, y);
            const RGBA q = b.at(x, y);
            if (p.r != q.r || p.g != q.g || p.b != q.b || p.a != q.a) return false;
        }
    }
    return true;
}

// The echo (p7-design W17, D225), as the panel side writes it: none by default, and -1 draws exactly what a view that
// never had one draws; at track 4 its content area holds the playing row's tint at half its alpha and its first column
// "\u25B7 " before the text, every other row as before; that differs from the playing row, which wins on the same row;
// with Now Playing shading off only the mark shows; and a write of the same index asks for no redraw.
void testEcho() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("echo, ") + appearanceLabel(appearance);
        const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
        HostedView plain = hostedView(kVisible);
        [plain.view applyDisplayLayout:groupedLayout(40, 8)];
        CHECK_EQ(plain.view.echoIndex, -1, "none by default");
        const Bitmap before = drawSlice(plain.view, kSlice, appearance);

        HostedView host = hostedView(kVisible);
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        host.view.echoIndex = 4;
        const Bitmap echo = drawSlice(host.view, kSlice, appearance);
        host.view.echoIndex = -1;
        CHECK(drawSlice(host.view, kSlice, appearance).bytes == before.bytes, "-1, set back, draws today's bytes");

        const RGBA yellow = resolved([NSColor systemYellowColor], appearance);
        const RGBA half = {(int)std::lround(yellow.r * 0.075), (int)std::lround(yellow.g * 0.075),
                           (int)std::lround(yellow.b * 0.075), (int)std::lround(255 * 0.075)};
        const RGBA tinted = echo.at(kEmptyX, trackMidY(4));
        CHECK(sameRGB(tinted, half, 2) && std::abs(tinted.a - half.a) <= 2,
              "the echo's content area: the playing row's tint at half its alpha");
        CHECK(sameRGB(echo.at(2, trackMidY(4)), background, 1), "and its group column doesn't carry it");
        const CGFloat top = kHeader + kRow * 4;
        CHECK(!sameRegion(echo, before, kGroupColumn, top, kGroupColumn + 40, top + kRow),
              "the first column's start differs from the plain row's: the mark");
        CHECK(sameRegion(echo, before, 0, 0, NSWidth(kSlice), top) &&
                  sameRegion(echo, before, 0, top + kRow, NSWidth(kSlice), NSHeight(kSlice)),
              "and every other row is as before");

        HostedView playingHost = hostedView(kVisible);
        [playingHost.view applyDisplayLayout:groupedLayout(40, 8)];
        playingHost.view.playingIndex = 4;
        const Bitmap playing = drawSlice(playingHost.view, kSlice, appearance);
        const RGBA playingTint = playing.at(kEmptyX, trackMidY(4));
        CHECK(std::abs(playingTint.a - tinted.a) > 10, "the echo's fill isn't the playing row's");
        CHECK(!sameRegion(echo, playing, kGroupColumn, top, kGroupColumn + 40, top + kRow),
              "nor its mark the playing row's");
        playingHost.view.echoIndex = 4;
        CHECK(drawSlice(playingHost.view, kSlice, appearance).bytes == playing.bytes,
              "the playing row wins on the same row: the playing row's bytes");
        playingHost.view.echoIndex = 5;
        const Bitmap both = drawSlice(playingHost.view, kSlice, appearance);
        CHECK(sameRegion(both, playing, 0, 0, NSWidth(kSlice), top + kRow), "beside it the playing row is as it was");
        CHECK(!sameRegion(both, playing, 0, top + kRow, NSWidth(kSlice), top + 2 * kRow), "and the next row echoes");
    }

    g_context = "echo, shading off";
    {
        simplaylist::SimPlaylistSettings noShading = settings();
        noShading.nowPlayingShading = false;
        const NSAppearanceName appearance = NSAppearanceNameAqua;
        HostedView host = hostedView(kVisible, noShading);
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        const Bitmap before = drawSlice(host.view, kSlice, appearance);
        host.view.echoIndex = 4;
        const Bitmap echo = drawSlice(host.view, kSlice, appearance);
        CHECK(sameRGB(echo.at(kEmptyX, trackMidY(4)), resolved([NSColor controlBackgroundColor], appearance), 1),
              "no fill, as the playing row has none");
        const CGFloat top = kHeader + kRow * 4;
        CHECK(!sameRegion(echo, before, kGroupColumn, top, kGroupColumn + 40, top + kRow), "the mark alone");
    }

    g_context = "echo, redraw";
    {
        HostedView host = hostedView(kVisible);
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        [host.view resetCounts];
        host.view.echoIndex = -1;
        CHECK_EQ(host.view.redrawRequests, 0, "-1 again, as with Browsing off at every event: no redraw");
        host.view.echoIndex = 3;
        CHECK_EQ(host.view.redrawRequests, 1, "a change redraws");
        host.view.echoIndex = 3;
        CHECK_EQ(host.view.redrawRequests, 1, "the same index again doesn't");
    }
}

// Each header style draws its header where it says, and glass leaves what's empty empty.
void testHeaderStyles() {
    const NSAppearanceName appearance = NSAppearanceNameAqua;
    const RGBA background = resolved([NSColor controlBackgroundColor], appearance);

    {
        g_context = "header style 0, above the tracks";
        HostedView host = hostedView(kVisible, settings(0));
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        CHECK(inkCount(bitmap, kGroupColumn + 8, 0, 200, kHeader, background, 24) > 20,
              "the header's text is in the content area of its row");
        CHECK(inkCount(bitmap, 0, 0, kGroupColumn, kHeader, background, 4) == 0,
              "the group column beside the header row is empty: the cover starts below it");
        CHECK_EQ(inkCount(bitmap, kGroupColumn + 8, 0, 200, 4, background, 24), 0, "title clears the top edge");
        CHECK(inkCount(bitmap, kGroupColumn + 8, 9, 155, 20, background, 24) > 20, "title centred vertically");
        CHECK(inkCount(bitmap, 370, 10, 390, 18, background, 4) > 0, "a line runs after the text");
    }
    {
        g_context = "header style 1, aligned with the cover";
        HostedView host = hostedView(kVisible, settings(1));
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        CHECK(inkCount(bitmap, 0, 0, kGroupColumn, kHeader, background, 24) > 20,
              "the header's text starts in the group column, at the cover's left edge");
    }
    {
        g_context = "header style 2, inline";
        HostedView host = hostedView(kVisible, settings(2));
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        CHECK(inkCount(bitmap, kGroupColumn + 8, 0, 200, kRow, background, 24) > 20,
              "the header's text is in the content area of a row-high header");
        CHECK(inkCount(bitmap, 370, 4, 390, 18, background, 4) == 0, "no line after it");
        // Style 2's cover is sized to whole rows and starts 3 points into the header row: 60 points, at x 10, y 3.
        CHECK(inkCount(bitmap, 12, 4, 68, kRow, background, 24) > 500, "the cover starts beside the header row");
    }
    {
        g_context = "header style 3, under the cover";
        HostedView host = hostedView(kVisible, settings(3));
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        CHECK_EQ(host.view.rowCount, 40, "no header rows: every row is a track");
        NSString *tip = [(id<NSViewToolTipOwner>)host.view view:host.view stringForToolTip:0 point:NSMakePoint(10, 80) userData:nullptr];
        CHECK([tip isEqual:@"Album 0"], "a full album title on hover even without a decorator");
        CHECK(inkCount(bitmap, kGroupColumn + 4, 0, 200, kRow, background, 24) > 10,
              "the first row is the first track's");
        // The cover is y 6-70, and the text starts 4 points under it, in the group column.
        CHECK(inkCount(bitmap, 4, 74, kGroupColumn - 4, 100, background, 24) > 20,
              "the header's text is under the cover, in the group column");
    }
    {
        g_context = "header style 0 with glass";
        HostedView host = hostedView(kVisible, settings(0, true));
        [host.view applyDisplayLayout:groupedLayout(40, 8)];
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
        CHECK(opaqueCount(bitmap, 300, 140, 400, 160) == 0, "an empty part of a track row is left transparent");
        CHECK(opaqueCount(bitmap, 0, 100, kGroupColumn, 200) == 0, "the group column under the cover is left transparent");
        CHECK(opaqueCount(bitmap, kGroupColumn + 8, 0, 200, kHeader) > 20, "and the header's text still draws");
    }
}

// An empty playlist with no fill (glass) draws "Playlist is empty" over nothing, in the middle of what's visible, so
// its most opaque pixel is the text colour's alpha: secondaryLabelColor's, about 140 in dark against labelColor's 217.
void testEmptyPlaylistNoFill() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("empty playlist, no fill, ") + appearanceLabel(appearance);
        HostedView host = hostedView(kVisible, settings(0, true));
        [host.view applyDisplayLayout:fixtures::flatLayout(0)];
        CHECK_EQ(host.view.rowCount, 0, "no rows");
        const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);

        CHECK(opaqueCount(bitmap, 120, 130, 280, 170) > 100, "the empty state's text draws in the middle");
        CHECK(opaqueCount(bitmap, 0, 0, kVisible.width, 130) == 0, "with nothing above it");
        CHECK(opaqueCount(bitmap, 0, 170, kVisible.width, kVisible.height) == 0, "or below it");
        int most = 0;
        for (CGFloat y = 130; y < 170; y++) {
            for (CGFloat x = 120; x < 280; x++) most = std::max(most, bitmap.at(x, y).a);
        }
        const int textAlpha = resolved([NSColor secondaryLabelColor], appearance).a;
        CHECK(std::abs(most - textAlpha) <= 20, "and its ink is secondaryLabelColor's");
    }
}

// -draggingUpdated: with a drag's information made by hand sets the drop indicator, which the next draw puts at the
// drop position's y, right of the group column. -draggingExited: takes it away.
void testDropIndicator() {
    g_context = "drop indicator";
    const NSAppearanceName appearance = NSAppearanceNameAqua;
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(40, 8)];
    const RGBA background = resolved([NSColor controlBackgroundColor], appearance);
    const RGBA blue = resolved([NSColor systemBlueColor], appearance);
    // Before track 3, at y 94, where track 2's row ends.
    const CGFloat dropY = kHeader + 3 * kRow;

    const Bitmap before = drawSlice(host.view, kSlice, appearance);
    CHECK(sameRGB(before.at(kEmptyX, dropY), background, 1), "before the drag, nothing at the drop position");

    NSPasteboard *pasteboard = [NSPasteboard pasteboardWithUniqueName];
    [pasteboard clearContents];
    [pasteboard setString:@"file:///tmp/drop-test.flac" forType:NSPasteboardTypeFileURL];
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    info.pasteboard = pasteboard;
    // One point under the boundary, in the scroll view's unflipped coordinates.
    info.location = NSMakePoint(10, kVisible.height - (dropY + 1));

    CHECK_EQ([host.view draggingEntered:info], NSDragOperationCopy, "a file URL is taken as a copy on entering");
    [host.view resetCounts];
    CHECK_EQ([host.view draggingUpdated:info], NSDragOperationCopy, "and on moving");
    CHECK_EQ(host.view.redrawRequests, 1, "the indicator's strip is asked to redraw, once");
    CHECK(NSEqualRects(host.view.lastRedrawRect, NSMakeRect(0, dropY - 2, kVisible.width, 5)),
          "the strip around the drop position");

    const Bitmap during = drawSlice(host.view, kSlice, appearance);
    CHECK(sameRGB(during.at(kEmptyX, dropY), blue, 2), "the indicator is drawn at the drop position, in system blue");
    CHECK(sameRGB(during.at(kEmptyX, dropY - 2), background, 1), "and not above it");
    CHECK(sameRGB(during.at(kEmptyX, dropY + 2), background, 1), "or below it");
    CHECK(sameRGB(during.at(2, dropY), background, 1), "nor in the group column");

    [host.view draggingExited:info];
    const Bitmap after = drawSlice(host.view, kSlice, appearance);
    CHECK(sameRGB(after.at(kEmptyX, dropY), background, 1), "once the drag leaves, the indicator is gone");
    [pasteboard releaseGlobally];
}

// What a drag from a view of this process says over another (S43, K1). A Move anywhere but between the Browser and
// another playlist, where it is a Copy whichever way it goes; Option copies. The destination's delegate is asked once
// while the drag is over the view, and not at all for a drag inside one playlist or one from the Browser.
void testDropOperation() {
    HostedView from = hostedView(kVisible);
    HostedView to = hostedView(kVisible);
    for (const HostedView &host : {from, to}) [host.view applyDisplayLayout:groupedLayout(40, 8)];
    NSPasteboard *pasteboard = [NSPasteboard pasteboardWithUniqueName];
    [pasteboard clearContents];
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    info.pasteboard = pasteboard;
    info.source = from.view;
    info.location = NSMakePoint(10, 10);
    const auto drag = [&](NSString *fromToken, NSString *toToken, BOOL fromBrowser, BOOL intoBrowser) {
        from.view.playlistToken = fromToken;
        to.view.playlistToken = toToken;
        from.view.dragFromProtected = fromBrowser;
        to.delegate.takesMovesAsCopies = intoBrowser;
        to.delegate.moveAsCopyRequests = 0;
        [from.view installDragStart:[[SimPlaylistDragStart alloc] initWithFirstItem:nil
                                                                        fileWriters:@[]
                                                                           dragData:@{}
                                                                           snapshot:@"capture"
                                                                              reads:[[SimPlaylistDragReads alloc] init]
                                                                           promised:NO]];
        const NSDragOperation entered = [to.view draggingEntered:info];
        const NSDragOperation moved = [to.view draggingUpdated:info];
        CHECK_EQ(entered, moved, "the same as it enters and as it moves");
        [to.view draggingUpdated:info];
        return entered;
    };

    g_context = "drop operation";
    CHECK_EQ(drag(@"a", @"b", NO, NO), NSDragOperationMove, "between two playlists: a move");
    CHECK_EQ(to.delegate.moveAsCopyRequests, 1, "the delegate asked once for the whole hover");
    CHECK_EQ(drag(@"browser", @"b", YES, NO), NSDragOperationCopy, "out of the Browser: a copy");
    CHECK_EQ(to.delegate.moveAsCopyRequests, 0, "with nothing asked");
    CHECK_EQ(drag(@"a", @"browser", NO, YES), NSDragOperationCopy, "into the Browser: a copy");
    CHECK_EQ(to.delegate.moveAsCopyRequests, 1, "asked once");
    CHECK_EQ(drag(@"browser", @"browser", YES, YES), NSDragOperationMove, "inside the Browser, two panels: a reorder");
    CHECK_EQ(to.delegate.moveAsCopyRequests, 0, "with nothing asked");

    g_context = "drop operation, the panel switching under the drag";
    CHECK_EQ(drag(@"a", @"b", NO, NO), NSDragOperationMove, "over b: a move");
    to.delegate.takesMovesAsCopies = YES;
    to.view.playlistToken = @"browser";
    CHECK_EQ([to.view draggingUpdated:info], NSDragOperationCopy, "the Browser came up under it: asked again, a copy");
    [pasteboard releaseGlobally];
}

// The draw asks the data source only for the tracks whose rows meet the rect, wherever the rect is: the draw path's
// work grows with the rect, not with the list.
void testRowsAskedForFitTheRect() {
    // A 300-point rect meets at most ceil(300 / 22) + 1 rows: 15.
    const NSInteger rowsTheRectHolds = (NSInteger)std::ceil(kVisible.height / kRow) + 1;
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:fixtures::flatLayout(100000)];

    for (CGFloat top : {(CGFloat)0, (CGFloat)10000, (CGFloat)(100000 * 22 - 300)}) {
        g_context = "rows asked, from y " + std::to_string((long)top);
        scrollTo(host, top);
        CHECK(clipOriginY(host) == top, "scrolled there");
        [host.view clearFormattedValuesCache];
        [host.source.valuesAsked removeAllObjects];
        drawSlice(host.view, NSMakeRect(0, top, kVisible.width, kVisible.height), NSAppearanceNameAqua);

        NSArray<NSNumber *> *asked = host.source.valuesAsked;
        CHECK(asked.count > 0, "the rows in the rect are asked for");
        CHECK(asked.count <= (NSUInteger)rowsTheRectHolds, "no more rows than the rect holds");
        const NSInteger first = (NSInteger)std::floor(top / kRow);
        std::set<NSInteger> seen;
        bool inRect = true;
        for (NSNumber *index in asked) {
            const NSInteger i = index.integerValue;
            if (i < first || i >= first + rowsTheRectHolds) inRect = false;
            seen.insert(i);
        }
        CHECK(inRect, "every one of them meets the rect");
        CHECK(seen.size() == asked.count, "and none twice");
    }

    g_context = "art asked";
    HostedView grouped = hostedView(kVisible);
    [grouped.view applyDisplayLayout:groupedLayout(4000, 8)];
    [grouped.source.artAsked removeAllObjects];
    drawSlice(grouped.view, kSlice, NSAppearanceNameAqua);
    // Groups are 204 points tall: 300 points meet groups 0 and 1.
    checkArray(grouped.source.artAsked, (@[ @0, @8 ]), "art only for the groups the rect meets");
}

// List never asks for the Rows style's text (p6-design Y5): every header style, grouped and flat, a 300-point slice and
// the whole document, the column values asked for and rowsTextForIndex: not once. The guard for Y6, whose Rows draw is
// the only one that may ask.
void testListAsksNoRowsText() {
    for (long headerStyle = 0; headerStyle <= 3; headerStyle++) {
        for (bool grouped : {true, false}) {
            g_context = "List asks no Rows text, header style " + std::to_string(headerStyle) +
                        (grouped ? ", grouped" : ", flat");
            HostedView host = hostedView(kVisible, settings(headerStyle));
            [host.view applyDisplayLayout:(grouped ? groupedLayout(40, 8) : fixtures::flatLayout(40))];
            drawSlice(host.view, kSlice, NSAppearanceNameAqua);
            CHECK(host.source.valuesAsked.count > 0, "the slice's column values are asked for");
            CHECK_EQ(host.source.rowsAsked.count, (NSUInteger)0, "a 300-point slice asks for no Rows text");

            const NSRect whole = host.view.bounds;
            CHECK(NSHeight(whole) > NSHeight(kSlice), "the document is taller than the slice");
            [host.view clearFormattedValuesCache];
            [host.source.valuesAsked removeAllObjects];
            drawSlice(host.view, whole, NSAppearanceNameAqua);
            CHECK_EQ(host.source.valuesAsked.count, (NSUInteger)40, "the whole draw asks for each track's values once");
            CHECK_EQ(host.source.rowsAsked.count, (NSUInteger)0, "and for no Rows text");
        }
    }
}

// Rows' text cache (p6-design Y5) has the column values' count limit, and -clearFormattedValuesCache empties it too.
void testClearEmptiesRowsTextCache() {
    g_context = "Rows text cache";
    HostedView host = hostedView(kVisible);
    CHECK(host.view.rowsTextCache != nil, "the view makes its Rows text cache");
    CHECK_EQ(host.view.rowsTextCache.countLimit, (NSUInteger)1000, "with the column values' count limit");
    [host.view.rowsTextCache setObject:@[ @"T0", @"A0", @"D0" ] forKey:@0];
    CHECK([host.view.rowsTextCache objectForKey:@0] != nil, "a row put in is there");
    [host.view clearFormattedValuesCache];
    CHECK([host.view.rowsTextCache objectForKey:@0] == nil, "-clearFormattedValuesCache empties it");
}

// The same slice twice gives the same bytes, in light and dark, and the two appearances differ.
void testSameSliceTwiceSameBytes() {
    g_context = "same bytes";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(40, 8)];
    [host.view applySelection:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]];
    host.view.playingIndex = 5;
    const Bitmap lightA = drawSlice(host.view, kSlice, NSAppearanceNameAqua);
    const Bitmap lightB = drawSlice(host.view, kSlice, NSAppearanceNameAqua);
    const Bitmap darkA = drawSlice(host.view, kSlice, NSAppearanceNameDarkAqua);
    const Bitmap darkB = drawSlice(host.view, kSlice, NSAppearanceNameDarkAqua);
    CHECK(lightA.bytes == lightB.bytes, "light: two draws of the slice give identical bytes");
    CHECK(darkA.bytes == darkB.bytes, "dark: two draws of the slice give identical bytes");
    CHECK(lightA.bytes != darkA.bytes, "and the two appearances draw differently");
}

// What the host writes into the view (the selection after a sync, the focus, the playing track) goes back to no one:
// selectionDidChange: is for what the user does in the view.
void testHostSelectionWriteSendsNothing() {
    g_context = "host-side selection write";
    const NSAppearanceName appearance = NSAppearanceNameAqua;
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(40, 8)];
    [host.view applySelection:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 3)]];
    host.view.focusIndex = 2;
    host.view.playingIndex = 6;
    CHECK_EQ(host.delegate.selectionChanges, 0, "a host-side write sends no selectionDidChange:");
    const Bitmap bitmap = drawSlice(host.view, kSlice, appearance);
    CHECK(sameRGB(bitmap.at(kEmptyX, trackMidY(1)), refinedSelection(appearance), 1),
          "and the write took: the tracks draw selected");

    // Track 5 is row 6, under the group's header row.
    [host.view selectRowAtIndex:6];
    CHECK_EQ(host.delegate.selectionChanges, 1, "a selection made in the view does send one");
    CHECK([host.view.selectedIndices isEqualToIndexSet:[NSIndexSet indexSetWithIndex:5]], "for the track clicked");
}

// The first draw's signal (p9s-design S5): once in the view's life, after a list's first draw and after an empty one's,
// and drawing the same bytes as before it existed (the slice twice, the second with nothing sent).
void testFirstDrawSignal() {
    g_context = "first draw signal";
    HostedView host = hostedView(kVisible);
    [host.view applyDisplayLayout:groupedLayout(40, 8)];
    CHECK_EQ(host.delegate.firstDraws, 0, "nothing before the first draw");
    const Bitmap first = drawSlice(host.view, kSlice, NSAppearanceNameAqua);
    CHECK_EQ(host.delegate.firstDraws, 1, "the first draw sends playlistViewDidFirstDraw:");
    const Bitmap second = drawSlice(host.view, kSlice, NSAppearanceNameAqua);
    CHECK_EQ(host.delegate.firstDraws, 1, "a second draw sends nothing");
    CHECK(first.bytes == second.bytes, "and both draw the same bytes");
    [host.view applyDisplayLayout:fixtures::flatLayout(0)];
    drawSlice(host.view, kSlice, NSAppearanceNameAqua);
    CHECK_EQ(host.delegate.firstDraws, 1, "nor does a later empty one");

    g_context = "first draw signal, empty list";
    HostedView empty = hostedView(kVisible);
    [empty.view applyDisplayLayout:fixtures::flatLayout(0)];
    drawSlice(empty.view, kSlice, NSAppearanceNameAqua);
    CHECK_EQ(empty.delegate.firstDraws, 1, "an empty list's first draw sends it too");

    g_context = "first draw signal, no delegate";
    HostedView alone = hostedView(kVisible);
    alone.view.delegate = nil;
    [alone.view applyDisplayLayout:groupedLayout(40, 8)];
    drawSlice(alone.view, kSlice, NSAppearanceNameAqua);
    alone.view.delegate = alone.delegate;
    drawSlice(alone.view, kSlice, NSAppearanceNameAqua);
    CHECK_EQ(alone.delegate.firstDraws, 0, "a delegate set after the first draw never hears it");
}

// A view on ListGroupDecorationSource in this header style, groups of 8 from groupedLayout(400, 8) (50 groups, every row a
// track's in style 3, so track i is row i, y 22i, and group g rows 8g to 8g+7), scrolled to top.
struct DecoratedHost {
    HostedView host;
    ListGroupDecorationSource *source = nil;
};

DecoratedHost decoratedHost(long headerStyle, const simplaylist::DisplayLayout &layout, CGFloat top) {
    DecoratedHost d;
    d.host = hostedView(kVisible, settings(headerStyle));
    d.source = [[ListGroupDecorationSource alloc] init];
    d.source.columnCount = d.host.source.columnCount;
    d.host.source = d.source;
    d.host.view.dataSource = d.source;
    [d.host.view applyDisplayLayout:layout];
    scrollTo(d.host, top);
    return d;
}

NSRect visibleSlice(const DecoratedHost &d) {
    return NSMakeRect(0, clipOriginY(d.host), kVisible.width, kVisible.height);
}

std::string rangesText(NSArray<NSValue *> *ranges) {
    std::string text;
    for (NSValue *value in ranges) {
        const NSRange r = value.rangeValue;
        if (!text.empty()) text += " ";
        text += "(" + std::to_string((unsigned long)r.location) + "," + std::to_string((unsigned long)r.length) + ")";
    }
    return text.empty() ? "none" : text;
}

bool onlyRange(NSArray<NSValue *> *ranges, NSRange want) {
    return ranges.count == 1 && NSEqualRanges(ranges.firstObject.rangeValue, want);
}

// Header style 3's group decorations (p9s-design G2). Style 3 has no header rows, so the row range a draw prepares names no
// group, and before G2 a provider's group badge never showed. The view at y 2200 shows rows 100 to 113: with 32 rows of
// overscan each way, rows 68 to 145, groups 8 to 18. A draw asks once for exactly those groups, detected ones only, beside
// the row range it always asked for, and the badges under the covers of groups 12 and 13 draw in their colour. A strip asks
// for what its own rows meet, as the row range does; a draw inside the group column (a cover's arrival) asks too, as its
// badges draw there; the end of the list stops at the last group. Styles 0, 1 and 2 ask for none (their header rows are in
// the row range), and neither do decorations off, no group column, no groups or no detected group in reach. Decorations off
// draws a plain view's bytes.
void testHeaderStyle3AsksForItsGroups() {
    const NSAppearanceName appearance = NSAppearanceNameAqua;
    const RGBA green = {0, 255, 0, 255};
    const auto greenCount = [&](const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
        int count = 0;
        for (CGFloat y = y0; y < y1; y++) {
            for (CGFloat x = x0; x < x1; x++) {
                if (sameRGB(bitmap.at(x, y), green, 40)) count++;
            }
        }
        return count;
    };
    // Group g's text under its cover: 4 points under the cover's bottom (the group's top + 6 + 64), to 8 above its end.
    const auto badgeArea = [&](const Bitmap &bitmap, NSInteger group) {
        const CGFloat groupTop = kRow * 8 * (CGFloat)group;
        return greenCount(bitmap, 4, groupTop + 74, kGroupColumn - 4, groupTop + 8 * kRow - 8);
    };
    const simplaylist::DisplayLayout layout = groupedLayout(400, 8);

    {
        g_context = "header style 3, decorations off";
        DecoratedHost d = decoratedHost(3, layout, 2200);
        const Bitmap off = drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK_EQ(d.source.groupRanges.count, (NSUInteger)0, "no group range asked");
        CHECK_EQ(d.source.rowRanges.count, (NSUInteger)0, "nor a row range");
        CHECK_EQ(d.source.badgesAsked.count, (NSUInteger)0, "and no badge looked up");
        CHECK_EQ(badgeArea(off, 12) + badgeArea(off, 13), 0, "no badge drawn");
        HostedView plain = hostedView(kVisible, settings(3));
        [plain.view applyDisplayLayout:layout];
        scrollTo(plain, 2200);
        CHECK(drawSlice(plain.view, visibleSlice(d), appearance).bytes == off.bytes, "a plain view's bytes");
    }
    {
        g_context = "header style 3, decorations on";
        DecoratedHost d = decoratedHost(3, layout, 2200);
        d.host.view.decorationsEnabled = YES;
        const Bitmap on = drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK(onlyRange(d.source.groupRanges, NSMakeRange(8, 11)),
              ("once, groups 8 to 18: the rows in view and 32 each way; got " + rangesText(d.source.groupRanges)).c_str());
        CHECK(onlyRange(d.source.rowRanges, NSMakeRange(68, 78)), "the row range as before: rows 68 to 145");
        CHECK(badgeArea(on, 12) > 10, "group 12's badge under its cover, in its colour");
        CHECK(badgeArea(on, 13) > 10, "and group 13's");
        CHECK(greenCount(on, kGroupColumn, 2200, kVisible.width, 2500) == 0, "nothing green right of the group column");
        CHECK(d.source.badgesAsked.count > 0, "the draw looked the badges up");
        bool asked = true;
        for (NSNumber *group in d.source.badgesAsked) asked = asked && [d.source.prepared containsIndex:group.unsignedIntegerValue];
        CHECK(asked, "only for groups it had asked to be prepared");

        g_context = "header style 3, a strip";
        [d.source forget];
        drawSlice(d.host.view, NSMakeRect(0, 2478, kVisible.width, kRow), appearance);
        CHECK(onlyRange(d.source.groupRanges, NSMakeRange(10, 9)),
              ("rows 112 and 113 and 32 each way, rows 80 to 145: groups 10 to 18; got " +
               rangesText(d.source.groupRanges)).c_str());

        g_context = "header style 3, inside the group column";
        [d.source forget];
        const Bitmap column = drawSlice(d.host.view, NSMakeRect(0, 2200, kGroupColumn, kVisible.height), appearance);
        CHECK(onlyRange(d.source.groupRanges, NSMakeRange(8, 11)), "a cover's redraw asks for the same groups");
        CHECK(badgeArea(column, 13) > 10, "and draws the badge it shows");

        g_context = "header style 3, the end of the list";
        scrollTo(d.host, 400 * kRow - kVisible.height);
        [d.source forget];
        drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK(onlyRange(d.source.groupRanges, NSMakeRange(44, 6)),
              ("rows 386 to 399, from row 354: groups 44 to 49; got " + rangesText(d.source.groupRanges)).c_str());
    }
    {
        g_context = "header style 3, estimated groups around";
        simplaylist::DisplayLayout window = layout;
        window.detectedGroups = {10, 15};
        DecoratedHost d = decoratedHost(3, window, 2200);
        d.host.view.decorationsEnabled = YES;
        const Bitmap bitmap = drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK(onlyRange(d.source.groupRanges, NSMakeRange(10, 5)),
              ("the detected part alone, groups 10 to 14; got " + rangesText(d.source.groupRanges)).c_str());
        CHECK(badgeArea(bitmap, 12) > 10, "a detected group's badge draws");
        bool detected = true;
        for (NSNumber *group in d.source.badgesAsked) detected = detected && [d.host.view isGroupDetected:group.integerValue];
        CHECK(detected, "no estimated group's badge looked up");

        g_context = "header style 3, no detected group in reach";
        window.detectedGroups = {30, 35};
        DecoratedHost far = decoratedHost(3, window, 2200);
        far.host.view.decorationsEnabled = YES;
        drawSlice(far.host.view, visibleSlice(far), appearance);
        CHECK_EQ(far.source.groupRanges.count, (NSUInteger)0, "nothing asked");
        CHECK(far.source.rowRanges.count == 1, "the row range still is");
    }
    {
        g_context = "header style 3, no group column";
        DecoratedHost d = decoratedHost(3, layout, 2200);
        d.host.view.groupColumnWidth = 0;
        d.host.view.decorationsEnabled = YES;
        drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK_EQ(d.source.groupRanges.count, (NSUInteger)0, "nothing shows a badge: nothing asked");
        CHECK(d.source.rowRanges.count == 1, "the row range still is");
    }
    {
        g_context = "header style 3, no groups";
        DecoratedHost d = decoratedHost(3, fixtures::flatLayout(400), 2200);
        d.host.view.decorationsEnabled = YES;
        drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK_EQ(d.source.groupRanges.count, (NSUInteger)0, "nothing asked");
        CHECK(d.source.rowRanges.count == 1, "the row range still is");
    }
    for (long headerStyle : {0L, 1L, 2L}) {
        g_context = "header style " + std::to_string(headerStyle) + ", decorations on";
        DecoratedHost d = decoratedHost(headerStyle, layout, 2200);
        d.host.view.decorationsEnabled = YES;
        drawSlice(d.host.view, visibleSlice(d), appearance);
        CHECK_EQ(d.source.groupRanges.count, (NSUInteger)0, "no group range asked: the header rows are in the row range");
        CHECK(d.source.rowRanges.count == 1, "the row range is asked for, once");
    }
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testGroupColumnSelectionAndPlaying();
        testSelectionByWindow();
        testFillsOverATint();
        testEcho();
        testHeaderStyles();
        testEmptyPlaylistNoFill();
        testDropIndicator();
        testDropOperation();
        testRowsAskedForFitTheRect();
        testListAsksNoRowsText();
        testClearEmptiesRowsTextCache();
        testSameSliceTwiceSameBytes();
        testHostSelectionWriteSendsNothing();
        testFirstDrawSignal();
        testHeaderStyle3AsksForItsGroups();
    }
    TEST_MAIN_END();
}
