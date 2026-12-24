//
//  ScopeReferenceTests.mm
//  foo_jl_vectorscope_mac
//
//  Compares the panel with what it did when fixtures/ was recorded: what each
//  stored setting turns into, the theme presets, the bar readings and trace
//  pixels for a fixed signal, and pictures of the grid, labels and bars. The
//  real controller, view and stream reader run here on a fake SDK, a clock
//  that the test moves and a window that is never shown.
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
// TEST_DEPS: src/UI/VectorscopeView.mm src/UI/VectorscopeController.mm src/Integration/ScopeSource.cpp
//

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "TestHarness.h"
#include "../src/Core/VectorscopeThemes.h"
#import "../src/UI/VectorscopeController.h"
#include "vectorscope/PhosphorBuffer.h"
#include "vectorscope/StereoAnalysis.h"
#include <cstdlib>
#include <initializer_list>
#include <memory>
#include <sstream>

using namespace jl::vectorscope;

@interface VectorscopeController (Test)
- (void)tick;
- (void)applySettings;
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

namespace {

constexpr double kStep = 1.0 / 64.0;   // a tick; 750 samples, exact in binary

bool g_recording = false;
bool g_sameSystem = false;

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

using Settings = stereo::StereoAnalyzer::Settings;
using SettingsMember = Settings stereo::StereoAnalyzer::*;
struct SettingsTag { friend SettingsMember member(SettingsTag); };
template <class Tag, SettingsMember M> struct Expose { friend SettingsMember member(Tag) { return M; } };
template struct Expose<SettingsTag, &stereo::StereoAnalyzer::_settings>;

#pragma mark - Fixtures

NSString *fixture(const std::string& name) { return [NSString stringWithUTF8String:(std::string(JL_FIXTURES "/") + name).c_str()]; }

std::string systemName() {
    const NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
#if defined(__arm64__)
    const char* cpu = "arm64";
#else
    const char* cpu = "x86_64";
#endif
    std::ostringstream s;
    s << "macOS " << v.majorVersion << "." << v.minorVersion << "." << v.patchVersion << " " << cpu << "\n";
    return s.str();
}

std::string readText(const std::string& name) {
    NSData *d = [NSData dataWithContentsOfFile:fixture(name)];
    return d ? std::string((const char*)d.bytes, d.length) : std::string();
}

void fail(const std::string& what) {
    g_failures++;
    printf("FAIL [%s] %s\n", g_context.c_str(), what.c_str());
}

void write(NSData *data, const std::string& name) {
    g_checks++;
    if (![data writeToFile:fixture(name) atomically:YES]) fail("can't write " + name);
}

bool sameWord(const std::string& got, const std::string& want) {
    if (got == want) return true;
    if (g_sameSystem) return false;
    char *gotEnd = nullptr, *wantEnd = nullptr;
    const double a = std::strtod(got.c_str(), &gotEnd), b = std::strtod(want.c_str(), &wantEnd);
    if (gotEnd == got.c_str() || *gotEnd || wantEnd == want.c_str() || *wantEnd) return false;
    return std::fabs(a - b) <= 1e-4;
}

// Lines of words; every line is a check.
void compareText(const std::string& got, const std::string& name) {
    if (g_recording) {
        write([NSData dataWithBytes:got.data() length:got.size()], name);
        return;
    }
    std::istringstream gotLines(got), wantLines(readText(name));
    std::string g, w;
    int line = 0;
    for (;;) {
        const bool moreGot = (bool)std::getline(gotLines, g), moreWant = (bool)std::getline(wantLines, w);
        if (!moreGot && !moreWant) break;
        ++line;
        g_checks++;
        bool same = moreGot && moreWant;
        std::istringstream gotWords(g), wantWords(w);
        while (same) {
            std::string a, b;
            const bool moreA = (bool)(gotWords >> a), moreB = (bool)(wantWords >> b);
            if (!moreA && !moreB) break;
            same = moreA && moreB && sameWord(a, b);
        }
        if (!same) {
            fail(name + ":" + std::to_string(line) + "\n  got      " + (moreGot ? g : "(end)") +
                 "\n  expected " + (moreWant ? w : "(end)"));
        }
    }
    CHECK(line > 0, "the reference text isn't empty");
}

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

Bitmap drawn(VectorscopeView *view, CGFloat scale) {
    Bitmap b;
    CGContextRef ctx = newContext(b, (size_t)(view.bounds.size.width * scale), (size_t)(view.bounds.size.height * scale));
    CGContextScaleCTM(ctx, scale, scale);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [view.effectiveAppearance performAsCurrentDrawingAppearance:^{ [view drawRect:view.bounds]; }];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    for (size_t i = 3; i < b.rgbx.size(); i += 4) b.rgbx[i] = 0xFF;
    return b;
}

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
        fake::rightInverted = false;
        _window = [[ReferenceWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                     styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered
                                                         defer:YES];
        _window.releasedWhenClosed = NO;
        _window.fixedScale = scale;
        _window.fixedSpace = sRGB ? NSColorSpace.sRGBColorSpace : NSColorSpace.displayP3ColorSpace;
        controller = [[VectorscopeController alloc] init];
        controller.view.frame = NSMakeRect(0, 0, width, height);
        [_window.contentView addSubview:controller.view];
        controller.scopeView.frame = controller.view.bounds;
    }
    ~Panel() { [controller.view removeFromSuperview]; }

    // `clockRuns` off: paused, the stream keeps reporting the same time.
    void tick(double step = kStep, bool clockRuns = true) {
        g_now += step;
        if (clockRuns) fake::playTime += step;
        [controller tick];
    }

    // As the preferences page does it.
    void change(const char* key, int64_t value) {
        fake::store[std::string("foo_jl_vectorscope.") + key] = value;
        [NSNotificationCenter.defaultCenter postNotificationName:vectorscope_config::kSettingsChangedNotification object:nil];
    }

    int side() { return ivar<PhosphorBuffer>(controller.scopeView, "_phosphor").side(); }

    // The bars as they stand: reading or "--", then the ends of the recent range.
    std::string readings() {
        const float* shown = &ivar<float>(controller.scopeView, "_shown");
        const bool* silent = &ivar<bool>(controller.scopeView, "_shownSilent");
        const stereo::HeldRange* range = &ivar<stereo::HeldRange>(controller.scopeView, "_range");
        std::string line;
        for (int i = 0; i < 3; ++i) {
            char text[120];
            snprintf(text, sizeof text, " | %s%.9g %.9g %.9g", silent[i] ? "-- " : "", shown[i], range[i].low(), range[i].high());
            line += text;
        }
        return line;
    }

    NSData *trace() {
        CALayer *layer = objectIvar(controller.scopeView, "_traceLayer");
        if (!layer.contents) return [NSData data];
        CGImageRef image = (__bridge CGImageRef)layer.contents;
        return CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    }

    VectorscopeController *controller;

private:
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
    VectorscopeView *v = c.scopeView;
    for (const char* name : { "_lissajous", "_connect", "_bandTrace", "_showCorrelation", "_bandMode", "_showGrid", "_showLabels", "_glass" })
        number(name + 1, ivar<bool>(v, name));
    for (const char* name : { "_meterPosition", "_barThickness", "_gridOpacity", "_colorMode" }) number(name + 1, ivar<int>(v, name));
    for (const char* name : { "_dotSize", "_persistence", "_rangeHold" }) number(name + 1, ivar<double>(v, name));
    number("brightness", ivar<float>(v, "_brightness"));
    for (const char* name : { "_traceColorLight", "_bgColorLight", "_gridColorLight", "_traceColorDark", "_bgColorDark", "_gridColorDark" })
        colour(name + 1, ivar<uint32_t>(v, name));
    for (int b = 0; b < 3; ++b) {
        colour("bandLight" + std::to_string(b), (&ivar<uint32_t>(v, "_bandColorLight"))[b]);
        colour("bandDark" + std::to_string(b), (&ivar<uint32_t>(v, "_bandColorDark"))[b]);
    }
    const Settings& a = ivar<std::unique_ptr<stereo::StereoAnalyzer>>(c, "_analyzer").get()->*member(SettingsTag{});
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
    struct Row { const char* key; std::initializer_list<int64_t> values; };
    constexpr int64_t kHuge = (int64_t(1) << 32) + 5;
    const Row rows[] = {
        { "scope_style", { -1, 0, 1, 2, kHuge } },
        { "draw_mode", { -1, 0, 1, 2, kHuge } },
        { "trace_color_mode", { -1, 0, 1, 2, kHuge } },
        { "dot_size", { -1, 0, 1, 9, 10, 25, 80, 81, kHuge } },
        { "persistence_ms", { -1, 0, 19, 20, 500, 2000, 2001, kHuge } },
        { "brightness", { -1, 0, 50, 100, 101, kHuge } },
        { "auto_gain", { -1, 0, 1, 2, kHuge } },
        { "gain_db", { -1, 0, 12, 36, 37, kHuge } },
        { "show_correlation", { -1, 0, 1, 2, kHuge } },
        { "correlation_mode", { -1, 0, 1, 2, kHuge } },
        { "correlation_position", { -1, 0, 1, 2, 3, 4, 5, kHuge } },
        { "correlation_bar_thickness", { -1, 3, 4, 10, 24, 25, kHuge } },
        { "integration_ms", { -1, 99, 100, 500, 3000, 3001, kHuge } },
        { "correlation_range_hold_ms", { -1, 0, 1, 1000, 5000, 5001, kHuge } },
        { "xover_low_hz", { -1, 39, 40, 300, 1000, 1001, kHuge } },
        { "xover_high_hz", { -1, 999, 1000, 4000, 12000, 12001, kHuge } },
        { "show_grid", { -1, 0, 1, 2, kHuge } },
        { "show_labels", { -1, 0, 1, 2, kHuge } },
        { "grid_opacity", { -1, 0, 50, 100, 101, kHuge } },
        { "glass_background", { -1, 0, 1, 2, kHuge } },
        // Above 2 the dark colours are drawn while the appearance stays inherited.
        { "color_mode", { -1, 0, 1, 2, 3, kHuge } },
        { "trace_color_light", { -1, 0, 0x80112233, kHuge } },
        { "bg_color_light", { -1, 0, 0x80112233, kHuge } },
        { "grid_color_light", { -1, 0, 0x80112233, kHuge } },
        { "trace_color_dark", { -1, 0, 0x80112233, kHuge } },
        { "bg_color_dark", { -1, 0, 0x80112233, kHuge } },
        { "grid_color_dark", { -1, 0, 0x80112233, kHuge } },
        { "band_low_color_light", { -1, 0, 0x80112233, kHuge } },
        { "band_mid_color_light", { -1, 0, 0x80112233, kHuge } },
        { "band_high_color_light", { -1, 0, 0x80112233, kHuge } },
        { "band_low_color_dark", { -1, 0, 0x80112233, kHuge } },
        { "band_mid_color_dark", { -1, 0, 0x80112233, kHuge } },
        { "band_high_color_dark", { -1, 0, 0x80112233, kHuge } },
    };

    std::string text;
    store({});
    const auto defaults = effective(Panel(200, 200, 2).controller);
    for (const auto& d : defaults) text += "default " + d.first + " " + d.second + "\n";
    for (const Row& row : rows) {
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
    using namespace vectorscope_config;
    std::string text = "count " + std::to_string(kThemeCount) + "\nmenu";
    for (int i : kThemeMenuOrder) text += " " + std::to_string(i);
    text += "\n";
    for (int i = -1; i <= kThemeCount; ++i) {
        store({});
        applyThemeToConfig(i);
        text += "theme " + std::to_string(i) + " " + (i >= 0 && i < kThemeCount ? kThemes[i].name : "(none)") +
                " : matches " + std::to_string(themeMatchingConfig()) + "\n";
        for (const auto& s : fake::store) {
            char value[32];
            snprintf(value, sizeof value, " %08llX\n", (unsigned long long)s.second);
            text += "  " + s.first + value;
        }
        // One colour off is a colour of the user's own.
        if (!fake::store.empty()) {
            fake::store["foo_jl_vectorscope.band_high_color_dark"] ^= 1;
            CHECK_EQ(themeMatchingConfig(), 0, "a changed colour reads as Custom");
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
    }
    NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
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
        testSystemAppearance();
        CHECK_EQ(fake::openStreams, 0, "a panel that left its window keeps no stream");
    }
    TEST_MAIN_END();
}
