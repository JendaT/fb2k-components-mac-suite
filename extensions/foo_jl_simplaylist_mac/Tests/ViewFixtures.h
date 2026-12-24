//
//  ViewFixtures.h
//  foo_simplaylist_mac
//
//  What the window-less view suites share: a fake data source and a fake delegate, one on each of the view's two
//  protocols, a view subclass that counts what a view with no window can't show, a drag's information made by hand,
//  an NSScrollView host, display layouts and settings made by hand, and a draw of one slice into a bitmap. No window
//  anywhere: the B9s spike (D135) showed a layer-backed view draws, scrolls and takes drags without one, under ASan and
//  UBSan. Header-only; each suite is one .mm, so the classes here are defined once per binary.
//

#pragma once

// Both protocols are @required but for the delegate's playlistViewDidFirstDraw: (p9s-design S5), which the fake has too: a
// fake missing a required method fails the build, as the controller and the row provider do.
#pragma clang diagnostic error "-Wprotocol"

#import <Cocoa/Cocoa.h>

#import "../src/UI/SimPlaylistView.h"
#import "../src/Core/ColumnDefinition.h"
#import "../src/Core/GroupLayout.h"
#include "simplaylist/BrowserLinks.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <vector>

// AppKit's shared application, once at the top of main. A layer-backed view makes it anyway (D135): this says so.
inline void startAppKitWithNoWindow() {
    [NSApplication sharedApplication];
}

#pragma mark - The fake data source and delegate

// The view's data source (SimPlaylistViewDataSource): T<i> in every column for playlist index i, Rows text T<i>, A<i>
// and D<i>, artImage (nil unless a test sets it) for every group's cover, no decorations, and a log of what it's asked.
@interface FakeViewDataSource : NSObject <SimPlaylistViewDataSource>
@property (nonatomic) NSUInteger columnCount;
@property (nonatomic, strong) NSImage *artImage;                          // Every group's cover; nil: none
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *valuesAsked;  // Playlist indices, in the order asked
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *rowsAsked;    // Rows text: playlist indices, in order
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *artAsked;     // Each group's first playlist index, in order
@end

@implementation FakeViewDataSource

- (instancetype)init {
    self = [super init];
    if (self) {
        _valuesAsked = [NSMutableArray array];
        _rowsAsked = [NSMutableArray array];
        _artAsked = [NSMutableArray array];
    }
    return self;
}

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForIndex:(NSInteger)playlistIndex {
    [_valuesAsked addObject:@(playlistIndex)];
    NSString *value = [NSString stringWithFormat:@"T%ld", (long)playlistIndex];
    NSMutableArray<NSString *> *values = [NSMutableArray arrayWithCapacity:_columnCount];
    for (NSUInteger i = 0; i < _columnCount; i++) [values addObject:value];
    return values;
}

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    [_rowsAsked addObject:@(playlistIndex)];
    const long i = (long)playlistIndex;
    return @[[NSString stringWithFormat:@"T%ld", i], [NSString stringWithFormat:@"A%ld", i],
             [NSString stringWithFormat:@"D%ld", i]];
}

- (NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtIndex:(NSInteger)playlistIndex {
    [_artAsked addObject:@(playlistIndex)];
    return _artImage;
}

- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
}

- (RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForIndex:(NSInteger)playlistIndex {
    return nil;
}

- (GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroup:(NSInteger)groupIndex {
    return nil;
}

- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange {
}

- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForGroupRange:(NSRange)groupRange {
}

@end

// The view's delegate (SimPlaylistViewDelegate): the selection changes, the four key requests and the times it became
// first responder counted, search saying it took the key, and each new visible width counted with the document's size
// when it came; each activation's index kept, and Option+Return's asks counted with their modifiers and focus,
// answered with handlesReturn (NO unless a test sets it, as the controller answers with Browsing off, W16); the first
// draw's signal, the one optional method, counted (p9s-design S5); a Delete key's asks and the removals counted, the
// key taken with handlesDelete, and a Move taken as a copy with takesMovesAsCopies, its asks counted (S43, K1: NO
// unless a test sets it, as the controller answers outside the Browser); the last right-click's track kept; the links
// (K6) live with linksLive, NO unless a test sets it, each question counted, with no key and no header's kind; no tag
// can be edited (S47); the rest does nothing, and gives no pressed track and no drag.
@interface FakeViewDelegate : NSObject <SimPlaylistViewDelegate>
@property (nonatomic) NSInteger selectionChanges;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *activations;
@property (nonatomic) NSInteger returnRequests;
@property (nonatomic) NSEventModifierFlags lastReturnModifiers;
@property (nonatomic) NSInteger lastReturnFocus;
@property (nonatomic) BOOL handlesReturn;
@property (nonatomic) NSInteger deleteRequests;
@property (nonatomic) BOOL handlesDelete;
@property (nonatomic) NSInteger removals;
@property (nonatomic) NSInteger moveAsCopyRequests;
@property (nonatomic) BOOL takesMovesAsCopies;
@property (nonatomic) NSInteger lastClickedIndex;  // the last context menu's
@property (nonatomic) BOOL linksLive;
@property (nonatomic) NSInteger linksLiveRequests;
@property (nonatomic) NSInteger linkKeyRequests;
@property (nonatomic) NSInteger linkValueRequests;
@property (nonatomic) NSInteger headerKindRequests;
@property (nonatomic, readonly) NSMutableArray<NSString *> *navigations;  // "album 5", "artist 5", "year 5", "genre House 5", "bpm 5"
@property (nonatomic) NSInteger playPauseRequests;
@property (nonatomic) NSInteger undoRequests;
@property (nonatomic) NSInteger redoRequests;
@property (nonatomic) NSInteger findRequests;
@property (nonatomic) NSInteger findStepRequests;  // Cmd+G and Cmd+Shift+G, answered with handlesFindStep
@property (nonatomic) BOOL handlesFindStep;
@property (nonatomic) NSInteger visibleWidthChanges;
@property (nonatomic) CGFloat lastVisibleWidth;
@property (nonatomic) NSSize documentSizeAtVisibleWidthChange;  // The view's frame size as the last one came
@property (nonatomic) NSInteger firstResponderChanges;
@property (nonatomic) NSInteger firstDraws;
@end

@implementation FakeViewDelegate

- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selectedIndices {
    _selectionChanges++;
}

- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)playlistIndex {
    if (!_activations) _activations = [NSMutableArray array];
    [_activations addObject:@(playlistIndex)];
}

- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    return nil;
}

- (void)playlistView:(SimPlaylistView *)view
    contextMenuForIndices:(NSIndexSet *)indices
             clickedIndex:(NSInteger)clickedIndex
                  atPoint:(NSPoint)point {
    _lastClickedIndex = clickedIndex;
}

- (BOOL)playlistViewLinksLive:(SimPlaylistView *)view {
    _linksLiveRequests++;
    return _linksLive;
}

- (NSString *)playlistView:(SimPlaylistView *)view
             linkKeyOfKind:(BrowserLinks::LinkKind)kind
           atPlaylistIndex:(NSInteger)playlistIndex {
    _linkKeyRequests++;
    return nil;
}

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
                     linkValuesOfKind:(BrowserLinks::LinkKind)kind
                      atPlaylistIndex:(NSInteger)playlistIndex {
    _linkValueRequests++;
    return nil;
}

- (BrowserLinks::LinkKind)playlistView:(SimPlaylistView *)view linkKindForGroupRange:(NSRange)range {
    _headerKindRequests++;
    return BrowserLinks::LinkKind::None;
}

- (void)playlistView:(SimPlaylistView *)view
        navigateLink:(BrowserLinks::LinkKind)kind
               value:(NSString *)value
     atPlaylistIndex:(NSInteger)playlistIndex {
    if (!_navigations) _navigations = [NSMutableArray array];
    const auto tag = BrowserLinks::tagKind(kind);
    NSString *word = tag ? @(TagValues::kindName(*tag)) : kind == BrowserLinks::LinkKind::Album ? @"album" : @"artist";
    if (value.length > 0) word = [NSString stringWithFormat:@"%@ %@", word, value];
    [_navigations addObject:[NSString stringWithFormat:@"%@ %ld", word, (long)playlistIndex]];
}

- (void)playlistView:(SimPlaylistView *)view
    prepareTagEditOfColumnId:(NSString *)columnId
                     pattern:(NSString *)pattern
             atPlaylistIndex:(NSInteger)playlistIndex
                  completion:(void (^)(SimPlaylistTagEdit *))completion {
    completion(nil);
}

- (BOOL)playlistView:(SimPlaylistView *)view tagEdit:(SimPlaylistTagEdit *)edit isAtPlaylistIndex:(NSInteger)playlistIndex {
    return NO;
}

- (BOOL)playlistView:(SimPlaylistView *)view saveTagEdit:(SimPlaylistTagEdit *)edit text:(NSString *)text {
    return YES;
}

- (void)playlistView:(SimPlaylistView *)view removeIndices:(NSIndexSet *)indices {
    _removals++;
}

- (BOOL)playlistView:(SimPlaylistView *)view handlesDeleteKey:(NSEvent *)event {
    _deleteRequests++;
    return _handlesDelete;
}

- (BOOL)playlistViewTakesMovesAsCopies:(SimPlaylistView *)view {
    _moveAsCopyRequests++;
    return _takesMovesAsCopies;
}

- (void)playlistView:(SimPlaylistView *)view queueIndices:(NSIndexSet *)indices {
}

- (void)playlistView:(SimPlaylistView *)view didReceiveDrop:(SimPlaylistDropPayload *)drop atInsertionIndex:(NSInteger)insertionIndex {
}

- (SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices {
    return nil;
}

- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth {
}

- (void)playlistViewRequestsPlayPause:(SimPlaylistView *)view {
    _playPauseRequests++;
}

- (BOOL)playlistView:(SimPlaylistView *)view
    handleReturnWithModifiers:(NSEventModifierFlags)modifiers
                   focusIndex:(NSInteger)focusIndex {
    _returnRequests++;
    _lastReturnModifiers = modifiers;
    _lastReturnFocus = focusIndex;
    return _handlesReturn;
}

- (void)playlistViewRequestsUndo:(SimPlaylistView *)view {
    _undoRequests++;
}

- (void)playlistViewRequestsRedo:(SimPlaylistView *)view {
    _redoRequests++;
}

- (void)playlistViewRequestsFind:(SimPlaylistView *)view {
    _findRequests++;
}

- (BOOL)playlistView:(SimPlaylistView *)view requestsFindNextBackward:(BOOL)backward {
    _findStepRequests++;
    return _handlesFindStep;
}

- (void)playlistView:(SimPlaylistView *)view visibleWidthDidChange:(CGFloat)width {
    _visibleWidthChanges++;
    _lastVisibleWidth = width;
    _documentSizeAtVisibleWidthChange = view.frame.size;
}

- (void)playlistViewDidBecomeFirstResponder:(SimPlaylistView *)view {
    _firstResponderChanges++;
}

- (void)playlistViewDidFirstDraw:(SimPlaylistView *)view {
    _firstDraws++;
}

@end

#pragma mark - The counting view

// With no window, needsDisplay never reads YES (D135), so a redraw is counted where it's asked for. Every frame size the
// view is given is kept, in order, so a test can see what happened on the way and not only where it ended.
@interface CountingPlaylistView : SimPlaylistView
@property (nonatomic) NSInteger redrawRequests;
@property (nonatomic) NSRect lastRedrawRect;
@property (nonatomic, readonly) NSMutableArray<NSValue *> *frameSizes;
- (void)resetCounts;
@end

@implementation CountingPlaylistView

- (void)setNeedsDisplayInRect:(NSRect)rect {
    _redrawRequests++;
    _lastRedrawRect = rect;
    [super setNeedsDisplayInRect:rect];
}

- (void)setFrameSize:(NSSize)size {
    if (!_frameSizes) _frameSizes = [NSMutableArray array];
    [_frameSizes addObject:[NSValue valueWithSize:size]];
    [super setFrameSize:size];
}

- (void)resetCounts {
    _redrawRequests = 0;
    _lastRedrawRect = NSZeroRect;
    [_frameSizes removeAllObjects];
}

@end

#pragma mark - A drag's information

// A drag's information as AppKit hands it to a destination, made by hand. The location is in the root view's
// coordinates, which with no window is the scroll view's, unflipped (D135).
@interface FakeDraggingInfo : NSObject <NSDraggingInfo>
@property (nonatomic) NSPoint location;
@property (nonatomic, strong) NSPasteboard *pasteboard;
@property (nonatomic, strong) id source;  // the drag's source, nil for one from another process
@end

@implementation FakeDraggingInfo
@synthesize draggingFormation = _draggingFormation;
@synthesize animatesToDestination = _animatesToDestination;
@synthesize numberOfValidItemsForDrop = _numberOfValidItemsForDrop;

- (NSWindow *)draggingDestinationWindow { return nil; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationCopy | NSDragOperationMove; }
- (NSPoint)draggingLocation { return _location; }
- (NSPoint)draggedImageLocation { return _location; }
- (NSImage *)draggedImage { return nil; }
- (NSPasteboard *)draggingPasteboard { return _pasteboard; }
- (id)draggingSource { return _source; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (void)slideDraggedImageTo:(NSPoint)screenPoint {}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-implementations"
- (NSArray<NSString *> *)namesOfPromisedFilesDroppedAtDestination:(NSURL *)dropDestination { return nil; }
#pragma clang diagnostic pop
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)enumOpts
                                  forView:(NSView *)view
                                  classes:(NSArray<Class> *)classArray
                            searchOptions:(NSDictionary<NSPasteboardReadingOptionKey, id> *)searchOptions
                               usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {}
- (NSSpringLoadingHighlight)springLoadingHighlight { return NSSpringLoadingHighlightNone; }
- (void)resetSpringLoading {}
@end

#pragma mark - Settings, columns, layouts

namespace fixtures {

// The defaults, with this header style and glass, and the header height the settings loader works out for them.
inline simplaylist::SimPlaylistSettings settings(long headerStyle = 0, bool glass = false) {
    simplaylist::SimPlaylistSettings s;
    // Preserve the fixtures' original whole-row geometry. Inset tests use
    // derived layouts with a real final padding row for every album.
    s.inlineSpacing = headerStyle < 2 ? 0 : 1;
    s.headerStyle = headerStyle;
    s.headerHeight = simplaylist::groupHeaderHeight(s.rowHeight, headerStyle, s.groupHeaderSpacing);
    s.glass = glass;
    return s;
}

// 150 and 60 points: with the default 80-point group column, 290 in all.
inline NSArray<ColumnDefinition *> *columns() {
    return @[[ColumnDefinition columnWithName:@"Title" pattern:@"%title%" width:150 alignment:ColumnAlignmentLeft],
             [ColumnDefinition columnWithName:@"Time" pattern:@"%length%" width:60 alignment:ColumnAlignmentRight]];
}

// Groups of groupSize tracks from index 0, headed "Album <g>", no padding and no subgroups, every one detected: what
// deriveDisplayLayout gives for a full detection with nothing to pad.
inline simplaylist::DisplayLayout groupedLayout(NSInteger items, NSInteger groupSize) {
    simplaylist::DisplayLayout layout;
    layout.itemCount = (size_t)items;
    NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *headers = [NSMutableArray array];
    NSMutableArray<NSNumber *> *zeros = [NSMutableArray array];
    for (NSInteger start = 0; start < items; start += groupSize) {
        [headers addObject:[NSString stringWithFormat:@"Album %lu", (unsigned long)starts.count]];
        [starts addObject:@(start)];
        [zeros addObject:@0];
    }
    layout.groupStarts = [starts copy];
    layout.groupHeaders = [headers copy];
    layout.groupPaddingRows = [zeros copy];
    layout.subgroupCountPerGroup = [zeros copy];
    layout.detectedGroups = NSMakeRange(0, starts.count);
    return layout;
}

// No groups: every row a track.
inline simplaylist::DisplayLayout flatLayout(NSInteger items) {
    simplaylist::DisplayLayout layout;
    layout.itemCount = (size_t)items;
    return layout;
}

#pragma mark - The host

struct HostedView {
    NSScrollView *scrollView = nil;
    CountingPlaylistView *view = nil;
    FakeViewDataSource *source = nil;
    FakeViewDelegate *delegate = nil;
};

// As the controller builds it, minus the window and the scrollers: delegate, columns, settings and data source set,
// then the document view of a borderless NSScrollView of that size. With no scrollers the clip is the whole scroll
// view whatever the system's scroller setting (a legacy scroller took 17 points off it, D135). viewClass, Nil for
// CountingPlaylistView, is a test's own subclass of it.
inline HostedView hostedView(NSSize visible, const simplaylist::SimPlaylistSettings &viewSettings = settings(),
                             Class viewClass = Nil) {
    HostedView host;
    host.source = [[FakeViewDataSource alloc] init];
    host.delegate = [[FakeViewDelegate alloc] init];
    host.view = [[(viewClass ?: [CountingPlaylistView class]) alloc]
        initWithFrame:NSMakeRect(0, 0, visible.width, visible.height)];
    host.view.delegate = host.delegate;
    host.view.columns = columns();
    host.source.columnCount = host.view.columns.count;
    [host.view applySettings:viewSettings];
    host.view.dataSource = host.source;
    host.scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, visible.width, visible.height)];
    host.scrollView.borderType = NSNoBorder;
    host.scrollView.hasVerticalScroller = NO;
    host.scrollView.hasHorizontalScroller = NO;
    host.scrollView.documentView = host.view;
    return host;
}

// Where the clip shows the document from, as a scroll there leaves it.
inline void scrollTo(const HostedView &host, CGFloat y) {
    NSClipView *clip = host.scrollView.contentView;
    [clip scrollToPoint:NSMakePoint(0, y)];
    [host.scrollView reflectScrolledClipView:clip];
}

inline CGFloat clipOriginY(const HostedView &host) {
    return host.scrollView.contentView.bounds.origin.y;
}

#pragma mark - Drawing a slice

struct RGBA {
    int r = 0, g = 0, b = 0, a = 0;
};

// Premultiplied 8-bit RGBA in sRGB, row 0 at the slice's top.
struct Bitmap {
    NSRect slice = NSZeroRect;
    int width = 0;
    int height = 0;
    std::vector<uint8_t> bytes;

    // At a point in the view's own coordinates, inside the slice.
    RGBA at(CGFloat viewX, CGFloat viewY) const {
        const int x = (int)std::floor(viewX - NSMinX(slice));
        const int y = (int)std::floor(viewY - NSMinY(slice));
        RGBA p;
        if (x < 0 || y < 0 || x >= width || y >= height) return p;
        const uint8_t *px = &bytes[((size_t)y * (size_t)width + (size_t)x) * 4];
        p.r = px[0];
        p.g = px[1];
        p.b = px[2];
        p.a = px[3];
        return p;
    }
};

// The view's rect drawn into a transparent bitmap at scale 1, inside performAsCurrentDrawingAppearance for that
// appearance: what -drawRect: gives a layer, with no window or layer. Flipped, as the view is.
inline Bitmap drawSlice(NSView *view, NSRect slice, NSAppearanceName appearanceName) {
    Bitmap bitmap;
    bitmap.slice = slice;
    bitmap.width = (int)NSWidth(slice);
    bitmap.height = (int)NSHeight(slice);
    bitmap.bytes.assign((size_t)bitmap.width * (size_t)bitmap.height * 4, 0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(bitmap.bytes.data(), (size_t)bitmap.width, (size_t)bitmap.height, 8,
                                                 (size_t)bitmap.width * 4, space,
                                                 (uint32_t)kCGImageAlphaPremultipliedLast |
                                                     (uint32_t)kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    // y grows downward from the bitmap's top row, and the slice's origin lands on (0, 0).
    CGContextTranslateCTM(context, 0, bitmap.height);
    CGContextScaleCTM(context, 1, -1);
    CGContextTranslateCTM(context, -NSMinX(slice), -NSMinY(slice));

    NSGraphicsContext *graphics = [NSGraphicsContext graphicsContextWithCGContext:context flipped:YES];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = graphics;
    [[NSAppearance appearanceNamed:appearanceName] performAsCurrentDrawingAppearance:^{
        [view drawRect:slice];
    }];
    [graphics flushGraphics];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(context);
    return bitmap;
}

// A colour as a draw under that appearance resolves it, in sRGB bytes, alpha included.
inline RGBA resolved(NSColor *color, NSAppearanceName appearanceName) {
    __block RGBA p;
    [[NSAppearance appearanceNamed:appearanceName] performAsCurrentDrawingAppearance:^{
        NSColor *srgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        p.r = (int)std::lround(srgb.redComponent * 255);
        p.g = (int)std::lround(srgb.greenComponent * 255);
        p.b = (int)std::lround(srgb.blueComponent * 255);
        p.a = (int)std::lround(srgb.alphaComponent * 255);
    }];
    return p;
}

// Active selection retains the system accent at 87% brightness in sRGB.
inline RGBA refinedSelection(NSAppearanceName appearance) {
    const RGBA c = resolved([NSColor selectedContentBackgroundColor], appearance);
    return {(int)std::lround(c.r * .87), (int)std::lround(c.g * .87), (int)std::lround(c.b * .87), 255};
}

inline bool sameRGB(RGBA a, RGBA b, int tolerance) {
    return std::abs(a.r - b.r) <= tolerance && std::abs(a.g - b.g) <= tolerance && std::abs(a.b - b.b) <= tolerance;
}

// Pixels in [x0, x1) x [y0, y1), view coordinates, whose colour is more than tolerance from background in any channel.
inline int inkCount(const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, RGBA background,
                    int tolerance) {
    int count = 0;
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            if (!sameRGB(bitmap.at(x, y), background, tolerance)) count++;
        }
    }
    return count;
}

// Pixels in the same box with any alpha at all, for a glass draw over nothing.
inline int opaqueCount(const Bitmap &bitmap, CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1) {
    int count = 0;
    for (CGFloat y = y0; y < y1; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            if (bitmap.at(x, y).a != 0) count++;
        }
    }
    return count;
}

}  // namespace fixtures
