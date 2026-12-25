#include "MacCanvas.h"
#include "Bridge.h"
#include "common/tests/Check.h"
#include <cmath>
using namespace jl;
using Y = MacCanvas::Y;

// Each picture is drawn twice: through the Canvas, and with the calls that MeterRenderer.mm and VectorscopeView.mm make
// today. Every byte has to be the same.
namespace {
constexpr int kWide = 320, kHigh = 240;                            // points, at two pixels each

struct Drawing {
    std::vector<std::uint8_t> pixels = std::vector<std::uint8_t>(kWide * 2 * kHigh * 2 * 4);
    CGContextRef context = nullptr;
    explicit Drawing(Y y, CFStringRef space = kCGColorSpaceSRGB) {
        const CGColorSpaceRef s = CGColorSpaceCreateWithName(space);
        context = CGBitmapContextCreate(pixels.data(), kWide * 2, kHigh * 2, 8, kWide * 2 * 4, s, static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast));
        CGColorSpaceRelease(s);
        CGContextScaleCTM(context, 2, 2);
        if (y == Y::Down) { CGContextTranslateCTM(context, 0, kHigh); CGContextScaleCTM(context, 1, -1); }
    }
    ~Drawing() { CGContextRelease(context); }
    Drawing(const Drawing&) = delete;
    Drawing& operator=(const Drawing&) = delete;
    bool blank() const { return std::ranges::all_of(pixels, [](std::uint8_t b) { return b == 0; }); }
};

template <class F> void inView(CGContextRef c, Y y, F draw) {      // as in a drawRect:
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:y == Y::Down];
    draw();
    [NSGraphicsContext restoreGraphicsState];
}
int differences(const Drawing& a, const Drawing& b) {
    int n = 0;
    for (std::size_t i = 0; i < a.pixels.size(); ++i) n += a.pixels[i] != b.pixels[i];
    return n;
}
// Also without a current context, and with one that runs the other way.
template <class Old, class New> void same(const char* what, Old old, New drawn) {
    for (const Y y : {Y::Up, Y::Down}) for (const CFStringRef space : {kCGColorSpaceSRGB, kCGColorSpaceDisplayP3}) @autoreleasepool {
        Drawing expected(y, space), a(y, space), b(y, space), c(y, space);
        inView(expected.context, y, [&] { old(expected.context); });
        inView(a.context, y, [&] { MacCanvas canvas(a.context, y); drawn(canvas); });
        { MacCanvas canvas(b.context, y); drawn(canvas); }
        inView(c.context, y == Y::Up ? Y::Down : Y::Up, [&] { MacCanvas canvas(c.context, y); drawn(canvas); });
        CHECK(!expected.blank());
        for (const Drawing* p : {&a, &b, &c}) if (const int n = differences(expected, *p); n != 0) test::report(false, __FILE__, __LINE__, std::string(what) + (y == Y::Up ? ", y up: " : ", y down: ") + std::to_string(n) + " bytes differ");
    }
}

NSColor* p3(std::uint32_t argb, double alpha = 1) {
    return [NSColor colorWithDisplayP3Red:((argb >> 16) & 255) / 255.0 green:((argb >> 8) & 255) / 255.0 blue:(argb & 255) / 255.0 alpha:((argb >> 24) & 255) / 255.0 * alpha];
}
Paint paint(std::uint32_t argb, double alpha = 1) { return {themeColour({argb}), alpha}; }
void rounded(CGContextRef c, CGRect r, CGFloat radius) {
    CGPathRef p = CGPathCreateWithRoundedRect(r, std::min(radius, r.size.width / 2), std::min(radius, r.size.height / 2), nullptr);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}
}

TEST(barsAndClips) {
    same("bars", [](CGContextRef c) {
        CGContextSetFillColorWithColor(c, p3(0xFF202428).CGColor);
        CGContextFillRect(c, CGRectMake(0, 0, kWide, kHigh));
        CGContextSaveGState(c);
        rounded(c, CGRectMake(20.3, 10, 18, 200), 4);
        CGContextClip(c);
        CGContextSetFillColorWithColor(c, p3(0xFFE0E0E0, 0.07).CGColor);
        CGContextFillRect(c, CGRectMake(20.3, 10, 18, 200));
        CGContextSetFillColorWithColor(c, p3(0xFF30C060, 0.9).CGColor);
        CGContextFillRect(c, CGRectMake(20.3, 80.25, 18, 129.75));
        CGContextRestoreGState(c);
        CGContextSetFillColorWithColor(c, p3(0xFFFF4A2E).CGColor);
        rounded(c, CGRectMake(60, 20, 12, 12), 6);
        CGContextFillPath(c);
        rounded(c, CGRectMake(60, 50, 40, 8), 30);
        CGContextFillPath(c);
        CGContextFillEllipseInRect(c, CGRectMake(120.5, 40, 50, 30));
    }, [](Canvas& c) {
        c.fill(Shape::of(jl::Rect{0, 0, kWide, kHigh}), paint(0xFF202428));
        c.pushClip(Shape::rounded({20.3, 10, 18, 200}, 4));
        c.fill(Shape::of(jl::Rect{20.3, 10, 18, 200}), paint(0xFFE0E0E0, 0.07));
        c.fill(Shape::of(jl::Rect{20.3, 80.25, 18, 129.75}), paint(0xFF30C060, 0.9));
        c.pop();
        c.fill(Shape::rounded({60, 20, 12, 12}, 6), paint(0xFFFF4A2E));
        c.fill(Shape::rounded({60, 50, 40, 8}, 30), paint(0xFFFF4A2E));   // limited to half of each side
        c.fill(Shape::ellipse({120.5, 40, 50, 30}), paint(0xFFFF4A2E));
    });
}

TEST(grid) {
    const CGFloat cx = 160.25, cy = 120, s = 90;
    same("grid", [&](CGContextRef c) {
        CGContextSetLineWidth(c, 1.0);
        CGContextSetStrokeColorWithColor(c, [NSColor colorWithSRGBRed:0.9 green:0.9 blue:1 alpha:0.18].CGColor);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx, cy + s);
        CGContextAddLineToPoint(c, cx + s, cy);
        CGContextAddLineToPoint(c, cx, cy - s);
        CGContextAddLineToPoint(c, cx - s, cy);
        CGContextClosePath(c);
        CGContextMoveToPoint(c, cx + 0.5, cy - s);
        CGContextAddLineToPoint(c, cx + 0.5, cy + s);
        CGContextMoveToPoint(c, cx - s, cy + 0.5);
        CGContextAddLineToPoint(c, cx + s, cy + 0.5);
        CGContextStrokePath(c);
        const CGFloat dash[2] = {2.0, 3.0};
        CGContextSaveGState(c);
        CGContextSetLineDash(c, 0, dash, 2);
        CGContextBeginPath(c);
        CGContextAddEllipseInRect(c, CGRectMake(cx - 45, cy - 45, 90, 90));
        CGContextStrokePath(c);
        CGContextRestoreGState(c);
        CGContextStrokeRect(c, CGRectMake(5.5, 5.5, 40, 30));
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, 10, 200);
        CGContextAddCurveToPoint(c, 40, 100, 70, 260, 110, 190);
        CGContextStrokePath(c);
    }, [&](Canvas& c) {
        const Paint line{Colour{{0.9, 0.9, 1, 0.18}, ColourSpace::Srgb}};
        Path p;
        addLines(p, {{cx, cy + s}, {cx + s, cy}, {cx, cy - s}, {cx - s, cy}}, true);
        addLines(p, {{cx + 0.5, cy - s}, {cx + 0.5, cy + s}});
        addLines(p, {{cx - s, cy + 0.5}, {cx + s, cy + 0.5}});
        c.stroke(Shape::of(p), line, {});
        c.stroke(Shape::ellipse({cx - 45, cy - 45, 90, 90}), line, {.dash = {2, 3}});
        c.stroke(Shape::of(jl::Rect{5.5, 5.5, 40, 30}), line, {});
        c.stroke(Shape::of(Path{{PathSegment::Kind::Move, {10, 200}, {}, {}}, {PathSegment::Kind::Cubic, {40, 100}, {70, 260}, {110, 190}}}), line, {});
    });
}

TEST(needleFace) {
    const CGRect inner = CGRectMake(12, 14, 280, 170);
    const CGFloat H = 170;
    same("face", [&](CGContextRef c) {
        CGContextSaveGState(c);
        rounded(c, inner, 7);
        CGContextClip(c);
        for (int i = 0; i < 2; ++i) {
            const CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
            const CGColorRef stops[2] = {CGColorRetain(i ? p3(0xFFFFFFFF, 0.2).CGColor : p3(0xFFF4E8C8).CGColor), CGColorRetain(i ? p3(0xFFFFFFFF, 0).CGColor : p3(0xFFC8A860).CGColor)};
            const CFArrayRef array = CFArrayCreate(nullptr, const_cast<const void**>(reinterpret_cast<const void* const*>(stops)), 2, &kCFTypeArrayCallBacks);
            const CGFloat at[2] = {0, 1};
            const CGGradientRef g = CGGradientCreateWithColors(space, array, at);
            const CGPoint centre = CGPointMake(CGRectGetMidX(inner), inner.origin.y + H * 0.78);
            if (i) CGContextDrawLinearGradient(c, g, inner.origin, CGPointMake(inner.origin.x, inner.origin.y + H * 0.5), 0);
            else CGContextDrawRadialGradient(c, g, centre, 0, centre, inner.size.width * 0.4, kCGGradientDrawsAfterEndLocation);
            CGGradientRelease(g);
            CFRelease(array);
            CGColorRelease(stops[0]);
            CGColorRelease(stops[1]);
            CGColorSpaceRelease(space);
        }
        CGContextBeginPath(c);
        for (int i = 0; i <= 48; ++i) {
            const double a = (-45 + 90.0 * i / 48) * M_PI / 180;
            const CGPoint p = CGPointMake(150 + std::sin(a) * 120, 190 - std::cos(a) * 120);
            if (i == 0) CGContextMoveToPoint(c, p.x, p.y); else CGContextAddLineToPoint(c, p.x, p.y);
        }
        CGContextSetStrokeColorWithColor(c, p3(0xFF202020).CGColor);
        CGContextSetLineWidth(c, 1.4);
        CGContextStrokePath(c);
        CGContextSaveGState(c);
        CGContextSetShadowWithColor(c, CGSizeZero, 18, p3(0xFFFF3B20).CGColor);
        CGContextSetFillColorWithColor(c, p3(0xFFFF4A2E).CGColor);
        rounded(c, CGRectMake(250, 30, 12, 12), 6);
        CGContextFillPath(c);
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        CGContextSetShadowWithColor(c, CGSizeMake(H * 0.012, H * 0.018), H * 0.012, p3(0xFF000000, 0.35).CGColor);
        CGContextSetStrokeColorWithColor(c, p3(0xFF101010).CGColor);
        CGContextSetLineWidth(c, 1.87);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextMoveToPoint(c, 150, 160);
        CGContextAddLineToPoint(c, 100, 60);
        CGContextStrokePath(c);
        CGContextRestoreGState(c);
        CGContextSetShadowWithColor(c, CGSizeMake(0, H * 0.02), H * 0.04, p3(0xFF000000, 0.45).CGColor);
        CGContextSetStrokeColorWithColor(c, p3(0xFF000000).CGColor);
        CGContextSetLineWidth(c, H * 0.04);
        rounded(c, CGRectInset(inner, -H * 0.02, -H * 0.02), 7);
        CGContextStrokePath(c);
        CGContextRestoreGState(c);
    }, [&](Canvas& c) {
        const jl::Rect in = rect(inner);
        c.pushClip(Shape::rounded(in, 7));
        c.gradient({.radial = true, .from = {in.centre().x, in.y + H * 0.78}, .radius = in.w * 0.4, .stops = {{0, themeColour({0xFFF4E8C8})}, {1, themeColour({0xFFC8A860})}}, .extendEnd = true});
        Colour clear = themeColour({0xFFFFFFFF}), glass = clear;
        clear.value.a = 0;
        glass.value.a = 0.2;
        c.gradient({.from = {in.x, in.y}, .to = {in.x, in.y + H * 0.5}, .stops = {{0, glass}, {1, clear}}});
        std::vector<jl::Point> arc;
        for (int i = 0; i <= 48; ++i) {
            const double a = (-45 + 90.0 * i / 48) * M_PI / 180;
            arc.push_back({150 + std::sin(a) * 120, 190 - std::cos(a) * 120});
        }
        Path p;
        addLines(p, arc);
        c.stroke(Shape::of(p), paint(0xFF202020), {.width = 1.4});
        const Shadow glow{0, 0, 18, themeColour({0xFFFF3B20})};
        c.fill(Shape::rounded({250, 30, 12, 12}, 6), paint(0xFFFF4A2E), &glow);
        Colour black = themeColour({0xFF000000});
        black.value.a = 0.35;
        const Shadow under{H * 0.012, H * 0.018, H * 0.012, black};
        Path needle;
        addLines(needle, {{150, 160}, {100, 60}});
        c.stroke(Shape::of(needle), paint(0xFF101010), {.width = 1.87, .cap = Stroke::Cap::Round}, &under);
        black.value.a = 0.45;
        const Shadow edge{0, H * 0.02, H * 0.04, black};
        c.stroke(Shape::rounded(in.inset(-H * 0.02, -H * 0.02), 7), paint(0xFF000000), {.width = H * 0.04}, &edge);
        c.pop();
    });
}

TEST(gradientsGoOnWhereTheyAreAskedTo) {
    for (const bool radial : {false, true}) for (const bool before : {false, true}) for (const bool after : {false, true}) {
        same("gradient", [&](CGContextRef c) {
            const CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            const CGFloat parts[8] = {1, 0, 0, 1, 0, 0, 1, 1}, at[2] = {0.25, 1};
            const CGGradientRef g = CGGradientCreateWithColorComponents(space, parts, at, 2);
            const CGGradientDrawingOptions options = (before ? static_cast<std::uint32_t>(kCGGradientDrawsBeforeStartLocation) : 0u) | (after ? static_cast<std::uint32_t>(kCGGradientDrawsAfterEndLocation) : 0u);
            if (radial) CGContextDrawRadialGradient(c, g, CGPointMake(150, 100), 0, CGPointMake(150, 100), 60, options);
            else CGContextDrawLinearGradient(c, g, CGPointMake(100, 0), CGPointMake(200, 0), options);
            CGGradientRelease(g);
            CGColorSpaceRelease(space);
        }, [&](Canvas& c) {
            const Colour red{{1, 0, 0, 1}, ColourSpace::Srgb}, blue{{0, 0, 1, 1}, ColourSpace::Srgb};
            c.gradient({.radial = radial, .from = radial ? jl::Point{150, 100} : jl::Point{100, 0}, .to = {200, 0}, .radius = 60, .stops = {{0.25, red}, {1, blue}}, .extendStart = before, .extendEnd = after});
        });
    }
    Drawing p(Y::Up);
    const auto painted = [&](int x) { return p.pixels[static_cast<std::size_t>((kHigh * kWide * 2 + x * 2) * 4 + 3)] != 0; };
    MacCanvas(p.context, Y::Up).gradient({.from = {100, 0}, .to = {200, 0}, .stops = {{0, themeColour({0xFFFF0000})}, {1, themeColour({0xFF0000FF})}}, .extendStart = true});
    CHECK(painted(20) && painted(150) && !painted(300));
}

TEST(texts) {
    same("text", [](CGContextRef c) {
        NSFont* medium = [NSFont systemFontOfSize:14.45 weight:NSFontWeightMedium];
        [@"−12.5 dB" drawAtPoint:NSMakePoint(20.3, 30.7) withAttributes:@{NSFontAttributeName: medium, NSForegroundColorAttributeName: p3(0xFFE0A040)}];
        NSFont* small = [NSFont fontWithDescriptor:medium.fontDescriptor size:7.2];
        [@"Příliš žluťoučký" drawAtPoint:NSMakePoint(20, 60) withAttributes:@{NSFontAttributeName: small, NSForegroundColorAttributeName: p3(0xFFE0A040, 0.55)}];
        [@"+1.0 🎵 日本" drawAtPoint:NSMakePoint(20, 80.25) withAttributes:@{NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightRegular], NSForegroundColorAttributeName: NSColor.secondaryLabelColor}];
        CGContextTranslateCTM(c, 100, 50);
        [@"moved" drawAtPoint:NSMakePoint(20, 60) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: NSColor.labelColor}];
    }, [](Canvas& c) {
        const jl::Font medium{.size = 14.45, .weight = 500};
        c.text("−12.5 dB", {20.3, 30.7}, medium, paint(0xFFE0A040));
        c.text("Příliš žluťoučký", {20, 60}, {.size = 7.2, .weight = 500, .shrunkFrom = 14.45}, paint(0xFFE0A040, 0.55));
        c.text("+1.0 🎵 日本", {20, 80.25}, {.size = 9, .fixedDigits = true}, {Role::SecondaryText});
        c.pushOffset({100, 50});
        c.text("moved", {20, 60}, {}, {Role::Text});
        c.pop();
    });
}

TEST(rolesFollowTheAppearance) {
    for (NSAppearanceName name in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
            same("roles", [](CGContextRef c) {
                CGContextSetFillColorWithColor(c, NSColor.controlBackgroundColor.CGColor);
                CGContextFillRect(c, CGRectMake(0, 0, 200, 200));
                [@"label" drawAtPoint:NSMakePoint(10, 10) withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: NSColor.labelColor}];
            }, [](Canvas& c) {
                c.fill(Shape::of(jl::Rect{0, 0, 200, 200}), {Role::Background});
                c.text("label", {10, 10}, {}, {Role::Text});
            });
        }];
    }
}

TEST(emptyThingsDrawNothing) {
    for (const Y y : {Y::Up, Y::Down}) @autoreleasepool {
        Drawing p(y);
        MacCanvas c(p.context, y);
        const Paint red = paint(0xFFFF0000);
        const Shadow shadow{2, 2, 4, themeColour({0xFF000000})};
        for (const jl::Rect r : {jl::Rect{10, 10, 0, 50}, jl::Rect{10, 10, 50, 0}, jl::Rect{60, 60, -20, -20}, jl::Rect{10, 10, NAN, 5}})
            for (const Shape& s : {Shape::of(r), Shape::rounded(r, 4), Shape::ellipse(r)}) { c.fill(s, red, &shadow); c.stroke(s, red, {.width = 3}, &shadow); }
        c.fill(Shape::of(Path{}), red);
        c.stroke(Shape::of(Path{}), red, {});
        c.stroke(Shape::of(jl::Rect{10, 10, 50, 50}), red, {.width = 0});
        c.text("", {10, 10}, {}, red);
        c.text("\xFF", {10, 10}, {}, red);
        c.gradient({});
        for (const Shape& s : {Shape::of(jl::Rect{}), Shape::rounded({}, 4), Shape::ellipse({10, 10, 0, 9}), Shape::of(Path{})}) {
            c.pushClip(s);
            c.fill(Shape::of(jl::Rect{0, 0, kWide, kHigh}), red);
            c.gradient({.to = {0, 10}, .stops = {{0, themeColour({0xFFFF0000})}, {1, themeColour({0xFF00FF00})}}, .extendStart = true, .extendEnd = true});
            c.text("text", {10, 10}, {}, red);
            c.pop();
        }
        CHECK(p.blank());
        c.pushClip(Shape::of(jl::Rect{0, 0, 10, 10}));
        c.gradient({.to = {0, 10}, .stops = {{0, themeColour({0xFFFF0000})}}, .extendEnd = true});   // one stop: one colour
        c.pop();
        CHECK(!p.blank());
    }
}

TEST(gradientsMixInTheFirstSpace) {
    @autoreleasepool {
        Drawing a(Y::Up), b(Y::Up);
        const Colour first{{1, 0, 0, 1}, ColourSpace::Srgb}, second{{0, 0.8, 0.2, 1}, ColourSpace::DisplayP3};
        const Gradient mixed{.to = {kWide, 0}, .stops = {{0, first}, {1, second}}}, plain{.to = {kWide, 0}, .stops = {{0, first}, {1, {toSrgb(second), ColourSpace::Srgb}}}};
        MacCanvas(a.context, Y::Up).gradient(mixed);
        MacCanvas(b.context, Y::Up).gradient(plain);
        CHECK(!a.blank());
        CHECK_EQ(differences(a, b), 0);
    }
}

TEST(popsEvenOut) {
    @autoreleasepool {
        Drawing p(Y::Up);
        const CGAffineTransform before = CGContextGetCTM(p.context);
        {
            MacCanvas c(p.context, Y::Up);
            c.pop();                                               // one too many
            c.pushOffset({5, 5});
            c.pushClip(Shape::of(jl::Rect{0, 0, 1, 1}));
        }
        CHECK(CGAffineTransformEqualToTransform(CGContextGetCTM(p.context), before));
        MacCanvas(p.context, Y::Up).fill(Shape::of(jl::Rect{100, 100, 5, 5}), paint(0xFFFF0000));
        CHECK(!p.blank());
    }
}
