//
//  SpectrogramViewTests.mm
//  foo_jl_spectrogram_mac
//
//  What the panel's view lays out and draws, against the recorded text
//  (fixtures/layout.txt): the plot, gridlines, labels, legend, readout, and
//  where the tiles go with which pixels. It is the real view; only the size of
//  text is a fixed rule here, so that no font of the system decides it, and
//  the lines and texts it draws are written down on their way.
//  Run with JL_RECORD=1 to write the file again.
//
// TEST_DEPS: src/Core/SpectrogramEngine.cpp

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "common/tests/Check.h"
#include <cstdarg>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>

__asm__(".linker_option \"-framework\", \"Accelerate\"");
__asm__(".linker_option \"-framework\", \"Cocoa\"");
__asm__(".linker_option \"-framework\", \"QuartzCore\"");

namespace {

std::string g_text;       // everything recorded, one line each
CGPoint g_from;

__attribute__((format(printf, 1, 2))) void note(const char* format, ...) {
    char line[400];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof line, format, args);
    va_end(args);
    g_text += line;
    g_text += '\n';
}

void noteMove(CGContextRef ctx, CGFloat x, CGFloat y) {
    g_from = CGPointMake(x, y);
    CGContextMoveToPoint(ctx, x, y);
}
void noteLine(CGContextRef ctx, CGFloat x, CGFloat y) {
    note("  line %.4f %.4f to %.4f %.4f", g_from.x, g_from.y, x, y);
    CGContextAddLineToPoint(ctx, x, y);
}

CGFloat fontSize(NSDictionary* attributes) {
    return [(NSFont*)attributes[NSFontAttributeName] pointSize];
}
NSSize fixedSize(NSUInteger length, CGFloat size) { return NSMakeSize(length * size * 0.61, size * 1.19); }

std::string hexOf(NSColor* color) {
    NSColor* c = [color colorUsingColorSpace:NSColorSpace.displayP3ColorSpace];
    char text[40];
    snprintf(text, sizeof text, "%02lx%02lx%02lx", std::lround(c.redComponent * 255),
             std::lround(c.greenComponent * 255), std::lround(c.blueComponent * 255));
    return text;
}

} // namespace

#define CGContextMoveToPoint noteMove
#define CGContextAddLineToPoint noteLine
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#include "../src/UI/SpectrogramView.mm"
#pragma clang diagnostic pop
#undef CGContextMoveToPoint
#undef CGContextAddLineToPoint

@interface NSString (SpectrogramViewTests)
@end
@implementation NSString (SpectrogramViewTests)
- (NSSize)jlt_sizeWithAttributes:(NSDictionary*)attributes { return fixedSize(self.length, fontSize(attributes)); }
- (void)jlt_drawAtPoint:(NSPoint)p withAttributes:(NSDictionary*)attributes {
    note("  text \"%s\" at %.4f %.4f size %g %s", self.UTF8String, p.x, p.y, fontSize(attributes),
         hexOf(attributes[NSForegroundColorAttributeName]).c_str());
}
@end

@interface NSAttributedString (SpectrogramViewTests)
@end
@implementation NSAttributedString (SpectrogramViewTests)
- (NSSize)jlt_size { return fixedSize(self.length, fontSize([self attributesAtIndex:0 effectiveRange:NULL])); }
- (void)jlt_drawAtPoint:(NSPoint)p { note("  readout \"%s\" at %.4f %.4f", self.string.UTF8String, p.x, p.y); }
@end

@interface NSBezierPath (SpectrogramViewTests)
@end
@implementation NSBezierPath (SpectrogramViewTests)
+ (NSBezierPath*)jlt_bezierPathWithRoundedRect:(NSRect)r xRadius:(CGFloat)x yRadius:(CGFloat)y {
    note("  box %.4f %.4f %.4f %.4f radius %g", r.origin.x, r.origin.y, r.size.width, r.size.height, x);
    return [self jlt_bezierPathWithRoundedRect:r xRadius:x yRadius:y];
}
@end

@interface NSGradient (SpectrogramViewTests)
@end
@implementation NSGradient (SpectrogramViewTests)
- (void)jlt_drawInRect:(NSRect)r angle:(CGFloat)angle {
    NSColor *low = nil, *high = nil;
    [self getColor:&low location:NULL atIndex:0];
    [self getColor:&high location:NULL atIndex:self.numberOfColorStops - 1];
    note("  bar %.4f %.4f %.4f %.4f angle %g, %ld colors %s to %s", r.origin.x, r.origin.y, r.size.width, r.size.height,
         angle, (long)self.numberOfColorStops, hexOf(low).c_str(), hexOf(high).c_str());
}
@end

// The view with a screen scale of its own.
@interface ScaledSpectrogramView : SpectrogramView
@property (nonatomic) CGFloat testScale;
@end
@implementation ScaledSpectrogramView
- (CGFloat)columnsPerPoint { return self.testScale; }
@end

@implementation SpectrogramView (Tests)
- (void)jlt_probeAt:(NSPoint)p {
    _probing = YES;
    _probePoint = p;
}
- (void)jlt_noteLayout {
    note("  plot %.4f %.4f %.4f %.4f rows %ld axis %d legend %d", _plotRect.origin.x, _plotRect.origin.y,
         _plotRect.size.width, _plotRect.size.height, (long)_wantedRows, _drawAxis, _drawLegend);
}
- (void)jlt_noteTiles {
    note("  columns %lld tiles %zu", (long long)_columns, _tiles.size());
    for (const Tile& tile : _tiles) {
        const CGRect f = tile.layer.frame;
        CGImageRef image = (__bridge CGImageRef)tile.layer.contents;
        NSData* pixels = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
        uint64_t hash = 14695981039346656037ull;
        for (NSUInteger i = 0; i < pixels.length; ++i) hash = (hash ^ ((const uint8_t*)pixels.bytes)[i]) * 1099511628211ull;
        note("  tile from %lld frame %.4f %.4f %.4f %.4f image %zux%zu %016llx", (long long)tile.start, f.origin.x,
             f.origin.y, f.size.width, f.size.height, CGImageGetWidth(image), CGImageGetHeight(image),
             (unsigned long long)hash);
    }
}
@end

namespace {

struct Setting { const char* key; int64_t value; };

ScaledSpectrogramView* viewWith(NSSize size, CGFloat scale, std::vector<Setting> settings) {
    auto& stored = fb2k::configStore::get()->values;
    stored.clear();
    stored["foo_jl_spectrogram.color_mode"] = spectrogram_config::ColorModeDark;   // not the system's appearance
    std::string title;
    for (const Setting& s : settings) {
        stored[std::string("foo_jl_spectrogram.") + s.key] = s.value;
        title += std::string(" ") + s.key + "=" + std::to_string(s.value);
    }
    note("%gx%g at %gx%s", size.width, size.height, scale, title.c_str());
    ScaledSpectrogramView* view = [[ScaledSpectrogramView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    view.testScale = scale;
    [view layoutPlot];
    return view;
}

void draw(SpectrogramView* view) {
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:16 pixelsHigh:16
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [view drawOverlay];
    [NSGraphicsContext restoreGraphicsState];
}

void noteOverlays() {
    for (int orientation : {0, 1}) {
        for (int scale : {0, 1, 2}) {
            for (NSSize size : {NSMakeSize(640, 360), NSMakeSize(281.5, 900.25)}) {
                SpectrogramView* view = viewWith(size, 2, {{"orientation", orientation}, {"freq_scale", scale}});
                [view jlt_noteLayout];
                draw(view);
            }
        }
        const std::vector<std::vector<Setting>> others = {
            {{"freq_font_size", 16}, {"db_font_size", 8}},
            {{"min_hz", 100}, {"max_hz", 1500}, {"freq_scale", 2}},
            {{"min_hz", 200}, {"max_hz", 210}},                       // kept 100 Hz apart
            {{"top_db", -13}, {"range_db", 120}, {"color_mode", 1}},
            {{"range_db", 3}, {"grid_opacity", 0}},
            {{"show_freq_axis", 0}, {"colormap", 20}},
            {{"show_legend", 0}, {"colormap", 6}, {"color_mode", 1}},
            {{"freq_font_size", 99}, {"db_font_size", 1}, {"colormap", -1}},
        };
        for (std::vector<Setting> settings : others) {
            settings.insert(settings.begin(), {"orientation", orientation});
            SpectrogramView* view = viewWith(NSMakeSize(500, 300), 1, settings);
            [view jlt_noteLayout];
            draw(view);
        }
        // Around the sizes below which the labels and the legend go
        for (NSSize size : {NSMakeSize(119, 200), NSMakeSize(120, 80), NSMakeSize(199, 79), NSMakeSize(200, 59),
                            NSMakeSize(200, 60), NSMakeSize(279, 200), NSMakeSize(280, 60), NSMakeSize(10, 10),
                            NSMakeSize(0, 0)}) {
            [viewWith(size, 2, {{"orientation", orientation}}) jlt_noteLayout];
        }
        // The readout: each corner, outside the plot, and low, middle and high frequencies
        for (NSPoint p : {NSMakePoint(2, 3), NSMakePoint(498, 297), NSMakePoint(3, 297), NSMakePoint(497, 2),
                          NSMakePoint(250, 150), NSMakePoint(-20, -20), NSMakePoint(600, 400)}) {
            SpectrogramView* view = viewWith(NSMakeSize(500, 300), 1, {{"orientation", orientation}, {"grid_opacity", 0},
                                                                       {"show_freq_axis", 0}, {"show_legend", 0}});
            note("  held at %g %g", p.x, p.y);
            [view jlt_probeAt:p];
            draw(view);
        }
    }
    SpectrogramView* full = viewWith(NSMakeSize(640, 360), 2, {{"orientation", 1}, {"full_screen_orientation", 0}});
    full.fullScreen = YES;
    note("  full screen");
    [full jlt_noteLayout];
}

void noteTiles() {
    for (int orientation : {0, 1}) {
        for (int reverse : {0, 1}) {
            for (CGFloat scale : {1.0, 2.0}) {
                SpectrogramView* view = viewWith(NSMakeSize(60, 40), scale, {{"orientation", orientation},
                    {"reverse_scroll", reverse}, {"show_freq_axis", 0}, {"show_legend", 0}});
                const NSInteger rows = [view plotRows];
                note("  rows %ld", (long)rows);
                std::vector<float> levels((size_t)rows);
                for (int column = 0; column < 171; ++column) {
                    for (NSInteger r = 0; r < rows; ++r) levels[(size_t)r] = (float)((r * 7 + column * 13) % 101) / 100.0f;
                    [view appendColumn:levels.data() rows:rows];
                    if (column == 0 || column == 40 || column == 170) {
                        [view flushWithPhase:column / 200.0];
                        [view jlt_noteTiles];
                    }
                }
                [view clear];
                [view jlt_noteTiles];
            }
        }
    }
}

void swap(Class type, SEL a, SEL b) {
    method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b));
}

std::vector<std::string> linesOf(const std::string& text) {
    std::vector<std::string> lines;
    for (size_t at = 0; at < text.size();) {
        const size_t end = std::min(text.find('\n', at), text.size());
        lines.push_back(text.substr(at, end - at));
        at = end + 1;
    }
    return lines;
}

} // namespace

TEST(layoutIsTheRecordedOne) {
    @autoreleasepool {
        swap(NSString.class, @selector(sizeWithAttributes:), @selector(jlt_sizeWithAttributes:));
        swap(NSString.class, @selector(drawAtPoint:withAttributes:), @selector(jlt_drawAtPoint:withAttributes:));
        swap(NSAttributedString.class, @selector(size), @selector(jlt_size));
        swap(NSAttributedString.class, @selector(drawAtPoint:), @selector(jlt_drawAtPoint:));
        swap(NSGradient.class, @selector(drawInRect:angle:), @selector(jlt_drawInRect:angle:));
        swap(object_getClass(NSBezierPath.class), @selector(bezierPathWithRoundedRect:xRadius:yRadius:),
             @selector(jlt_bezierPathWithRoundedRect:xRadius:yRadius:));
        noteOverlays();
        noteTiles();

        const std::string here = __FILE__;
        const std::string path = here.substr(0, here.rfind('/')) + "/fixtures/layout.txt";
        if (std::getenv("JL_RECORD")) std::ofstream(path, std::ios::binary) << g_text;
        std::ifstream file(path, std::ios::binary);
        const std::string recorded((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
        const std::vector<std::string> want = linesOf(recorded), got = linesOf(g_text);
        CHECK_EQ(got.size(), want.size());
        for (size_t i = 0; i < std::min(got.size(), want.size()); ++i) CHECK_EQ(got[i], want[i]);
    }
}
