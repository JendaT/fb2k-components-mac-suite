//
//  RecordedBehaviourTests.mm
//  foo_jl_biography_mac
//
//  Compares requests, replies, names, text cleaning and the database with what core/biography/tests/fixtures has on
//  record. Each case there has "what", "in" and "out". With --record the program writes "out" and the database anew;
//  do that only when the behaviour is meant to change.
//
//  Nothing here reaches the network or the user's folders: every session gets RecordedProtocol and no cache, and
//  run_tests.sh renames NSSearchPathForDirectoriesInDomains to the function below.
//

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <sqlite3.h>
#import "../src/API/AudioDbClient.h"
#import "../src/API/BiographyAPIConstants.h"
#import "../src/API/DeezerClient.h"
#import "../src/API/FanartTvClient.h"
#import "../src/API/LastFmBioClient.h"
#import "../src/API/MusicBrainzClient.h"
#import "../src/API/SecretConfig.h"
#import "../src/API/WikipediaBioClient.h"
#import "../src/Core/ArtistImage.h"
#import "../src/Core/ArtistNameMatcher.h"
#import "../src/Core/BiographyCache.h"
#import "../src/Core/BiographyData.h"
#import "../src/Core/BiographyRequest.h"
#import "../src/Core/GalleryCacheKeys.h"
#import "../src/Core/LastFmParsing.h"
#import "Bridge.h"
#include "biography/BiographyText.h"

static int g_failures = 0;
static int g_checks = 0;
static NSString *g_supportFolder;

NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSSearchPathDirectory, NSSearchPathDomainMask, BOOL) {
    return @[g_supportFolder];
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
static NSURLSessionConfiguration *g_configuration;   // of the last session made

@interface RecordedProtocol : NSURLProtocol
@end

@implementation RecordedProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    NSDictionary *reply = @{};
    @synchronized (RecordedProtocol.class) {
        [g_requests addObject:@{@"url": self.request.URL.absoluteString, @"method": self.request.HTTPMethod}];
        if (g_replies.count > 0) {
            reply = g_replies.firstObject;
            [g_replies removeObjectAtIndex:0];
        }
    }
    if (reply[@"failure"]) {
        [self.client URLProtocol:self didFailWithError:
            [NSError errorWithDomain:NSURLErrorDomain code:[reply[@"failure"] integerValue]
                            userInfo:@{NSLocalizedDescriptionKey: @"no luck"}]];
        return;
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
                                                              statusCode:[reply[@"status"] ?: @200 integerValue]
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:@{@"Content-Type": @"application/json"}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[reply[@"body"] ?: @"" dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

static void answerAllSessions() {
    Class meta = object_getClass(NSURLSession.class);
    SEL selector = @selector(sessionWithConfiguration:);
    Method method = class_getInstanceMethod(meta, selector);
    using Make = NSURLSession *(*)(id, SEL, NSURLSessionConfiguration *);
    Make original = reinterpret_cast<Make>(method_getImplementation(method));
    method_setImplementation(method, imp_implementationWithBlock(^(id self, NSURLSessionConfiguration *configuration) {
        configuration.protocolClasses = @[RecordedProtocol.class];
        configuration.URLCache = nil;    // the shared one makes a folder in ~/Library/Caches
        g_configuration = configuration;
        return original(self, selector, configuration);
    }));
}

/// The keys come from SecretConfig.h and must not get into a fixture or a log.
static NSString *withoutKeys(NSString *url) {
    url = [url stringByReplacingOccurrencesOfString:@"api_key=" LASTFM_API_KEY withString:@"api_key=KEY"];
    url = [url stringByReplacingOccurrencesOfString:@"api_key=" FANARTTV_API_KEY withString:@"api_key=KEY"];
    return [url stringByReplacingOccurrencesOfString:@"/json/" AUDIODB_API_KEY "/" withString:@"/json/KEY/"];
}

#pragma mark - Values as JSON

static NSDictionary *described(NSError *error) {
    return @{@"error": error.domain, @"code": @(error.code), @"message": error.localizedDescription};
}

static NSArray *described(NSArray<ArtistImage *> *images) {
    NSMutableArray *out = [NSMutableArray array];
    for (ArtistImage *i in images) {
        const jl::biography::ArtistImage &core = i.core;
        [out addObject:@{@"url": i.url.absoluteString, @"thumbnail": orNull(text(core.thumbnailUrl)),
                         @"type": @((int)core.type), @"source": @((int)core.source), @"likes": @(core.likes),
                         @"width": @(core.originalSize.w), @"height": @(core.originalSize.h)}];
    }
    return out;
}

static NSDictionary *described(BiographyData *data) {
    if (!data) return @{};
    const jl::biography::Biography &b = data.core;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"name"] = jl::ns(b.artistName);
    out[@"mbid"] = text(b.mbid);
    out[@"biography"] = text(b.biography);
    out[@"summary"] = text(b.summary);
    out[@"source"] = @((int)b.source);
    out[@"language"] = text(b.language);
    out[@"image"] = data.artistImageURL.absoluteString;
    out[@"imageSource"] = @((int)b.imageSource);
    out[@"imageType"] = @((int)b.imageType);
    out[@"tags"] = b.tags ? jl::ns(*b.tags) : nil;
    out[@"genre"] = text(b.genre);
    out[@"country"] = text(b.country);
    out[@"listeners"] = @((NSUInteger)b.listeners);
    out[@"playcount"] = @((NSUInteger)b.playcount);
    out[@"hasBiography"] = @(data.hasBiography);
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

static std::optional<std::string> url(NSString *text) { return jl::optStr(text ? [NSURL URLWithString:text].absoluteString : nil); }

static BiographyData *dataFrom(NSDictionary *in) {
    jl::biography::Biography b{.artistName = jl::str(in[@"name"])};
    b.mbid = jl::optStr(in[@"mbid"]);
    b.biography = jl::optStr(in[@"biography"]);
    b.summary = jl::optStr(in[@"summary"]);
    b.source = static_cast<jl::biography::BiographySource>([in[@"source"] integerValue]);
    b.language = jl::optStr(in[@"language"]);
    b.imageUrl = url(in[@"image"]);
    b.imageSource = static_cast<jl::biography::BiographySource>([in[@"imageSource"] integerValue]);
    b.imageType = static_cast<jl::biography::BiographyImageType>([in[@"imageType"] integerValue]);
    if (in[@"tags"]) b.tags = jl::strs(in[@"tags"]);
    b.genre = jl::optStr(in[@"genre"]);
    b.country = jl::optStr(in[@"country"]);
    b.listeners = [in[@"listeners"] integerValue];
    b.playcount = [in[@"playcount"] integerValue];
    if (in[@"similar"]) {
        b.similar.emplace();
        for (NSDictionary *s in in[@"similar"]) b.similar->push_back({jl::str(s[@"name"]), url(s[@"thumbnail"]), jl::optStr(s[@"mbid"])});
    }
    return [[BiographyData alloc] initWithCore:std::move(b)];
}

#pragma mark - Kinds of case

/// "text", or "before", "unit" repeated "count" times and "after".
static NSString *textOf(NSDictionary *in) {
    if (in[@"text"]) return in[@"text"];
    NSString *middle = [@"" stringByPaddingToLength:[in[@"unit"] length] * [in[@"count"] unsignedIntegerValue]
                                         withString:in[@"unit"] startingAtIndex:0];
    return [NSString stringWithFormat:@"%@%@%@", in[@"before"] ?: @"", middle, in[@"after"] ?: @""];
}

static id cleaned(NSDictionary *in) {
    NSString *out = [LastFmParsing cleanBiographyText:textOf(in)];
    if (out.length <= 200) return out;
    return @{@"utf16Length": @(out.length), @"start": [out substringWithRange:[out rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 20)]],
             @"hasUtf8": @(out.UTF8String != nullptr)};
}

/// A new client for each case: a used one would wait for its limiter.
static id asked(NSDictionary *in) {
    g_replies = [in[@"replies"] mutableCopy];
    g_requests = [NSMutableArray array];
    NSString *source = in[@"source"], *name = in[@"name"];
    BiographyRequest *token = [[BiographyRequest alloc] initWithArtistName:name];
    if ([in[@"cancelled"] boolValue]) [token cancel];

    __block id result = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    void (^finish)(id, NSError *) = ^(id value, NSError *error) {
        result = error ? described(error) : orNull(value);
        dispatch_semaphore_signal(done);
    };
    void (^images)(NSArray<ArtistImage *> *, NSError *) = ^(NSArray<ArtistImage *> *found, NSError *error) {
        finish(found ? described(found) : nil, error);
    };
    void (^answer)(NSString *, NSError *) = ^(NSString *found, NSError *error) { finish(found, error); };

    id client = nil;
    if ([source isEqualToString:@"lastfm"]) {
        client = [[LastFmBioClient alloc] init];
        [client fetchArtistInfo:name token:token completion:^(NSDictionary *artist, NSError *error) {
            finish(artist ? described([LastFmParsing biographyDataFromArtistInfoResponse:artist artistName:name]) : nil, error);
        }];
    } else if ([source isEqualToString:@"musicbrainz"]) {
        client = [[MusicBrainzClient alloc] init];
        [client lookupMBIDForArtist:name token:token completion:answer];
    } else if ([source isEqualToString:@"musicbrainz-links"]) {
        client = [[MusicBrainzClient alloc] init];
        [client lookupWikidataQIDForMBID:name token:token completion:answer];
    } else if ([source isEqualToString:@"wikipedia"]) {
        client = [[WikipediaBioClient alloc] init];
        [client fetchBioForWikidataQID:name token:token completion:answer];
    } else if ([source isEqualToString:@"fanarttv"]) {
        client = [[FanartTvClient alloc] init];
        [client fetchImagesForMBID:name token:token completion:images];
    } else if ([source isEqualToString:@"audiodb"]) {
        client = [[AudioDbClient alloc] init];
        [client fetchImagesForArtist:name token:token completion:images];
    } else if ([source isEqualToString:@"deezer"]) {
        client = [[DeezerClient alloc] init];
        [client fetchImagesForArtist:name token:token completion:images];
    }
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)) != 0) result = @"no answer";

    NSMutableArray *requests = [NSMutableArray array];
    for (NSDictionary *r in g_requests) {
        [requests addObject:[NSString stringWithFormat:@"%@ %@", r[@"method"], withoutKeys(r[@"url"])]];
    }
    return @{@"requests": requests, @"timeout": @(g_configuration.timeoutIntervalForRequest),
             @"headers": g_configuration.HTTPAdditionalHeaders, @"result": orNull(result)};
}

/// The Last.fm reader raises on some types, so it is called here and not in a completion handler.
static id parsed(NSDictionary *in) {
    @try {
        return described([LastFmParsing biographyDataFromArtistInfoResponse:in[@"artist"] artistName:@"Asked For"]);
    } @catch (NSException *) {
        return @"raises";
    }
}

static id bestIndex(NSDictionary *in) {
    NSMutableArray *results = [NSMutableArray array];
    for (id name in in[@"names"]) [results addObject:name == NSNull.null ? NSNull.null : @{@"name": name}];
    NSDictionary *best = [ArtistNameMatcher bestMatchInResults:results forName:in[@"requested"] nameKey:@"name"];
    if (!best) return NSNull.null;
    return @([results indexOfObjectIdenticalTo:best]);
}

static id evaluate(NSString *what, NSDictionary *in) {
    if ([what isEqualToString:@"ask"]) return asked(in);
    if ([what isEqualToString:@"parse"]) return parsed(in);
    if ([what isEqualToString:@"clean"]) return cleaned(in);
    if ([what isEqualToString:@"best"]) return bestIndex(in);
    if ([what isEqualToString:@"match"]) return @([ArtistNameMatcher name:in[@"returned"] matchesRequested:in[@"requested"]]);
    if ([what isEqualToString:@"artistKey"]) {
        return @{@"lower": [in[@"name"] lowercaseString], @"key": [GalleryCacheKeys keyForArtist:in[@"name"]]};
    }
    if ([what isEqualToString:@"imageKey"]) {
        NSURL *url = [NSURL URLWithString:in[@"url"]];
        if (!url) return NSNull.null;
        return @{@"url": url.absoluteString, @"thumb": [GalleryCacheKeys keyForImageURL:url thumbnail:YES],
                 @"full": [GalleryCacheKeys keyForImageURL:url thumbnail:NO]};
    }
    return @"unknown kind of case";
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

static void runCases(NSString *file, NSUInteger atLeast, BOOL record) {
    NSArray<NSMutableDictionary *> *cases = load(file);
    check(cases.count >= atLeast, [NSString stringWithFormat:@"%@ has %lu cases", file, (unsigned long)cases.count]);
    for (NSMutableDictionary *c in cases) {
        id out = evaluate(c[@"what"], c[@"in"]);
        // A tag without a name used to be kept, and stopped the program once the panel showed it.
        if ([c[@"out"] isKindOfClass:NSDictionary.class] && [c[@"out"][@"tags"] isEqual:@[NSNull.null]]) c[@"out"][@"tags"] = @[];
        // Through JSON, so that both sides have the same kinds of number.
        out = [NSJSONSerialization JSONObjectWithData:json(out) options:NSJSONReadingFragmentsAllowed error:nil];
        if (record) {
            c[@"out"] = out;
        } else {
            check([out isEqual:c[@"out"]], [NSString stringWithFormat:@"%@: %@ %@\n  got %@\n  expected %@", file, c[@"what"],
                                            shown(c[@"in"]), shown(out), shown(orNull(c[@"out"]))]);
        }
    }
    if (record) [json(cases) writeToFile:fixture(file) atomically:YES];
}

#pragma mark - Database

static NSString *databaseIn(NSString *folder) {
    return [folder stringByAppendingPathComponent:@"foobar2000-v2/biography_cache/biography.db"];
}

static void execute(NSString *path, const char *sql) {
    sqlite3 *db = nullptr;
    sqlite3_open(path.UTF8String, &db);
    check(sqlite3_exec(db, sql, nullptr, nullptr, nullptr) == SQLITE_OK, [NSString stringWithFormat:@"%s", sql]);
    sqlite3_close(db);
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

static void writeRows(NSArray<NSDictionary *> *stored) {
    BiographyCache *cache = [[BiographyCache alloc] init];
    for (NSDictionary *s in stored) [cache cacheBiography:dataFrom(s[@"in"]) forArtist:s[@"artist"]];
    [cache fetchCachedBiographyForArtist:@"waits for the queue"];
}

static void testDatabase(BOOL record) {
    NSArray<NSMutableDictionary *> *stored = load(@"stored.json");
    check(stored.count >= 4, @"stored.json has cases");
    const char *columns = "SELECT artist_name, display_name, mbid, biography, biography_summary, biography_source, language, image_url,"
                          " image_source, image_type, tags, similar_artists, genre, country, listeners, playcount FROM artists ORDER BY artist_name";
    const char *schema = "SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY name";

    NSString *first = g_supportFolder = newFolder();
    writeRows(stored);
    NSString *written = databaseIn(g_supportFolder);
    if (record) {
        // Times that don't depend on the day of recording: old, except where the case says "fresh" (the year 2100).
        execute(written, "UPDATE artists SET cached_at = 1600000000.25, last_accessed = 1600000000.25");
        for (NSDictionary *s in stored) {
            if (![s[@"fresh"] boolValue]) continue;
            execute(written, [NSString stringWithFormat:@"UPDATE artists SET cached_at = 4102444800, last_accessed = 4102444800"
                                                         " WHERE artist_name = '%@'", [s[@"artist"] lowercaseString]].UTF8String);
        }
        execute(written, "VACUUM");
        [NSFileManager.defaultManager removeItemAtPath:fixture(@"biography.db") error:nil];
        [NSFileManager.defaultManager copyItemAtPath:written toPath:fixture(@"biography.db") error:nil];
    }
    check(rows(written, columns).count == stored.count, @"every row is written");
    check([rows(written, columns) isEqual:rows(fixture(@"biography.db"), columns)], @"rows are written as on record");
    check([rows(written, schema) isEqual:rows(fixture(@"biography.db"), schema)], @"the schema is the one on record");
    NSArray *fresh = rows(written, "SELECT 1 FROM artists WHERE cached_at = last_accessed AND abs(cached_at - strftime('%s', 'now')) < 600");
    if (!record) check(fresh.count == stored.count, @"rows are stamped with now, in Unix seconds");

    // The recorded file, opened by this code.
    g_supportFolder = newFolder();
    NSString *copy = databaseIn(g_supportFolder);
    [NSFileManager.defaultManager createDirectoryAtPath:copy.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager copyItemAtPath:fixture(@"biography.db") toPath:copy error:nil];
    BiographyCache *cache = [[BiographyCache alloc] init];
    for (NSMutableDictionary *s in stored) {
        BiographyData *data = [cache fetchCachedBiographyForArtist:s[@"ask"] ?: s[@"artist"]];
        NSMutableDictionary *out = [described(data) mutableCopy];
        out[@"stale"] = @(data.isStale);
        out[@"fromCache"] = data ? @(data.core.fromCache) : nil;
        out[@"fetchedAt"] = data ? @(jl::unixSeconds(data.core.fetchedAt)) : nil;
        id plain = [NSJSONSerialization JSONObjectWithData:json(out) options:0 error:nil];
        if (record) s[@"out"] = plain;
        else check([plain isEqual:s[@"out"]], [NSString stringWithFormat:@"stored %@\n  got %@\n  expected %@", s[@"artist"],
                                               shown(plain), shown(orNull(s[@"out"]))]);
    }
    check([cache fetchCachedBiographyForArtist:@"never stored"] == nil, @"an unknown artist has no row");
    // A read more than an hour after the last one is noted, a later stamp stays.
    check(rows(copy, "SELECT 1 FROM artists WHERE last_accessed > 1700000000 AND last_accessed < 4102444800").count
              == stored.count - rows(copy, "SELECT 1 FROM artists WHERE cached_at = 4102444800").count,
          @"reading an old row stamps it");
    if (record) [json(stored) writeToFile:fixture(@"stored.json") atomically:YES];
    for (NSString *folder in @[first, g_supportFolder]) [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

/// Where the shared URL cache of this program would lie.
static BOOL hasCacheFolder() {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [NSFileManager.defaultManager fileExistsAtPath:[caches URLByAppendingPathComponent:NSProcessInfo.processInfo.processName].path];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        const BOOL record = argc > 1 && strcmp(argv[1], "--record") == 0;
        const BOOL hadCacheFolder = hasCacheFolder();
        answerAllSessions();
        runCases(@"requests.json", 60, record);
        runCases(@"names.json", 60, record);
        runCases(@"cleaning.json", 20, record);
        testDatabase(record);
        check(g_configuration != nil && g_configuration.URLCache == nil, @"the sessions have no cache");
        check(hasCacheFolder() == hadCacheFolder, @"no folder appears in the user's caches");
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
