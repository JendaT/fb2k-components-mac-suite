//
//  SimPlaylistViewDrawing.h
//  foo_simplaylist_mac
//
//  Drawing shared by List, Rows and Grid. Kept local so the other components keep
//  their own typography and materials. No SDK dependencies.

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"

#include <cstdint>
#include <algorithm>
#include <cmath>

namespace simplaylist::drawing {

// The echo's fill (p7-design D225, W17): the playing row's, fb2k_ui::nowPlayingBackgroundColor(), at half its alpha. Local
// to SimPlaylist, as D225 has it: a colour in UIStyles.h would make every component a build target.
inline NSColor *echoBackgroundColor() {
    NSColor *playing = fb2k_ui::nowPlayingBackgroundColor();
    return [playing colorWithAlphaComponent:playing.alphaComponent / 2];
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

// Black or white, whichever has more WCAG contrast against a custom selection color: white text on a light one
// (yellow, say) would be unreadable.
inline NSColor *contrastingText(NSColor *background) {
    NSColor *c = [background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!c) return NSColor.whiteColor;
    const auto linear = [](CGFloat v) {
        v = std::clamp(v, (CGFloat)0, (CGFloat)1);
        return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4);
    };
    const CGFloat luminance = 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) +
                              0.0722 * linear(c.blueComponent);
    // Black and white give equal contrast at luminance ~0.179.
    return luminance > 0.179 ? NSColor.blackColor : NSColor.whiteColor;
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

// One-line album headings and optional trailing rule, clipped before the panel edge.
inline void drawHeading(NSAttributedString *text, NSRect rect, CGFloat left, bool rule, CGFloat scale) {
    const CGFloat right = NSMaxX(rect) - 8;
    if (right <= left) return;
    const NSSize size = text.size;
    const NSRect line = NSMakeRect(left, NSMidY(rect) - size.height / 2, right - left, size.height);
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
