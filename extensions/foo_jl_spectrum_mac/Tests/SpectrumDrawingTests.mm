//
//  SpectrumDrawingTests.mm
//  foo_jl_spectrum_mac
//
//  What the panel's view draws, in order, against the recorded text
//  (core/spectrum/tests/fixtures/drawing.txt): clips, fills, strokes, gradients
//  and texts of each scene. It is the real view; only the size of text is a
//  fixed rule here, so that no font of the system decides it, and what goes to
//  Core Graphics and AppKit is written down on its way.
//
// TEST_LIBS: -framework Cocoa

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include <cstdarg>
#include "spectrum/tests/Recorded.h"

namespace {

std::string g_text;

__attribute__((format(printf, 1, 2))) std::string printed(const char *format, ...) {
    char line[400];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof line, format, args);
    va_end(args);
    return line;
}
void note(const std::string &line) { g_text += line + "\n"; }

std::string number(double v) {
    std::string s = printed("%.3f", v);
    while (s.back() == '0') s.pop_back();
    if (s.back() == '.') s.pop_back();
    return s == "-0" ? "0" : s;
}
std::string point(double x, double y) { return " " + number(x) + " " + number(y); }
std::string rect(CGRect r) { return point(r.origin.x, r.origin.y) + point(r.size.width, r.size.height); }

std::string colour(NSColor *given) {
    NSColor *c = [given colorUsingColorSpace:NSColorSpace.displayP3ColorSpace];
    return " " + number(c.redComponent) + " " + number(c.greenComponent) + " " + number(c.blueComponent) + " " + number(c.alphaComponent);
}
std::string colour(CGColorRef c) { return colour([NSColor colorWithCGColor:c]); }

std::string shape(CGPathRef path) {
    __block std::string out = " path";
    CGPathApplyWithBlock(path, ^(const CGPathElement *e) {
        switch (e->type) {
            case kCGPathElementMoveToPoint: out += " M" + point(e->points[0].x, e->points[0].y); break;
            case kCGPathElementAddLineToPoint: out += " L" + point(e->points[0].x, e->points[0].y); break;
            case kCGPathElementAddCurveToPoint:
                out += " C" + point(e->points[0].x, e->points[0].y) + point(e->points[1].x, e->points[1].y) + point(e->points[2].x, e->points[2].y);
                break;
            case kCGPathElementCloseSubpath: out += " Z"; break;
            default: out += " ?"; break;
        }
    });
    return out;
}

// What CoreGraphics is told and keeps.
struct State { std::string fill, stroke; double width = 1; std::string dash; int clips = 0; };
std::vector<State> g_states(1);
State &state() { return g_states.back(); }
std::string strokeText(const std::string &colour, double width, const std::string &dash = "", bool roundJoin = false) {
    return "stroke" + colour + " width " + number(width) + dash + (roundJoin ? " round" : "");
}

void noteSave(CGContextRef c) { g_states.push_back(state()); state().clips = 0; CGContextSaveGState(c); }
void noteRestore(CGContextRef c) {
    for (int i = 0; i < state().clips; ++i) note("pop");
    g_states.pop_back();
    CGContextRestoreGState(c);
}
void noteFillColour(CGContextRef c, CGColorRef v) { state().fill = colour(v); CGContextSetFillColorWithColor(c, v); }
void noteStrokeColour(CGContextRef c, CGColorRef v) { state().stroke = colour(v); CGContextSetStrokeColorWithColor(c, v); }
void noteWidth(CGContextRef c, CGFloat w) { state().width = w; CGContextSetLineWidth(c, w); }
void noteDash(CGContextRef c, CGFloat phase, const CGFloat *dash, size_t n) {
    state().dash = " dash";
    for (size_t i = 0; i < n; ++i) state().dash += " " + number(dash[i]);
    CGContextSetLineDash(c, phase, dash, n);
}
void noteFillRect(CGContextRef c, CGRect r) { note("fill" + state().fill + " rect" + rect(r)); CGContextFillRect(c, r); }
bool isEmptyPath(CGContextRef c) { return CGContextIsPathEmpty(c); }
std::string pathOf(CGContextRef c) {
    CGPathRef path = CGContextCopyPath(c);
    std::string out = shape(path);
    CGPathRelease(path);
    return out;
}
void noteFillPath(CGContextRef c) { if (!isEmptyPath(c)) note("fill" + state().fill + pathOf(c)); CGContextFillPath(c); }
void noteStrokePath(CGContextRef c) {
    if (!isEmptyPath(c)) note(strokeText(state().stroke, state().width, state().dash) + pathOf(c));
    CGContextStrokePath(c);
}
void noteClip(CGContextRef c, CGRect r) { note("clip rect" + rect(r)); ++state().clips; CGContextClipToRect(c, r); }

std::string g_stops;
CGGradientRef noteGradientMade(CGColorSpaceRef space, const CGFloat *parts, const CGFloat *at, size_t n) CF_RETURNS_RETAINED {
    g_stops.clear();
    for (size_t i = 0; i < n; ++i)
        g_stops += " at " + number(at[i]) + " " + number(parts[i * 4]) + " " + number(parts[i * 4 + 1]) + " " + number(parts[i * 4 + 2]) + " " + number(parts[i * 4 + 3]);
    return CGGradientCreateWithColorComponents(space, parts, at, n);
}
void noteGradient(CGContextRef c, CGGradientRef g, CGPoint from, CGPoint to, CGGradientDrawingOptions options) {
    note("gradient" + point(from.x, from.y) + point(to.x, to.y) + g_stops);
    CGContextDrawLinearGradient(c, g, from, to, options);
}

CGFloat fontSize(NSDictionary *attributes) { return ((NSFont *)attributes[NSFontAttributeName]).pointSize; }
NSSize fixedSize(NSUInteger length, CGFloat size) { return NSMakeSize(length * size * 0.61, size * 1.19); }
std::string fontText(NSDictionary *attributes) {
    NSFont *font = attributes[NSFontAttributeName];
    const double weight = [[font.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait] doubleValue];
    return std::string(font.fixedPitch ? " mono " : " plain ") + number(font.pointSize)
        + (weight < 0.1 ? " 400" : weight < 0.27 ? " 500" : weight < 0.35 ? " 600" : " 700");
}
void noteText(NSString *s, NSPoint at, NSDictionary *attributes) {
    NSColor *c = attributes[NSForegroundColorAttributeName];
    const double alpha = [c colorUsingColorSpace:NSColorSpace.displayP3ColorSpace].alphaComponent;
    if (alpha == 0) return;                                        // hidden with the grid
    note("text" + point(at.x, at.y) + fontText(attributes) + ([c isEqual:NSColor.tertiaryLabelColor] ? " tertiary" : colour(c)) + " \"" + s.UTF8String + "\"");
}

} // namespace

#define CGContextSaveGState noteSave
#define CGContextRestoreGState noteRestore
#define CGContextSetFillColorWithColor noteFillColour
#define CGContextSetStrokeColorWithColor noteStrokeColour
#define CGContextSetLineWidth noteWidth
#define CGContextSetLineDash noteDash
#define CGContextFillRect noteFillRect
#define CGContextFillPath noteFillPath
#define CGContextStrokePath noteStrokePath
#define CGContextClipToRect noteClip
#define CGGradientCreateWithColorComponents noteGradientMade
#define CGContextDrawLinearGradient noteGradient
#include "../src/UI/SpectrumView.mm"
#undef CGContextSaveGState
#undef CGContextRestoreGState
#undef CGContextSetFillColorWithColor
#undef CGContextSetStrokeColorWithColor
#undef CGContextSetLineWidth
#undef CGContextSetLineDash
#undef CGContextFillRect
#undef CGContextFillPath
#undef CGContextStrokePath
#undef CGContextClipToRect
#undef CGGradientCreateWithColorComponents
#undef CGContextDrawLinearGradient
#include "SceneView.h"

@interface NSString (SpectrumDrawingTests)
@end
@implementation NSString (SpectrumDrawingTests)
- (NSSize)jlt_sizeWithAttributes:(NSDictionary *)attributes { return fixedSize(self.length, fontSize(attributes)); }
- (void)jlt_drawAtPoint:(NSPoint)p withAttributes:(NSDictionary *)attributes { noteText(self, p, attributes); }
@end

@interface NSAttributedString (SpectrumDrawingTests)
@end
@implementation NSAttributedString (SpectrumDrawingTests)
- (NSSize)jlt_size { return fixedSize(self.length, fontSize([self attributesAtIndex:0 effectiveRange:NULL])); }
- (void)jlt_drawAtPoint:(NSPoint)p {
    for (NSRange run = NSMakeRange(0, 0); NSMaxRange(run) < self.length;) {
        NSDictionary *attributes = [self attributesAtIndex:NSMaxRange(run) effectiveRange:&run];
        noteText([self.string substringWithRange:run], NSMakePoint(p.x + fixedSize(run.location, fontSize(attributes)).width, p.y), attributes);
    }
}
@end

static const char kShape = 0;
@interface NSBezierPath (SpectrumDrawingTests)
@end
@implementation NSBezierPath (SpectrumDrawingTests)
+ (NSBezierPath *)jlt_bezierPathWithRoundedRect:(NSRect)r xRadius:(CGFloat)x yRadius:(CGFloat)y {
    NSBezierPath *p = [self jlt_bezierPathWithRoundedRect:r xRadius:x yRadius:y];
    objc_setAssociatedObject(p, &kShape, @((" rounded" + rect(r) + " " + number(x)).c_str()), OBJC_ASSOCIATION_RETAIN);
    return p;
}
+ (NSBezierPath *)jlt_bezierPathWithOvalInRect:(NSRect)r {
    NSBezierPath *p = [self jlt_bezierPathWithOvalInRect:r];
    objc_setAssociatedObject(p, &kShape, @((" ellipse" + rect(r)).c_str()), OBJC_ASSOCIATION_RETAIN);
    return p;
}
- (std::string)jlt_shape {
    if (NSString *s = objc_getAssociatedObject(self, &kShape)) return s.UTF8String;
    std::string out = " path";
    NSPoint p[3];
    for (NSInteger i = 0; i < self.elementCount; ++i) switch ([self elementAtIndex:i associatedPoints:p]) {
        case NSBezierPathElementMoveTo: if (i + 1 < self.elementCount) out += " M" + point(p[0].x, p[0].y); break;   // one is added after closing
        case NSBezierPathElementLineTo: out += " L" + point(p[0].x, p[0].y); break;
        case NSBezierPathElementCubicCurveTo: out += " C" + point(p[0].x, p[0].y) + point(p[1].x, p[1].y) + point(p[2].x, p[2].y); break;
        case NSBezierPathElementClosePath: out += " Z"; break;
        default: out += " ?"; break;
    }
    return out;
}
- (void)jlt_fill { if (!self.empty) note("fill" + state().fill + [self jlt_shape]); }
- (void)jlt_stroke { if (!self.empty) note(strokeText(state().stroke, self.lineWidth, "", self.lineJoinStyle == NSLineJoinStyleRound) + [self jlt_shape]); }
- (void)jlt_addClip { note("clip" + [self jlt_shape]); ++state().clips; }
@end

@interface NSGradient (SpectrumDrawingTests)
@end
@implementation NSGradient (SpectrumDrawingTests)
- (void)jlt_noteIn:(NSRect)r angle:(CGFloat)angle {
    std::string stops;
    for (NSInteger i = 0; i < self.numberOfColorStops; ++i) {
        NSColor *c = nil;
        CGFloat at = 0;
        [self getColor:&c location:&at atIndex:i];
        stops += " at " + number(at) + colour(c);
    }
    note("gradient" + point(r.origin.x, r.origin.y) + (angle == 90 ? point(r.origin.x, NSMaxY(r)) : point(NSMaxX(r), r.origin.y)) + " extended" + stops);
}
- (void)jlt_drawInRect:(NSRect)r angle:(CGFloat)angle {
    note("clip rect" + rect(r));
    [self jlt_noteIn:r angle:angle];
    note("pop");
}
- (void)jlt_drawInBezierPath:(NSBezierPath *)p angle:(CGFloat)angle {
    if (p.empty) return;
    note("clip" + [p jlt_shape]);
    [self jlt_noteIn:p.bounds angle:angle];
    note("pop");
}
@end

namespace {
void exchange(Class type, SEL a, SEL b) { method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b)); }

void listen() {
    exchange(NSString.class, @selector(sizeWithAttributes:), @selector(jlt_sizeWithAttributes:));
    exchange(NSString.class, @selector(drawAtPoint:withAttributes:), @selector(jlt_drawAtPoint:withAttributes:));
    exchange(NSAttributedString.class, @selector(size), @selector(jlt_size));
    exchange(NSAttributedString.class, @selector(drawAtPoint:), @selector(jlt_drawAtPoint:));
    exchange(object_getClass(NSBezierPath.class), @selector(bezierPathWithRoundedRect:xRadius:yRadius:), @selector(jlt_bezierPathWithRoundedRect:xRadius:yRadius:));
    exchange(object_getClass(NSBezierPath.class), @selector(bezierPathWithOvalInRect:), @selector(jlt_bezierPathWithOvalInRect:));
    exchange(NSBezierPath.class, @selector(fill), @selector(jlt_fill));
    exchange(NSBezierPath.class, @selector(stroke), @selector(jlt_stroke));
    exchange(NSBezierPath.class, @selector(addClip), @selector(jlt_addClip));
    exchange(NSGradient.class, @selector(drawInRect:angle:), @selector(jlt_drawInRect:angle:));
    exchange(NSGradient.class, @selector(drawInBezierPath:angle:), @selector(jlt_drawInBezierPath:angle:));
    // Colours are of several classes, each with its own of these.
    for (NSColor *one in @[[NSColor colorWithDisplayP3Red:0.3 green:0.7 blue:0.1 alpha:0.9], NSColor.whiteColor]) {
        Class type = object_getClass(one);
        class_replaceMethod(type, @selector(setFill), imp_implementationWithBlock(^(NSColor *c) { state().fill = colour(c); }), "v@:");
        class_replaceMethod(type, @selector(setStroke), imp_implementationWithBlock(^(NSColor *c) { state().stroke = colour(c); }), "v@:");
    }
}
}

TEST(drawingAsRecorded) {
    listen();
    for (const scenes::Scene &scene : scenes::all()) @autoreleasepool {
        note("scene " + scene.name);
        CGContextRef context = newContext(scene);
        drawInto(context, viewOf(scene), scene.hostIsDark);
        CGContextRelease(context);
        CHECK_EQ(g_states.size(), 1u);
        g_states.assign(1, {});
    }
    record::compareWithFile([[@(__FILE__) stringByDeletingLastPathComponent] stringByAppendingString:@"/../../../core/spectrum/tests/fixtures/drawing.txt"].UTF8String, g_text);
}
