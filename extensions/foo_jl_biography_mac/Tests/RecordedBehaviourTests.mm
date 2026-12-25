//
//  RecordedBehaviourTests.mm
//  foo_jl_biography_mac
//
//  Sends the requests on record in core/biography/tests/fixtures through the Mac's network and compares what is asked and
//  what comes of it. Compares the database with the one on record. With --record the program writes that one and
//  stored.json anew; do that only when the behaviour is meant to change.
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
static NSString *g_cancelAt;                         // the lookup is cancelled when an address with this is asked

static NSDictionary *replyTo(NSURLRequest *request) {
    if (g_cancelAt && [request.URL.absoluteString containsString:g_cancelAt]) jl::biography::biographyLookup()->cancel();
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
static id described(const std::string &s) { return jl::ns(s); }
static id described(const std::optional<std::string> &s) { return orNull(text(s)); }

static NSArray *described(const std::vector<jl::biography::ArtistImage> &images) {
    NSMutableArray *out = [NSMutableArray array];
    for (const jl::biography::ArtistImage &core : images) {
        [out addObject:@{@"url": jl::ns(core.url), @"thumbnail": orNull(text(core.thumbnailUrl)),
                         @"type": @((int)core.type), @"source": @((int)core.source), @"likes": @(core.likes),
                         @"width": @(core.originalSize.w), @"height": @(core.originalSize.h)}];
    }
    return out;
}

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

static std::optional<std::string> url(NSString *text) { return jl::optStr(text ? [NSURL URLWithString:text].absoluteString : nil); }

static jl::biography::Biography biographyFrom(NSDictionary *in) {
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
    return b;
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
    else if (source == "musicbrainz") sources->lookUpArtistId(name, cancel, finish);
    else if (source == "musicbrainz-links") sources->lookUpWikidataId(name, cancel, finish);
    else if (source == "wikipedia") sources->wikipediaText(name, cancel, finish);
    else if (source == "fanarttv") sources->imagesFromFanartTv(name, cancel, finish);
    else if (source == "audiodb") sources->imagesFromAudioDb(name, cancel, finish);
    else if (source == "deezer") sources->imagesFromDeezer(name, cancel, finish);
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
    check(count == 216, @"every request on record is sent");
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
    const auto store = jl::biography::makeBiographyStore();        // writes all before it is gone
    for (NSDictionary *s in stored) store->keep(biographyFrom(s[@"in"]), jl::str(s[@"artist"]));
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
    const auto store = jl::biography::makeBiographyStore();
    for (NSMutableDictionary *s in stored) {
        const auto found = store->find(jl::str(s[@"ask"] ?: s[@"artist"]));
        NSMutableDictionary *out = found ? [described(*found) mutableCopy] : [NSMutableDictionary dictionary];
        out[@"stale"] = @(found && found->stale);
        out[@"fromCache"] = found ? @(found->fromCache) : nil;
        out[@"fetchedAt"] = found ? @(jl::unixSeconds(found->fetchedAt)) : nil;
        id plain = [NSJSONSerialization JSONObjectWithData:json(out) options:0 error:nil];
        if (record) s[@"out"] = plain;
        else check([plain isEqual:s[@"out"]], [NSString stringWithFormat:@"stored %@\n  got %@\n  expected %@", s[@"artist"],
                                               shown(plain), shown(orNull(s[@"out"]))]);
    }
    check(!store->find("never stored"), @"an unknown artist has no row");
    // A read more than an hour after the last one is noted, a later stamp stays.
    check(rows(copy, "SELECT 1 FROM artists WHERE last_accessed > 1700000000 AND last_accessed < 4102444800").count
              == stored.count - rows(copy, "SELECT 1 FROM artists WHERE cached_at = 4102444800").count,
          @"reading an old row stamps it");
    if (record) [json(stored) writeToFile:fixture(@"stored.json") atomically:YES];
    for (NSString *folder in @[first, g_supportFolder]) [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

#pragma mark - Lookup

/// The biography, and the number of requests it took.
static std::optional<jl::biography::Biography> fetched(NSString *artist, NSArray<NSDictionary *> *replies, NSUInteger *requests) {
    @synchronized (LocalProtocol.class) {
        g_replies = [replies mutableCopy];
        g_requests = [NSMutableArray array];
    }
    __block BOOL done = NO;
    __block std::optional<jl::biography::Biography> result;
    jl::biography::biographyLookup()->start(jl::str(artist), false, ^(jl::Result<jl::biography::Biography> found) {
        if (found) result = found.value();
        done = YES;
    });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:60];
    while (!done && limit.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    if (!done) {
        printf("FAIL no answer from the lookup\n");
        exit(1);
    }
    @synchronized (LocalProtocol.class) { *requests = g_requests.count; }
    return result;
}

/// A known defect: what was found before the cancelling is stored as if it were all, so the rest isn't asked for until the row is stale.
static void testCancelledLookupIsStored() {
    g_supportFolder = newFolder();                                 // the shared lookup opens its database here
    NSString *known = @"0a1b2c3d-1111-2222-3333-444455556666";
    NSDictionary *without = @{@"body": @R"({"artist": {"name": "Quiet Harbour"}})"};
    NSDictionary *with = @{@"body": [NSString stringWithFormat:@R"({"artist": {"name": "Quiet Harbour", "mbid": "%@"}})", known]};
    NSDictionary *links = @{@"body": @R"({"relations": [{"type": "wikidata", "url": {"resource": "https://www.wikidata.org/wiki/Q1"}}]})"};
    struct { NSString *artist, *cancelAt; NSArray *replies; NSString *mbid; } cases[] = {
        {@"Cancelled at the id", @"musicbrainz.org/ws/2/artist?", @[without], nil},
        {@"Cancelled at the links", @"inc=url-rels", @[with], known},
        {@"Cancelled at the text", @"wikidata.org", @[with, links], known}};
    for (const auto &c : cases) {
        NSUInteger requests = 0;
        g_cancelAt = c.cancelAt;
        const auto first = fetched(c.artist, c.replies, &requests);
        g_cancelAt = nil;
        check(first && requests == c.replies.count + 1, [c.artist stringByAppendingString:@": what there is comes without an error"]);
        const auto again = fetched(c.artist, @[], &requests);
        check(again && !again->stale && requests == 0, [c.artist stringByAppendingString:@": the next time nothing is asked"]);
        check(again && !again->hasBiography() && again->mbid == jl::optStr(c.mbid),
              [c.artist stringByAppendingString:@": and the rest is missing"]);
    }
    [NSFileManager.defaultManager removeItemAtPath:g_supportFolder error:nil];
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
        g_answer = ^(NSURLRequest *request) { return replyTo(request); };
        g_lastReplyStays = YES;
        testRequests();
        g_lastReplyStays = NO;
        testDatabase(record);
        testCancelledLookupIsStored();
        check(g_configuration != nil && g_configuration.URLCache == nil, @"the sessions have no cache");
        check(hasCacheFolder() == hadCacheFolder, @"no folder appears in the user's caches");
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
