//
//  SimPlaylistViewDrawing.h
//  foo_simplaylist_mac
//
//  Drawing shared by List, Rows and Grid: core/simplaylist/ListPaintRules.h has the colours, sizes and places, here they
//  become AppKit's. Kept local so the other components keep their own typography and materials. No SDK dependencies.

#pragma once

#import <Cocoa/Cocoa.h>
#import "../../../../shared/UIStyles.h"
#include "Bridge.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/ListPaintRules.h"
#include "../Core/CoreNames.h"

#include <CoreText/CoreText.h>
#include <cstdint>
#include <vector>

namespace simplaylist::drawing {

inline NSColor *markColor(MarkColour colour) {
    switch (colour) {
        case MarkColour::Playing: return NSColor.systemYellowColor;
        case MarkColour::Find: return NSColor.findHighlightColor;
        case MarkColour::Drop: return fb2k_ui::dropIndicatorColor();
    }
    return nil;
}

// The playing row's and its echo's (p7-design D225, W17), find's and the drop mark's.
inline void fillMark(NSRect rect, const MarkFill &fill) {
    NSColor *color = markColor(fill.colour);
    [(fill.alpha < 1 ? [color colorWithAlphaComponent:fill.alpha] : color) setFill];
    NSRectFillUsingOperation(rect, fill.replaces ? NSCompositingOperationCopy : NSCompositingOperationSourceOver);
}

// Find's marks (H4, unified-search design S37), in the system's find highlight colour. A match's row: a light fill under
// the selection's and the playing row's, the current's stronger. The current's row also gets an outline over everything,
// so it shows on a selected row too. Grid: a ring inside a tile's cover edge, the current's wider.
inline NSColor *findMatchColor(bool current) {
    return [markColor(MarkColour::Find) colorWithAlphaComponent:findAlpha(current)];
}

inline void fillFindMatch(NSRect rect, bool current) {
    fillMark(rect, findFill(current));
}

inline NSBezierPath *pathOf(const Outline &outline) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:jl::cg(outline.line)
                                                         xRadius:outline.radius
                                                         yRadius:outline.radius];
    path.lineWidth = outline.width;
    return path;
}

inline void outlineFindCurrent(NSRect rect) {
    [markColor(MarkColour::Find) setStroke];
    [pathOf(findOutline(jl::rect(rect))) stroke];
}

inline void ringFindMatch(NSRect cover, bool current) {
    const Outline ring = findRing(jl::rect(cover), current);
    NSBezierPath *path = [NSBezierPath bezierPathWithRect:jl::cg(ring.line)];
    path.lineWidth = ring.width;
    [(current ? markColor(MarkColour::Find) : findMatchColor(true)) setStroke];
    [path stroke];
}

// Before the first column's text in List and the title in Rows.
inline NSString *playingMark() {
    return jl::ns(kPlayingMark);
}

inline NSString *echoMark() {
    return jl::ns(kEchoMark);
}

// Decoration RGBA (0xRRGGBBAA from jl_decorator_api) to NSColor; 0 = nil.
inline NSColor *colorFromRGBA(uint32_t rgba) {
    if (rgba == 0) return nil;
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

inline NSFont *titleFont(fb2k_ui::SizeVariant size) {
    return jl::font(faceFont(CellFace::Title, static_cast<int64_t>(size)));
}

inline NSFont *albumFont(NSInteger displaySize) {
    return jl::font(jl::simplaylist::albumFont(displaySize));
}

// A windowless view is also used for offscreen rendering.
inline bool inactive(NSWindow *window) {
    return window && !window.isKeyWindow;
}

inline NSColor *selectionText(NSWindow *window) {
    return selectionLook(!inactive(window)).plainText ? NSColor.unemphasizedSelectedTextColor : fb2k_ui::selectedTextColor();
}

inline NSColor *selectionFill(NSWindow *window) {
    const SelectionLook look = selectionLook(!inactive(window));
    NSColor *fill = jl::colour({look.fill}, nil);
    return look.black > 0 ? fb2k_ui::blendColors(fill, NSColor.blackColor, look.black) : fill;
}

// The system's colours take the drawing's appearance as they are painted, even if a panel moves between windows. The window
// says which text a selected row has.
inline NSColor *inkColor(const Ink &ink, NSWindow *window) {
    NSColor *color = colorFromRGBA(ink.rgba);
    if (!color) color = ink.role == jl::Role::HighlightText ? selectionText(window) : jl::colour({ink.role}, nil);
    return ink.alpha ? [color colorWithAlphaComponent:*ink.alpha] : color;
}

inline NSColor *supportingText() {
    return inkColor(kSupportingInk, nil);
}

inline NSColor *metadataText() {
    return inkColor(kMetadataInk, nil);
}

inline jl::Align alignOf(NSTextAlignment alignment) {
    return alignment == NSTextAlignmentCenter  ? jl::Align::Centre
           : alignment == NSTextAlignmentRight ? jl::Align::Right
                                               : jl::Align::Left;
}

// Where a one-line text of that size is drawn in its cell, which cuts it: a link is this, not the cell's empty part (K6).
inline NSRect textRectInCell(NSSize size, NSRect cell, NSTextAlignment alignment) {
    return jl::cg(textBox(size.width, jl::rect(cell), alignOf(alignment)));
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

// Where parts of a one-line text are drawn in its cell (S48), a rect a range, as textRectInCell has the whole: partBoxes of
// what CoreText measures.
inline std::vector<NSRect> partRects(NSString *text, NSFont *font, const std::vector<NSRange> &ranges, NSRect cell,
                                     NSTextAlignment alignment) {
    std::vector<NSRect> out(ranges.size(), NSZeroRect);
    if (text.length == 0 || !font || NSWidth(cell) <= 0) return out;
    NSDictionary *attrs = @{NSFontAttributeName: font};
    NSAttributedString *whole = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)whole);
    if (!line) return out;
    LineWidths widths;
    widths.whole = whole.size.width;
    if (widths.whole > NSWidth(cell)) {
        NSAttributedString *ellipsis = [[NSAttributedString alloc] initWithString:@"\u2026" attributes:attrs];
        CTLineRef token = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)ellipsis);
        CTLineRef cut = token ? CTLineCreateTruncatedLine(line, NSWidth(cell), kCTLineTruncationEnd, token) : nullptr;
        if (cut) {
            widths.cut = CutLine{CTLineGetTypographicBounds(cut, nullptr, nullptr, nullptr),
                                 CTLineGetTypographicBounds(token, nullptr, nullptr, nullptr)};
            CFRelease(cut);
        }
        if (token) CFRelease(token);
    }
    std::vector<std::optional<LinePart>> parts(ranges.size());
    for (size_t i = 0; i < ranges.size(); i++) {
        if (ranges[i].length == 0 || NSMaxRange(ranges[i]) > text.length) continue;
        parts[i] = LinePart{CTLineGetOffsetForStringIndex(line, (CFIndex)ranges[i].location, nullptr),
                            CTLineGetOffsetForStringIndex(line, (CFIndex)NSMaxRange(ranges[i]), nullptr)};
    }
    CFRelease(line);
    const std::vector<jl::Rect> boxes = partBoxes(parts, widths, jl::rect(cell), alignOf(alignment));
    for (size_t i = 0; i < boxes.size(); i++) out[i] = jl::cg(boxes[i]);
    return out;
}

// Clipping the rounded rectangle gives square joins within a selection. Compute the joins from display neighbours, never the
// dirty slice (a scroll may split a run).
inline void drawSelection(NSRect rect, NSColor *fill, bool first, bool last, bool glass) {
    const std::optional<SelectionShape> shape = selectionShape(jl::rect(rect), first, last, glass);
    if (!shape) return;
    [fill setFill];
    if (shape->radius == 0) {
        NSRectFill(jl::cg(shape->box));
        return;
    }
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(jl::cg(shape->box));
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:jl::cg(shape->rounded) xRadius:shape->radius yRadius:shape->radius];
    [path fill];
    if (shape->shine) {
        [path addClip];
        [[NSColor colorWithWhite:1 alpha:kShineAlpha] setFill];
        NSRectFillUsingOperation(jl::cg(*shape->shine), NSCompositingOperationSourceOver);
    }
    [NSGraphicsContext restoreGraphicsState];
}

inline CGFloat coverRadius(CGFloat side) {
    return jl::simplaylist::coverRadius(side);
}

// Every pixel stays inside the cover's own rect, which is all its arrival redraws. The gradient is immutable and shared.
inline void drawCover(NSImage *image, NSRect rect, CGFloat scale, bool sheen) {
    if (NSIsEmptyRect(rect)) return;
    const CoverFinish finish = coverFinish(jl::rect(rect), scale, sheen);
    NSBezierPath *edge = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:finish.radius yRadius:finish.radius];
    [NSGraphicsContext saveGraphicsState];
    [edge addClip];
    [image drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
             fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    if (finish.sheenEnd) {
        static NSGradient *reflection;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            reflection = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithWhite:1 alpha:kSheenAlpha]
                                                     endingColor:[NSColor colorWithWhite:1 alpha:0]];
        });
        [reflection drawFromPoint:rect.origin toPoint:jl::cg(*finish.sheenEnd) options:0];
    }
    [[NSColor colorWithWhite:finish.edgeWhite alpha:finish.edgeAlpha] setStroke];
    edge.lineWidth = finish.edgeWidth;
    [edge stroke];
    [NSGraphicsContext restoreGraphicsState];
}

inline void fillLine(const jl::Rect &line) {
    [fb2k_ui::separatorColor() setFill];
    NSRectFillUsingOperation(jl::cg(line), NSCompositingOperationSourceOver);
}

// One-line album headings and optional trailing rule, clipped before the panel edge.
inline void drawHeading(NSAttributedString *text, NSRect rect, CGFloat left, bool rule, CGFloat scale) {
    const std::optional<HeadingPlace> place = headingPlace(jl::size(text.size), jl::rect(rect), left, rule, scale);
    if (!place) return;
    [text drawWithRect:jl::cg(place->text) options:NSStringDrawingUsesLineFragmentOrigin |
                                                   NSStringDrawingTruncatesLastVisibleLine context:nil];
    if (place->rule) fillLine(*place->rule);
}

}  // namespace simplaylist::drawing
