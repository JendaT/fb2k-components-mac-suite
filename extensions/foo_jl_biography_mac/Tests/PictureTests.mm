//
//  PictureTests.mm
//  foo_jl_biography_mac
//
//  Pictures loaded through the Mac's network and files, with a server in the test. The kept files are in a temporary folder.
//

#import <Cocoa/Cocoa.h>
#import "../src/Core/ArtistImageCache.h"
#import "Bridge.h"
#import "FakeServer.h"
#include "../src/Core/BiographyServices.h"
#include "biography/BiographySettings.h"
#include "biography/CacheKeys.h"

jl::SettingsStore &jl::biography::settings() {
    static jl::SettingsStore &store = *jl::makeMemorySettings().release();
    return store;
}

static NSString *kept(NSString *folder, const std::string &name) {
    return [NSString stringWithFormat:@"%@/Caches/foo_jl_biography/%@/%@", g_folder, folder, jl::ns(name)];
}

static BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }

static NSData *png(int width, int height) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(nullptr, width, height, 8, width * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(c, 0.2, 0.4, 0.6, 1);
    CGContextFillRect(c, CGRectMake(0, 0, width, height));
    CGImageRef image = CGBitmapContextCreateImage(c);
    NSData *data = [[[NSBitmapImageRep alloc] initWithCGImage:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CGImageRelease(image);
    CGContextRelease(c);
    CGColorSpaceRelease(space);
    return data;
}

static NSString *shown(NSImage *image) { return image ? NSStringFromSize(image.size) : @"none"; }
static NSURL *picture(NSString *name) { return [NSURL URLWithString:[@"https://img.example/" stringByAppendingString:name]]; }

static NSArray<NSString *> *loaded(ArtistImageCache *cache, NSArray<NSURL *> *urls, ArtistImageCacheSize size) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSURL *url in urls) {
        [cache loadImageFromURL:url size:size completion:^(NSImage *image, ArtistImageOutcome outcome) {
            check(NSThread.isMainThread, @"pictures come on the main thread");
            check((image != nil) == (outcome == ArtistImageOutcomeThere), @"an image or a reason");
            [out addObject:shown(image)];
        }];
    }
    check(out.count == 0, @"never inside the call");
    waitUntil(^BOOL { return out.count == urls.count; }, @"pictures");
    [out sortUsingSelector:@selector(compare:)];                   // two downloads end in any order
    return out;
}

static void testPictures() {
    ArtistImageCache *cache = [[ArtistImageCache alloc] init];
    NSURL *wide = picture(@"wide.png"), *small = picture(@"small%20one.png");
    serve(@{@"wide.png": @{@"body": png(3000, 750)}, @"small one.png": @{@"body": png(60, 40)}, @"odd.png": @{@"status": @404, @"body": png(30, 20)},
            @"text.png": @{@"body": @"<html>"}, @"broken.png": @{@"failure": @(-1004)}});

    same(shown([cache cachedImageForURL:wide size:ArtistImageCacheSizeThumbnail]), @"none", @"not there yet");
    same(loaded(cache, @[wide, wide, small, wide], ArtistImageCacheSizeThumbnail), (@[@"{480, 120}", @"{480, 120}", @"{480, 120}", @"{60, 40}"]), @"thumbnails");
    same(asked(), @"small one.png wide.png", @"one request for those who wait for the same");
    same(shown([cache cachedImageForURL:wide size:ArtistImageCacheSizeThumbnail]), @"{480, 120}", @"it is there now");
    same(shown([cache cachedImageForURL:wide size:ArtistImageCacheSizeFull]), @"none", @"but not in full size");
    same(loaded(cache, @[wide], ArtistImageCacheSizeFull), @[@"{2048, 512}"], @"full size");
    same(loaded(cache, @[wide], ArtistImageCacheSizeThumbnail), @[@"{480, 120}"], @"from memory");
    same(asked(), @"small one.png wide.png wide.png", @"nothing is asked for twice");

    NSString *thumbnail = kept(@"images", jl::biography::imageFileName("https://img.example/wide.png", true));
    NSString *full = kept(@"images", jl::biography::imageFileName("https://img.example/wide.png", false));
    NSString *escaped = kept(@"images", jl::biography::imageFileName("https://img.example/small%20one.png", true));
    waitUntil(^BOOL { return exists(thumbnail) && exists(full) && exists(escaped); }, @"files");
    pause_(0.2);                                                   // until they are written
    NSData *file = [NSData dataWithContentsOfFile:thumbnail];
    check(file.length > 8 && memcmp(file.bytes, "\x89PNG", 4) == 0, @"files are PNG");
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:file];
    check(rep.pixelsWide == 480 && rep.pixelsHigh == 120, @"in the size of their kind");

    // The next start of foobar2000.
    ArtistImageCache *next = [[ArtistImageCache alloc] init];
    serve(@{});
    same(shown([next cachedImageForURL:wide size:ArtistImageCacheSizeFull]), @"none", @"the disk isn't read at once");
    same(loaded(next, @[wide], ArtistImageCacheSizeFull), @[@"{2048, 512}"], @"but in the background");
    same(loaded(next, @[wide, small], ArtistImageCacheSizeThumbnail), (@[@"{480, 120}", @"{60, 40}"]), @"the same for those that are loaded");
    same(asked(), @"", @"without a request");
    [NSFileManager.defaultManager removeItemAtPath:full error:nil];
    same(shown([next cachedImageForURL:wide size:ArtistImageCacheSizeFull]), @"{2048, 512}", @"then it is in memory");

    [@"damaged" writeToFile:full atomically:YES encoding:NSUTF8StringEncoding error:nil];
    serve(@{@"wide.png": @{@"body": png(100, 100)}, @"odd.png": @{@"status": @404, @"body": png(30, 20)}, @"text.png": @{@"body": @"<html>"},
            @"broken.png": @{@"failure": @(-1004)}});
    ArtistImageCache *third = [[ArtistImageCache alloc] init];
    same(loaded(third, @[wide], ArtistImageCacheSizeFull), @[@"{100, 100}"], @"a damaged file is replaced");
    same(asked(), @"wide.png", @"by a new download");

    NSArray *none = @[@"none"];
    same(loaded(third, @[picture(@"text.png")], ArtistImageCacheSizeFull), none, @"what isn't a picture");
    same(loaded(third, @[picture(@"broken.png")], ArtistImageCacheSizeFull), none, @"no connection");
    same(loaded(third, @[picture(@"odd.png")], ArtistImageCacheSizeFull), none, @"a picture of a page that isn't there");
    same(loaded(third, @[picture(@"text.png")], ArtistImageCacheSizeFull), none, @"a failure isn't remembered");
    same(asked(), @"broken.png odd.png text.png text.png wide.png", @"so it is asked for again");
    pause_(0.2);
    check(!exists(kept(@"images", jl::biography::imageFileName("https://img.example/text.png", false))), @"nor kept");
    serve(@{});
    for (NSString *refused in @[@"file:///etc/hosts", @"HTTPS://img.example/a.png", @"ftp://img.example/a.png", @"a.png"]) {
        same(loaded(third, @[[NSURL URLWithString:refused]], ArtistImageCacheSizeFull), none, refused);
    }
    same(asked(), @"", @"only http and https are asked");

    serve(@{@"ahead.png": @{@"body": png(10, 10)}, @"plain.png": @{@"body": png(20, 10)}});
    [third prefetchImages:@[picture(@"ahead.png"), wide, [NSURL URLWithString:@"http://img.example/plain.png"]] size:ArtistImageCacheSizeFull];
    waitUntil(^BOOL { return [third cachedImageForURL:picture(@"ahead.png") size:ArtistImageCacheSizeFull] != nil
                             && [third cachedImageForURL:[NSURL URLWithString:@"http://img.example/plain.png"] size:ArtistImageCacheSizeFull] != nil; },
              @"pictures loaded ahead");
    same(asked(), @"ahead.png plain.png", @"only what isn't there");
}

/// The setting is the folder's limit, from the start and as it changes.
static void testLimit() {
    NSString *(^file)(NSString *) = ^(NSString *name) { return kept(@"images", jl::str(name)); };
    void (^make)(NSString *, int, off_t) = ^(NSString *name, int age, off_t megabytes) {
        [NSData.data writeToFile:file(name) atomically:YES];
        truncate(file(name).fileSystemRepresentation, megabytes << 20);   // takes no room
        [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-age]} ofItemAtPath:file(name) error:nil];
    };
    [NSFileManager.defaultManager removeItemAtPath:kept(@"images", "") error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:kept(@"images", "") withIntermediateDirectories:YES attributes:nil error:nil];
    pause_(0.2);                                                   // the pictures of before may still be written
    make(@"oldest_full", 300, 150);
    make(@"older_full", 200, 150);
    make(@"new_full", 100, 90);
    jl::biography::settings().setInt(jl::biography::kKeyPictureLimit, 500);
    ArtistImageCache *cache = [[ArtistImageCache alloc] init];
    check(cache.bytesOnDisk >> 20 == 390 && exists(file(@"oldest_full")), @"more than the usual limit");
    jl::biography::settings().setInt(jl::biography::kKeyPictureLimit, 100);
    jl::biography::settingsChanged().notify({nullptr, {jl::biography::kKeyPictureLimit}});
    check(cache.bytesOnDisk >> 20 == 90 && exists(file(@"new_full")), @"a smaller one holds at once");
    [cache clear];
    check(cache.bytesOnDisk == 0 && !exists(file(@"new_full")), @"cleared");
}

int main() {
    @autoreleasepool {
        startServer();
        testPictures();
        testLimit();
        [NSFileManager.defaultManager removeItemAtPath:g_folder error:nil];
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
