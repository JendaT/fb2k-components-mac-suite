//
//  RecordedBehaviourTests.mm
//  foo_jl_biography_mac
//
//  Sends the requests on record in core/biography/tests/fixtures through the Mac's network and compares what is asked and
//  what comes of it. Opens the database of version 1.1.0 that is on record there.
//
//  Nothing here reaches the network or the user's folders: LocalNetwork.h answers every session, and
//  run_tests.sh renames NSSearchPathForDirectoriesInDomains to the function below.
//

#import <Foundation/Foundation.h>
#import <sqlite3.h>
#import "../src/API/BiographySources.h"
#import "../src/API/SecretConfig.h"
#import "../src/Core/BiographyServices.h"
#import "Bridge.h"
#import "LocalNetwork.h"
#include "biography/BiographyText.h"

static int g_failures = 0;
static int g_checks = 0;
static NSString *g_supportFolder;

NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory, NSSearchPathDomainMask, BOOL) {
    return @[g_supportFolder];
}

jl::SettingsStore &jl::biography::settings() {
    static jl::SettingsStore &store = *jl::makeMemorySettings().release();
    return store;
}

static void check(BOOL ok, NSString *what) {
    g_checks++;
    if (ok) return;
    g_failures++;
    printf("FAIL %s\n", what.UTF8String);
}

static NSString *fixture(NSString *name) { return [@JL_FIXTURES stringByAppendingPathComponent:name]; }

static NSString *newFolder() {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    return path;
}

static id orNull(id value) { return value ?: NSNull.null; }

static NSString *text(const std::optional<std::string> &value) { return value ? jl::ns(*value) : nil; }

#pragma mark - Answers without a network

static NSMutableArray<NSDictionary *> *g_replies;    // what the server says, in order
static NSMutableArray<NSDictionary *> *g_requests;   // what was asked
static BOOL g_lastReplyStays;                        // for one that is asked again

static NSDictionary *replyTo(NSURLRequest *request) {
    @synchronized (LocalProtocol.class) {
        [g_requests addObject:@{@"url": request.URL.absoluteString, @"method": request.HTTPMethod,
                                @"accept": [request valueForHTTPHeaderField:@"Accept"] ?: @""}];
        NSDictionary *reply = g_replies.firstObject ?: @{};
        if (g_replies.count > 1 || !g_lastReplyStays) [g_replies removeObjectsInRange:NSMakeRange(0, MIN(g_replies.count, 1))];
        return reply;
    }
}

/// The keys come from SecretConfig.h and must not get into a fixture or a log.
static NSString *withoutKeys(NSString *url) {
    url = [url stringByReplacingOccurrencesOfString:@"api_key=" LASTFM_API_KEY withString:@"api_key=KEY"];
    url = [url stringByReplacingOccurrencesOfString:@"api_key=" FANARTTV_API_KEY withString:@"api_key=KEY"];
    return [url stringByReplacingOccurrencesOfString:@"/json/" AUDIODB_API_KEY "/" withString:@"/json/KEY/"];
}

#pragma mark - Values as JSON

static NSDictionary *described(const jl::Error &error) { return @{@"message": jl::ns(error.message)}; }
static NSArray *described(const std::vector<jl::biography::Namesake> &all) {
    NSMutableArray *out = [NSMutableArray array];
    for (const auto &n : all) [out addObject:@{@"mbid": jl::ns(n.mbid), @"name": jl::ns(n.name), @"note": jl::ns(n.note), @"score": @(n.score)}];
    return out;
}

static id described(const jl::biography::ArtistLinks &links) { return links.wikidata.empty() ? NSNull.null : jl::ns(links.wikidata); }

static NSArray *described(const std::vector<jl::biography::ArtistImage> &images) {
    NSMutableArray *out = [NSMutableArray array];
    for (const jl::biography::ArtistImage &core : images) {
        [out addObject:@{@"url": jl::ns(core.url), @"thumbnail": orNull(text(core.thumbnailUrl)),
                         @"type": @((int)core.type), @"source": @((int)core.source), @"likes": @(core.likes),
                         @"width": @(core.originalSize.w), @"height": @(core.originalSize.h)}];
    }
    return out;
}

static NSArray *described(const jl::biography::AudioDbArtist &found) { return described(found.images); }
static NSArray *described(const jl::biography::DeezerArtist &found) { return described(found.images); }

static NSDictionary *described(const jl::biography::Biography &b) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"name"] = jl::ns(b.artistName);
    out[@"mbid"] = text(b.mbid);
    out[@"biography"] = text(b.biography);
    out[@"summary"] = text(b.summary);
    out[@"source"] = @((int)b.source);
    out[@"language"] = text(b.language);
    out[@"image"] = text(b.imageUrl);
    out[@"imageSource"] = @((int)b.imageSource);
    out[@"imageType"] = @((int)b.imageType);
    out[@"tags"] = b.tags ? jl::ns(*b.tags) : nil;
    out[@"genre"] = text(b.genre);
    out[@"country"] = text(b.country);
    out[@"listeners"] = @((NSUInteger)b.listeners);
    out[@"playcount"] = @((NSUInteger)b.playcount);
    out[@"hasBiography"] = @(b.hasBiography());
    out[@"sourceName"] = jl::ns(jl::biography::sourceName(b.source));
    if (b.similar) {
        NSMutableArray *similar = [NSMutableArray array];
        for (const auto &s : *b.similar) {
            [similar addObject:@{@"name": jl::ns(s.name), @"thumbnail": orNull(text(s.thumbnailUrl)), @"mbid": orNull(text(s.mbid))}];
        }
        out[@"similar"] = similar;
    }
    return out;
}

#pragma mark - Requests

/// New sources for each case: used ones would wait for their limits.
static NSDictionary *asked(NSDictionary *in) {
    @synchronized (LocalProtocol.class) {
        g_replies = [in[@"replies"] mutableCopy];
        g_requests = [NSMutableArray array];
    }
    const std::string source = jl::str(in[@"source"]), name = jl::str(in[@"name"]);
    jl::CancelToken cancel;
    if ([in[@"cancelled"] boolValue]) cancel.cancel();

    id result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    const auto finish = [&result, done](const auto &found) {
        result = found ? described(found.value()) : described(found.error());
        dispatch_semaphore_signal(done);
    };
    const auto sources = jl::biography::makeArtistSources();
    if (source == "lastfm") sources->lastFmBiography(name, cancel, finish);
    else if (source == "musicbrainz") sources->namesakes(name, cancel, finish);
    else if (source == "musicbrainz-links") sources->links(name, cancel, finish);
    else if (source == "fanarttv") sources->imagesFromFanartTv(name, cancel, finish);
    else if (source == "audiodb") sources->audioDb({.name = name}, cancel, finish);
    else if (source == "deezer") sources->deezer({}, name, cancel, finish);
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)) != 0) {
        printf("FAIL no answer\n");
        exit(1);                                                   // a late one would write to what is gone
    }

    NSMutableArray *requests = [NSMutableArray array];
    NSMutableDictionary *headers = [g_configuration.HTTPAdditionalHeaders mutableCopy];
    @synchronized (LocalProtocol.class) {
        for (NSDictionary *r in g_requests) {
            [requests addObject:[NSString stringWithFormat:@"%@ %@", r[@"method"], withoutKeys(r[@"url"])]];
            if ([r[@"accept"] isEqual:@"application/json"]) headers[@"Accept"] = r[@"accept"];
        }
    }
    return @{@"requests": requests, @"headers": headers, @"result": orNull(result)};
}

#pragma mark - Files

static NSData *json(id value) {
    return [NSJSONSerialization dataWithJSONObject:value
                                           options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                   | NSJSONWritingWithoutEscapingSlashes | NSJSONWritingFragmentsAllowed
                                             error:nil];
}

static NSString *shown(id value) { return [[NSString alloc] initWithData:json(value) encoding:NSUTF8StringEncoding]; }

static id load(NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:fixture(name)];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
}

static void testRequests() {
    NSUInteger count = 0;
    for (NSMutableDictionary *c in load(@"requests.json")) {
        if (![c[@"what"] isEqual:@"ask"]) continue;
        count++;
        // The timeout and the errors' numbers are looked at in core's test.
        NSMutableDictionary *expected = c[@"out"];
        [expected removeObjectForKey:@"timeout"];
        if ([expected[@"result"] isKindOfClass:NSDictionary.class] && expected[@"result"][@"error"]) {
            expected[@"result"] = @{@"message": expected[@"result"][@"message"]};
        }
        // A request that is repeated takes seconds here: for one service only. Core's test has them all.
        NSArray *requests = expected[@"requests"];
        if (requests.count == 3 && [NSSet setWithArray:requests].count == 1 && ![c[@"in"][@"source"] isEqual:@"deezer"]) continue;
        // Without a request its header can't be seen.
        if ([expected[@"requests"] count] == 0) [expected[@"headers"] removeObjectForKey:@"Accept"];
        NSDictionary *got = asked(c[@"in"]);
        // Through JSON, so that both sides have the same kinds of number.
        id out = [NSJSONSerialization JSONObjectWithData:json(got) options:0 error:nil];
        check([out isEqual:expected], [NSString stringWithFormat:@"%@\n  got %@\n  expected %@", shown(c[@"in"]), shown(out), shown(expected)]);
    }
    check(count == 191, @"every request on record is sent");
}

#pragma mark - Database

static NSString *databaseIn(NSString *folder) {
    return [folder stringByAppendingPathComponent:@"foobar2000-v2/biography_cache/biography.db"];
}

/// Every row as column = type:value.
static NSArray<NSString *> *rows(NSString *path, const char *sql) {
    NSMutableArray *out = [NSMutableArray array];
    sqlite3 *db = nullptr;
    sqlite3_stmt *stmt = nullptr;
    if (sqlite3_open_v2(path.UTF8String, &db, SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK
        && sqlite3_prepare_v2(db, sql, -1, &stmt, nullptr) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            NSMutableString *row = [NSMutableString string];
            for (int i = 0; i < sqlite3_column_count(stmt); i++) {
                const int type = sqlite3_column_type(stmt, i);
                const char *text = reinterpret_cast<const char *>(sqlite3_column_text(stmt, i));
                [row appendFormat:@"%s = %d:%@\n", sqlite3_column_name(stmt, i), type, text ? @(text) : @""];
            }
            [out addObject:row];
        }
    }
    sqlite3_finalize(stmt);
    sqlite3_close(db);
    return out;
}

/// The one of version 1.1.0 stays as it is and is where it always was. Core's ArtistStoreTests look at what is in it.
static void testDatabase() {
    const char *old = "SELECT * FROM artists ORDER BY artist_name";
    const char *schema = "SELECT sql FROM sqlite_master WHERE tbl_name = 'artists' ORDER BY name";
    g_supportFolder = newFolder();
    NSString *copy = databaseIn(g_supportFolder);
    [NSFileManager.defaultManager createDirectoryAtPath:copy.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager copyItemAtPath:fixture(@"biography.db") toPath:copy error:nil];
    const jl::biography::FactKey key{"name:x", jl::biography::BiographySource::Wikipedia, jl::biography::FactKind::Text, "en"};
    {
        const auto store = jl::biography::makeArtistStore();       // writes all before it is gone
        store->keep(key, {true, jl::Json::object(), jl::biography::services().clock->wall()});
        check(!store->oldBiography("never stored"), @"an unknown artist has no row");
    }
    check(rows(copy, old).count >= 4 && [rows(copy, old) isEqual:rows(fixture(@"biography.db"), old)], @"the old rows stay");
    check([rows(copy, schema) isEqual:rows(fixture(@"biography.db"), schema)], @"as does their table");
    check(jl::biography::makeArtistStore()->facts("name:x").size() == 1, @"what is kept is there at the next start");

    NSString *first = g_supportFolder;
    g_supportFolder = newFolder();
    check(jl::biography::makeArtistStore()->facts("name:x").empty(), @"a new database has nothing");
    check([NSFileManager.defaultManager fileExistsAtPath:databaseIn(g_supportFolder)], @"its folder is made");
    for (NSString *folder in @[first, g_supportFolder]) [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

/// Where the shared URL cache of this program would lie.
static BOOL hasCacheFolder() {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [NSFileManager.defaultManager fileExistsAtPath:[caches URLByAppendingPathComponent:NSProcessInfo.processInfo.processName].path];
}

int main() {
    @autoreleasepool {
        const BOOL hadCacheFolder = hasCacheFolder();
        answerAllSessions();
        g_answer = ^(NSURLRequest *request) { return replyTo(request); };
        g_lastReplyStays = YES;
        testRequests();
        g_lastReplyStays = NO;
        testDatabase();
        check(g_configuration != nil && g_configuration.URLCache == nil, @"the sessions have no cache");
        check(hasCacheFolder() == hadCacheFolder, @"no folder appears in the user's caches");
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
