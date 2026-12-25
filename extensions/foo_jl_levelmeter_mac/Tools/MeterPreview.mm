//
//  MeterPreview.mm
//  foo_jl_levelmeter_mac
//
//  Renders the meter to PNG files without foobar2000, for checking the
//  design. Feeds a few seconds of synthetic music-like audio through the
//  real engine, then draws a set of panel sizes and styles.
//
//  Build and run: Scripts/preview.sh [output-dir]
//
//  Also: Scripts/preview.sh --stack   (the Static, Live and Overlay layers
//        composited must match one Pass::All draw)
//        Scripts/preview.sh --time    (ms per frame of each pass at 2x)
//        Scripts/preview.sh --check   (every picture must equal its reference
//        in Tests/fixtures/preview, pixel for pixel)
//        Scripts/preview.sh --record  (write those references anew)
//

#import <Cocoa/Cocoa.h>
#include "Bridge.h"
#include "MacCanvas.h"
#include "Services.h"
#include "levelmeter/LevelMeterThemes.h"
#include "levelmeter/MeterEngine.h"
#include "levelmeter/MeterPicture.h"
#include <chrono>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

using namespace jl::levelmeter;

namespace {

// Into a flipped context, as the view does.
void draw(CGContextRef ctx, CGRect bounds, const DisplaySettings &s, const Snapshot &snap, Pass pass = Pass::All) {
    static const std::shared_ptr<jl::TextMeasurer> measurer = jl::makeTextMeasurer();
    jl::MacCanvas canvas(ctx, jl::MacCanvas::Y::Down);
    MeterPicture().draw(canvas, *measurer, jl::rect(bounds), s, snap, pass);
}

// Kick-and-chord loop with some stereo spread, peaking near -1 dBFS.
void feedMusic(MeterEngine &e, double seconds) {
    const double sr = 48000.0, kPi = 3.14159265358979323846;
    const size_t perFrame = 800;
    std::vector<float> buf(perFrame * 2);
    size_t n = 0;
    for (int f = 0; f < (int)(seconds * 60); ++f) {
        for (size_t i = 0; i < perFrame; ++i, ++n) {
            const double t = n / sr;
            const double beat = std::fmod(t, 0.5);
            const double kick = 0.75 * std::exp(-beat * 18.0) * std::sin(2 * kPi * (50 + 80 * std::exp(-beat * 30)) * beat);
            const double pad = 0.12 * (std::sin(2 * kPi * 220 * t) + 0.7 * std::sin(2 * kPi * 277.2 * t) +
                                       0.5 * std::sin(2 * kPi * 329.6 * t));
            const double hat = 0.05 * std::sin(2 * kPi * 7919 * t) * std::exp(-std::fmod(t, 0.25) * 60.0);
            buf[2 * i] = (float)(kick + pad * 1.05 + hat);
            buf[2 * i + 1] = (float)(kick + pad * 0.85 - hat * 0.6 + 0.04 * std::sin(2 * kPi * 330.1 * t));
        }
        e.process(buf.data(), perFrame, sr, 2);
        e.advance(1.0 / 60.0);
    }
}

Palette darkPalette() { return Palette(); }

Palette lightPalette() {
    Palette p;
    p.background = 0xFFF4F4F4;
    p.text = 0xFF30353B;
    p.safe = 0xFF1B8A3A;
    p.warn = 0xFFB86A00;
    p.over = 0xFFD70015;
    p.loudness = 0xFF2E7DD1;
    p.dark = false;
    return p;
}

NSBitmapImageRep *render(CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &snap) {
    const CGFloat scale = 2.0;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:(NSInteger)(w * scale) pixelsHigh:(NSInteger)(h * scale) bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = NSMakeSize(w, h);
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    // The rep's point size already maps points to pixels; flip to a
    // top-left origin like the view.
    CGContextRef ctx = gc.CGContext;
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, 1, -1);
    NSGraphicsContext *flipped = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:flipped];
    draw(ctx, CGRectMake(0, 0, w, h), s, snap);
    [NSGraphicsContext restoreGraphicsState];
    return rep;
}

#pragma mark - References

// Size and RGBA bytes, compressed: a quarter of the space of PNG files.
NSData *packed(NSBitmapImageRep *rep) {
    const uint32_t size[2] = { (uint32_t)rep.pixelsWide, (uint32_t)rep.pixelsHigh };
    NSMutableData *d = [NSMutableData dataWithBytes:size length:sizeof(size)];
    for (uint32_t y = 0; y < size[1]; ++y) [d appendBytes:rep.bitmapData + y * rep.bytesPerRow length:size[0] * 4];
    return [d compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:NULL];
}

// nil if there is no such file or it is damaged.
NSBitmapImageRep *unpacked(NSString *path) {
    NSData *d = [[NSData dataWithContentsOfFile:path] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:NULL];
    uint32_t size[2] = { 0, 0 };
    if (d.length < sizeof(size)) return nil;
    [d getBytes:size length:sizeof(size)];
    if (size[0] == 0 || size[1] == 0 || d.length != sizeof(size) + (size_t)size[0] * size[1] * 4) return nil;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:size[0] pixelsHigh:size[1] bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:size[0] * 4 bitsPerPixel:32];
    std::memcpy(rep.bitmapData, (const uint8_t *)d.bytes + sizeof(size), d.length - sizeof(size));
    return rep;
}

// Empty when they are equal.
std::string difference(NSBitmapImageRep *a, NSBitmapImageRep *b) {
    if (!b) return "no reference";
    if (a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh) return "another size";
    size_t pixels = 0;
    int largest = 0;
    for (NSInteger y = 0; y < a.pixelsHigh; ++y) {
        const uint8_t *pa = a.bitmapData + y * a.bytesPerRow, *pb = b.bitmapData + y * b.bytesPerRow;
        for (NSInteger x = 0; x < a.pixelsWide; ++x) {
            int most = 0;
            for (int i = 0; i < 4; ++i) most = std::max(most, std::abs((int)pa[4 * x + i] - (int)pb[4 * x + i]));
            if (most) ++pixels;
            largest = std::max(largest, most);
        }
    }
    if (!pixels) return "";
    return std::to_string(pixels) + " pixels differ, by up to " + std::to_string(largest) + " of 255";
}

// Where the pictures go: files to look at, new references, or a comparison.
class Gallery {
public:
    enum class Mode { Write, Check, Record };
    Gallery(Mode mode, NSString *folder, NSString *references) : _mode(mode), _folder(folder), _references(references) {}

    void add(const char *name, CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &snap) {
        NSBitmapImageRep *rep = render(w, h, s, snap);
        NSString *title = [NSString stringWithUTF8String:name];
        NSString *file = [title stringByAppendingPathExtension:kReferenceType];
        [_names addObject:file];
        if (_mode == Mode::Write) {
            writePng(rep, title);
        } else if (_mode == Mode::Record) {
            write(packed(rep), [_references stringByAppendingPathComponent:file]);
        } else {
            NSBitmapImageRep *reference = unpacked([_references stringByAppendingPathComponent:file]);
            const std::string what = difference(rep, reference);
            if (what.empty()) return;
            fail(name, what.c_str());
            writePng(rep, title);
            if (reference) writePng(reference, [title stringByAppendingString:@".reference"]);
        }
    }

    int finish() {
        NSString *systemFile = [_references stringByAppendingPathComponent:@"system.txt"];
        NSString *system = [NSProcessInfo.processInfo.operatingSystemVersionString stringByAppendingString:@"\n"];
        if (_mode == Mode::Record) write([system dataUsingEncoding:NSUTF8StringEncoding], systemFile);
        if (_mode != Mode::Check) return _failures ? 1 : 0;
        for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:_references error:NULL]) {
            if ([file.pathExtension isEqualToString:kReferenceType] && ![_names containsObject:file]) fail(file.UTF8String, "a reference that nothing draws");
        }
        // The system draws the text, so another version may differ without a fault here.
        NSString *recorded = [NSString stringWithContentsOfFile:systemFile encoding:NSUTF8StringEncoding error:NULL];
        if (_failures && ![recorded isEqualToString:system]) {
            printf("The references are from macOS %sThis is macOS %s", recorded.UTF8String ?: "?\n", system.UTF8String);
        }
        printf("PREVIEW %s: %d pictures, %d failures\n", _failures ? "DIFFERS" : "IDENTICAL", (int)_names.count, _failures);
        return _failures ? 1 : 0;
    }

private:
    static constexpr NSString *kReferenceType = @"rgba";

    void writePng(NSBitmapImageRep *rep, NSString *title) {
        write([rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}],
              [_folder stringByAppendingPathComponent:[title stringByAppendingPathExtension:@"png"]]);
    }
    void write(NSData *data, NSString *path) {
        if ([data writeToFile:path atomically:YES]) printf("wrote %s\n", path.UTF8String);
        else fail(path.UTF8String, "not written");
    }
    void fail(const char *name, const char *what) {
        ++_failures;
        printf("FAIL %s: %s\n", name, what);
    }

    Mode _mode;
    NSString *_folder, *_references;
    NSMutableArray<NSString *> *_names = [NSMutableArray array];
    int _failures = 0;
};

#pragma mark - Layer checks and timing

// Transparent premultiplied bitmap at 2x, top-left origin like the view's
// layers; 8-bit like a layer's backing, or float. Caller releases.
CGContextRef makeContext(CGFloat w, CGFloat h, bool floatPixels = false, CGFloat scale = 2.0) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = floatPixels
        ? CGBitmapContextCreate(NULL, (size_t)(w * scale), (size_t)(h * scale), 32, 0, space,
                                kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder32Little)
        : CGBitmapContextCreate(NULL, (size_t)(w * scale), (size_t)(h * scale), 8, 0, space,
                                kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextClearRect(ctx, CGRectMake(0, 0, w * scale, h * scale));
    CGContextTranslateCTM(ctx, 0, h * scale);
    CGContextScaleCTM(ctx, scale, -scale);
    return ctx;
}

// Run `body` with `ctx` as the current (flipped) AppKit context, for the text.
template <typename F>
void withContext(CGContextRef ctx, F body) {
    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gc];
    body();
    [NSGraphicsContext restoreGraphicsState];
}

// Draw Static, Live and Overlay into separate layers, stack them the way
// the view does and compare with one Pass::All draw. Returns the largest
// difference in any channel, in 1/255 steps.
int stackDiff(CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &snap, bool floatPixels) {
    const CGRect bounds = CGRectMake(0, 0, w, h);
    CGContextRef all = makeContext(w, h, floatPixels);
    withContext(all, [&] { draw(all, bounds, s, snap, Pass::All); });
    const Pass passes[3] = { Pass::Static, Pass::Live, Pass::Overlay };
    CGContextRef stacked = makeContext(w, h, floatPixels);
    CGContextSaveGState(stacked);
    CGContextConcatCTM(stacked, CGAffineTransformInvert(CGContextGetCTM(stacked)));
    const CGRect px = CGRectMake(0, 0, CGBitmapContextGetWidth(stacked), CGBitmapContextGetHeight(stacked));
    for (Pass pass : passes) {
        CGContextRef layer = makeContext(w, h, floatPixels);
        withContext(layer, [&] { draw(layer, bounds, s, snap, pass); });
        CGImageRef img = CGBitmapContextCreateImage(layer);
        CGContextDrawImage(stacked, px, img);
        CGImageRelease(img);
        CGContextRelease(layer);
    }
    CGContextRestoreGState(stacked);
    const size_t bytes = CGBitmapContextGetBytesPerRow(all) * CGBitmapContextGetHeight(all);
    double maxDiff = 0;
    if (floatPixels) {
        const float *a = (const float *)CGBitmapContextGetData(all), *b = (const float *)CGBitmapContextGetData(stacked);
        for (size_t i = 0; i < bytes / sizeof(float); ++i) maxDiff = std::max(maxDiff, std::fabs((double)a[i] - b[i]) * 255.0);
    } else {
        const uint8_t *a = (const uint8_t *)CGBitmapContextGetData(all), *b = (const uint8_t *)CGBitmapContextGetData(stacked);
        for (size_t i = 0; i < bytes; ++i) maxDiff = std::max(maxDiff, (double)std::abs((int)a[i] - (int)b[i]));
    }
    CGContextRelease(all);
    CGContextRelease(stacked);
    return (int)std::ceil(maxDiff - 1e-3);
}

// Float pixels show whether the layers add up to the same picture; 8-bit
// layers (as on screen) also round each layer, a step or two at most.
int stackCheck(const char *name, CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &snap) {
    const int exact = stackDiff(w, h, s, snap, true);
    const int eightBit = stackDiff(w, h, s, snap, false);
    printf("%-24s max channel difference: float %d, 8-bit %d\n", name, exact, eightBit);
    return exact;
}

// Needles swinging and the LED blinking, so each frame draws something new.
Snapshot movingSnapshot(const Snapshot &base, int frame) {
    Snapshot s = base;
    for (int c = 0; c < 2; ++c) {
        const double v = 0.5 + 0.5 * std::sin(frame * 0.07 + c * 1.3);
        s.ch[c].needleDb = (float)(-20.0 + 23.0 * v);
        s.ch[c].peakDb = (float)(-12.0 + 12.5 * v);
        s.ch[c].rmsDb = s.ch[c].peakDb - 8.0f;
        s.ch[c].holdDb = s.ch[c].peakDb + 1.0f;
    }
    return s;
}

// Mean ms per frame of `pass`, cleared each frame like a layer's backing.
double timePass(CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &base, Pass pass, int frames) {
    const CGRect bounds = CGRectMake(0, 0, w, h);
    CGContextRef ctx = makeContext(w, h);
    double ms = 0;
    withContext(ctx, [&] {
        for (int f = -20; f < frames; ++f) {   // a few frames of warm-up (font caches)
            const Snapshot snap = movingSnapshot(base, f);
            const auto t0 = std::chrono::steady_clock::now();
            @autoreleasepool {
                CGContextClearRect(ctx, bounds);
                draw(ctx, bounds, s, snap, pass);
            }
            const auto t1 = std::chrono::steady_clock::now();
            if (f >= 0) ms += std::chrono::duration<double, std::milli>(t1 - t0).count();
        }
    });
    CGContextRelease(ctx);
    return ms / frames;
}

void timeCase(const char *name, CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &base) {
    const int frames = 600;
    const double all = timePass(w, h, s, base, Pass::All, frames);
    const double st = timePass(w, h, s, base, Pass::Static, frames);
    const double live = timePass(w, h, s, base, Pass::Live, frames);
    const double ov = timePass(w, h, s, base, Pass::Overlay, frames);
    printf("%-26s %4.0fx%-4.0f  all %6.3f  static %6.3f  live %6.3f  overlay %6.3f  ms\n", name, w, h, all, st, live,
           ov);
}

} // namespace

int main(int argc, const char **argv) {
    @autoreleasepool {
        const std::string mode = argc > 1 ? argv[1] : "";
        const bool stack = mode == "--stack", timing = mode == "--time";
        const bool check = mode == "--check", record = mode == "--record";
        if (!stack && !timing && argc != (check ? 4 : record ? 3 : mode[0] == '-' ? 0 : 2)) {
            fprintf(stderr, "Usage: MeterPreview <folder> | --check <references> <folder> | --record <references> | --stack | --time\n");
            return 2;
        }
        MeterEngine e;
        e.configure(EngineSettings());
        feedMusic(e, 6.0);
        Snapshot snap = e.snapshot();

        if (stack || timing) {
            DisplaySettings d;
            d.palette = darkPalette();
            DisplaySettings a = d;
            a.style = MeterStyle::Analog;
            Snapshot lit = snap, unlit = snap;
            lit.ch[0].peakDb = lit.ch[1].peakDb = -0.2f;
            unlit.ch[0].peakDb = unlit.ch[1].peakDb = -6.0f;
            Snapshot mono = lit;
            mono.channels = 1;
            mono.ch[1] = mono.ch[0];
            if (stack) {
                int worst = 0;
                auto check = [&](const char *name, CGFloat w, CGFloat h, const DisplaySettings &s, const Snapshot &sn) {
                    worst = std::max(worst, stackCheck(name, w, h, s, sn));
                };
                const FaceStyle faces[3] = { FaceStyle::Vintage, FaceStyle::Dark, FaceStyle::Theme };
                const char *faceNames[3] = { "vintage", "dark", "theme" };
                for (int i = 0; i < 3; ++i) {
                    DisplaySettings f = a;
                    f.face = faces[i];
                    std::string base = faceNames[i];
                    check((base + " pair lit").c_str(), 560, 200, f, lit);
                    check((base + " pair unlit").c_str(), 560, 200, f, unlit);
                    check((base + " stacked lit").c_str(), 260, 380, f, lit);
                    check((base + " mono").c_str(), 560, 200, f, mono);
                    DisplaySettings one = f;
                    one.needleLayout = NeedleLayout::Single;
                    check((base + " single lit").c_str(), 320, 210, one, lit);
                    check((base + " single unlit").c_str(), 320, 210, one, unlit);
                }
                DisplaySettings ppm = a;
                ppm.needle = NeedleBallistics::PpmDin;
                ppm.peakLed = false;
                check("vintage ppm no led", 560, 200, ppm, snap);
                DisplaySettings clear = a;
                clear.face = FaceStyle::Theme;
                clear.palette = lightPalette();
                clear.palette.background = 0x00000000;
                check("theme light clear bg", 560, 200, clear, lit);
                check("analog too small", 60, 30, a, lit);
                check("digital vertical", 260, 420, d, snap);
                check("digital horizontal", 760, 104, d, snap);
                printf("worst %d\n", worst);
                return worst <= 1 ? 0 : 1;
            }
            printf("ms per frame at 2x, %d frames each\n", 600);
            timeCase("digital", 260, 420, d, snap);
            timeCase("digital horizontal", 760, 104, d, snap);
            const FaceStyle faces[3] = { FaceStyle::Vintage, FaceStyle::Dark, FaceStyle::Theme };
            const char *faceNames[3] = { "vintage", "dark", "theme" };
            for (int i = 0; i < 3; ++i) {
                DisplaySettings f = a;
                f.face = faces[i];
                timeCase((std::string(faceNames[i]) + " pair").c_str(), 560, 200, f, snap);
                timeCase((std::string(faceNames[i]) + " pair large").c_str(), 1000, 360, f, snap);
            }
            DisplaySettings one = a;
            one.needleLayout = NeedleLayout::Single;
            timeCase("vintage single", 320, 210, one, snap);
            timeCase("vintage stacked", 260, 380, a, snap);
            return 0;
        }
        Gallery gallery(check ? Gallery::Mode::Check : record ? Gallery::Mode::Record : Gallery::Mode::Write,
                        [NSString stringWithUTF8String:check ? argv[3] : record ? "" : argv[1]],
                        [NSString stringWithUTF8String:check || record ? argv[2] : ""]);

        // Show a latched clip on one side so its look gets checked too.
        Snapshot clipped = snap;
        clipped.ch[1].clip = true;
        clipped.ch[1].maxDb = 0.4f;

        DisplaySettings d;
        d.palette = darkPalette();
        gallery.add("digital_vertical_dark", 260, 420, d, clipped);
        gallery.add("digital_horizontal_dark", 760, 104, d, snap);
        gallery.add("digital_small_dark", 120, 200, d, snap);

        DisplaySettings seg = d;
        seg.segments = true;
        seg.scale = ScaleType::K14;
        seg.barMode = BarMode::PeakAndRms;
        gallery.add("digital_k14_segments", 260, 420, seg, snap);

        // A shipped theme, dark colours, as the component would load it.
        DisplaySettings amber = d;
        for (int i = 0; i < kMeterThemeCount; ++i) {
            if (std::string(kMeterThemes[i].name) != "P3 amber") continue;
            const uint32_t *c = kMeterThemes[i].dark;
            amber.palette.background = c[0]; amber.palette.text = c[1]; amber.palette.safe = c[2];
            amber.palette.warn = c[3]; amber.palette.over = c[4]; amber.palette.loudness = c[5];
        }
        amber.segments = true;
        gallery.add("digital_p3_amber", 260, 420, amber, clipped);

        DisplaySettings big = d;
        big.textScale = 1.4;
        gallery.add("digital_text_large", 260, 420, big, clipped);
        gallery.add("digital_text_large_horizontal", 760, 120, big, snap);

        DisplaySettings deep = d;
        deep.floorDb = -120;
        gallery.add("digital_range_120", 260, 420, deep, snap);

        DisplaySettings light = d;
        light.palette = lightPalette();
        gallery.add("digital_vertical_light", 260, 420, light, snap);
        gallery.add("digital_horizontal_light", 760, 104, light, clipped);

        DisplaySettings a = d;
        a.style = MeterStyle::Analog;
        gallery.add("analog_pair_vintage", 560, 200, a, snap);
        a.face = FaceStyle::Dark;
        gallery.add("analog_pair_dark", 560, 200, a, snap);
        a.face = FaceStyle::Vintage;
        a.needleLayout = NeedleLayout::Single;
        gallery.add("analog_single_vintage", 320, 210, a, snap);
        a.face = FaceStyle::Theme;
        a.needleLayout = NeedleLayout::Auto;
        gallery.add("analog_stacked_theme", 260, 380, a, snap);

        // What the pictures above leave out, in small panels.
        Snapshot mono = snap;
        mono.channels = 1;
        mono.ch[1] = mono.ch[0];
        Snapshot resting;
        Snapshot inverted = snap;
        inverted.correlation = -0.6f;
        inverted.balanceDb = 6.0f;
        inverted.truePeakMaxDb = -0.4f;
        DisplaySettings bare = d;
        bare.showReadouts = bare.showLoudness = bare.showCorrelation = bare.showBalance = false;
        bare.barMode = BarMode::Peak;
        bare.spacing = ScaleSpacing::Linear;
        gallery.add("digital_bare_peak_linear", 120, 220, bare, clipped);
        DisplaySettings k20 = d;
        k20.scale = ScaleType::K20;
        k20.barMode = BarMode::Rms;
        k20.truePeak = false;
        gallery.add("digital_k20_rms", 200, 260, k20, inverted);
        gallery.add("digital_mono", 200, 260, d, mono);
        gallery.add("digital_resting", 200, 260, d, resting);
        // Glass: no background colour, in both appearances.
        DisplaySettings glass = seg;
        glass.scale = ScaleType::K12;
        glass.palette.background = 0;
        gallery.add("digital_glass_segments_dark", 200, 260, glass, snap);
        glass.palette = lightPalette();
        glass.palette.background = 0;
        gallery.add("digital_glass_segments_light", 200, 260, glass, snap);

        Snapshot lit = snap;
        lit.ch[0].peakDb = lit.ch[1].peakDb = -0.2f;
        DisplaySettings needle = d;
        needle.style = MeterStyle::Analog;
        Snapshot monoLit = lit;
        monoLit.channels = 1;
        monoLit.ch[1] = monoLit.ch[0];
        gallery.add("analog_mono_lit", 150, 100, needle, monoLit);
        needle.needleLayout = NeedleLayout::Pair;
        needle.needle = NeedleBallistics::PpmDin;
        needle.referenceDbfs = -9.0;
        gallery.add("analog_ppm_lit", 240, 90, needle, lit);
        needle.peakLed = false;
        needle.face = FaceStyle::Theme;
        needle.palette = lightPalette();
        needle.palette.background = 0;
        gallery.add("analog_glass_light_no_led", 240, 90, needle, snap);
        needle.face = FaceStyle::Dark;
        needle.needleLayout = NeedleLayout::Single;
        gallery.add("analog_single_dark", 150, 100, needle, snap);
        gallery.add("analog_too_small", 60, 30, needle, lit);

        // Settings away from their defaults. Each of the four parts is on in
        // another set of pictures, so that no switch can stand for another.
        DisplaySettings across = d;
        across.orientation = Orientation::Horizontal;
        across.segments = true;
        across.loudnessTarget = -23.0;   // below M and S
        across.showCorrelation = across.showBalance = false;
        gallery.add("digital_forced_horizontal_target_23", 440, 320, across, snap);   // wide enough for the side column
        DisplaySettings upright = d;
        upright.orientation = Orientation::Vertical;
        upright.showLoudness = upright.showBalance = false;
        gallery.add("digital_forced_vertical_correlation", 260, 150, upright, snap);
        Snapshot between = snap;
        between.ch[0].peakDb = -3.0f;    // over this LED threshold, under the default one
        between.ch[1].peakDb = -8.0f;
        DisplaySettings ppm = d;
        ppm.style = MeterStyle::Analog;
        ppm.peakLedDbfs = -6.0;
        ppm.needleLayout = NeedleLayout::Pair;
        ppm.needle = NeedleBallistics::PpmBbc;
        gallery.add("analog_ppm_bbc_led_6", 200, 70, ppm, between);
        ppm.needleLayout = NeedleLayout::Single;
        ppm.needle = NeedleBallistics::PpmNordic;
        gallery.add("analog_ppm_nordic_single", 110, 74, ppm, between);
        // Stereo rows in the colours between the ones above, and numbers
        // shrunk to thin bars.
        Snapshot weak = clipped;
        weak.correlation = 0.1f;
        weak.balanceDb = -2.0f;
        DisplaySettings thin = d;
        thin.showLoudness = false;
        thin.textScale = 1.4;
        gallery.add("digital_thin_weak_correlation", 60, 200, thin, weak);
        return gallery.finish();
    }
}
