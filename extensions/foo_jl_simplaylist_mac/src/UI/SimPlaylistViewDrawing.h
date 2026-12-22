//
//  SimPlaylistViewDrawing.h
//  foo_simplaylist_mac
//
//  Drawing shared by List, Rows and Grid. Kept local so the other components keep
//  their own typography and materials. No SDK dependencies.

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"

#include <CoreText/CoreText.h>
#include <cstdint>
#include <algorithm>
#include <cmath>
#include <vector>

namespace simplaylist::drawing {

// The echo's fill (p7-design D225, W17): the playing row's, fb2k_ui::nowPlayingBackgroundColor(), at half its alpha. Local
// to SimPlaylist, as D225 has it: a colour in UIStyles.h would make every component a build target.
inline NSColor *echoBackgroundColor() {
    NSColor *playing = fb2k_ui::nowPlayingBackgroundColor();
    return [playing colorWithAlphaComponent:playing.alphaComponent / 2];
}

// Find's marks (H4, unified-search design S37), in the system's find highlight colour. A match's row: a light fill under
// the selection's and the playing row's, the current's stronger. The current's row also gets an outline over everything,
// so it shows on a selected row too. Grid: a ring inside a tile's cover edge, the current's wider.
inline NSColor *findMatchColor(bool current) {
    return [NSColor.findHighlightColor colorWithAlphaComponent:current ? 0.55 : 0.28];
}

inline void fillFindMatch(NSRect rect, bool current) {
    [findMatchColor(current) setFill];
    NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
}

inline void outlineFindCurrent(NSRect rect) {
    const CGFloat width = 2;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, 1 + width / 2, width / 2)
                                                         xRadius:4
                                                         yRadius:4];
    path.lineWidth = width;
    [NSColor.findHighlightColor setStroke];
    [path stroke];
}

inline void ringFindMatch(NSRect cover, bool current) {
    const CGFloat width = current ? 4 : 2;
    NSBezierPath *path = [NSBezierPath bezierPathWithRect:NSInsetRect(cover, width / 2, width / 2)];
    path.lineWidth = width;
    [(current ? NSColor.findHighlightColor : findMatchColor(true)) setStroke];
    [path stroke];
}

// The echo's mark before the first column's text in List and the title in Rows, as the playing row's is "\u25B6 ".
inline NSString *echoMark() {
    return @"\u25B7 ";
}

// Decoration RGBA (0xRRGGBBAA from jl_decorator_api) to NSColor; 0 = nil.
inline NSColor *colorFromRGBA(uint32_t rgba) {
    if (rgba == 0) return nil;
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

// Use the drawing appearance at paint time, even if a panel moves between windows.
inline NSFont *titleFont(fb2k_ui::SizeVariant size) {
    return [NSFont systemFontOfSize:fb2k_ui::rowFontSize(size) weight:NSFontWeightMedium];
}

inline NSFont *albumFont(NSInteger displaySize) {
    return [NSFont systemFontOfSize:fb2k_ui::rowFontSize(static_cast<fb2k_ui::SizeVariant>(displaySize))
                              weight:NSFontWeightSemibold];
}

inline NSColor *supportingText() {
    return [NSColor.labelColor colorWithAlphaComponent:0.76];
}

inline NSColor *metadataText() {
    return [NSColor.labelColor colorWithAlphaComponent:0.65];
}

// A windowless view is also used for offscreen rendering.
inline bool inactive(NSWindow *window) {
    return window && !window.isKeyWindow;
}

inline NSColor *selectionText(NSWindow *window) {
    return inactive(window) ? NSColor.unemphasizedSelectedTextColor : fb2k_ui::selectedTextColor();
}

inline NSColor *selectionFill(NSWindow *window) {
    if (inactive(window)) return NSColor.unemphasizedSelectedContentBackgroundColor;
    // Keep the user's accent and the system foreground pair. A little graphite
    // subdues saturated accents without letting album colors bleed through.
    return fb2k_ui::blendColors(fb2k_ui::selectedBackgroundColor(), NSColor.blackColor, 0.13);
}

// Where a one-line text of that size is drawn in its cell, which cuts it: a link is this, not the cell's empty part (K6).
inline NSRect textRectInCell(NSSize size, NSRect cell, NSTextAlignment alignment) {
    const CGFloat width = std::min(std::ceil(size.width), std::max(NSWidth(cell), (CGFloat)0));
    CGFloat x = NSMinX(cell);
    if (alignment == NSTextAlignmentCenter) x += (NSWidth(cell) - width) / 2;
    if (alignment == NSTextAlignmentRight) x += NSWidth(cell) - width;
    return NSMakeRect(x, NSMinY(cell), width, NSHeight(cell));
}

// These attributes, underlined: a link under the mouse.
inline NSDictionary *underlined(NSDictionary *attrs) {
    NSMutableDictionary *with = [attrs mutableCopy];
    with[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    return with;
}

inline NSAttributedString *underlined(NSAttributedString *text) {
    NSMutableAttributedString *with = [text mutableCopy];
    [with addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:NSMakeRange(0, with.length)];
    return with;
}

// The same for a part of it (S48), what of it the text has.
inline NSAttributedString *underlined(NSAttributedString *text, NSRange part) {
    const NSRange range = NSIntersectionRange(part, NSMakeRange(0, text.length));
    if (range.length == 0) return text;
    NSMutableAttributedString *with = [text mutableCopy];
    [with addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:range];
    return with;
}

// Where parts of a one-line text are drawn in its cell (S48), a rect a range, as textRectInCell has the whole. In a text the
// cell cuts, a part that begins where its ellipsis is, or past it, isn't seen: an empty rect; the part it cuts ends at the
// cell's edge.
inline std::vector<NSRect> partRects(NSString *text, NSFont *font, const std::vector<NSRange> &ranges, NSRect cell,
                                     NSTextAlignment alignment) {
    std::vector<NSRect> out(ranges.size(), NSZeroRect);
    if (text.length == 0 || !font || NSWidth(cell) <= 0) return out;
    NSDictionary *attrs = @{NSFontAttributeName: font};
    NSAttributedString *whole = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)whole);
    if (!line) return out;
    const NSSize size = whole.size;
    CGFloat left = NSMinX(textRectInCell(size, cell, alignment));
    CGFloat seen = CGFLOAT_MAX;
    if (size.width > NSWidth(cell)) {
        NSAttributedString *ellipsis = [[NSAttributedString alloc] initWithString:@"\u2026" attributes:attrs];
        CTLineRef token = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)ellipsis);
        CTLineRef cut = token ? CTLineCreateTruncatedLine(line, NSWidth(cell), kCTLineTruncationEnd, token) : nullptr;
        if (cut) {
            // The cut line can be a little narrower than the cell, which places it by its alignment.
            const CGFloat width = CTLineGetTypographicBounds(cut, nullptr, nullptr, nullptr);
            left = NSMinX(textRectInCell(NSMakeSize(width, size.height), cell, alignment));
            seen = left + width - CTLineGetTypographicBounds(token, nullptr, nullptr, nullptr);
            CFRelease(cut);
        } else {
            seen = left;  // no room for the ellipsis itself
        }
        if (token) CFRelease(token);
    }
    for (size_t i = 0; i < ranges.size(); i++) {
        if (ranges[i].length == 0 || NSMaxRange(ranges[i]) > text.length) continue;
        const CGFloat a = left + CTLineGetOffsetForStringIndex(line, (CFIndex)ranges[i].location, nullptr);
        const CGFloat b = left + CTLineGetOffsetForStringIndex(line, (CFIndex)NSMaxRange(ranges[i]), nullptr);
        const CGFloat from = std::min(a, b);
        if (from >= seen) continue;
        const CGFloat to = std::max(a, b) > seen ? NSMaxX(cell) : std::min(std::max(a, b), NSMaxX(cell));
        out[i] = NSMakeRect(from, NSMinY(cell), to - from, NSHeight(cell));
    }
    CFRelease(line);
    return out;
}

// A clipped rounded rectangle gives square joins within a selection. Compute the
// joins from display neighbours, never the dirty slice (a scroll may split a run).
inline void drawSelection(NSRect rect, NSColor *fill, bool first, bool last, bool glass) {
    if (NSWidth(rect) <= 2) return;
    rect = NSInsetRect(rect, 1, 0);
    [fill setFill];
    if (!first && !last) {
        NSRectFill(rect);
        return;
    }
    const CGFloat radius = 4;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(rect);
    NSRect rounded = rect;
    if (!first) rounded.origin.y -= radius;
    if (!first || !last) rounded.size.height += radius;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rounded xRadius:radius yRadius:radius];
    [path fill];
    if (first && glass) {
        [path addClip];
        [[NSColor colorWithWhite:1 alpha:0.22] setFill];
        NSRectFillUsingOperation(NSMakeRect(NSMinX(rect), NSMinY(rect), NSWidth(rect), 1), NSCompositingOperationSourceOver);
    }
    [NSGraphicsContext restoreGraphicsState];
}

// Keep every pixel inside the existing cover invalidation rect. Small thumbnails
// only get the fine edge. The gradient is immutable and shared across covers.
inline CGFloat coverRadius(CGFloat side) {
    return std::clamp(side * 0.045, 2.5, 7.0);
}

inline void drawCover(NSImage *image, NSRect rect, CGFloat scale, bool sheen) {
    if (NSIsEmptyRect(rect)) return;
    const CGFloat r = coverRadius(NSWidth(rect));
    NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:r yRadius:r];
    [NSGraphicsContext saveGraphicsState];
    [edge addClip];
    [image drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
             fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    if (sheen) {
        static NSGradient *reflection;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            reflection = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithWhite:1 alpha:0.19]
                                                     endingColor:[NSColor colorWithWhite:1 alpha:0]];
        });
        [reflection drawFromPoint:rect.origin toPoint:NSMakePoint(NSMinX(rect) + NSWidth(rect) * 0.36,
                                                                  NSMinY(rect) + NSHeight(rect) * 0.26) options:0];
    }
    [[NSColor colorWithWhite:sheen ? 1 : 0.5 alpha:sheen ? 0.27 : 0.22] setStroke];
    edge.lineWidth = 2 / MAX(scale, 1.0);  // the clip keeps the inner device pixel
    [edge stroke];
    [NSGraphicsContext restoreGraphicsState];
}

// Where drawHeading puts a heading of that size in its row: the text alone, cut before the panel edge.
inline NSRect headingTextRect(NSSize size, NSRect rect, CGFloat left) {
    const CGFloat right = NSMaxX(rect) - 8;
    if (right <= left) return NSZeroRect;
    return NSMakeRect(left, NSMidY(rect) - size.height / 2, std::min(size.width, right - left), size.height);
}

// One-line album headings and optional trailing rule, clipped before the panel edge.
inline void drawHeading(NSAttributedString *text, NSRect rect, CGFloat left, bool rule, CGFloat scale) {
    const CGFloat right = NSMaxX(rect) - 8;
    if (right <= left) return;
    const NSSize size = text.size;
    NSRect line = headingTextRect(size, rect, left);
    line.size.width = right - left;
    [text drawWithRect:line options:NSStringDrawingUsesLineFragmentOrigin |
                                    NSStringDrawingTruncatesLastVisibleLine context:nil];
    const CGFloat start = left + size.width + 12;
    if (rule && start < right) {
        [fb2k_ui::separatorColor() setFill];
        NSRectFillUsingOperation(NSMakeRect(start, floor(NSMidY(rect)), right - start, 1 / MAX(scale, 1.0)),
                                 NSCompositingOperationSourceOver);
    }
}

}  // namespace simplaylist::drawing
