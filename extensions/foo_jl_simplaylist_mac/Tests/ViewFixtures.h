//
//  ViewFixtures.h
//  foo_simplaylist_mac
//
//  What the suites that draw into a bitmap share: AppKit with no window, a drag's information and display layouts made by
//  hand, and a draw of one slice with its pixels counted. HostedView.h has the panel's list itself. Header-only; each suite
//  is one .mm, so the classes here are defined once per binary.
//

#pragma once

#import <Cocoa/Cocoa.h>

#import "../src/Core/ColumnDefinition.h"
#include "simplaylist/GroupLayout.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "../src/Core/CoreNames.h"

#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <vector>

// AppKit's shared application, once at the top of main.
inline void startAppKitWithNoWindow() {
    [NSApplication sharedApplication];
}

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
inline NSArray<ColumnDefinition *> *viewColumns() {
    return @[[ColumnDefinition columnWithName:@"Title" pattern:@"%title%" width:150 alignment:ColumnAlignmentLeft],
             [ColumnDefinition columnWithName:@"Time" pattern:@"%length%" width:60 alignment:ColumnAlignmentRight]];
}

// Groups of groupSize tracks from index 0, headed "Album <g>", no padding and no subgroups, every one detected: what
// deriveDisplayLayout gives for a full detection with nothing to pad.
inline simplaylist::DisplayLayout groupedLayout(NSInteger items, NSInteger groupSize) {
    simplaylist::DisplayLayout layout;
    layout.itemCount = (size_t)items;
    std::vector<int64_t> starts;
    std::vector<std::string> headers;
    std::vector<int64_t> zeros;
    for (NSInteger start = 0; start < items; start += groupSize) {
        headers.push_back("Album " + std::to_string(starts.size()));
        starts.push_back(start);
        zeros.push_back(0);
    }
    layout.groupStarts = starts;
    layout.groupHeaders = headers;
    layout.groupPaddingRows = zeros;
    layout.subgroupCountPerGroup = zeros;
    layout.detectedGroups = {0, starts.size()};
    return layout;
}

// No groups: every row a track.
inline simplaylist::DisplayLayout flatLayout(NSInteger items) {
    simplaylist::DisplayLayout layout;
    layout.itemCount = (size_t)items;
    return layout;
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
