//
//  ArtCacheTests.mm
//  foo_jl_tidal_mac
//
//  The browser's pictures: what is asked of TIDAL's image server, how often,
//  and what the callers get. The server is a stub.
//

#include "TestHarness.h"
#import "StubURLProtocol.h"
#import "../src/UI/TidalAlbumArtCache.h"
#include "tidal/TidalLog.h"
#include <objc/runtime.h>
#include <mutex>
#include <vector>

using jl::tidal::ArtKind;

static std::mutex g_logMutex;
static std::vector<std::string> g_log;
static bool logged(const std::string &wanted) {
    const std::lock_guard lock(g_logMutex);
    return std::find(g_log.begin(), g_log.end(), "[Tidal] " + wanted) != g_log.end();
}

static NSURLSessionConfiguration *g_configuration;
static JLTidalAlbumArtCache *newCache(void) { return [[JLTidalAlbumArtCache alloc] init]; }

/// A picture of 3 x 2.
static NSData *picture(void) {
    NSBitmapImageRep *const rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:3 pixelsHigh:2 bitsPerSample:8 samplesPerPixel:4
                                                                            hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}
static StubReply *answer(NSInteger status, NSData *body) {
    StubReply *const reply = [StubReply status:status json:nil];
    reply.body = body;
    return reply;
}

static Outcome *load(JLTidalAlbumArtCache *cache, NSString *coverID, NSInteger size, ArtKind kind = ArtKind::Album) {
    Outcome *const outcome = [Outcome new];
    [cache loadImageForCoverID:coverID size:size kind:kind completion:^(NSImage *image) { [outcome record:image error:nil]; }];
    return outcome;
}
static bool answered(Outcome *outcome) { return waitUntil(10, ^BOOL { return outcome.calls > 0; }); }
static std::string asked(void) {
    std::string out;
    for (NSURL *url in StubURLProtocol.requests) out += (out.empty() ? "" : " ") + std::string([url.absoluteString stringByReplacingOccurrencesOfString:@"https://resources.tidal.com/images/" withString:@""].UTF8String);
    return out;
}

static void testSizes(void) {
    [StubURLProtocol resetWithResponder:^(NSURLRequest *, NSInteger) { return answer(404, nil); }];
    JLTidalAlbumArtCache *const cache = newCache();
    const std::pair<NSInteger, ArtKind> all[] = {
        {1, ArtKind::Album},     {80, ArtKind::Album},    {81, ArtKind::Album},   {320, ArtKind::Album},   {321, ArtKind::Album},
        {641, ArtKind::Album},   {751, ArtKind::Album},   {1081, ArtKind::Album}, {9999, ArtKind::Album},  {80, ArtKind::Artist},
        {161, ArtKind::Artist},  {321, ArtKind::Artist},  {481, ArtKind::Artist}, {80, ArtKind::Playlist}, {500, ArtKind::Playlist}};
    const char *const sizes[] = {"80", "80", "160", "320", "640", "750", "1080", "1280", "1280", "160", "320", "640", "750", "160", "750"};
    std::string wanted;
    int i = 0;
    for (const auto &[size, kind] : all) {
        CHECK(answered(load(cache, [NSString stringWithFormat:@"a%d-b", i], size, kind)), "answered");
        wanted += (i ? " a" : "a") + std::to_string(i) + "/b/" + sizes[i] + "x" + sizes[i] + ".jpg";
        ++i;
    }
    CHECK(asked() == wanted, "the sizes TIDAL has: %s", asked().c_str());
}

static void testJoined(void) {
    [StubURLProtocol resetWithResponder:^(NSURLRequest *, NSInteger) { return [StubReply hang]; }];
    JLTidalAlbumArtCache *const cache = newCache();
    Outcome *const first = load(cache, @"c-1", 80), *const second = load(cache, @"c-1", 40), *const other = load(cache, @"c-1", 80, ArtKind::Artist);
    CHECK(waitUntil(10, ^BOOL { return StubURLProtocol.requests.count == 2; }), "two sizes asked for");
    CHECK([cache cachedImageForCoverID:@"c-1" size:80 kind:ArtKind::Album] == nil, "nothing yet");
    [StubURLProtocol releaseHungWithStatus:404 json:nil];
    CHECK(answered(first) && answered(second) && answered(other), "all answered");
    CHECK(first.value == nil && second.value == nil && first.onMain && second.onMain, "without a picture, on the main thread");

    // A failure is remembered, and nobody hears of it again.
    Outcome *const again = load(cache, @"c-1", 80);
    spin(0.05);
    CHECK_EQ(again.calls, 0, "no answer");
    CHECK_EQ((int)StubURLProtocol.requests.count, 2, "no request");
}

static void testKept(void) {
    NSData *const body = picture();
    [StubURLProtocol resetWithResponder:^(NSURLRequest *, NSInteger) { return answer(200, body); }];
    JLTidalAlbumArtCache *const cache = newCache();
    Outcome *const first = load(cache, @"c-1", 160);
    CHECK(answered(first) && first.onMain, "answered");
    NSImage *const image = first.value;
    CHECK(image && image.size.width == 3 && image.size.height == 2, "the picture");
    CHECK([cache cachedImageForCoverID:@"c-1" size:100 kind:ArtKind::Album] == image, "kept");
    CHECK([cache cachedImageForCoverID:@"c-1" size:80 kind:ArtKind::Artist] == image, "kept in the size that artists have");
    CHECK([cache cachedImageForCoverID:@"c-1" size:80 kind:ArtKind::Album] == nil && [cache cachedImageForCoverID:@"" size:160 kind:ArtKind::Album] == nil, "only in its size");
    Outcome *const second = load(cache, @"c-1", 80, ArtKind::Playlist);
    CHECK_EQ(second.calls, 0, "never before the call returns");
    CHECK(answered(second) && second.value == image, "the kept one, for another kind too");
    CHECK_EQ((int)StubURLProtocol.requests.count, 1, "one request");
    CHECK(logged("AlbumArtCache: loading https://resources.tidal.com/images/c/1/160x160.jpg"), "logged");
}

static void testNoPicture(void) {
    [StubURLProtocol resetWithResponder:^(NSURLRequest *, NSInteger index) {
        if (index == 0) return answer(200, [@"no picture" dataUsingEncoding:NSUTF8StringEncoding]);
        if (index == 1) return answer(206, picture());
        return [StubReply failWithCode:NSURLErrorTimedOut];
    }];
    JLTidalAlbumArtCache *const cache = newCache();
    for (NSString *coverID in @[@"d-1", @"d-2", @"d-3"]) {
        Outcome *const outcome = load(cache, coverID, 80);
        CHECK(answered(outcome) && outcome.value == nil, "%s: no picture", coverID.UTF8String);
    }
    bool isErrorLogged = false;
    {
        const std::lock_guard lock(g_logMutex);
        for (const std::string &line : g_log) isErrorLogged = isErrorLogged || line.starts_with("[Tidal] AlbumArtCache: download error: ");
    }
    CHECK(isErrorLogged, "the error is logged");

    // An id that can't be one isn't remembered: each call is answered.
    for (NSString *coverID in @[@"", @"../x", @"../x"]) {
        Outcome *const outcome = load(cache, coverID, 80);
        CHECK_EQ(outcome.calls, 0, "never before the call returns");
        CHECK(answered(outcome) && outcome.value == nil && outcome.onMain, "'%s': no picture", coverID.UTF8String);
    }
    CHECK(logged("Invalid cover ID rejected: ../x"), "logged");
    CHECK_EQ((int)StubURLProtocol.requests.count, 3, "nor asked for");
}

int main() {
    @autoreleasepool {
        jl::tidal::debugLoggingCacheRef() = true;
        jl::tidal::setLogBackend([](jl::tidal::LogLevel, const char *message) {
            const std::lock_guard lock(g_logMutex);
            g_log.push_back(message);
        });
        const Method method = class_getClassMethod(NSURLSessionConfiguration.class, @selector(ephemeralSessionConfiguration));
        using Make = NSURLSessionConfiguration *(*)(id, SEL);
        const Make original = reinterpret_cast<Make>(method_getImplementation(method));
        method_setImplementation(method, imp_implementationWithBlock(^(id type) {
            g_configuration = original(type, @selector(ephemeralSessionConfiguration));
            g_configuration.protocolClasses = @[StubURLProtocol.class];
            return g_configuration;
        }));

        testSizes();
        CHECK(g_configuration.timeoutIntervalForRequest == 15 && g_configuration.timeoutIntervalForResource == 30, "15 and 30 seconds");
        CHECK_EQ((int)g_configuration.HTTPMaximumConnectionsPerHost, 4, "four at once");
        testJoined();
        testKept();
        testNoPicture();
        jl::tidal::setLogBackend(nullptr);
    }
    return testHarnessFinish("ArtCache");
}
