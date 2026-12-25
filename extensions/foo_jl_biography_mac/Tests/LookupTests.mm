//
//  LookupTests.mm
//  foo_jl_biography_mac
//
//  A biography, a gallery and its pictures looked up through the Mac's network and files, with a server in the test. The
//  database and the kept files are in a temporary folder.
//

#import <Cocoa/Cocoa.h>
#import "../src/Core/ArtistImageCache.h"
#import "../src/API/BiographySources.h"
#import "../src/Core/BiographyServices.h"
#import "Bridge.h"
#import "FakeServer.h"
#include "biography/CacheKeys.h"
#include "biography/GalleryLookup.h"

using jl::ErrorKind, jl::biography::GalleryLookup;

static NSString *kept(NSString *folder, const std::string &name) {
    return [NSString stringWithFormat:@"%@/Caches/foo_jl_biography/%@/%@", g_folder, folder, jl::ns(name)];
}

static BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }

#pragma mark - Biographies

/// "artist | id | text | source | flags", or the error's kind and message, for each answer in the order they came.
static NSMutableArray<NSString *> *g_answers;

static void lookUp(NSString *artist, BOOL force) {
    jl::biography::biographyLookup()->start(jl::str(artist), force, [](const jl::Result<jl::biography::Biography> &answer) {
        check(NSThread.isMainThread, @"answers come on the main thread");
        if (!answer) {
            const ErrorKind kind = answer.error().kind;
            check(kind == ErrorKind::Cancelled || kind == ErrorKind::NotFound || kind == ErrorKind::Unreachable, @"the errors a panel knows");
            [g_answers addObject:[NSString stringWithFormat:@"%d: %@", kind == ErrorKind::Cancelled ? 1 : kind == ErrorKind::NotFound ? 2 : 3,
                                  jl::ns(answer.error().message)]];
            return;
        }
        const auto &b = answer.value();
        [g_answers addObject:[NSString stringWithFormat:@"%@ | %@ | %@ | %d%@%@", jl::ns(b.artistName), b.mbid ? jl::ns(*b.mbid) : @"-",
                              b.biography ? jl::ns(*b.biography) : @"-", (int)b.source, b.fromCache ? @" kept" : @"", b.stale ? @" stale" : @""]];
    });
}

static NSString *found(NSString *artist, BOOL force) {
    g_answers = [NSMutableArray array];
    lookUp(artist, force);
    check(g_answers.count == 0, @"never answered inside the call");
    waitUntil(^BOOL { return g_answers.count > 0; }, artist);
    return g_answers[0];
}

static void testBiographies() {
    serve(@{});
    same(found(@"", NO), @"2: Artist name is required", @"without a name");
    same(asked(), @"", @"nobody is asked for it");

    // The whole way: Last.fm knows neither an id nor a text.
    serve(@{@"lastfm": lastFm(@"Quiet Harbour", @"", @""),
            @"id": @{@"body": [NSString stringWithFormat:@R"({"artists": [{"id": "%@", "name": "Quiet Harbour", "score": 100}]})", kId]},
            @"links": @{@"body": @R"({"relations": [{"type": "wikidata", "url": {"resource": "https://www.wikidata.org/wiki/Q1"}}]})"},
            @"wikidata": @{@"body": @R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": "Quiet Harbour"}}}}})"},
            @"wikipedia": @{@"body": @R"({"type": "standard", "extract": "A band."})"}});
    NSString *whole = [NSString stringWithFormat:@"Quiet Harbour | %@ | A band. | 2", kId];
    same(found(@"quiet HARBOUR", NO), whole, @"id and text come from elsewhere");
    same(asked(), @"id lastfm links wikidata wikipedia", @"all are asked");
    serve(@{});
    same(found(@"Quiet Harbour", NO), [whole stringByAppendingString:@" kept"], @"then it is kept under the name that was asked for");
    same(asked(), @"", @"and nobody is asked");

    // Last.fm fails.
    serve(@{@"lastfm": kFailed});
    same(found(@"Loud Mountain", NO), @"3: HTTP 500", @"nothing is kept");
    same(found(@"Quiet Harbour", YES), [whole stringByAppendingString:@" kept"], @"asked again on purpose: what is kept will do, though it is fresh");
    execute(@"UPDATE artists SET cached_at = 1600000000 WHERE artist_name = 'quiet harbour'");
    same(found(@"Quiet Harbour", NO), [whole stringByAppendingString:@" kept stale"], @"an old one is better than nothing");
    same(asked(), @"lastfm lastfm lastfm", @"but Last.fm is asked first");

    // And answers again. With id and text nobody else is asked, and nothing is kept of the old one.
    serve(@{@"lastfm": lastFm(@"Quiet Harbour", @"aabbccdd-1111-2222-3333-444455556666", @"New.")});
    NSString *renewed = @"Quiet Harbour | aabbccdd-1111-2222-3333-444455556666 | New. | 1";
    same(found(@"Quiet Harbour", NO), renewed, @"an old one is replaced");
    same(asked(), @"lastfm", @"by Last.fm's alone");
    same(found(@"Quiet Harbour", NO), [renewed stringByAppendingString:@" kept"], @"for good");
}

/// A known defect: what is missing because a service failed is stored as missing.
static void testHalfFoundIsKept() {
    serve(@{@"lastfm": lastFm(@"Half Known", @"", @""), @"id": kFailed});
    same(found(@"Half Known", NO), @"Half Known | - | - | 1", @"MusicBrainz fails");
    same(asked(), @"id lastfm", @"without an id nobody else is asked");
    serve(@{});
    same(found(@"Half Known", NO), @"Half Known | - | - | 1 kept", @"the next time nothing is asked");
    same(asked(), @"", @"for a week");
}

/// One lookup at a time, also if two panels ask.
static void testNextLookupCancels() {
    serve(@{@"lastfm": @{@"hold": @YES}});
    g_answers = [NSMutableArray array];
    lookUp(@"First", NO);
    waitUntil(^BOOL { return [asked() isEqual:@"lastfm"]; }, @"the first request");
    serve(@{@"lastfm": lastFm(@"Second", kId, @"Two.")});
    lookUp(@"Second", NO);
    waitUntil(^BOOL { return g_answers.count == 2; }, @"both answers");
    [g_answers sortUsingSelector:@selector(compare:)];
    same(g_answers, (@[@"1: Request cancelled", [NSString stringWithFormat:@"Second | %@ | Two. | 1", kId]]), @"the first ends as cancelled");

    serve(@{@"lastfm": @{@"hold": @YES}});
    g_answers = [NSMutableArray array];
    lookUp(@"Third", NO);
    lookUp(@"", NO);                                               // doesn't disturb the one before
    waitUntil(^BOOL { return g_answers.count == 1 && asked().length > 0; }, @"the one without a name");
    pause_(0.2);
    same(g_answers, @[@"2: Artist name is required"], @"the one before goes on");
    jl::biography::biographyLookup()->cancel();
    jl::biography::biographyLookup()->cancel();
    waitUntil(^BOOL { return g_answers.count == 2; }, @"the cancelled one");
    same(g_answers[1], @"1: Request cancelled", @"cancelled by hand");
}

#pragma mark - Pictures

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
    same(loaded(cache, @[wide, wide, small, wide], ArtistImageCacheSizeThumbnail), (@[@"{200, 50}", @"{200, 50}", @"{200, 50}", @"{60, 40}"]), @"thumbnails");
    same(asked(), @"small one.png wide.png", @"one request for those who wait for the same");
    same(shown([cache cachedImageForURL:wide size:ArtistImageCacheSizeThumbnail]), @"{200, 50}", @"it is there now");
    same(shown([cache cachedImageForURL:wide size:ArtistImageCacheSizeFull]), @"none", @"but not in full size");
    same(loaded(cache, @[wide], ArtistImageCacheSizeFull), @[@"{2048, 512}"], @"full size");
    same(loaded(cache, @[wide], ArtistImageCacheSizeThumbnail), @[@"{200, 50}"], @"from memory");
    same(asked(), @"small one.png wide.png wide.png", @"nothing is asked for twice");

    NSString *thumbnail = kept(@"images", jl::biography::imageFileName("https://img.example/wide.png", true));
    NSString *full = kept(@"images", jl::biography::imageFileName("https://img.example/wide.png", false));
    NSString *escaped = kept(@"images", jl::biography::imageFileName("https://img.example/small%20one.png", true));
    waitUntil(^BOOL { return exists(thumbnail) && exists(full) && exists(escaped); }, @"files");
    pause_(0.2);                                                   // until they are written
    NSData *file = [NSData dataWithContentsOfFile:thumbnail];
    check(file.length > 8 && memcmp(file.bytes, "\x89PNG", 4) == 0, @"files are PNG");
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:file];
    check(rep.pixelsWide == 200 && rep.pixelsHigh == 50, @"in the size of their kind");

    // The next start of foobar2000.
    ArtistImageCache *next = [[ArtistImageCache alloc] init];
    serve(@{});
    same(shown([next cachedImageForURL:wide size:ArtistImageCacheSizeFull]), @"{2048, 512}", @"read from the disk");
    same(loaded(next, @[wide, small], ArtistImageCacheSizeThumbnail), (@[@"{200, 50}", @"{60, 40}"]), @"the same for those that are loaded");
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

#pragma mark - Galleries

/// A panel's lookup and what it is told.
struct Gallery final : jl::biography::GalleryListener {
    NSMutableArray<NSString *> *events = [NSMutableArray array];
    std::unique_ptr<GalleryLookup> lookup;

    Gallery() {
        const jl::Services &s = jl::biography::services();
        lookup = std::make_unique<GalleryLookup>(*this, jl::biography::artistSources(), jl::biography::galleryCache(), s.executor, s.clock, s.log);
    }
    void start(NSString *artist, NSString *mbid, NSURL *fallback) { lookup->start(jl::str(artist), jl::optStr(mbid), jl::optStr(fallback.absoluteString)); }
    std::size_t images() const { return lookup->gallery() ? lookup->gallery()->images.size() : 0; }

    void galleryStarted() override { [events addObject:@"started"]; }
    void galleryFinished() override { [events addObject:@"finished"]; }
    void galleryChanged(const std::vector<jl::biography::ArtistImage> &images) override {
        check(NSThread.isMainThread, @"galleries come on the main thread");
        check(images == lookup->gallery()->images, @"what comes is what the panel can ask for later");
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (const auto &image : images) [names addObject:[NSURL URLWithString:jl::ns(image.url)].lastPathComponent];
        [events addObject:[@"images " stringByAppendingString:[names componentsJoinedByString:@","]]];
    }
    void galleryFailed(const jl::Error &why) override {
        check(images() == 0, @"after a failure there are no images");
        [events addObject:[@"failed: " stringByAppendingString:jl::ns(why.message)]];
    }
};

static NSArray<NSString *> *eventsOf(Gallery &gallery, NSString *artist, NSString *mbid, NSURL *fallback) {
    NSMutableArray<NSString *> *events = gallery.events;
    [events removeAllObjects];
    gallery.start(artist, mbid, fallback);
    check(events.count == 0, @"never told inside the call");
    waitUntil(^BOOL { return [events.lastObject hasPrefix:@"images"] || [events.lastObject hasPrefix:@"failed"]; }, artist);
    check(!gallery.lookup->loading(), @"and then it is over");
    return [events copy];
}

static NSString *galleryFile(const std::string &artist) { return kept(@"gallery", jl::biography::galleryFileName(artist)); }

static void testGalleries() {
    Gallery gallery;
    NSURL *fallback = picture(@"lastfm.jpg");

    gallery.start(@"", nil, fallback);
    check(!gallery.lookup->loading() && gallery.lookup->artist().empty(), @"without a name nothing happens");

    serve(@{@"fanarttv": fanart(@"f.jpg"), @"audiodb": audioDb(@"Quiet Harbour", @"a.jpg"), @"deezer": deezer(@"Quiet Harbour", @"d.jpg")});
    NSArray *events = eventsOf(gallery, @"Quiet Harbour", kId, fallback);
    check([events.lastObject hasPrefix:@"images f.jpg,"] && [events.lastObject length] == @"images f.jpg,a.jpg,d.jpg".length, @"all three sources, Fanart.tv first");
    same([events subarrayWithRange:NSMakeRange(0, 2)], (@[@"started", @"finished"]), @"the order of what is told");
    check(events.count == 3 && gallery.lookup->artist() == "Quiet Harbour", @"nothing else");
    same(asked(), @"audiodb deezer fanarttv", @"each is asked once");
    waitUntil(^BOOL { return exists(galleryFile("quiet harbour")); }, @"the gallery's file");
    pause_(0.1);

    serve(@{});
    same(eventsOf(gallery, @" quiet HARBOUR", nil, nil), @[events.lastObject], @"a kept gallery comes without start and end");
    Gallery other;
    same(eventsOf(other, @"Quiet Harbour", kId, nil), @[events.lastObject], @"for another panel too");
    same(asked(), @"", @"and nobody is asked");

    // A day later, or damaged.
    serve(@{@"deezer": deezer(@"Quiet Harbour", @"new.jpg")});
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-24 * 3600 + 60]}
                                   ofItemAtPath:galleryFile("quiet harbour") error:nil];
    same(eventsOf(gallery, @"Quiet Harbour", nil, nil), @[events.lastObject], @"just under a day old");
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-24 * 3600 - 1]}
                                   ofItemAtPath:galleryFile("quiet harbour") error:nil];
    same(eventsOf(gallery, @"Quiet Harbour", nil, nil), (@[@"started", @"finished", @"images new.jpg"]), @"over a day old");
    same(asked(), @"audiodb deezer", @"without an id Fanart.tv isn't asked");
    pause_(0.3);
    [@"damaged" writeToFile:galleryFile("quiet harbour") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    same(eventsOf(gallery, @"Quiet Harbour", nil, nil), (@[@"started", @"finished", @"images new.jpg"]), @"a damaged file");

    // Nobody has anything.
    serve(@{@"deezer": @{@"body": @R"({"data": []})"}});
    same(eventsOf(gallery, @"Nobody", nil, nil), (@[@"started", @"finished", @"images "]), @"none found is no failure");
    serve(@{@"deezer": @{@"failure": @(-1004)}, @"audiodb": @{@"failure": @(-1004)}});
    same(eventsOf(gallery, @"Nobody", nil, nil), (@[@"started", @"finished", @"failed: no luck"]), @"no connection");
    pause_(0.2);
    check(!exists(galleryFile("nobody")), @"an empty gallery isn't kept");
    same(eventsOf(gallery, @"Nobody", nil, fallback), (@[@"started", @"finished", @"images lastfm.jpg"]), @"Last.fm's picture steps in");
    waitUntil(^BOOL { return exists(galleryFile("nobody")); }, @"the file with Last.fm's picture");
}

static void testGalleryChanges() {
    Gallery gallery;
    NSMutableArray<NSString *> *events = gallery.events;

    // The same artist again while loading, then another one.
    serve(@{@"audiodb": @{@"hold": @YES}, @"deezer": deezer(@"Slow River", @"slow.jpg")});
    gallery.start(@"Slow River", nil, nil);
    check(gallery.lookup->loading(), @"it loads at once");
    gallery.start(@"Slow River", kId, nil);
    waitUntil(^BOOL { return [asked() isEqual:@"audiodb deezer"]; }, @"the first artist's requests");
    pause_(0.2);
    same(events, @[@"started"], @"the second call changes nothing");
    same(asked(), @"audiodb deezer", @"not even with an id for Fanart.tv");

    serve(@{@"audiodb": kFailed, @"deezer": deezer(@"Other One", @"other.jpg")});
    gallery.start(@"Other One", nil, nil);
    waitUntil(^BOOL { return [events.lastObject hasPrefix:@"images"]; }, @"the other artist");
    pause_(0.3);
    same(events, (@[@"started", @"finished", @"started", @"finished", @"images other.jpg"]), @"the first artist's images don't come");
    check(!exists(galleryFile("slow river")), @"nor are they kept");

    // Cancelled: over, and what was there stays.
    [events removeAllObjects];
    serve(@{@"audiodb": @{@"hold": @YES}, @"deezer": @{@"hold": @YES}});
    gallery.start(@"Slow River", nil, nil);
    gallery.lookup->cancel();
    gallery.lookup->cancel();
    check(!gallery.lookup->loading(), @"cancelled at once");
    pause_(0.5);
    same(events, (@[@"started", @"finished"]), @"the end is told once");
    check(gallery.images() == 1 && gallery.lookup->artist() == "Slow River", @"the last gallery stays");

    // A panel that is closed while loading.
    auto closed = std::make_unique<Gallery>();
    NSMutableArray<NSString *> *last = closed->events;
    closed->start(@"Slow River", nil, nil);
    waitUntil(^BOOL { return last.count == 1; }, @"the start");
    closed.reset();
    answerHeld();
    pause_(0.3);
    same(last, @[@"started"], @"nothing comes after it");
}

int main() {
    @autoreleasepool {
        startServer();
        testBiographies();
        testHalfFoundIsKept();
        testNextLookupCancels();
        testPictures();
        testGalleries();
        testGalleryChanges();
        [NSFileManager.defaultManager removeItemAtPath:g_folder error:nil];
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
