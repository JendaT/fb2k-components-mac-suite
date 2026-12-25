//
//  SpectrogramPictureTests.mm
//  foo_jl_spectrogram_mac
//
//  Whole panels with the system's own fonts, compared with the recorded
//  pictures in fixtures/pictures. On the system that recorded them (named in
//  fixtures/pictures/recorded-on.txt) every byte has to be equal. Another one
//  may draw letters differently: there the average colour of each small square
//  has to be close, which notices a missing label, scale or box.
//  Run with JL_RECORD=1 to write the pictures again.
//

// TEST_DEPS: ../../shared/mac/MacBridge.mm ../../shared/mac/MacCanvas.mm ../../shared/mac/MacText.mm

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include "common/Codec.h"
#include "common/tests/Check.h"
#include "StubServices.h"
#include <cmath>
#include <ctime>
#include <memory>
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#include "../src/UI/SpectrogramView.mm"
#pragma clang diagnostic pop

__asm__(".linker_option \"-framework\", \"Cocoa\"");
__asm__(".linker_option \"-framework\", \"ImageIO\"");
__asm__(".linker_option \"-framework\", \"QuartzCore\"");

namespace {

using Pixels = std::vector<uint8_t>;   // RGBA, premultiplied

NSString* pathOf(const std::string& name) {
    const std::string here = __FILE__;
    return @((here.substr(0, here.rfind('/')) + "/fixtures/pictures/" + name).c_str());
}
NSString* systemName() {
    const NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
#if defined(__arm64__)
    NSString* processor = @"arm64";
#else
    NSString* processor = @"x86_64";
#endif
    return [NSString stringWithFormat:@"macOS %ld.%ld.%ld %@\n", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion, processor];
}
bool recording() { return getenv("JL_RECORD") != nullptr; }
bool sameSystem() {
    return [[NSString stringWithContentsOfFile:pathOf("recorded-on.txt") encoding:NSUTF8StringEncoding error:nil] isEqual:systemName()];
}

struct Bitmap {
    size_t width, height;
    Pixels pixels;
    CGContextRef context;
    Bitmap(size_t w, size_t h, CFStringRef space) : width(w), height(h), pixels(w * h * 4) {
        CGColorSpaceRef s = CGColorSpaceCreateWithName(space);
        context = CGBitmapContextCreate(pixels.data(), w, h, 8, w * 4, s, (uint32_t)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(s);
    }
    ~Bitmap() { CGContextRelease(context); }
    Bitmap(const Bitmap&) = delete;
    Bitmap& operator=(const Bitmap&) = delete;
};

void write(const Bitmap& c, const std::string& name) {
    CGImageRef image = CGBitmapContextCreateImage(c.context);
    CGImageDestinationRef file = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pathOf(name)], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(file, image, NULL);
    CHECK(CGImageDestinationFinalize(file));
    CFRelease(file);
    CGImageRelease(image);
}

// The difference of the average colours of squares of 8 points, largest first.
std::vector<int> squaresApart(const Bitmap& a, const Bitmap& b, CGFloat scale) {
    const size_t side = (size_t)(8 * scale);
    std::vector<int> apart;
    for (size_t top = 0; top < a.height; top += side) {
        for (size_t left = 0; left < a.width; left += side) {
            const size_t bottom = std::min(top + side, a.height), right = std::min(left + side, a.width);
            long sums[4] = {};
            for (size_t y = top; y < bottom; ++y) {
                for (size_t i = (y * a.width + left) * 4; i < (y * a.width + right) * 4; ++i) sums[i % 4] += a.pixels[i] - b.pixels[i];
            }
            long most = 0;
            for (long sum : sums) most = std::max(most, std::labs(sum));
            apart.push_back((int)(most / (long)((bottom - top) * (right - left))));
        }
    }
    std::sort(apart.rbegin(), apart.rend());
    return apart;
}
// The same letters half a point away or without font smoothing stay below 29 in every square, and in all but four
// below 25. Without the dB labels, the least of the missing parts, five are above 26.
bool looksAlike(const std::vector<int>& apart) { return apart.at(0) <= 40 && apart.at(4) <= 25; }

void compare(const Bitmap& got, const std::string& name, CGFloat scale) {
    CGImageSourceRef file = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pathOf(name)], NULL);
    CGImageRef image = file ? CGImageSourceCreateImageAtIndex(file, 0, NULL) : NULL;
    CHECK(image != NULL);
    if (image) {
        CHECK_EQ(CGImageGetWidth(image), got.width);
        CHECK_EQ(CGImageGetHeight(image), got.height);
        Bitmap want(got.width, got.height, CGColorSpaceGetName(CGImageGetColorSpace(image)));
        CGContextSetBlendMode(want.context, kCGBlendModeCopy);
        CGContextDrawImage(want.context, CGRectMake(0, 0, got.width, got.height), image);
        int largest = 0;
        for (size_t i = 0; i < got.pixels.size(); ++i) largest = std::max(largest, std::abs(got.pixels[i] - want.pixels[i]));
        const std::vector<int> squares = squaresApart(got, want, scale);
        const bool ok = sameSystem() ? largest == 0 : looksAlike(squares);
        jl::test::report(ok, __FILE__, __LINE__, name + ": bytes differ by up to " + std::to_string(largest)
            + ", squares by up to " + std::to_string(squares.at(0)) + ", the fifth by " + std::to_string(squares.at(4)));
        if (!ok && getenv("JL_PICTURES")) {
            const std::string kept = std::string(getenv("JL_PICTURES")) + "/" + name;
            CGImageRef shown = CGBitmapContextCreateImage(got.context);
            CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(kept.c_str())], CFSTR("public.png"), 1, NULL);
            CGImageDestinationAddImage(out, shown, NULL);
            CGImageDestinationFinalize(out);
            CFRelease(out);
            CGImageRelease(shown);
        }
        CGImageRelease(image);
    }
    if (file) CFRelease(file);
}

} // namespace

@interface SpectrogramView (PictureTests)
- (jl::spectrogram::PanelLayout)pictureLayout;
@end
@implementation SpectrogramView (PictureTests)
- (jl::spectrogram::PanelLayout)pictureLayout { return _panel.layout(); }
@end

@interface PictureView : SpectrogramView
@property (nonatomic) CGFloat testScale;
@end
@implementation PictureView
- (CGFloat)columnsPerPoint { return self.testScale; }
@end

namespace {

struct Setting { const char* key; int64_t value; };
struct PanelPicture {
    const char* name;
    NSSize size;
    CGFloat scale;
    std::vector<Setting> settings;
    NSPoint held = {-1, -1};           // where the mouse button is down
    bool wide = false, transparent = false;
};

PictureView* viewOf(const PanelPicture& p) {
    auto& stored = fb2k::configStore::get()->values;
    stored.clear();
    stored["foo_jl_spectrogram.color_mode"] = 2;   // not the system's appearance
    for (const Setting& s : p.settings) stored[std::string("foo_jl_spectrogram.") + s.key] = s.value;
    PictureView* view = [[PictureView alloc] initWithFrame:NSMakeRect(0, 0, p.size.width, p.size.height)];
    view.testScale = p.scale;
    view.hostTransparent = p.transparent;
    [view reloadSettings];
    if (p.held.x >= 0) {
        [view mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:p.held modifierFlags:0 timestamp:0
                                       windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1]];
    }
    return view;
}

// Slow waves over the frequencies, so that the pictures stay small files.
void play(PictureView* view, int columns) {
    const NSInteger rows = [view plotRows];
    std::vector<float> levels((size_t)rows);
    for (int column = 0; column < columns; ++column) {
        for (NSInteger r = 0; r < rows; ++r) {
            const double t = (double)r / (double)rows;
            levels[(size_t)r] = std::fabs(t - 0.5 - 0.3 * std::sin(column / 90.0)) < 0.05 ? 1.0f : (float)std::floor(t * 6) / 7.0f;
        }
        [view appendColumn:levels.data() rows:rows];
    }
    [view flushWithPhase:0.25];
}

void drawPanel(SpectrogramView* view, CGContextRef ctx) {
    [view updateLayer];
    if (CGColorRef background = view.layer.backgroundColor) {
        CGContextSetFillColorWithColor(ctx, background);
        CGContextFillRect(ctx, view.bounds);
    }
    NSView *plot = view.subviews[0], *overlay = view.subviews[1];
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, plot.frame.origin.x, plot.frame.origin.y);
    [plot.layer renderInContext:ctx];
    CGContextRestoreGState(ctx);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [overlay drawRect:overlay.bounds];
    [NSGraphicsContext restoreGraphicsState];
}

const std::vector<PanelPicture>& pictures() {
    static const std::vector<PanelPicture> all = {
        {"vertical", {400, 200}, 2, {}},
        {"horizontal", {300, 220}, 2, {{"orientation", 0}}},
        {"vertical-light-reversed", {360, 180}, 2, {{"color_mode", 1}, {"reverse_scroll", 1}, {"colormap", 20}, {"grid_opacity", 60}}},
        {"horizontal-light-large", {340, 200}, 1, {{"orientation", 0}, {"color_mode", 1}, {"freq_font_size", 16}, {"db_font_size", 14}, {"freq_scale", 1}, {"reverse_scroll", 1}}},
        {"vertical-linear-small", {330.5, 241.25}, 1, {{"freq_scale", 2}, {"freq_font_size", 8}, {"db_font_size", 8}, {"range_db", 120}, {"top_db", -13}}},
        {"vertical-held", {400, 200}, 2, {{"colormap", 12}}, {120.25, 71.5}, true},
        {"vertical-held-in-the-corner", {300, 160}, 1, {{"color_mode", 1}, {"colormap", 1}, {"freq_font_size", 13}}, {298, 159}},
        {"horizontal-held", {320, 160}, 2, {{"orientation", 0}, {"freq_font_size", 12}}, {200.5, 88.75}},
        {"held-below-the-notes", {260, 140}, 2, {{"min_hz", 1}, {"show_legend", 0}}, {30, 4}},
        {"translucent", {300, 160}, 2, {{"bg_color_dark", 0x60A03010}, {"grid_color_dark", 0x4000FF00}, {"grid_opacity", 100}, {"colormap", -1}}, {60, 60}, true},
        {"in-the-shell", {300, 160}, 2, {{"colormap", 6}}, {-1, -1}, false, true},
        {"no-place-on-the-axis", {300, 160}, 1, {{"min_hz", 0}}, {40, 40}},
    };
    return all;
}

} // namespace

TEST(picturesAreTheRecordedOnes) {
    if (recording()) [systemName() writeToFile:pathOf("recorded-on.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    std::printf("pictures: %s\n", recording() ? "RECORDING" : sameSystem() ? "exact" : "WITH TOLERANCE, recorded on another system");
    for (const PanelPicture& p : pictures()) @autoreleasepool {
        PictureView* view = viewOf(p);
        play(view, 500);
        Bitmap got((size_t)std::ceil(p.size.width * p.scale), (size_t)std::ceil(p.size.height * p.scale), p.wide ? kCGColorSpaceDisplayP3 : kCGColorSpaceSRGB);
        CGContextScaleCTM(got.context, p.scale, p.scale);
        drawPanel(view, got.context);
        const std::string name = std::string(p.name) + ".png";
        if (recording()) write(got, name);
        compare(got, name, p.scale);
    }
}

// What another system may do to the letters passes, a missing part doesn't.
TEST(theToleranceNoticesMissingParts) {
    for (const PanelPicture& p : pictures()) @autoreleasepool {
        PictureView* view = viewOf(p);
        play(view, 500);
        const size_t width = (size_t)std::ceil(p.size.width * p.scale), height = (size_t)std::ceil(p.size.height * p.scale);
        const auto drawn = [&](bool smooth) {
            auto made = std::make_unique<Bitmap>(width, height, kCGColorSpaceSRGB);
            CGContextScaleCTM(made->context, p.scale, p.scale);
            CGContextSetAllowsFontSmoothing(made->context, smooth);
            drawPanel(view, made->context);
            return made;
        };
        const auto whole = drawn(true);
        const auto check = [&](bool alike, const Bitmap& other, const char* what) {
            const std::vector<int> apart = squaresApart(*whole, other, p.scale);
            jl::test::report(looksAlike(apart) == alike, __FILE__, __LINE__, std::string(p.name) + ", " + what + ": squares differ by up to "
                + std::to_string(apart.at(0)) + ", the fifth by " + std::to_string(apart.at(4)));
        };
        check(true, *drawn(false), "without font smoothing");
        const jl::spectrogram::PanelLayout layout = [view pictureLayout];
        const auto without = [&](CGRect part, const char* what) {
            const auto made = drawn(true);
            CGContextClearRect(made->context, part);
            if (CGColorRef background = view.layer.backgroundColor) {
                CGContextSetFillColorWithColor(made->context, background);
                CGContextFillRect(made->context, part);
            }
            check(false, *made, what);
        };
        const CGRect plot = jl::cg(layout.plot);
        const bool below = plot.origin.y > 0;                      // the frequencies: else beside the plot
        if (layout.axis) {
            without(below ? CGRectMake(0, 0, p.size.width, plot.origin.y) : CGRectMake(CGRectGetMaxX(plot), 0, layout.axisWidth, p.size.height), "no frequencies");
        }
        if (layout.legend) {
            const CGFloat labels = jl::spectrogram::kLegendGap + jl::spectrogram::kBarWidth;
            const CGFloat left = CGRectGetMaxX(plot) + (below ? 0 : layout.axisWidth);
            without(CGRectMake(left + labels, plot.origin.y, p.size.width - left - labels, plot.size.height), "no levels");
        }
        if (p.held.x >= 0) {
            [view mouseUp:[NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:p.held modifierFlags:0 timestamp:0
                                         windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1]];
            check(false, *drawn(true), "no readout");
        }
    }
}

// The readout is one text in two colours. Its box and the place of the note, for every size and all kinds of numbers,
// must be those of a text drawn in one go: a hash of the pictures.
TEST(readoutsAreTheRecordedOnes) {
    std::string text;
    for (int size = 8; size <= 16; ++size) @autoreleasepool {
        for (CGFloat scale : {1.0, 2.0}) {
            jl::Fnv1a64 hash;
            PictureView* view = viewOf({"", {260, 60}, scale, {{"freq_font_size", size}, {"grid_opacity", 0}, {"show_freq_axis", 0}, {"show_legend", 0}, {"orientation", 0}, {"min_hz", 5}}});
            for (int x = 0; x < 260; x += 9) {
                [view mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(x + 0.375, 11.25) modifierFlags:0 timestamp:0
                                               windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1]];
                Bitmap got((size_t)(260 * scale), (size_t)(60 * scale), kCGColorSpaceSRGB);
                CGContextScaleCTM(got.context, scale, scale);
                drawPanel(view, got.context);
                hash.add(got.pixels);
            }
            text += [NSString stringWithFormat:@"%d at %gx %016llx\n", size, scale, hash.state].UTF8String;
        }
    }
    if (recording()) [@(text.c_str()) writeToFile:pathOf("readouts.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSString* recorded = [NSString stringWithContentsOfFile:pathOf("readouts.txt") encoding:NSUTF8StringEncoding error:nil];
    CHECK(recorded.length > 0);
    if (sameSystem()) CHECK_EQ(text, std::string(recorded.UTF8String ?: ""));
}

// JL_BENCH=1: how long the panel takes, for comparing two versions of it. Of this thread only, so that other programs
// count less.
TEST(drawingTime) {
    if (!getenv("JL_BENCH")) return;
    Bitmap canvas(1600, 800, kCGColorSpaceDisplayP3);
    CGContextScaleCTM(canvas.context, 2, 2);
    const auto time = [](const char* what, int times, void (^body)(int)) {
        double best = 1e18;
        for (int run = 0; run < 7; ++run) @autoreleasepool {
            const uint64_t from = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
            for (int i = 0; i < times; ++i) @autoreleasepool { body(i); }
            best = std::min(best, (double)(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - from) / times);
        }
        std::printf("%s %.2f us\n", what, best / 1e3);
    };
    for (int orientation : {0, 1}) {
        PictureView* view = viewOf({"", {800, 400}, 2, {{"orientation", orientation}}, {200, 200}});
        const NSInteger rows = [view plotRows];
        std::vector<float> levels((size_t)rows, 0.4f);
        for (NSInteger r = 0; r < rows; ++r) levels[(size_t)r] = (float)(r % 97) / 96.0f;
        const float* column = levels.data();
        NSView* overlay = view.subviews[1];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:canvas.context flipped:NO];
        time(orientation ? "vertical overlay" : "horizontal overlay", 200, ^(int) { [overlay drawRect:overlay.bounds]; });
        [NSGraphicsContext restoreGraphicsState];
        time(orientation ? "vertical frame" : "horizontal frame", 1000, ^(int) {
            for (int i = 0; i < 4; ++i) [view appendColumn:column rows:rows];
            [view flushWithPhase:0.3];
        });
        time(orientation ? "vertical resize" : "horizontal resize", 200, ^(int i) { [view setFrameSize:NSMakeSize(800 - i % 7, 400)]; });
        [view setFrameSize:NSMakeSize(800, 400)];
    }
}
