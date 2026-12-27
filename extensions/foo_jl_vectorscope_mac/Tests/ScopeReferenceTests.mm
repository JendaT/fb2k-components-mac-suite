//
//  ScopeReferenceTests.mm
//  foo_jl_vectorscope_mac
//
//  Compares the panel with what it did when fixtures/ was recorded: what each
//  stored setting turns into, the theme presets, the bar readings and trace
//  pixels for a fixed signal, and pictures of the grid, labels and bars. Also:
//  when the panel holds a stream, and what it says on the console. The real
//  controller, view and stream reader run here on a fake SDK, a clock that the
//  test moves and a window that is never shown.
//
//  On the system in fixtures/recorded-on.txt everything has to be equal.
//  Elsewhere the last digits may differ, and so may the text's edges. That room
//  also hides a wrong letter, a missing ring or another dash, so a change to the
//  drawing has to pass with JL_EXACT=1, which fails on any other system.
//
//  To record: JL_RECORD=1 ./Scripts/run_tests.sh, on code known to be right:
//  after a system update that is the last commit before the change in question.
//  Then look at the pictures.
//
// TEST_DEPS: src/UI/VectorscopeView.mm src/UI/VectorscopeBarsView.mm src/UI/VectorscopeController.mm ../../core/fb2k/SdkServices.cpp
// TEST_DEPS: ../../core/vectorscope/fb2k/ScopePanel.cpp ../../core/vectorscope/fb2k/ScopeSource.cpp ../../core/vectorscope/fb2k/ScopeHost.cpp
// TEST_DEPS: ../../shared/mac/MacBridge.mm ../../shared/mac/MacCanvas.mm ../../shared/mac/MacText.mm ../../shared/mac/MacClock.cpp
//

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "Reference.h"
#import "../src/UI/VectorscopeBarsView.h"
#import "../src/UI/VectorscopeController.h"
#include "vectorscope/ScopeEngine.h"
#include "vectorscope/ScopeThemes.h"
#include "vectorscope/StereoAnalysis.h"
#include "vectorscope/fb2k/ScopeHost.h"
#include <memory>

using namespace jl::vectorscope;
using jl::SettingsStore;

@interface VectorscopeController (Test)
- (void)tick;
@end

// The controller and the view read the time from here instead of QuartzCore.
static double g_now = 0.0;
extern "C" CFTimeInterval CACurrentMediaTime(void) { return g_now; }

// A window with a chosen density and colour space, whatever the screen has.
@interface ReferenceWindow : NSWindow
@property (nonatomic) CGFloat fixedScale;
@property (nonatomic, strong) NSColorSpace *fixedSpace;
@end
@implementation ReferenceWindow
- (CGFloat)backingScaleFactor { return self.fixedScale; }
- (NSColorSpace *)colorSpace { return self.fixedSpace; }
- (NSRect)convertRectToBacking:(NSRect)r {
    const CGFloat s = self.fixedScale;
    return NSMakeRect(r.origin.x * s, r.origin.y * s, r.size.width * s, r.size.height * s);
}
- (NSRect)convertRectFromBacking:(NSRect)r {
    const CGFloat s = self.fixedScale;
    return NSMakeRect(r.origin.x / s, r.origin.y / s, r.size.width / s, r.size.height / s);
}
@end

// The menu the panel would open; nothing appears on the screen.
static NSMenu *g_menu = nil;
@implementation NSMenu (Test)
- (BOOL)testPopUpPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)location inView:(NSView *)view {
    g_menu = self;
    return NO;
}
@end

// Which redraws the view asks for.
static std::vector<std::string> g_redraws;
static NSString *rectText(NSRect r) { return [NSString stringWithFormat:@"%g,%g,%g,%g", r.origin.x, r.origin.y, r.size.width, r.size.height]; }
@implementation VectorscopeView (Test)
- (void)setNeedsDisplayInRect:(NSRect)rect {
    // setNeedsDisplay:YES comes here too, once or more, with a rectangle without limits.
    const std::string what = rect.size.width > 1e6 ? "all" : rectText(rect).UTF8String;
    if (!NSIsEmptyRect(rect) && (g_redraws.empty() || g_redraws.back() != what)) g_redraws.push_back(what);
    [super setNeedsDisplayInRect:rect];
}
@end
@implementation VectorscopeBarsView (Test)
- (void)setNeedsDisplayInRect:(NSRect)rect {
    if (g_redraws.empty() || g_redraws.back() != "bars") g_redraws.push_back("bars");
    [super setNeedsDisplayInRect:rect];
}
@end

namespace {

constexpr double kStep = 1.0 / 64.0;   // a tick; 750 samples, exact in binary

#pragma mark - Reaching private state

Ivar ivarNamed(id object, const char* name) {
    Ivar v = class_getInstanceVariable(object_getClass(object), name);
    if (!v) {
        printf("FAIL no instance variable %s\n", name);
        exit(1);
    }
    return v;
}

template <class T> T& ivar(id object, const char* name) {
    return *(T*)((char*)(__bridge void*)object + ivar_getOffset(ivarNamed(object, name)));
}

id objectIvar(id object, const char* name) { return object_getIvar(object, ivarNamed(object, name)); }

// What the analyzer was set to is nobody's business but its own, and this test's.
template <class Tag, typename Tag::Member M> struct Expose { friend typename Tag::Member member(Tag) { return M; } };
struct AnalyzerTag { using Member = stereo::StereoAnalyzer ScopeEngine::*; friend Member member(AnalyzerTag); };
struct SettingsTag { using Member = stereo::StereoAnalyzer::Settings stereo::StereoAnalyzer::*; friend Member member(SettingsTag); };
template struct Expose<AnalyzerTag, &ScopeEngine::analyzer_>;
template struct Expose<SettingsTag, &stereo::StereoAnalyzer::_settings>;

const ScopeEngine& engineOf(VectorscopeController *c) { return *ivar<std::shared_ptr<ScopeEngine>>(c.scopeView, "_engine"); }

struct Difference { int largest = 0; size_t clear = 0; };

// `clear` counts the pixels that differ by more than rounding.
Difference difference(const uint8_t* a, const uint8_t* b, size_t pixels) {
    Difference d;
    for (size_t i = 0; i < pixels; ++i) {
        int worst = 0;
        for (int c = 0; c < 4; ++c) worst = std::max(worst, std::abs((int)a[4 * i + c] - (int)b[4 * i + c]));
        d.largest = std::max(d.largest, worst);
        if (worst > 8) d.clear++;
    }
    return d;
}

void compareTrace(NSData *got, const std::string& name) {
    if (g_recording) {
        write(got, name);
        return;
    }
    NSData *want = [NSData dataWithContentsOfFile:fixture(name)];
    g_checks++;
    if (!want || want.length != got.length) {
        fail(name + ": missing, or another size");
        return;
    }
    const Difference d = difference((const uint8_t*)got.bytes, (const uint8_t*)want.bytes, got.length / 4);
    g_checks++;
    if (d.largest > (g_sameSystem ? 0 : 2)) fail(name + ": differs by up to " + std::to_string(d.largest));
}

#pragma mark - Pictures

struct Bitmap {
    size_t width = 0, height = 0;
    std::vector<uint8_t> rgbx;
};

// Opaque, Display P3 like the theme colours, origin at the bottom left.
CGContextRef newContext(Bitmap& b, size_t width, size_t height) {
    b.width = width;
    b.height = height;
    b.rgbx.assign(width * height * 4, 0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CGContextRef ctx = CGBitmapContextCreate(b.rgbx.data(), width, height, 8, width * 4, space,
                                             (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGContextSetShouldSmoothFonts(ctx, false);
    // Seen through a glass background.
    CGContextSetRGBFillColor(ctx, 0.5, 0.5, 0.5, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, width, height));
    return ctx;
}

Bitmap drawn(VectorscopeView *view, CGFloat scale, NSRect dirty) {
    Bitmap b;
    CGContextRef ctx = newContext(b, (size_t)(view.bounds.size.width * scale), (size_t)(view.bounds.size.height * scale));
    CGContextScaleCTM(ctx, scale, scale);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{
        [view drawRect:dirty];
        // The bars' view, which lies over this one and draws in its coordinates.
        for (NSView *above in view.subviews) {
            const NSRect part = NSIntersectionRect(dirty, above.frame);
            if (above.hidden || NSIsEmptyRect(part)) continue;
            CHECK(NSEqualRects(above.bounds, above.frame), "the bars are drawn where they lie");
            CGContextSaveGState(ctx);
            CGContextClipToRect(ctx, above.frame);
            [above drawRect:part];
            CGContextRestoreGState(ctx);
        }
    }];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    for (size_t i = 3; i < b.rgbx.size(); i += 4) b.rgbx[i] = 0xFF;
    return b;
}
Bitmap drawn(VectorscopeView *view, CGFloat scale) { return drawn(view, scale, view.bounds); }

void writePicture(Bitmap& b, const std::string& name) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    CGContextRef ctx = CGBitmapContextCreate(b.rgbx.data(), b.width, b.height, 8, b.width * 4, space,
                                             (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    write([rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}], name);
}

bool readPicture(const std::string& name, Bitmap& b) {
    NSData *data = [NSData dataWithContentsOfFile:fixture(name)];
    NSBitmapImageRep *rep = data ? [[NSBitmapImageRep alloc] initWithData:data] : nil;
    if (!rep.CGImage) return false;
    CGContextRef ctx = newContext(b, CGImageGetWidth(rep.CGImage), CGImageGetHeight(rep.CGImage));
    // The numbers as they were written, not converted through the file's profile.
    CGImageRef image = CGImageCreateCopyWithColorSpace(rep.CGImage, CGBitmapContextGetColorSpace(ctx));
    CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
    if (image) CGContextDrawImage(ctx, CGRectMake(0, 0, b.width, b.height), image);
    CGImageRelease(image);
    CGContextRelease(ctx);
    for (size_t i = 3; i < b.rgbx.size(); i += 4) b.rgbx[i] = 0xFF;
    return image != nullptr;
}

void comparePicture(Bitmap got, const std::string& name) {
    if (g_recording) writePicture(got, name);
    Bitmap want;
    g_checks++;
    if (!readPicture(name, want) || want.width != got.width || want.height != got.height) {
        fail(name + ": missing, or another size");
        return;
    }
    const size_t pixels = got.width * got.height;
    const Difference d = difference(got.rgbx.data(), want.rgbx.data(), pixels);
    g_checks++;
    // Half a percent: room for the edges of the text, but not for a line that moved.
    if (g_sameSystem ? d.largest > 0 : d.clear * 200 > pixels) {
        fail(name + ": " + std::to_string(d.clear) + " pixels differ clearly, the largest difference is " +
             std::to_string(d.largest));
    }
}

#pragma mark - The panel

using Stored = std::initializer_list<std::pair<const char*, int64_t>>;

void store(Stored settings) {
    fake::store.clear();
    for (const auto& s : settings) fake::store[std::string("foo_jl_vectorscope.") + s.first] = s.second;
}

class Panel {
public:
    // The settings have to be stored before.
    Panel(CGFloat width, CGFloat height, CGFloat scale, bool sRGB = false) {
        g_now = 1000.0;
        fake::playTime = 1.0;
        fake::playing = true;
        fake::paused = false;
        fake::rightInverted = false;
        fake::sound = true;
        _window = newWindow(width, height, scale, sRGB);
        controller = [[VectorscopeController alloc] init];
        controller.view.frame = NSMakeRect(0, 0, width, height);
        [_window.contentView addSubview:controller.view];
        controller.scopeView.frame = controller.view.bounds;
    }
    ~Panel() { leave(); }
    void enter() { [_window.contentView addSubview:controller.view]; }
    void leave() { [controller.view removeFromSuperview]; }
    // Straight into another window, as to another screen.
    void moveTo(CGFloat scale, bool sRGB) {
        const NSSize size = _window.contentView.bounds.size;
        _window = newWindow(size.width, size.height, scale, sRGB);
        enter();
    }
    void resize(CGFloat width, CGFloat height) {
        controller.view.frame = NSMakeRect(0, 0, width, height);
        controller.scopeView.frame = controller.view.bounds;
    }

    // `clockRuns` off: paused, the stream keeps reporting the same time.
    void tick(double step = kStep, bool clockRuns = true) {
        g_now += step;
        if (clockRuns) fake::playTime += step;
        [controller tick];
    }

    // As the preferences page does it.
    void change(const char* key, int64_t value) {
        fake::store[std::string("foo_jl_vectorscope.") + key] = value;
        ScopeHost::shared().settingsChanged().notify({});
    }

    int side() { return engineOf(controller).side(); }

    // The bars as they stand: reading or "--", then the ends of the recent range.
    std::string readings() {
        std::string line;
        for (int i = 0; i < 3; ++i) {
            const ScopeEngine::Bar bar = engineOf(controller).bar(i);
            char text[120];
            snprintf(text, sizeof text, " | %s%.9g %.9g %.9g", bar.silent ? "-- " : "", bar.value, bar.low, bar.high);
            line += text;
        }
        return line;
    }

    // Where the trace lies, and what image it shows.
    std::string placement() {
        CALayer *layer = objectIvar(controller.scopeView, "_traceLayer");
        std::string line = std::string(rectText(layer.frame).UTF8String) + (layer.hidden ? " hidden" : " visible");
        if (!layer.contents) return line + " empty";
        CGImageRef image = (__bridge CGImageRef)layer.contents;
        NSString *space = CFBridgingRelease(CGColorSpaceCopyName(CGImageGetColorSpace(image)));
        return line + " " + std::to_string(CGImageGetWidth(image)) + "x" + std::to_string(CGImageGetHeight(image)) + " " + space.UTF8String;
    }

    NSData *trace() {
        CALayer *layer = objectIvar(controller.scopeView, "_traceLayer");
        if (!layer.contents) return [NSData data];
        CGImageRef image = (__bridge CGImageRef)layer.contents;
        return CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    }

    VectorscopeController *controller;

private:
    static ReferenceWindow *newWindow(CGFloat width, CGFloat height, CGFloat scale, bool sRGB) {
        ReferenceWindow *w = [[ReferenceWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                                styleMask:NSWindowStyleMaskBorderless
                                                                  backing:NSBackingStoreBuffered
                                                                    defer:YES];
        w.releasedWhenClosed = NO;
        w.fixedScale = scale;
        w.fixedSpace = sRGB ? NSColorSpace.sRGBColorSpace : NSColorSpace.displayP3ColorSpace;
        return w;
    }

    ReferenceWindow *_window;
};

#pragma mark - Settings

std::vector<std::pair<std::string, std::string>> effective(VectorscopeController *c) {
    std::vector<std::pair<std::string, std::string>> out;
    const auto number = [&](const char* name, double v) {
        char text[40];
        snprintf(text, sizeof text, "%.6g", v);
        out.emplace_back(name, text);
    };
    const auto colour = [&](const std::string& name, uint32_t v) {
        char text[16];
        snprintf(text, sizeof text, "%08X", v);
        out.emplace_back(name, text);
    };
    const ScopeSettings& s = engineOf(c).settings();
    number("lissajous", s.lissajous);
    number("connect", s.connect);
    number("bandTrace", s.bandTrace);
    number("showCorrelation", s.showCorrelation);
    number("bandMode", s.bandMeters);
    number("showGrid", s.showGrid);
    number("showLabels", s.showLabels);
    number("glass", s.glass);
    number("meterPosition", s.meterPosition);
    number("barThickness", s.barThickness);
    number("gridOpacity", s.gridOpacity);
    number("colorMode", s.colours);
    number("dotSize", s.dotSize);
    number("persistence", s.persistence);
    number("rangeHold", s.rangeHold);
    number("brightness", s.brightness);
    colour("traceColorLight", s.light.trace);
    colour("bgColorLight", s.light.background);
    colour("gridColorLight", s.light.grid);
    colour("traceColorDark", s.dark.trace);
    colour("bgColorDark", s.dark.background);
    colour("gridColorDark", s.dark.grid);
    for (size_t b = 0; b < 3; ++b) {
        colour("bandLight" + std::to_string(b), s.light.bands[b]);
        colour("bandDark" + std::to_string(b), s.dark.bands[b]);
    }
    const stereo::StereoAnalyzer::Settings& a = (engineOf(c).*member(AnalyzerTag{})).*member(SettingsTag{});
    number("analyzer.integration", a.integrationSeconds);
    number("analyzer.multiband", a.multiband);
    number("analyzer.bandTrace", a.bandTrace);
    number("analyzer.lowHz", a.lowHz);
    number("analyzer.highHz", a.highHz);
    number("analyzer.lissajous", a.lissajous);
    number("analyzer.autoGain", a.autoGain);
    number("analyzer.manualGain", a.manualGain);
    number("glassView", objectIvar(c, "_glassEffectView") != nil);
    out.emplace_back("appearance", c.view.appearance ? c.view.appearance.name.UTF8String : "inherited");
    return out;
}

// One line for each stored value: what it changes against an empty store.
void testSettings() {
    g_context = "settings";
    std::string text;
    store({});
    const auto defaults = effective(Panel(200, 200, 2).controller);
    for (const auto& d : defaults) text += "default " + d.first + " " + d.second + "\n";
    for (const StoredValues& row : kStoredValues) {
        for (int64_t value : row.values) {
            store({ { row.key, value } });
            const auto now = effective(Panel(200, 200, 2).controller);
            text += std::string(row.key) + " " + std::to_string(value) + " :";
            for (size_t i = 0; i < now.size(); ++i) {
                if (now[i].second != defaults[i].second) text += " " + now[i].first + " " + now[i].second;
            }
            text += "\n";
        }
    }
    compareText(text, "settings.txt");
}

void testThemes() {
    g_context = "themes";
    SettingsStore& settings = ScopeHost::shared().settings();
    std::string text = "count " + std::to_string(kThemeCount) + "\nmenu";
    for (int i : kThemeMenuOrder) text += " " + std::to_string(i);
    text += "\n";
    for (int i = -1; i <= kThemeCount; ++i) {
        store({});
        applyTheme(settings, i);
        text += "theme " + std::to_string(i) + " " + (i >= 0 && i < kThemeCount ? kThemes[i].name : "(none)") +
                " : matches " + std::to_string(matchingTheme(settings)) + "\n";
        for (const auto& s : fake::store) {
            char value[32];
            snprintf(value, sizeof value, " %08llX\n", (unsigned long long)s.second);
            text += "  " + s.first + value;
        }
        // One colour off is a colour of the user's own.
        if (!fake::store.empty()) {
            fake::store["foo_jl_vectorscope.band_high_color_dark"] ^= 1;
            CHECK_EQ(matchingTheme(settings), 0, "a changed colour reads as Custom");
        }
    }
    compareText(text, "themes.txt");
}

#pragma mark - Trace and readings

struct TraceCase {
    const char* name;
    CGFloat width, height, scale;
    bool sRGB;
    Stored settings;
};

// Small panels: the trace is as large as the scope.
const TraceCase kTraceCases[] = {
    { "bands-lines-dark", 130, 104, 1, false, { { "color_mode", 2 }, { "auto_gain", 0 }, { "gain_db", 6 } } },
    { "single-lines-light-lissajous", 130, 104, 1, false,
      { { "color_mode", 1 }, { "trace_color_mode", 0 }, { "scope_style", 1 }, { "correlation_mode", 0 }, { "correlation_range_hold_ms", 0 } } },
    { "bands-dots-light-srgb", 130, 104, 1, true,
      { { "color_mode", 1 }, { "draw_mode", 1 }, { "band_mid_color_light", 0x8033FF66 }, { "brightness", 100 } } },
    { "single-dots-dark-srgb", 60, 60, 2, true,
      { { "color_mode", 2 }, { "trace_color_mode", 0 }, { "draw_mode", 1 }, { "dot_size", 30 }, { "auto_gain", 0 }, { "gain_db", 6 },
        { "trace_color_dark", 0xFF33FF66 }, { "persistence_ms", 1000 } } },
    { "bands-dots-dark-lissajous", 60, 60, 2, false,
      { { "color_mode", 2 }, { "scope_style", 1 }, { "draw_mode", 1 }, { "xover_low_hz", 400 }, { "xover_high_hz", 5000 }, { "brightness", 40 } } },
};

// Twelve ticks of audio, then six without: the trace fades, the bars return.
void testTrace() {
    for (const TraceCase& c : kTraceCases) {
        g_context = c.name;
        store(c.settings);
        Panel panel(c.width, c.height, c.scale, c.sRGB);
        std::string text;
        for (int i = 0; i < 18; ++i) {
            fake::playing = i < 12;
            panel.tick();
            text += std::to_string(i) + " side " + std::to_string(panel.side()) + panel.readings() + "\n";
            if (i == 11) compareTrace(panel.trace(), std::string("trace-") + c.name + ".rgba");
            if (i == 17) compareTrace(panel.trace(), std::string("trace-") + c.name + "-faded.rgba");
        }
        compareText(text, std::string("readings-") + c.name + ".txt");
    }
}

// The bars over a longer time, until they rest and the trace is gone.
void testReadingsToRest() {
    g_context = "to rest";
    store({});
    Panel panel(130, 104, 1);
    std::string text;
    for (int i = 0; i < 480; ++i) {
        fake::playing = i < 64;
        panel.tick();
        if (i % 8 == 0) text += std::to_string(i) + (panel.trace().length ? " lit" : " dark") + panel.readings() + "\n";
    }
    CHECK_EQ(panel.trace().length, 0, "the trace fades out");
    compareText(text, "readings-to-rest.txt");
}

// What happens between the ticks of a running panel: pauses, a late tick and
// settings that change.
void testInterruptions() {
    g_context = "interruptions";
    store({ { "color_mode", 2 }, { "trace_color_mode", 0 }, { "auto_gain", 0 }, { "gain_db", 6 } });
    Panel panel(84, 84, 1);
    std::string text;
    const auto note = [&](const char* what) {
        text += std::string(what) + (panel.trace().length ? " lit" : " dark") + " side " + std::to_string(panel.side()) + panel.readings() + "\n";
    };
    const auto run = [&](const char* what, int ticks) {
        for (int i = 0; i < ticks; ++i) {
            panel.tick();
            note(what);
        }
    };
    const auto picture = [&](const char* name) { compareTrace(panel.trace(), std::string("trace-interrupted-") + name + ".rgba"); };

    run("audio", 6);
    // The line doesn't join the audio before a gap to the audio after it.
    fake::playing = false;
    run("stopped", 2);
    fake::playing = true;
    run("again", 1);
    picture("stopped");
    for (int i = 0; i < 2; ++i) {
        panel.tick(kStep, false);
        note("paused");
    }
    run("resumed", 1);
    picture("paused");
    // Late by more than both limits: of the time that fades and of the audio fetched.
    panel.tick(0.3125);
    note("late");
    picture("late");

    // Another kind of trace starts empty, in both directions.
    panel.change("trace_color_mode", 1);
    note("by-band");
    run("by-band", 1);
    picture("by-band");
    panel.change("trace_color_mode", 0);
    note("one-colour");
    run("one-colour", 1);
    picture("one-colour");

    // Any setting restarts the band meters, so they follow the inverted channel at once.
    run("audio", 40);
    panel.change("grid_opacity", 70);
    note("grid");
    fake::rightInverted = true;
    run("grid", 6);
    picture("grid");
    compareText(text, "readings-interrupted.txt");
}

// The trace's resolution, up to its limits at both ends.
void testSizes() {
    g_context = "sizes";
    struct Size { CGFloat panel, scale; };
    std::string text;
    for (const Size& s : { Size{ 27, 2 }, Size{ 28, 1 }, Size{ 28, 2 }, Size{ 44, 1 }, Size{ 60, 1 }, Size{ 61, 2 }, Size{ 300, 2 },
                           Size{ 560, 2 }, Size{ 620, 2 }, Size{ 700, 2 }, Size{ 1400, 2 } }) {
        store({});
        Panel panel(s.panel, s.panel, s.scale);
        text += std::to_string((int)s.panel) + " x" + std::to_string((int)s.scale) + " side " + std::to_string(panel.side()) + "\n";
    }
    compareText(text, "sizes.txt");
}

#pragma mark - Grid, labels and bars

struct PictureCase {
    const char* name;
    CGFloat width, height, scale;
    int ticks;
    int invertedTicks;   // after those, with the right channel inverted: the readings swing over
    Stored settings;
};

const PictureCase kPictureCases[] = {
    { "right-bands-dark", 320, 240, 2, 40, 0, { { "color_mode", 2 } } },
    { "bottom-single-light", 200, 240, 2, 40, 0,
      { { "color_mode", 1 }, { "correlation_position", 1 }, { "correlation_mode", 0 }, { "trace_color_mode", 0 } } },
    { "top-bands-lissajous", 220, 260, 1, 40, 0,
      { { "color_mode", 2 }, { "correlation_position", 2 }, { "scope_style", 1 }, { "grid_opacity", 80 }, { "correlation_bar_thickness", 5 } } },
    { "left-bands-light", 280, 200, 1, 40, 0,
      { { "color_mode", 1 }, { "correlation_position", 3 }, { "trace_color_mode", 0 } } },
    { "right-single-dark", 240, 180, 1, 40, 0,
      { { "color_mode", 2 }, { "correlation_mode", 0 }, { "correlation_range_hold_ms", 0 } } },
    { "auto-no-labels-no-grid", 200, 150, 1, 40, 0,
      { { "color_mode", 2 }, { "correlation_position", 0 }, { "show_labels", 0 }, { "show_grid", 0 } } },
    { "glass-no-range", 240, 200, 1, 40, 0,
      { { "color_mode", 1 }, { "glass_background", 1 }, { "correlation_range_hold_ms", 0 }, { "grid_opacity", 100 } } },
    // The recent range shows behind the bars.
    { "right-bands-swing", 240, 200, 2, 40, 12, { { "color_mode", 2 } } },
    { "bottom-single-swing", 200, 220, 1, 40, 12,
      { { "color_mode", 1 }, { "correlation_position", 1 }, { "correlation_mode", 0 } } },
    // An unknown position draws at the bottom.
    { "unknown-position-silent", 200, 240, 1, 0, 0, { { "color_mode", 2 }, { "correlation_position", 9 } } },
    { "opacity-zero", 200, 200, 1, 40, 0, { { "color_mode", 2 }, { "grid_opacity", 0 } } },
    { "scope-only", 70, 70, 2, 40, 0, { { "color_mode", 2 } } },
    // The background and the bars keep the colours' own transparency; the grid, its text and the recent range have theirs.
    { "translucent-bands-swing", 240, 200, 1, 40, 12,
      { { "color_mode", 2 }, { "trace_color_dark", 0x80E6EDF2 }, { "bg_color_dark", 0xA0102040 }, { "grid_color_dark", 0x40D5DCE2 },
        { "band_low_color_dark", 0x60FFB000 }, { "band_mid_color_dark", 0x20E6EDF2 }, { "band_high_color_dark", 0xC06FB7FF } } },
    { "translucent-single-light", 200, 220, 1, 40, 0,
      { { "color_mode", 1 }, { "correlation_position", 1 }, { "correlation_mode", 0 }, { "trace_color_light", 0x603C434B },
        { "bg_color_light", 0x40F4F5F6 }, { "grid_color_light", 0x206E767E } } },
    { "single-trace-bands-swing", 240, 200, 1, 40, 12, { { "color_mode", 2 }, { "trace_color_mode", 0 }, { "correlation_range_hold_ms", 1000 } } },
    { "large-lissajous-no-meter", 240, 220, 1, 40, 0,
      { { "color_mode", 1 }, { "scope_style", 1 }, { "show_correlation", 0 }, { "grid_opacity", 60 } } },
    { "left-no-labels", 220, 180, 1, 40, 0, { { "color_mode", 2 }, { "correlation_position", 3 }, { "show_labels", 0 } } },
};

void testPictures() {
    for (const PictureCase& c : kPictureCases) {
        g_context = c.name;
        store(c.settings);
        Panel panel(c.width, c.height, c.scale);
        for (int i = 0; i < c.ticks + c.invertedTicks; ++i) {
            fake::rightInverted = i >= c.ticks;
            panel.tick();
        }
        comparePicture(drawn(panel.controller.scopeView, c.scale), std::string("panel-") + c.name + ".png");
    }
}

// A redraw of a part leaves the other part out, but not the background.
void testPartialRedraws() {
    g_context = "partial";
    store({ { "color_mode", 2 } });
    Panel panel(240, 200, 1);
    for (int i = 0; i < 40; ++i) panel.tick();
    VectorscopeView *view = panel.controller.scopeView;
    const Bitmap whole = drawn(view, 1);
    // The meter is the strip on the right, the scope and its letters are left of it.
    comparePicture(drawn(view, 1, NSMakeRect(200, 90, 10, 10)), "panel-partial-meter.png");
    comparePicture(drawn(view, 1, NSMakeRect(80, 90, 10, 10)), "panel-partial-scope.png");
    comparePicture(drawn(view, 1, NSMakeRect(0, 0, 3, 3)), "panel-partial-corner.png");
    CHECK(drawn(view, 1, NSMakeRect(60, 60, 150, 20)).rgbx == whole.rgbx, "a part across both draws both");
}

// Where the trace goes when the panel is resized or moves to another screen, and which redraws are asked for.
void testPlacement() {
    g_context = "placement";
    store({ { "color_mode", 2 } });
    Panel panel(200, 180, 1);
    std::string text;
    const auto note = [&](const char* what) {
        text += std::string(what) + " " + panel.placement() + " side " + std::to_string(panel.side()) + " redraws";
        for (const std::string& r : g_redraws) text += " " + r;
        text += "\n";
        g_redraws.clear();
    };
    g_redraws.clear();
    note("start");
    for (int i = 0; i < 3; ++i) { panel.tick(); note("tick"); }
    panel.resize(202, 182);
    note("a little larger");
    panel.tick();
    note("tick");
    panel.resize(260, 240);
    note("larger");
    panel.tick();
    note("tick");
    panel.moveTo(2, false);
    note("dense screen");
    panel.tick();
    note("tick");
    panel.moveTo(2, true);
    note("sRGB screen");
    panel.tick();
    note("tick");
    panel.resize(20, 20);
    note("too small");
    panel.tick();
    note("tick");
    panel.change("trace_color_mode", 0);
    note("one colour");
    panel.resize(200, 180);
    note("large again");
    panel.tick();
    note("tick");
    panel.change("show_correlation", 0);
    note("no meter");
    panel.tick();
    note("tick");
    [panel.controller viewDidDisappear];
    note("hidden");
    panel.change("show_correlation", 1);
    g_redraws.clear();
    [panel.controller viewDidDisappear];
    note("hidden with meter");
    compareText(text, "placement.txt");
}

// The trace's colours follow foobar2000's appearance and the screen while the panel runs.
void testTraceFollows() {
    g_context = "trace follows";
    for (const int trace : { 0, 1 }) {
        const std::string name = trace ? "trace-follows-bands-" : "trace-follows-single-";
        store({ { "trace_color_mode", trace }, { "trace_color_light", 0xC0E83010 }, { "trace_color_dark", 0xFF33FF66 }, { "auto_gain", 0 }, { "gain_db", 6 } });
        Panel panel(60, 60, 1);
        for (int i = 0; i < 6; ++i) panel.tick();
        compareTrace(panel.trace(), name + "light.rgba");
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        [panel.controller.scopeView viewDidChangeEffectiveAppearance];
        panel.tick();
        compareTrace(panel.trace(), name + "dark.rgba");
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        [panel.controller.scopeView viewDidChangeEffectiveAppearance];
        panel.moveTo(1, true);
        panel.tick();
        compareTrace(panel.trace(), name + "srgb.rgba");
        // Another screen alone, with nothing else that renews the colours.
        panel.moveTo(1, false);
        panel.tick();
        compareTrace(panel.trace(), name + "p3-again.rgba");
    }
}

// System takes the pair for foobar2000's appearance.
void testSystemAppearance() {
    g_context = "system appearance";
    for (const bool dark : { false, true }) {
        NSApp.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        store({});
        Panel system(200, 200, 1);
        const Bitmap followed = drawn(system.controller.scopeView, 1);
        store({ { "color_mode", dark ? 2 : 1 } });
        Panel pinned(200, 200, 1);
        CHECK(followed.rgbx == drawn(pinned.controller.scopeView, 1).rgbx, "System equals the pinned mode");
        // The appearance that the system's colours follow.
        for (const int mode : { 0, 1, 2, 3 }) {
            store({ { "color_mode", mode } });
            Panel panel(100, 100, 1);
            NSAppearance *own = panel.controller.scopeView.effectiveAppearance;
            const bool ownDark = [own bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] == NSAppearanceNameDarkAqua;
            CHECK_EQ(ownDark, engineOf(panel.controller).settings().appearsDark(dark), "the panel's own appearance");
        }
    }
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
}

#pragma mark - The stream and the console

bool isReadyLine(const std::string& line) {
    const std::string start = "[Vectorscope] stream ready after ", end = " ms";
    return line.starts_with(start) && line.ends_with(end) &&
           line.find_first_not_of("0123456789", start.size()) == line.size() - end.size();
}

// A panel keeps its stream while it is hidden, and lets go of it when it leaves the window.
void testStream() {
    g_context = "stream";
    store({});
    CHECK_EQ(fake::openStreams, 0, "no stream without a panel");
    fake::backlogs.clear();
    // Without a window the density is 2 as well, so leaving it doesn't empty the trace by a new resolution.
    Panel panel(200, 200, 2);
    CHECK_EQ(fake::openStreams, 1, "a stream as soon as the panel is in a window");
    CHECK(fake::backlogs == std::vector<double>{ 0.25 }, "the backlog it asks for");
    fake::console.clear();
    fake::sound = false;
    for (int i = 0; i < 19; ++i) panel.tick();
    CHECK_EQ(fake::console.size(), 0, "nothing to say before there is audio");
    fake::sound = true;
    for (int i = 0; i < 3; ++i) panel.tick();
    CHECK_EQ(fake::console.size(), 2, "two lines, once");
    CHECK(isReadyLine(fake::console.at(0)), "the stream's line");
    CHECK(fake::console.at(1) == "[Vectorscope] first live frame 312 ms after shown", "the panel's line");
    CHECK(panel.trace().length > 0, "a trace");

    fake::console.clear();
    panel.controller.view.hidden = YES;
    [panel.controller viewDidDisappear];
    CHECK_EQ(fake::openStreams, 1, "a hidden panel keeps its stream");
    CHECK_EQ(panel.trace().length, 0, "but not its trace");
    panel.tick();
    CHECK_EQ(panel.trace().length, 0, "and draws nothing");
    panel.controller.view.hidden = NO;
    [panel.controller viewDidAppear];
    panel.tick();
    CHECK(panel.trace().length > 0, "shown again, it draws at once");
    CHECK_EQ(fake::console.size(), 0, "and has nothing to say");

    panel.leave();
    CHECK_EQ(fake::openStreams, 0, "out of the window, no stream");
    CHECK_EQ(panel.trace().length, 0, "nor a trace");
    CHECK(panel.readings() == " | -- 0 0 0 | -- 0 0 0 | -- 0 0 0", "and the bars at rest");
    panel.controller.view.hidden = YES;
    panel.enter();
    CHECK_EQ(fake::openStreams, 1, "a panel that enters hidden has one");
    panel.controller.view.hidden = NO;
    panel.tick();
    CHECK_EQ(fake::console.size(), 1, "a new stream is timed again");
    CHECK(isReadyLine(fake::console.at(0)), "the new stream's line");

    // Not playing: the stream isn't timed, and the panel wasn't shown during playback.
    panel.leave();
    fake::console.clear();
    fake::playing = false;
    panel.enter();
    for (int i = 0; i < 20; ++i) panel.tick();
    fake::playing = true;
    panel.tick();
    CHECK_EQ(fake::console.size(), 1, "only the stream's line");

    // Paused when it was shown: that isn't playback either.
    panel.leave();
    fake::console.clear();
    fake::paused = true;
    fake::sound = false;
    panel.enter();
    for (int i = 0; i < 20; ++i) panel.tick(kStep, false);
    fake::paused = false;
    fake::sound = true;
    panel.tick();
    CHECK_EQ(fake::console.size(), 1, "only the stream's line after a pause");
    CHECK(isReadyLine(fake::console.at(0)), "which is the stream's");

    // Out of sight without a word from the host: the time counts from when it is seen again.
    panel.leave();
    fake::console.clear();
    fake::sound = false;
    panel.enter();
    for (int i = 0; i < 10; ++i) panel.tick();
    panel.controller.view.hidden = YES;
    for (int i = 0; i < 10; ++i) panel.tick();
    panel.controller.view.hidden = NO;
    for (int i = 0; i < 20; ++i) panel.tick();
    fake::sound = true;
    panel.tick();
    CHECK_EQ(fake::console.size(), 2, "the stream's line and the panel's");
    CHECK(fake::console.at(1) == "[Vectorscope] first live frame 312 ms after shown", "without the time out of sight");
}

// What the panel asks of its host and of the run loop.
void testSizeAndRate() {
    g_context = "size and rate";
    store({});
    Panel panel(200, 200, 1);
    int found = 0;
    for (NSLayoutConstraint *c in panel.controller.view.constraints) {
        if (c.firstItem != panel.controller.view || c.secondItem || c.relation != NSLayoutRelationGreaterThanOrEqual) continue;
        CHECK_EQ(c.constant, 60, "the smallest side");
        ++found;
    }
    CHECK_EQ(found, 2, "a smallest width and height");
    NSTimer *timer = objectIvar(panel.controller, "_timer");
    CHECK_FLOAT_EQ(1.0 / timer.timeInterval, 60.0, "frames in a second");
}

// Saved layouts and foobar2000's settings refer to these.
void testIds() {
    g_context = "ids";
    CHECK(guidText(kElementGuid) == "{D468544C-F42E-4413-82BA-A38819BDD8AB}", "the layout element");
    store({});
    Panel panel(100, 100, 1);
    fake::openedPreferences.clear();
    const Method shown = class_getInstanceMethod(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:));
    const Method caught = class_getInstanceMethod(NSMenu.class, @selector(testPopUpPositioningItem:atLocation:inView:));
    method_exchangeImplementations(shown, caught);
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(20, 30) modifierFlags:0 timestamp:0
                                    windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
    [panel.controller.scopeView rightMouseDown:click];
    method_exchangeImplementations(shown, caught);
    CHECK_EQ(g_menu.numberOfItems, 1, "the menu has one command");
    CHECK([g_menu.itemArray.firstObject.title isEqualToString:@"Preferences..."], "its title");
    CHECK([g_menu.title isEqualToString:@"Vectorscope"], "the menu's own");
    [g_menu performActionForItemAtIndex:0];
    CHECK_EQ(fake::openedPreferences.size(), 1, "the menu opens the preferences");
    g_menu = nil;
    CHECK(guidText(fake::openedPreferences.at(0)) == "{24282F1C-E338-43FA-BCAA-310DCBC5DDA4}", "at the component's page");
}

// The last test: nothing starts again after this.
void testQuit() {
    g_context = "quit";
    store({});
    Panel shown(100, 100, 1), hidden(100, 100, 1), away(100, 100, 1);
    {
        Panel gone(100, 100, 1);
    }
    shown.tick();
    hidden.controller.view.hidden = YES;
    away.leave();
    CHECK_EQ(fake::openStreams, 2, "two panels in a window");
    for (initquit* q : initquit::all()) q->on_quit();
    CHECK_EQ(fake::openStreams, 0, "all streams are gone when the quit handler returns");
    shown.tick();
    hidden.controller.view.hidden = NO;
    hidden.tick();
    away.enter();
    away.tick();
    [away.controller viewDidAppear];
    away.tick();
    CHECK_EQ(fake::openStreams, 0, "none is made after that");
}

} // namespace

int main() {
    @autoreleasepool {
        g_recording = getenv("JL_RECORD") != nullptr;
        [NSApplication sharedApplication];
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        if (g_recording) {
            const std::string name = systemName();
            [NSFileManager.defaultManager createDirectoryAtPath:@JL_FIXTURES withIntermediateDirectories:YES attributes:nil error:nil];
            write([NSData dataWithBytes:name.data() length:name.size()], "recorded-on.txt");
        }
        g_sameSystem = readText("recorded-on.txt") == systemName();
        printf("references: %s\n", g_recording ? "RECORDING" : g_sameSystem ? "exact" :
               "WITH TOLERANCE, recorded on another system: changed letters or lines can pass");
        const char* exact = getenv("JL_EXACT");
        if (exact && std::string(exact) == "1") CHECK(g_sameSystem, "JL_EXACT: the references were recorded on this system");

        testSettings();
        testThemes();
        testTrace();
        testReadingsToRest();
        testInterruptions();
        testSizes();
        testPictures();
        testPartialRedraws();
        testPlacement();
        testTraceFollows();
        testSystemAppearance();
        CHECK_EQ(fake::openStreams, 0, "a panel that left its window keeps no stream");
        testStream();
        testSizeAndRate();
        testIds();
        testQuit();
    }
    TEST_MAIN_END();
}
