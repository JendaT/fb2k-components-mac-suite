//
//  LookupTests.mm
//  foo_jl_biography_mac
//
//  A biography, a gallery and its pictures looked up through the Mac's network and files, with a server in the test. The
//  database and the kept files are in a temporary folder.
//

#import <Cocoa/Cocoa.h>
#import <sqlite3.h>
#import "../src/Core/ArtistGalleryCoordinator.h"
#import "../src/Core/ArtistGalleryData.h"
#import "../src/Core/ArtistImage.h"
#import "../src/Core/ArtistImageCache.h"
#import "../src/Core/BiographyData.h"
#import "../src/Core/BiographyFetcher.h"
#import "Bridge.h"
#import "LocalNetwork.h"
#include "biography/CacheKeys.h"

static int g_failures = 0;
static int g_checks = 0;
static NSString *g_folder;

NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory, NSSearchPathDomainMask, BOOL) {
    return @[g_folder];
}

static void check(BOOL ok, NSString *what) {
    g_checks++;
    if (ok) return;
    g_failures++;
    printf("FAIL %s\n", what.UTF8String);
}

/// Prints both if they differ.
static void same(id got, id expected, NSString *what) {
    check(got == expected || [got isEqual:expected], [NSString stringWithFormat:@"%@\n  got      %@\n  expected %@", what, got, expected]);
}

/// The caches' folder lies in the temporary one as well.
static void moveCaches() {
    Method method = class_getInstanceMethod(NSFileManager.class, @selector(URLsForDirectory:inDomains:));
    method_setImplementation(method, imp_implementationWithBlock(^(NSFileManager *, NSSearchPathDirectory, NSSearchPathDomainMask) {
        return @[[NSURL fileURLWithPath:[g_folder stringByAppendingPathComponent:@"Caches"]]];
    }));
}

static NSString *kept(NSString *folder, const std::string &name) {
    return [NSString stringWithFormat:@"%@/Caches/foo_jl_biography/%@/%@", g_folder, folder, jl::ns(name)];
}

static BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }

#pragma mark - Server

static NSDictionary<NSString *, NSDictionary *> *g_replies;        // by the names below; without one: 404. {"hold": YES} keeps quiet
static NSMutableArray<NSString *> *g_asked;

/// What is asked. The address itself has a key in it and isn't shown.
static NSString *nameOf(NSURL *url) {
    NSString *host = url.host;
    if ([host isEqual:@"ws.audioscrobbler.com"]) return @"lastfm";
    if ([host isEqual:@"musicbrainz.org"]) return [url.query containsString:@"url-rels"] ? @"links" : @"id";
    if ([host isEqual:@"www.wikidata.org"]) return @"wikidata";
    if ([host isEqual:@"en.wikipedia.org"]) return @"wikipedia";
    if ([host isEqual:@"webservice.fanart.tv"]) return @"fanarttv";
    if ([host isEqual:@"www.theaudiodb.com"]) return @"audiodb";
    if ([host isEqual:@"api.deezer.com"]) return @"deezer";
    return url.lastPathComponent;
}

static NSDictionary *replyTo(NSURLRequest *request) {
    @synchronized (LocalProtocol.class) {
        NSString *name = nameOf(request.URL);
        NSDictionary *reply = g_replies[name] ?: @{@"status": @404};
        if (reply[@"hold"]) reply = nil;
        [g_asked addObject:name];
        return reply;
    }
}

static void serve(NSDictionary *replies) {
    @synchronized (LocalProtocol.class) {
        g_replies = replies;
        g_asked = [NSMutableArray array];
    }
}

/// In alphabetical order: the galleries ask three at once.
static NSString *asked() {
    @synchronized (LocalProtocol.class) { return [[g_asked sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "]; }
}

static void waitUntil(BOOL (^done)(void), NSString *what) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:60];
    while (!done() && limit.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    if (done()) return;
    printf("FAIL nothing came: %s\n", what.UTF8String);
    exit(1);
}

/// Time for what mustn't come.
static void pause_(NSTimeInterval seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
}

#pragma mark - Biographies

static NSString *const kId = @"0a1b2c3d-1111-2222-3333-444455556666";
static NSDictionary *const kFailed = @{@"status": @500};

static NSDictionary *lastFm(NSString *name, NSString *mbid, NSString *text) {
    return @{@"body": [NSString stringWithFormat:@R"({"artist": {"name": "%@", "mbid": "%@", "bio": {"content": "%@"}}})", name, mbid, text]};
}

/// "artist | id | text | source | flags", or the error's number and message, for each answer in the order they came.
static NSMutableArray<NSString *> *g_answers;

static void lookUp(NSString *artist, BOOL force) {
    [[BiographyFetcher shared] fetchBiographyForArtist:artist force:force completion:^(BiographyData *data, NSError *error) {
        check(NSThread.isMainThread, @"answers come on the main thread");
        if (error) {
            check([error.domain isEqual:BiographyFetcherErrorDomain], @"the fetcher's errors");
            [g_answers addObject:[NSString stringWithFormat:@"%ld: %@", (long)error.code, error.localizedDescription]];
            return;
        }
        const auto &b = data.core;
        [g_answers addObject:[NSString stringWithFormat:@"%@ | %@ | %@ | %d%@%@", data.artistName, data.musicBrainzId ?: @"-",
                              b.biography ? jl::ns(*b.biography) : @"-", (int)b.source, b.fromCache ? @" kept" : @"", b.stale ? @" stale" : @""]];
    }];
}

static NSString *found(NSString *artist, BOOL force) {
    g_answers = [NSMutableArray array];
    lookUp(artist, force);
    check(g_answers.count == 0, @"never answered inside the call");
    waitUntil(^BOOL { return g_answers.count > 0; }, artist);
    return g_answers[0];
}

static void execute(NSString *sql) {
    sqlite3 *db = nullptr;
    sqlite3_open([g_folder stringByAppendingPathComponent:@"foobar2000-v2/biography_cache/biography.db"].UTF8String, &db);
    sqlite3_busy_timeout(db, 5000);
    check(sqlite3_exec(db, sql.UTF8String, nullptr, nullptr, nullptr) == SQLITE_OK, sql);
    sqlite3_close(db);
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
    [[BiographyFetcher shared] cancelCurrentRequest];
    [[BiographyFetcher shared] cancelCurrentRequest];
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
        [cache loadImageFromURL:url size:size completion:^(NSImage *image) {
            check(NSThread.isMainThread, @"pictures come on the main thread");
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
    same(loaded(third, @[picture(@"odd.png")], ArtistImageCacheSizeFull), @[@"{30, 20}"], @"a picture is taken whatever the status is");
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

@interface Listener : NSObject <ArtistGalleryCoordinatorDelegate>
@property (nonatomic, readonly) NSMutableArray<NSString *> *events;
@end

@implementation Listener
- (instancetype)init {
    self = [super init];
    _events = [NSMutableArray array];
    return self;
}
- (void)coordinatorDidStartLoading:(ArtistGalleryCoordinator *)coordinator { [self.events addObject:@"started"]; }
- (void)coordinatorDidFinishLoading:(ArtistGalleryCoordinator *)coordinator { [self.events addObject:@"finished"]; }
- (void)coordinator:(ArtistGalleryCoordinator *)coordinator didUpdateImages:(NSArray<ArtistImage *> *)images {
    check(NSThread.isMainThread, @"galleries come on the main thread");
    check([images isEqual:coordinator.galleryData.images], @"what comes is what the panel can ask for later");
    [self.events addObject:[@"images " stringByAppendingString:[[images valueForKeyPath:@"url.lastPathComponent"] componentsJoinedByString:@","]]];
}
- (void)coordinator:(ArtistGalleryCoordinator *)coordinator didFailWithError:(NSError *)error {
    check(coordinator.galleryData.isEmpty, @"after a failure there are no images");
    [self.events addObject:[NSString stringWithFormat:@"failed %@: %@", error.domain, error.localizedDescription]];
}
@end

static NSDictionary *fanart(NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"artistbackground": [{"id": "1", "url": "https://img.example/%@", "likes": "3"}]})", name]};
}
static NSDictionary *audioDb(NSString *artist, NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"artists": [{"strArtist": "%@", "strArtistThumb": "https://img.example/%@"}]})", artist, name]};
}
static NSDictionary *deezer(NSString *artist, NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"data": [{"name": "%@", "picture_xl": "https://img.example/%@"}]})", artist, name]};
}

static NSArray<NSString *> *eventsOf(ArtistGalleryCoordinator *coordinator, NSString *artist, NSString *mbid, NSURL *fallback) {
    Listener *listener = (Listener *)coordinator.delegate;
    [listener.events removeAllObjects];
    [coordinator fetchImagesForArtist:artist mbid:mbid fallbackImageURL:fallback];
    check(listener.events.count == 0, @"never told inside the call");
    waitUntil(^BOOL { return [listener.events.lastObject hasPrefix:@"images"] || [listener.events.lastObject hasPrefix:@"failed"]; }, artist);
    check(!coordinator.isLoading, @"and then it is over");
    return [listener.events copy];
}

static NSString *galleryFile(const std::string &artist) { return kept(@"gallery", jl::biography::galleryFileName(artist)); }

static void testGalleries() {
    Listener *listener = [[Listener alloc] init];
    ArtistGalleryCoordinator *coordinator = [[ArtistGalleryCoordinator alloc] init];
    coordinator.delegate = listener;
    NSURL *fallback = picture(@"lastfm.jpg");

    [coordinator fetchImagesForArtist:@"" mbid:nil fallbackImageURL:fallback];
    check(!coordinator.isLoading && coordinator.currentArtistName == nil, @"without a name nothing happens");

    serve(@{@"fanarttv": fanart(@"f.jpg"), @"audiodb": audioDb(@"Quiet Harbour", @"a.jpg"), @"deezer": deezer(@"Quiet Harbour", @"d.jpg")});
    NSArray *events = eventsOf(coordinator, @"Quiet Harbour", kId, fallback);
    check([events.lastObject hasPrefix:@"images f.jpg,"] && [events.lastObject length] == @"images f.jpg,a.jpg,d.jpg".length, @"all three sources, Fanart.tv first");
    same([events subarrayWithRange:NSMakeRange(0, 2)], (@[@"started", @"finished"]), @"the order of what is told");
    check(events.count == 3 && [coordinator.currentArtistName isEqual:@"Quiet Harbour"], @"nothing else");
    same(asked(), @"audiodb deezer fanarttv", @"each is asked once");
    waitUntil(^BOOL { return exists(galleryFile("quiet harbour")); }, @"the gallery's file");
    pause_(0.1);

    serve(@{});
    same(eventsOf(coordinator, @" quiet HARBOUR", nil, nil), @[events.lastObject], @"a kept gallery comes without start and end");
    ArtistGalleryCoordinator *other = [[ArtistGalleryCoordinator alloc] init];
    Listener *otherListener = [[Listener alloc] init];
    other.delegate = otherListener;
    same(eventsOf(other, @"Quiet Harbour", kId, nil), @[events.lastObject], @"for another panel too");
    same(asked(), @"", @"and nobody is asked");

    // A day later, or damaged.
    serve(@{@"deezer": deezer(@"Quiet Harbour", @"new.jpg")});
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-24 * 3600 + 60]}
                                   ofItemAtPath:galleryFile("quiet harbour") error:nil];
    same(eventsOf(coordinator, @"Quiet Harbour", nil, nil), @[events.lastObject], @"just under a day old");
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-24 * 3600 - 1]}
                                   ofItemAtPath:galleryFile("quiet harbour") error:nil];
    same(eventsOf(coordinator, @"Quiet Harbour", nil, nil), (@[@"started", @"finished", @"images new.jpg"]), @"over a day old");
    same(asked(), @"audiodb deezer", @"without an id Fanart.tv isn't asked");
    pause_(0.3);
    [@"damaged" writeToFile:galleryFile("quiet harbour") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    same(eventsOf(coordinator, @"Quiet Harbour", nil, nil), (@[@"started", @"finished", @"images new.jpg"]), @"a damaged file");

    // Nobody has anything.
    serve(@{@"deezer": @{@"body": @R"({"data": []})"}});
    same(eventsOf(coordinator, @"Nobody", nil, nil), (@[@"started", @"finished", @"images "]), @"none found is no failure");
    serve(@{@"deezer": @{@"failure": @(-1004)}, @"audiodb": @{@"failure": @(-1004)}});
    same(eventsOf(coordinator, @"Nobody", nil, nil), (@[@"started", @"finished", @"failed com.foobar2000.biography.gallery: no luck"]), @"no connection");
    pause_(0.2);
    check(!exists(galleryFile("nobody")), @"an empty gallery isn't kept");
    same(eventsOf(coordinator, @"Nobody", nil, fallback), (@[@"started", @"finished", @"images lastfm.jpg"]), @"Last.fm's picture steps in");
    waitUntil(^BOOL { return exists(galleryFile("nobody")); }, @"the file with Last.fm's picture");
}

static void testGalleryChanges() {
    Listener *listener = [[Listener alloc] init];
    ArtistGalleryCoordinator *coordinator = [[ArtistGalleryCoordinator alloc] init];
    coordinator.delegate = listener;

    // The same artist again while loading, then another one.
    serve(@{@"audiodb": @{@"hold": @YES}, @"deezer": deezer(@"Slow River", @"slow.jpg")});
    [coordinator fetchImagesForArtist:@"Slow River" mbid:nil fallbackImageURL:nil];
    check(coordinator.isLoading, @"it loads at once");
    [coordinator fetchImagesForArtist:@"Slow River" mbid:kId fallbackImageURL:nil];
    waitUntil(^BOOL { return [asked() isEqual:@"audiodb deezer"]; }, @"the first artist's requests");
    pause_(0.2);
    same(listener.events, @[@"started"], @"the second call changes nothing");
    same(asked(), @"audiodb deezer", @"not even with an id for Fanart.tv");

    serve(@{@"audiodb": kFailed, @"deezer": deezer(@"Other One", @"other.jpg")});
    [coordinator fetchImagesForArtist:@"Other One" mbid:nil fallbackImageURL:nil];
    waitUntil(^BOOL { return [listener.events.lastObject hasPrefix:@"images"]; }, @"the other artist");
    pause_(0.3);
    same(listener.events, (@[@"started", @"finished", @"started", @"finished", @"images other.jpg"]), @"the first artist's images don't come");
    check(!exists(galleryFile("slow river")), @"nor are they kept");

    // Cancelled: over, and what was there stays.
    [listener.events removeAllObjects];
    serve(@{@"audiodb": @{@"hold": @YES}, @"deezer": @{@"hold": @YES}});
    [coordinator fetchImagesForArtist:@"Slow River" mbid:nil fallbackImageURL:nil];
    [coordinator cancelCurrentFetch];
    [coordinator cancelCurrentFetch];
    check(!coordinator.isLoading, @"cancelled at once");
    pause_(0.5);
    same(listener.events, (@[@"started", @"finished"]), @"the end is told once");
    check(coordinator.galleryData.imageCount == 1 && [coordinator.currentArtistName isEqual:@"Slow River"], @"the last gallery stays");

    // A panel that is closed while loading.
    [listener.events removeAllObjects];
    @autoreleasepool {
        ArtistGalleryCoordinator *closed = [[ArtistGalleryCoordinator alloc] init];
        closed.delegate = listener;
        [closed fetchImagesForArtist:@"Slow River" mbid:nil fallbackImageURL:nil];
        waitUntil(^BOOL { return listener.events.count == 1; }, @"the start");
        closed = nil;
    }
    answerHeld();
    pause_(0.3);
    same(listener.events, @[@"started"], @"nothing comes after it");
}

/// After 15 seconds what there is will do.
static void testGalleryTimeLimit() {
    Listener *listener = [[Listener alloc] init];
    ArtistGalleryCoordinator *coordinator = [[ArtistGalleryCoordinator alloc] init];
    coordinator.delegate = listener;
    serve(@{@"fanarttv": @{@"drips": @YES}, @"audiodb": kFailed, @"deezer": deezer(@"Late Train", @"late.jpg")});
    NSDate *start = [NSDate date];
    same(eventsOf(coordinator, @"Late Train", kId, nil), (@[@"started", @"finished", @"images late.jpg"]), @"without the source that keeps quiet");
    check(fabs(-start.timeIntervalSinceNow - 15) < 1.5, @"after 15 seconds");
}

int main() {
    @autoreleasepool {
        g_folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:g_folder withIntermediateDirectories:YES attributes:nil error:nil];
        moveCaches();
        answerAllSessions();
        g_answer = ^(NSURLRequest *request) { return replyTo(request); };
        testBiographies();
        testHalfFoundIsKept();
        testNextLookupCancels();
        testPictures();
        testGalleries();
        testGalleryChanges();
        testGalleryTimeLimit();
        [NSFileManager.defaultManager removeItemAtPath:g_folder error:nil];
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
