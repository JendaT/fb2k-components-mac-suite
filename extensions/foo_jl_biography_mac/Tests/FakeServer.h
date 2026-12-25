//
//  FakeServer.h
//  foo_jl_biography_mac
//
//  The checks of a test program, and the services it asks: their answers by name, and what was asked. The database and the kept
//  files lie in a temporary folder. Include it once in a program.
//

#pragma once

#import <sqlite3.h>
#import "LocalNetwork.h"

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

#pragma mark - Server

static NSDictionary<NSString *, NSDictionary *> *g_replies;        // by the names below; without one it has nothing. {"hold": YES} keeps quiet
static NSMutableArray<NSString *> *g_asked;

/// What is asked. The address itself has a key in it and isn't shown.
static NSString *nameOf(NSURL *url) {
    NSString *host = url.host;
    if ([host isEqual:@"ws.audioscrobbler.com"]) return @"lastfm";
    if ([host isEqual:@"musicbrainz.org"]) return [url.query containsString:@"url-rels"] ? @"links" : @"id";
    if ([host isEqual:@"www.wikidata.org"]) return @"wikidata";
    if ([host hasSuffix:@".wikipedia.org"]) return @"wikipedia";
    if ([host isEqual:@"commons.wikimedia.org"]) return @"commons";
    if ([host isEqual:@"webservice.fanart.tv"]) return @"fanarttv";
    if ([host isEqual:@"www.theaudiodb.com"]) return @"audiodb";
    if ([host isEqual:@"api.deezer.com"]) return @"deezer";
    return url.lastPathComponent;
}

static NSDictionary *replyTo(NSURLRequest *request) {
    @synchronized (LocalProtocol.class) {
        NSString *name = nameOf(request.URL);
        NSDictionary *nothing = @{@"audiodb": @{@"body": @R"({"artists": null})"}, @"deezer": @{@"body": @R"({"data": []})"}};
        NSDictionary *reply = g_replies[name] ?: nothing[name] ?: @{@"status": @404};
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

/// In alphabetical order: several are asked at once.
[[maybe_unused]] static NSString *asked() {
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
[[maybe_unused]] static void pause_(NSTimeInterval seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
}

[[maybe_unused]] static NSString *const kId = @"0a1b2c3d-1111-2222-3333-444455556666";
[[maybe_unused]] static NSDictionary *const kFailed = @{@"status": @500};

[[maybe_unused]] static NSDictionary *lastFm(NSString *name, NSString *mbid, NSString *text) {
    return @{@"body": [NSString stringWithFormat:@R"({"artist": {"name": "%@", "mbid": "%@", "bio": {"content": "%@"}}})", name, mbid, text]};
}

/// MusicBrainz's only artist of that name.
[[maybe_unused]] static NSDictionary *onlyOne(NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"artists": [{"id": "%08x-1111-2222-3333-444455556666", "name": "%@", "score": 100}]})", (unsigned)name.hash, name]};
}
[[maybe_unused]] static NSDictionary *fanart(NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"artistbackground": [{"id": "1", "url": "https://img.example/%@", "likes": "3"}]})", name]};
}
[[maybe_unused]] static NSDictionary *audioDb(NSString *artist, NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"artists": [{"strArtist": "%@", "strArtistThumb": "https://img.example/%@"}]})", artist, name]};
}
[[maybe_unused]] static NSDictionary *deezer(NSString *artist, NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"data": [{"name": "%@", "picture_xl": "https://img.example/%@"}]})", artist, name]};
}

[[maybe_unused]] static void execute(NSString *sql) {
    sqlite3 *db = nullptr;
    sqlite3_open([g_folder stringByAppendingPathComponent:@"foobar2000-v2/biography_cache/biography.db"].UTF8String, &db);
    sqlite3_busy_timeout(db, 5000);
    check(sqlite3_exec(db, sql.UTF8String, nullptr, nullptr, nullptr) == SQLITE_OK, sql);
    sqlite3_close(db);
}

/// The caches' folder lies in the temporary one as well.
static void moveCaches() {
    Method method = class_getInstanceMethod(NSFileManager.class, @selector(URLsForDirectory:inDomains:));
    method_setImplementation(method, imp_implementationWithBlock(^(NSFileManager *, NSSearchPathDirectory, NSSearchPathDomainMask) {
        return @[[NSURL fileURLWithPath:[g_folder stringByAppendingPathComponent:@"Caches"]]];
    }));
}

/// Before anything of the component is used.
static void startServer() {
    g_folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:g_folder withIntermediateDirectories:YES attributes:nil error:nil];
    moveCaches();
    answerAllSessions();
    g_answer = ^(NSURLRequest *request) { return replyTo(request); };
}
