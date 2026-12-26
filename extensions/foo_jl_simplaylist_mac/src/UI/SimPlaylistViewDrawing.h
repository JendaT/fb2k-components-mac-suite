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
#import "../Core/ArtWashImage.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/ListPaintRules.h"
#include "simplaylist/NoteLook.h"
#include "../Core/CoreNames.h"

#include <CoreText/CoreText.h>
#include <array>
#include <cstdint>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist::drawing {

inline NSColor *markColor(MarkColour colour) {
    switch (colour) {
        case MarkColour::Playing: return NSColor.systemYellowColor;
        case MarkColour::Find: return NSColor.findHighlightColor;
        case MarkColour::Drop: return fb2k_ui::dropIndicatorColor();
    }
    return NSColor.systemYellowColor;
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

inline NSBezierPath *pathOf(const Outline &outline) {
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:jl::cg(outline.line)
                                                         xRadius:outline.radius
                                                         yRadius:outline.radius];
    path.lineWidth = outline.width;
    return path;
}

inline void ringFindMatch(NSRect cover, bool current) {
    const Outline ring = findRing(jl::rect(cover), current);
    NSBezierPath *path = [NSBezierPath bezierPathWithRect:jl::cg(ring.line)];
    path.lineWidth = ring.width;
    [(current ? markColor(MarkColour::Find) : findMatchColor(true)) setStroke];
    [path stroke];
}

// Decoration RGBA (0xRRGGBBAA from jl_decorator_api) to NSColor; 0 = nil.
inline NSColor *_Nullable colorFromRGBA(uint32_t rgba) {
    if (rgba == 0) return nil;
    return [NSColor colorWithSRGBRed:((rgba >> 24) & 0xFF) / 255.0
                               green:((rgba >> 16) & 0xFF) / 255.0
                                blue:((rgba >> 8) & 0xFF) / 255.0
                               alpha:(rgba & 0xFF) / 255.0];
}

inline NSFont *albumFont(NSInteger displaySize) {
    return jl::font(jl::simplaylist::albumFont(displaySize));
}

// A windowless view is also used for offscreen rendering.
inline bool inactive(NSWindow *_Nullable window) {
    return window && !window.isKeyWindow;
}

inline NSColor *selectionText(NSWindow *_Nullable window) {
    return selectionLook(!inactive(window)).plainText ? NSColor.unemphasizedSelectedTextColor : fb2k_ui::selectedTextColor();
}

inline NSColor *selectionFill(NSWindow *_Nullable window) {
    const SelectionLook look = selectionLook(!inactive(window));
    NSColor *fill = jl::colour({look.fill}, nil);
    return look.black > 0 ? fb2k_ui::blendColors(fill, NSColor.blackColor, look.black) : fill;
}

// The system's colours take the drawing's appearance as they are painted, even if a panel moves between windows. The window
// says which text a selected row has.
inline NSColor *inkColor(const Ink &ink, NSWindow *_Nullable window) {
    NSColor *color = colorFromRGBA(ink.rgba);
    if (!color) color = ink.role == jl::Role::HighlightText ? selectionText(window) : jl::colour({ink.role}, nil);
    return ink.alpha ? [color colorWithAlphaComponent:*ink.alpha] : color;
}

inline NSColor *supportingText() {
    return inkColor(kSupportingInk, nil);
}

inline jl::Align alignOf(NSTextAlignment alignment) {
    return alignment == NSTextAlignmentCenter  ? jl::Align::Centre
           : alignment == NSTextAlignmentRight ? jl::Align::Right
                                               : jl::Align::Left;
}

inline NSTextAlignment alignmentOf(jl::Align align) {
    return align == jl::Align::Centre ? NSTextAlignmentCenter : align == jl::Align::Right ? NSTextAlignmentRight : NSTextAlignmentLeft;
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

// Where parts of a one-line text are drawn in its cell (S48), a rect a range: partBoxes of what
// CoreText measures.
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

// Clipping the rounded rectangle gives square joins within a selection.
inline void drawSelection(const SelectionShape &shape, NSColor *fill) {
    [fill setFill];
    if (shape.radius == 0) {
        NSRectFill(jl::cg(shape.box));
        return;
    }
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(jl::cg(shape.box));
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:jl::cg(shape.rounded) xRadius:shape.radius yRadius:shape.radius];
    [path fill];
    if (shape.shine) {
        [path addClip];
        [[NSColor colorWithWhite:1 alpha:kShineAlpha] setFill];
        NSRectFillUsingOperation(jl::cg(*shape.shine), NSCompositingOperationSourceOver);
    }
    [NSGraphicsContext restoreGraphicsState];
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

template <size_t N>
NSBezierPath *polygon(const std::array<jl::Point, N> &points) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:jl::cg(points[0])];
    for (size_t i = 1; i < N; i++) [path lineToPoint:jl::cg(points[i])];
    [path closePath];
    return path;
}

inline void drawStickyNote(const PaintNote &note) {
    const StickyPaper &paper = *note.sticky;
    [NSGraphicsContext saveGraphicsState];
    if (paper.clip) [[NSBezierPath bezierPathWithRect:jl::cg(*paper.clip)] addClip];
    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = jl::colour({paper.shadow.colour}, nil);
    shadow.shadowOffset = NSMakeSize(paper.shadow.dx, paper.shadow.dy);
    shadow.shadowBlurRadius = paper.shadow.blur;
    [shadow set];
    [jl::colour({kStickyPaper}, nil) setFill];
    [polygon(paper.sheet) fill];
    [NSGraphicsContext restoreGraphicsState];
    if (!paper.writing.empty()) {
        [jl::colour({kStickyPale}, nil) setFill];
        for (const jl::Rect &line : paper.writing) NSRectFillUsingOperation(jl::cg(line), NSCompositingOperationSourceOver);
        return;
    }
    if (paper.fold) {
        [jl::colour({kStickyFold}, nil) setFill];
        [polygon(*paper.fold) fill];
    }
    NSBezierPath *sign = [NSBezierPath bezierPath];
    for (const auto &line : paper.sign) {
        [sign moveToPoint:jl::cg(line[0])];
        [sign lineToPoint:jl::cg(line[1])];
    }
    sign.lineWidth = kStickySignWidth;
    [jl::colour({kStickyPale}, nil) setStroke];
    [sign stroke];

    NSMutableParagraphStyle *wrapped = [[NSMutableParagraphStyle alloc] init];
    wrapped.lineBreakMode = NSLineBreakByWordWrapping;
    NSAttributedString *words = [[NSAttributedString alloc] initWithString:jl::ns(note.mark + note.words) attributes:@{
        NSFontAttributeName: jl::font(note.font),
        NSForegroundColorAttributeName: jl::colour({kStickyInk}, nil),
        NSParagraphStyleAttributeName: wrapped,
    }];
    [words drawWithRect:jl::cg(paper.lines) options:NSStringDrawingUsesLineFragmentOrigin |
                                                    NSStringDrawingTruncatesLastVisibleLine context:nil];
}

inline void drawNote(const PaintNote &note, CGFloat scale, NSWindow *_Nullable window) {
    if (note.sticky) {
        drawStickyNote(note);
        return;
    }
    for (const NoteFill &fill : note.fills) {
        NSColor *color = fill.mark ? [markColor(fill.mark->colour) colorWithAlphaComponent:fill.mark->alpha] : inkColor(fill.ink, window);
        [color setFill];
        if (fill.radius > 0) {
            [[NSBezierPath bezierPathWithRoundedRect:jl::cg(fill.box) xRadius:fill.radius yRadius:fill.radius] fill];
        } else {
            NSRectFillUsingOperation(jl::cg(fill.box), NSCompositingOperationSourceOver);
        }
    }
    NSFont *font = jl::font(note.font);
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc]
        initWithString:jl::ns(note.mark)
            attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: inkColor(note.markInk, window)}];
    [line appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:jl::ns(note.words)
                                         attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: inkColor(note.ink, window)}]];
    drawHeading(line, jl::cg(note.row), note.left, note.rule, scale);
}

// Text with what is in () and [] in the dimmed colour.
inline NSMutableAttributedString *dimmedBrackets(NSString *text, NSFont *font, NSColor *textColor, NSColor *dimmedColor,
                                                 NSParagraphStyle *style) {
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: textColor,
        NSParagraphStyleAttributeName: style
    }];

    // Copy the UTF-16 units out once: this runs per cell in the draw path, and a message per unit adds up. Cell values are
    // short, so the common case stays on the stack: the heap buffer is only for outliers.
    const NSUInteger length = text.length;
    constexpr NSUInteger kStackChars = 256;
    char16_t stackChars[kStackChars];
    std::vector<char16_t> heapChars;
    char16_t *chars = stackChars;
    if (length > kStackChars) {
        heapChars.resize(length);
        chars = heapChars.data();
    }
    [text getCharacters:reinterpret_cast<unichar *>(chars) range:NSMakeRange(0, length)];
    eachDimmedRun(std::u16string_view(chars, length), [&](size_t begin, size_t end) {
        [result addAttribute:NSForegroundColorAttributeName value:dimmedColor range:NSMakeRange(begin, end - begin)];
    });
    return result;
}

inline void drawEmptyList(NSRect visible) {
    NSString *text = jl::ns(kEmptyListText);
    NSDictionary *attrs = @{
        NSFontAttributeName: jl::font(emptyListFont()),
        NSForegroundColorAttributeName: fb2k_ui::secondaryTextColor()
    };
    // Center within the visible rect, not the dirty rect (partial redraws
    // would otherwise shift the message)
    const jl::Point at = centredText(jl::size([text sizeWithAttributes:attrs]), jl::rect(visible));
    [text drawAtPoint:jl::cg(at) withAttributes:attrs];
}

// Which scheme's wash a cover gets.
inline bool drawsDark() {
    NSAppearanceName name = [NSAppearance.currentDrawingAppearance
        bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return [name isEqualToString:NSAppearanceNameDarkAqua];
}

// The glow's round mask, made once.
inline CGImageRef albumGlowMask() {
    static CGImageRef mask = [] {
        constexpr int side = kGlowMaskSide;
        std::vector<uint8_t> grey = glowMask();
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        CGContextRef context = gray ? CGBitmapContextCreate(grey.data(), side, side, 8, side, gray,
                                                            (CGBitmapInfo)kCGImageAlphaNone)
                                    : nullptr;
        CGImageRef image = context ? CGBitmapContextCreateImage(context) : nullptr;
        if (context) CGContextRelease(context);
        if (gray) CGColorSpaceRelease(gray);
        return image;
    }();
    return mask;
}

// The cover's colours over a band, inside it and the dirty rect. coverRect: beside the band, empty for none.
inline void fillWash(NSImage *_Nullable cover, NSRect band, NSRect coverRect, NSRect dirtyRect, bool dark) {
    art::ArtWash wash;
    if (!art::washOf(cover, &wash)) return;
    const art::WashColor &colour = wash.forAppearance(dark);
    const NSRect clip = NSIntersectionRect(band, dirtyRect);
    if (NSIsEmptyRect(clip) || !(colour.topAlpha > 0)) return;
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    if (!context) return;
    static CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextSaveGState(context);
    CGContextSetBlendMode(context, kCGBlendModeNormal);
    CGContextClipToRect(context, clip);
    if (!NSIsEmptyRect(coverRect)) {
        // Even across the band at the floor alpha.
        const CGFloat components[4] = {colour.r, colour.g, colour.b, colour.floorAlpha};
        CGColorRef even = CGColorCreate(srgb, components);
        if (even) {
            CGContextSetFillColorWithColor(context, even);
            CGContextFillRect(context, clip);
            CGColorRelease(even);
        }
        // Then the cover's colours around it: its 4 x 4 cells scaled smoothly to the square, through the round mask.
        const CGRect glow = jl::cg(glowSquare(jl::rect(coverRect)));
        if (colour.glowAlpha > 0 && CGRectIntersectsRect(glow, clip)) {
            CGImageRef cells = art::glowImageOf(cover, dark);
            CGImageRef mask = albumGlowMask();
            if (cells && mask) {
                // The view is flipped: turned over within the square, the cells' top row, the cover's top, is drawn at
                // the top. The mask is round, so it reads the same either way.
                CGContextTranslateCTM(context, 0, CGRectGetMinY(glow) + CGRectGetMaxY(glow));
                CGContextScaleCTM(context, 1, -1);
                CGContextClipToMask(context, glow, mask);
                CGContextSetAlpha(context, colour.glowAlpha);
                CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
                CGContextDrawImage(context, glow, cells);
            }
        }
    } else {
        // No cover beside the band (Grid's open block): from topAlpha at its top to floorAlpha.
        const CGFloat components[8] = {colour.r, colour.g, colour.b, colour.topAlpha,
                                       colour.r, colour.g, colour.b, colour.floorAlpha};
        const CGFloat locations[2] = {0, 1};
        CGGradientRef gradient = CGGradientCreateWithColorComponents(srgb, components, locations, 2);
        if (gradient) {
            const CGFloat fade = washFade(NSHeight(band));
            // y grows downward in the view, so the top is the gradient's start; past its end the floor alpha holds.
            CGContextDrawLinearGradient(context, gradient, CGPointMake(NSMinX(band), NSMinY(band)),
                                        CGPointMake(NSMinX(band), NSMinY(band) + fade),
                                        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(gradient);
        }
    }
    CGContextRestoreGState(context);
}

// Immutable, one for the process: the caption wraps at words, and the draw cuts its last line short.
inline NSParagraphStyle *captionParagraphStyle() {
    static NSParagraphStyle *style;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableParagraphStyle *mutableStyle = [[NSMutableParagraphStyle alloc] init];
        mutableStyle.lineBreakMode = NSLineBreakByWordWrapping;
        mutableStyle.alignment = NSTextAlignmentLeft;
        style = [mutableStyle copy];
    });
    return style;
}

inline void drawPlayBadge(const GridBadge &badge) {
    [fb2k_ui::accentColor() setFill];
    [[NSBezierPath bezierPathWithOvalInRect:jl::cg(badge.disc)] fill];
    [[NSColor whiteColor] setFill];
    [polygon(badge.triangle) fill];
}

// The echo's (W17, D225), in outline, over a dark wash so it reads on any cover.
inline void drawEchoBadge(const GridBadge &badge) {
    const CGFloat ring = kEchoRingWidth;
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(jl::cg(badge.disc), ring / 2, ring / 2)];
    [[NSColor colorWithWhite:0 alpha:kEchoDiscAlpha] setFill];
    [circle fill];
    [fb2k_ui::accentColor() setStroke];
    circle.lineWidth = ring;
    [circle stroke];
    NSBezierPath *triangle = polygon(badge.triangle);
    triangle.lineWidth = kEchoTriangleWidth;
    triangle.lineJoinStyle = NSLineJoinStyleRound;
    [[NSColor whiteColor] setStroke];
    [triangle stroke];
}

}  // namespace simplaylist::drawing

NS_ASSUME_NONNULL_END
