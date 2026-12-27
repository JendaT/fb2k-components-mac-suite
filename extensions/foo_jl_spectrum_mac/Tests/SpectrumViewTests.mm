//
//  SpectrumViewTests.mm
//  foo_jl_spectrum_mac
//
//  The panel's view, pixel for pixel, against Tests/fixtures/pictures. The
//  letters are those of the system, so on another macOS than the one in
//  system.txt the pictures are drawn but not compared.
//  JL_RECORD=1 writes the pictures again: only after a change that is meant to
//  show. JL_PICTURES=<folder> writes them there as PNG files, to look at.
//  JL_TIME=1 times the drawing.
//
// TEST_DEPS: src/UI/SpectrumView.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacCanvas.mm ../../shared/mac/MacText.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore

#include <algorithm>
#include <cstdlib>
#include "SceneView.h"
#include "common/tests/Check.h"

namespace {

NSString *const kFolder = [[@(__FILE__) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"fixtures/pictures"];

NSString *fileOf(const scenes::Scene &scene) {
    NSString *name = [[@(scene.name.c_str()) stringByReplacingOccurrencesOfString:@"," withString:@""] stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    return [kFolder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"rgba"]];
}

NSData *pixelsOf(CGContextRef context) {
    return [NSData dataWithBytes:CGBitmapContextGetData(context) length:CGBitmapContextGetBytesPerRow(context) * CGBitmapContextGetHeight(context)];
}

void savePng(CGContextRef context, NSString *path) {
    CGImageRef image = CGBitmapContextCreateImage(context);
    [[[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    CGImageRelease(image);
}

}

TEST(picturesAsRecorded) {
    const bool record = std::getenv("JL_RECORD") != nullptr;
    const char *folder = std::getenv("JL_PICTURES");
    NSString *system = NSProcessInfo.processInfo.operatingSystemVersionString;
    NSString *systemFile = [kFolder stringByAppendingPathComponent:@"system.txt"];
    if (record) {
        [NSFileManager.defaultManager createDirectoryAtPath:kFolder withIntermediateDirectories:YES attributes:nil error:nil];
        [system writeToFile:systemFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    NSString *recordedOn = [NSString stringWithContentsOfFile:systemFile encoding:NSUTF8StringEncoding error:nil];
    CHECK(recordedOn != nil);
    const bool compare = [recordedOn isEqualToString:system];
    if (!compare) printf("  The pictures are from macOS %s, this is %s: not compared\n", recordedOn.UTF8String ?: "?", system.UTF8String);

    int pictures = 0;
    for (const scenes::Scene &scene : scenes::all()) @autoreleasepool {
        if (!scene.picture && !folder) continue;
        CGContextRef context = newContext(scene);
        drawInto(context, viewOf(scene), scene.hostIsDark);
        NSData *pixels = pixelsOf(context);
        if (folder) savePng(context, [[@(folder) stringByAppendingPathComponent:fileOf(scene).lastPathComponent] stringByAppendingPathExtension:@"png"]);
        CGContextRelease(context);
        if (!scene.picture) continue;
        ++pictures;
        if (record) [[pixels compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:nil] writeToFile:fileOf(scene) atomically:YES];
        NSData *reference = [[NSData dataWithContentsOfFile:fileOf(scene)] decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:nil];
        CHECK_EQ(reference.length, pixels.length);
        if (!compare || reference.length != pixels.length) continue;
        int differ = 0, most = 0;
        const auto *a = (const uint8_t *)pixels.bytes, *b = (const uint8_t *)reference.bytes;
        for (NSUInteger i = 0; i < pixels.length; ++i) {
            differ += a[i] != b[i];
            most = std::max(most, std::abs(a[i] - b[i]));
        }
        CHECK_EQ(differ, 0);
        if (differ) printf("  %s: %d bytes differ, by up to %d\n", scene.name.c_str(), differ, most);
    }
    CHECK_EQ(pictures, 14);
}

// How often a panel redraws, and nothing else, decides what it costs: the time of one drawing.
TEST(drawingTime) {
    CHECK(true);
    if (!std::getenv("JL_TIME")) return;
    struct Load { const char *name; std::vector<std::pair<std::string, std::int64_t>> settings; int count; };
    for (const Load &load : {Load{"curve as installed", {}, 1000}, Load{"curve filled, side", {{"curve_style", 0}, {"stereo_mode", 1}}, 1000},
                             Load{"bars gradient", {{"draw_mode", 0}}, 500}, Load{"bars solid", {{"draw_mode", 0}, {"bar_style", 0}}, 500},
                             Load{"bars spectrum", {{"draw_mode", 0}, {"bar_style", 2}}, 500},
                             Load{"bars solid, 31", {{"draw_mode", 0}, {"bar_style", 0}}, 31},
                             Load{"LED bars solid, 31", {{"draw_mode", 0}, {"bar_style", 0}, {"led_segments", 1}}, 31},
                             Load{"LED bars solid", {{"draw_mode", 0}, {"bar_style", 0}, {"led_segments", 1}}, 500},
                             Load{"LED bars gradient", {{"draw_mode", 0}, {"led_segments", 1}}, 500}}) @autoreleasepool {
        scenes::Scene scene{.name = load.name, .size = {1000, 400}, .settings = load.settings, .count = load.count, .mouse = jl::Point{400, 200},
                            .side = load.settings.size() == 2 && load.settings[1].first == "stereo_mode"};
        SceneView *view = viewOf(scene);
        CGContextRef context = newContext(scene);
        std::vector<double> times;
        for (int i = 0; i < 40; ++i) @autoreleasepool {
            const uint64_t start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
            drawInto(context, view, false);
            times.push_back((clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6);
        }
        CGContextRelease(context);
        std::sort(times.begin(), times.end());
        printf("  %-22s median %.3f ms, 10%% %.3f ms\n", load.name, times[20], times[4]);
    }
}
