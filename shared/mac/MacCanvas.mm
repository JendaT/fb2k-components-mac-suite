#include "MacCanvas.h"
#include "Bridge.h"
#include <algorithm>
JL_BEGIN
namespace {
bool isEmpty(const Shape& s) { return s.kind == Shape::Kind::Path ? s.path.empty() : s.rect.empty(); }

void addPath(CGContextRef c, const Shape& s) {
    CGPathRef path = nullptr;
    switch (s.kind) {
        case Shape::Kind::Rect: CGContextAddRect(c, cg(s.rect)); return;
        case Shape::Kind::Ellipse: CGContextAddEllipseInRect(c, cg(s.rect)); return;
        case Shape::Kind::Rounded: {
            const double r = std::max(s.radius, 0.0);              // CoreGraphics ends the program if it is more than half a side
            path = CGPathCreateWithRoundedRect(cg(s.rect), std::min(r, s.rect.w / 2), std::min(r, s.rect.h / 2), nullptr);
            break;
        }
        case Shape::Kind::Path: path = newPath(s.path); break;
    }
    CGContextAddPath(c, path);
    CGPathRelease(path);
}
// Kept: the CGColor may go with its NSColor.
class Ink {
public:
    explicit Ink(const Paint& p) : colour_(CGColorRetain(colour(p, nil).CGColor)) {}
    ~Ink() { CGColorRelease(colour_); }
    Ink(const Ink&) = delete;
    Ink& operator=(const Ink&) = delete;
    CGColorRef get() const { return colour_; }
private:
    const CGColorRef colour_;
};

void setShadow(CGContextRef c, const Shadow& s) { CGContextSetShadowWithColor(c, CGSizeMake(s.dx, s.dy), s.blur, Ink({s.colour, 1}).get()); }

// Some calls of AppKit draw only into the current NSGraphicsContext.
class Current {
public:
    Current(CGContextRef c, bool flipped) {
        NSGraphicsContext* now = NSGraphicsContext.currentContext;
        if (now && now.CGContext == c && now.flipped == flipped) return;
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:flipped];
        changed_ = true;
    }
    ~Current() { if (changed_) [NSGraphicsContext restoreGraphicsState]; }
    Current(const Current&) = delete;
    Current& operator=(const Current&) = delete;
private:
    bool changed_ = false;
};
}

MacCanvas::MacCanvas(CGContextRef context, Y y) : context_(CGContextRetain(context)), y_(y) {}
MacCanvas::~MacCanvas() {
    while (pushed_ > 0) pop();
    CGContextRelease(context_);
}

void MacCanvas::fill(const Shape& s, const Paint& p, const Shadow* shadow) {
    if (isEmpty(s)) return;
    CGContextSaveGState(context_);
    if (shadow) setShadow(context_, *shadow);
    CGContextSetFillColorWithColor(context_, Ink(p).get());
    if (s.kind == Shape::Kind::Rect) {
        CGContextFillRect(context_, cg(s.rect));
    } else {
        CGContextBeginPath(context_);
        addPath(context_, s);
        CGContextFillPath(context_);
    }
    CGContextRestoreGState(context_);
}
void MacCanvas::stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow* shadow) {
    if (isEmpty(s) || !(how.width > 0)) return;
    CGContextSaveGState(context_);
    if (shadow) setShadow(context_, *shadow);
    CGContextSetStrokeColorWithColor(context_, Ink(p).get());
    CGContextSetLineWidth(context_, how.width);
    CGContextSetLineCap(context_, how.cap == Stroke::Cap::Round ? kCGLineCapRound : kCGLineCapButt);
    CGContextSetLineJoin(context_, kCGLineJoinMiter);
    const std::vector<CGFloat> dash(how.dash.begin(), how.dash.end());
    CGContextSetLineDash(context_, 0, dash.empty() ? nullptr : dash.data(), dash.size());
    CGContextBeginPath(context_);
    addPath(context_, s);
    CGContextStrokePath(context_);
    CGContextRestoreGState(context_);
}
void MacCanvas::gradient(const Gradient& g) {
    if (g.stops.empty()) return;
    const ColourSpace space = g.stops.front().second.space;
    std::vector<CGFloat> parts, at;
    const auto add = [&](double where, const Colour& c) {
        const Rgba v = c.space == space ? c.value : space == ColourSpace::Srgb ? toSrgb(c) : toDisplayP3(c);
        parts.insert(parts.end(), {v.r, v.g, v.b, v.a});
        at.push_back(where);
    };
    for (const auto& [where, c] : g.stops) add(where, c);
    if (g.stops.size() == 1) add(1, g.stops.front().second);       // one colour from its place on
    const CGColorSpaceRef made = CGColorSpaceCreateWithName(space == ColourSpace::Srgb ? kCGColorSpaceSRGB : kCGColorSpaceDisplayP3);
    const CGGradientRef gradient = CGGradientCreateWithColorComponents(made, parts.data(), at.data(), at.size());
    const CGGradientDrawingOptions options = (g.extendStart ? static_cast<std::uint32_t>(kCGGradientDrawsBeforeStartLocation) : 0u) | (g.extendEnd ? static_cast<std::uint32_t>(kCGGradientDrawsAfterEndLocation) : 0u);
    if (g.radial) CGContextDrawRadialGradient(context_, gradient, cg(g.from), 0, cg(g.from), std::max(g.radius, 0.0), options);
    else CGContextDrawLinearGradient(context_, gradient, cg(g.from), cg(g.to), options);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(made);
}
void MacCanvas::text(std::string_view s, Point corner, const Font& f, const Paint& p) {
    @autoreleasepool {
        NSString* text = ns(s);
        if (text.length == 0) return;
        const Current current(context_, y_ == Y::Down);
        [text drawAtPoint:cg(corner) withAttributes:@{NSFontAttributeName: font(f), NSForegroundColorAttributeName: colour(p, nil)}];
    }
}
void MacCanvas::pushClip(const Shape& s) {
    CGContextSaveGState(context_);
    ++pushed_;
    if (isEmpty(s)) { CGContextClipToRect(context_, CGRectZero); return; }
    CGContextBeginPath(context_);
    addPath(context_, s);
    CGContextClip(context_);
}
void MacCanvas::pushOffset(Point by) {
    CGContextSaveGState(context_);
    ++pushed_;
    CGContextTranslateCTM(context_, by.x, by.y);
}
void MacCanvas::pop() {
    if (pushed_ == 0) return;
    --pushed_;
    CGContextRestoreGState(context_);
}
JL_END
