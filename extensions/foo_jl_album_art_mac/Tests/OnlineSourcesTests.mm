//
//  OnlineSourcesTests.mm
//  foo_jl_album_art_mac
//
//  What the online sources ask for and what they make of the replies, compared
//  with core/album_art/tests/fixtures/sources.json. The network is a protocol
//  class of this file: nothing leaves the computer. All names are invented.
//
//  ALBUMART_RECORD=<file> writes the reference instead.
//

#import "TestHarness.h"
#import <objc/runtime.h>
#import "../src/Core/iTunesProvider.h"
#import "../src/Core/DeezerProvider.h"
#import "../src/Core/CoverArtArchiveProvider.h"
#import "../src/Core/MusicBrainzProvider.h"
#import "../src/Core/TidalProvider.h"

typedef NSDictionary<NSString *, id> Dict;

#pragma mark - The network

static NSMutableArray<Dict *> *gReplies;    // in the order they are due; main thread
static NSMutableArray<Dict *> *gRequests;

@interface RecordedNetwork : NSURLProtocol
@end

@implementation RecordedNetwork
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)stopLoading {}

- (void)startLoading {
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    seen[@"method"] = self.request.HTTPMethod;
    seen[@"url"] = self.request.URL.absoluteString;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (NSString *name in @[@"Accept", @"Authorization", @"Content-Type", @"User-Agent"]) {
        NSString *value = [self.request valueForHTTPHeaderField:name];
        if (value && ![value isEqualToString:@"*/*"]) headers[name] = value;
    }
    seen[@"headers"] = headers;
    if (NSInputStream *stream = self.request.HTTPBodyStream) {
        uint8_t buffer[256];
        [stream open];
        const NSInteger n = [stream read:buffer maxLength:sizeof buffer];
        seen[@"body"] = [[NSString alloc] initWithBytes:buffer length:(NSUInteger)MAX(n, 0) encoding:NSUTF8StringEncoding];
    }
    __block Dict *reply = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{
        [gRequests addObject:seen];
        reply = gReplies.firstObject;
        if (reply) [gReplies removeObjectAtIndex:0];
    });
    if (NSString *failure = reply[@"failure"]) {
        const NSInteger code = [failure isEqual:@"timeout"] ? NSURLErrorTimedOut : [failure isEqual:@"offline"] ? NSURLErrorNotConnectedToInternet : NSURLErrorSecureConnectionFailed;
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: failure}]];
        return;
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:[reply[@"status"] integerValue] HTTPVersion:@"HTTP/1.1" headerFields:@{}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[reply[@"body"] ?: @"" dataUsingEncoding:NSUTF8StringEncoding]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

@interface NSURLSessionConfiguration (Recorded)
@end
@implementation NSURLSessionConfiguration (Recorded)
+ (NSURLSessionConfiguration *)recordedConfiguration {
    NSURLSessionConfiguration *c = [self recordedConfiguration];    // the real one, once exchanged
    c.protocolClasses = @[[RecordedNetwork class]];
    return c;
}
@end

@interface NSLocale (Recorded)
@end
@implementation NSLocale (Recorded)
+ (NSLocale *)recordedLocale { return [NSLocale localeWithLocaleIdentifier:@"cs_CZ"]; }
@end

static void Exchange(Class owner, SEL a, SEL b) {
    method_exchangeImplementations(class_getClassMethod(owner, a), class_getClassMethod(owner, b));
}

#pragma mark - The parsers, private in the providers

@interface NSObject (Testing)
- (NSArray<ArtworkResult *> *)parseArtworkFromData:(NSData *)data;
- (NSArray<ArtworkResult *> *)parseArtworkFromData:(NSData *)data mbid:(NSString *)mbid;
- (NSString *)parseMBIDFromData:(NSData *)data;
- (BOOL)parseTokenFromData:(NSData *)data token:(NSString **)token expiresIn:(NSTimeInterval *)expiresIn;
- (NSArray<NSString *> *)parseAlbumIDsFromSearchData:(NSData *)data;
- (NSArray<ArtworkResult *> *)parseArtworkFromAlbumsData:(NSData *)data;
- (NSURL *)searchURLForArtist:(NSString *)artist album:(NSString *)album;
@end

static id Described(NSArray<ArtworkResult *> *results) {
    NSMutableArray *out = [NSMutableArray array];
    for (ArtworkResult *r in results) {
        [out addObject:@{@"source": r.sourceIdentifier, @"name": r.sourceName,
                         @"thumbnail": r.thumbnailURL.absoluteString ?: NSNull.null, @"full": r.fullResolutionURL.absoluteString ?: NSNull.null,
                         @"width": @(r.resolution.width), @"height": @(r.resolution.height),
                         @"type": @(r.artworkType), @"variants": r.variants ?: @[]}];
    }
    return out;
}

static id Parsed(NSString *parser, NSString *reply) {
    NSData *data = [reply dataUsingEncoding:NSUTF8StringEncoding];
    if ([parser isEqual:@"itunes"]) return Described([[iTunesProvider sharedInstance] parseArtworkFromData:data]);
    if ([parser isEqual:@"deezer"]) return Described([[DeezerProvider sharedInstance] parseArtworkFromData:data]);
    if ([parser isEqual:@"caa"]) return Described([[CoverArtArchiveProvider sharedInstance] parseArtworkFromData:data mbid:@""]);
    if ([parser isEqual:@"tidal albums"]) return Described([[TidalProvider sharedInstance] parseArtworkFromAlbumsData:data]);
    if ([parser isEqual:@"tidal ids"]) return [[TidalProvider sharedInstance] parseAlbumIDsFromSearchData:data];
    if ([parser isEqual:@"musicbrainz"]) return [[MusicBrainzProvider sharedInstance] parseMBIDFromData:data] ?: NSNull.null;
    NSString *token = nil;
    NSTimeInterval expiresIn = 0;
    if (![[TidalProvider sharedInstance] parseTokenFromData:data token:&token expiresIn:&expiresIn]) return NSNull.null;
    return @{@"token": token, @"expiresIn": @(expiresIn)};
}

#pragma mark - Searches

static id<ArtworkSourceProvider> Provider(NSString *source) {
    if ([source isEqual:@"itunes"]) return [iTunesProvider sharedInstance];
    if ([source isEqual:@"deezer"]) return [DeezerProvider sharedInstance];
    if ([source isEqual:@"caa"]) return [CoverArtArchiveProvider sharedInstance];
    return [TidalProvider sharedInstance];
}

static void SetTidalCredentials(NSString *identifier, NSString *secret) {
    // Volatile: nothing is stored
    [[NSUserDefaults standardUserDefaults] setVolatileDomain:@{kTidalClientIDDefaultsKey: identifier, kTidalClientSecretDefaultsKey: secret} forName:NSArgumentDomain];
}

/// What was asked for, and how each search ended
static Dict *Searched(NSString *source, NSArray<Dict *> *tracks, NSArray<Dict *> *replies) {
    gRequests = [NSMutableArray array];
    gReplies = [replies mutableCopy];
    [(id)[TidalProvider sharedInstance] setValue:nil forKey:@"accessToken"];
    NSMutableArray *outcomes = [NSMutableArray array];
    for (Dict *t in tracks) {
        TrackMetadata *metadata = [[TrackMetadata alloc] initWithArtist:t[@"artist"] ?: @"" albumArtist:t[@"albumArtist"] ?: @"" album:t[@"album"] ?: @"" title:@"" musicBrainzReleaseID:t[@"releaseId"]
                                              musicBrainzReleaseGroupID:nil discogsReleaseID:nil trackPath:nil];
        __block Dict *outcome = nil;
        [Provider(source) searchWithMetadata:metadata completion:^(NSArray<ArtworkResult *> *results, NSError *error) {
            NSMutableDictionary *o = [@{@"artwork": Described(results)} mutableCopy];
            if (error) { o[@"code"] = @(error.code); o[@"message"] = error.localizedDescription; }
            outcome = o;
        }];
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:20];
        while (!outcome && limit.timeIntervalSinceNow > 0) [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        [outcomes addObject:outcome ?: @{}];
    }
    return @{@"requests": gRequests, @"outcomes": outcomes};
}

#pragma mark - Cases

static NSArray<NSArray *> *ParserCases(void) {
    NSArray *common = @[@"", @"not json", @"[]", @"{}", @"null"];
    NSMutableArray *cases = [NSMutableArray array];
    for (NSString *parser in @[@"itunes", @"deezer", @"caa", @"musicbrainz", @"tidal token", @"tidal ids", @"tidal albums"])
        for (NSString *reply in common) [cases addObject:@[parser, reply]];
    [cases addObjectsFromArray:@[
        @[@"itunes", @R"({"results":[{"artworkUrl100":"https://img.example/a/100x100bb.jpg"},{"artworkUrl100":"https://img.example/a/100x100bb.jpg"},{"artworkUrl100":"https://img.example/b/other.jpg"},{"noArtwork":true}]})"],
        @[@"itunes", @R"({"results":[{"artworkUrl100":"https://img.example/100x100bb/100x100bb.png"},{"artworkUrl100":""},{"artworkUrl100":null},{"artworkUrl100":7},null,3,"x",["y"]]})"],
        @[@"itunes", @R"({"results":[{"artworkUrl100":"https://img.example/Žluťák s mezerou/100x100bb.jpg"},{"artworkUrl100":"https://img.example/%C5%BD/100%25/100x100bb.jpg"},{"artworkUrl100":"https://img.example/%zz|[1]/100x100bb.jpg"}]})"],
        @[@"itunes", @R"({"results":[{"artworkUrl100":"http://[broken/100x100bb.jpg"},{"artworkUrl100":"relative/100x100bb.jpg"}]})"],
        @[@"itunes", @R"({"results":[{"artworkUrl100":"https://img.example/1/100x100bb.jpg","artworkUrl100":"https://img.example/2/100x100bb.jpg"},],})"],
        @[@"itunes", @R"({"results":[{"artworkUrl100":"https://img.example/1/100x100bb.jpg"}]} more)"],
        @[@"itunes", @R"({"results":{"artworkUrl100":"https://img.example/1/100x100bb.jpg"}})"],
        @[@"itunes", @"{\"results\":[{\"artworkUrl100\":\"https://img.example/1/100x100bb\\u0301.jpg\"},{\"artworkUrl100\":\"https://img.example/1200x1200bb.jpg\"}]}"],
        @[@"deezer", @R"({"data":[{"cover_xl":"https://img.example/a/1000x1000.jpg","cover_medium":"https://img.example/a/250x250.jpg"},{"cover_xl":"https://img.example/a/1000x1000.jpg"},{"cover_medium":"https://img.example/b/250x250.jpg"},{"cover_xl":"https://img.example/c/1000x1000.jpg"}]})"],
        @[@"deezer", @R"({"data":[{"cover_xl":"https://img.example/a.jpg","cover_medium":""},{"cover_xl":"https://img.example/b.jpg","cover_medium":null},{"cover_xl":"https://img.example/c.jpg","cover_medium":5},{"cover_xl":""},{"cover_xl":null},{"cover_xl":true},null,[],"x"]})"],
        @[@"deezer", @R"({"data":[{"cover_xl":"https://img.example/ü 1.jpg","cover_medium":"https://img.example/ü 2.jpg"},{"cover_xl":"http://[broken","cover_medium":"http://[broken"}]})"],
        @[@"deezer", @R"({"data":null})"],
        @[@"deezer", @R"({"error":{"type":"Exception","message":"Quota limit exceeded","code":4}})"],
        @[@"caa", @R"({"images":[{"image":"https://img.example/f.jpg","types":["Front"],"thumbnails":{"500":"https://img.example/f-500.jpg","250":"https://img.example/f-250.jpg"}},{"image":"https://img.example/b.jpg","types":["Back"],"thumbnails":{"250":"https://img.example/b-250.jpg"}},{"image":"https://img.example/m.jpg","types":["Medium"],"comment":"CD 1"},{"types":["Front"]}]})"],
        @[@"caa", @R"({"images":[{"image":"https://img.example/1.jpg","types":["Front","Back"]},{"image":"https://img.example/2.jpg","types":["Booklet","Tray"]},{"image":"https://img.example/3.jpg","types":["Tray","Spine"]},{"image":"https://img.example/4.jpg"},{"image":"https://img.example/5.jpg","types":[]},{"image":"https://img.example/6.jpg","types":"Back"}]})"],
        @[@"caa", @R"({"images":[{"image":"https://img.example/1.jpg","types":["Picture Disc"]},{"image":"https://img.example/2.jpg","types":["BACK"]},{"image":"https://img.example/3.jpg","types":["CD Tray"]},{"image":"https://img.example/4.jpg","types":["Discography"]},{"image":"https://img.example/5.jpg","types":[null,7,"Back",{}]}]})"],
        @[@"caa", @R"({"images":[{"image":"https://img.example/1.jpg","types":["Poster","Front"],"comment":"Obi strip"},{"image":"https://img.example/2.jpg","types":["Liner","Sticker","Raw/Unedited","Obi"],"comment":""},{"image":"https://img.example/3.jpg","types":["Back"],"comment":null},{"image":"https://img.example/4.jpg","types":["Front"],"comment":"Žlutý vinyl, 180 g"}]})"],
        @[@"caa", @R"({"images":[{"image":"https://img.example/1.jpg","thumbnails":{"500":null,"250":"https://img.example/1-250.jpg"}},{"image":"https://img.example/2.jpg","thumbnails":{"large":"https://img.example/2-large.jpg","small":"https://img.example/2-small.jpg"}},{"image":"https://img.example/3.jpg","thumbnails":{"small":"https://img.example/3-small.jpg"}},{"image":"https://img.example/4.jpg","thumbnails":[]},{"image":"https://img.example/5.jpg","thumbnails":{"500":""}}]})"],
        @[@"caa", @R"({"images":[{"image":""},{"image":null},{"image":3},null,{"image":"http://[broken"},{"image":"https://img.example/a b.jpg","thumbnails":{"500":"http://[broken"}},{"image":"https://img.example/a b.jpg"}]})"],
        @[@"caa", @R"({"images":{"image":"https://img.example/1.jpg"}})"],
        @[@"caa", @"{\"images\":[{\"image\":\"https://img.example/1.jpg\",\"types\":[\"disc\\u0301\"]},{\"image\":\"https://img.example/2.jpg\",\"types\":[\"\\uFEFFBack\"]},{\"image\":\"https://img.example/3.jpg\",\"types\":[\"OB\\u0130\"]}]}"],
        @[@"musicbrainz", @R"({"releases":[{"id":"low-id","score":40},{"id":"good-id","score":95},{"id":"other-id","score":100}]})"],
        @[@"musicbrainz", @R"({"releases":[{"id":"x","score":10}]})"],
        @[@"musicbrainz", @R"({"releases":[]})"],
        @[@"musicbrainz", @R"({"releases":{"id":"x"}})"],
        @[@"musicbrainz", @R"({"releases":[{"id":"a","score":true},{"id":"b","score":79.9},{"id":"c","score":80}]})"],
        @[@"musicbrainz", @R"({"releases":[{"id":"a","score":"10"}]})"],
        @[@"musicbrainz", @R"({"releases":[{"id":"a","score":18446744073709551615},{"id":"b","score":null}]})"],
        @[@"musicbrainz", @R"({"releases":[null,5,{"id":"","score":100},{"id":7,"score":100},{"score":100},{"id":"no-score"}]})"],
        @[@"tidal token", @R"({"access_token":"tok-123._~+/=","expires_in":86400})"],
        @[@"tidal token", @R"({"access_token":"tok"})"],
        @[@"tidal token", @R"({"access_token":"tok","expires_in":"60"})"],
        @[@"tidal token", @R"({"access_token":"tok","expires_in":true})"],
        @[@"tidal token", @R"({"access_token":"tok","expires_in":-1.5})"],
        @[@"tidal token", @R"({"access_token":""})"],
        @[@"tidal token", @R"({"access_token":"to k"})"],
        @[@"tidal token", @"{\"access_token\":\"tok\\r\\nX-Injected: 1\"}"],
        @[@"tidal token", @"{\"access_token\":\"tok\\u00e9\"}"],
        @[@"tidal token", @"{\"access_token\":\"tok\\u0000\"}"],
        @[@"tidal token", @R"({"access_token":42})"],
        @[@"tidal token", @R"({"error":"invalid_client"})"],
        @[@"tidal token", [NSString stringWithFormat:@"{\"access_token\":\"%@\"}", [@"" stringByPaddingToLength:8193 withString:@"a" startingAtIndex:0]]],
        @[@"tidal ids", @R"({"data":{"id":"q","type":"searchResults","relationships":{"albums":{"data":[{"id":"11","type":"albums"},{"id":"22","type":"albums"}]}}},"included":[{"id":"22","type":"albums"},{"id":"33","type":"albums"},{"id":"99","type":"artists"}]})"],
        @[@"tidal ids", @R"({"included":[{"id":"1","type":"albums"},{"id":"2","type":"albums"},{"id":"3","type":"albums"},{"id":"4","type":"albums"},{"id":"5","type":"albums"},{"id":"6","type":"albums"}]})"],
        @[@"tidal ids", @R"({"data":[{"relationships":{}}],"included":[{"id":7,"type":"albums"},{"id":"","type":"albums"},{"id":"8"},{"id":"9","type":3},null,"x",{"id":"10","type":"albums"}]})"],
        @[@"tidal ids", @R"({"data":{"relationships":{"albums":{"data":{"id":"1","type":"albums"}}}},"included":{"id":"2","type":"albums"}})"],
        @[@"tidal ids", @R"({"data":{"relationships":{"albums":null}}})"],
        @[@"tidal ids", @R"({"data":{"relationships":[1]}})"],
        @[@"tidal albums", @R"({"data":[{"id":"11","type":"albums","relationships":{"coverArt":{"data":[{"id":"art-1","type":"artworks"}]}}},{"id":"22","type":"albums","relationships":{"coverArt":{"data":{"id":"art-2","type":"artworks"}}}},{"id":"33","type":"albums","relationships":{}}],"included":[{"id":"art-1","type":"artworks","attributes":{"files":[{"href":"https://img.example/a/640.jpg","meta":{"width":640,"height":640}},{"href":"https://img.example/a/1280.jpg","meta":{"width":1280,"height":1280}},{"href":"https://img.example/a/160.jpg","meta":{"width":160,"height":160}}]}},{"id":"art-2","type":"artworks","attributes":{"files":[{"href":"https://img.example/b/320.jpg","meta":{"width":320,"height":320}}]}}]})"],
        @[@"tidal albums", @R"({"data":[{"relationships":{"coverArt":{"data":[{"id":"1"},{"id":"1"},{"id":"2"},{"id":"3"},{"id":"4"},{"id":5},null,{"id":"missing"}]}}},null,{"relationships":null},{"relationships":{"coverArt":"x"}},{"relationships":{"coverArt":{"data":null}}}],"included":[{"id":"1","type":"artworks","attributes":{"files":[{"href":"https://img.example/old.jpg"}]}},{"id":"1","type":"artworks","attributes":{"files":[{"href":"https://img.example/1.jpg"},{"href":"https://img.example/1b.jpg"}]}},{"id":"2","type":"artworks","attributes":{"files":[{"href":"https://img.example/1.jpg"}]}},{"id":"3","type":"artworks","attributes":{"files":[]}},{"id":"4","type":"other","attributes":{"files":[{"href":"https://img.example/4.jpg"}]}}]})"],
        @[@"tidal albums", @R"({"data":[{"relationships":{"coverArt":{"data":[{"id":"1"},{"id":"2"},{"id":"3"},{"id":"4"}]}}}],"included":[{"id":"1","type":"artworks","attributes":{"files":[{"href":"https://img.example/1a.jpg","meta":{"width":400,"height":400}},{"href":"https://img.example/1b.jpg","meta":{"width":600,"height":400}},{"href":"https://img.example/1c.jpg","meta":{"width":400,"height":600}},{"href":"","meta":{"width":9000,"height":9000}},{"meta":{"width":9000,"height":9000}},5]}},{"id":"2","type":"artworks","attributes":{"files":[{"href":"https://img.example/2.jpg","meta":{"width":"800","height":true}}]}},{"id":"3","type":"artworks","attributes":{"files":[{"href":"https://img.example/3.jpg","meta":{"width":-1,"height":5}}]}},{"id":"4","type":"artworks","attributes":{"files":[{"href":"https://img.example/4 ž.jpg","meta":{"width":1280.5,"height":720}}]}}]})"],
        @[@"tidal albums", @R"({"data":[{"relationships":{"coverArt":{"data":[{"id":"1"},{"id":"2"}]}}}],"included":[{"id":"1","type":"artworks","attributes":{"files":[{"href":"http://[broken","meta":{"width":1280,"height":1280}},{"href":"https://img.example/1.jpg","meta":{"width":500,"height":500}}]}},{"id":"2","type":"artworks","attributes":{"files":[{"href":"https://img.example/2.jpg","meta":{"width":1280,"height":1280}},{"href":"http://[broken","meta":{"width":500,"height":500}}]}}]})"],
        @[@"tidal albums", @R"({"data":{"relationships":{"coverArt":{"data":{"id":"1"}}}},"included":[]})"],
    ]];
    return cases;
}

static NSArray<NSArray<NSString *> *> *Names(void) {
    return @[@[@"Hakan Polat", @"First Light"], @[@"Žofie Kučerová", @"Říční duch"], @[@"A&B + C", @"What? (Live) [2024]"], @[@"AC/DC: \"Back\"", @"100% #1"],
             @[@"back\\slash", @"ends with \\"], @[@"O'Neil; Smith, J.", @"a=b*c~d!e$f@g"], @[@"日本 太郎", @"夜 🦊"], @[@"e\u0301 decomposed", @"quote\"\u0301 mark"],
             @[@"\uFEFFmarked", @"tab\tand\nline"], @[@"-._~", @"+-&|!(){}[]^\"~*?:\\/"], @[@" spaces ", @"<tag> `x` {y} ^z"], @[@"%41", @"1+1=2"]];
}

static NSArray<Dict *> *SearchCases(void) {
    NSDictionary *track = @{@"artist": @"Hakan Polat", @"albumArtist": @"Polat Trio", @"album": @"First Light"};
    NSDictionary *tagged = @{@"artist": @"Hakan Polat", @"album": @"First Light", @"releaseId": @"01234567-89AB-cdef-0123-456789abcdef"};
    NSDictionary *ok = @{@"status": @200};
    NSDictionary *(^reply)(NSInteger, NSString *) = ^(NSInteger status, NSString *body) { return @{@"status": @(status), @"body": body}; };
    NSDictionary *token = reply(200, @R"({"access_token":"tok-1","expires_in":86400})");
    NSDictionary *token2 = reply(200, @R"({"access_token":"tok-2","expires_in":90})");
    NSDictionary *shortToken = reply(200, @R"({"access_token":"tok-3","expires_in":60})");
    NSDictionary *ids = reply(200, @R"({"included":[{"id":"11","type":"albums"},{"id":"a,b","type":"albums"}]})");
    NSDictionary *albums = reply(200, @R"({"data":[{"relationships":{"coverArt":{"data":{"id":"1"}}}}],"included":[{"id":"1","type":"artworks","attributes":{"files":[{"href":"https://img.example/1.jpg","meta":{"width":1280,"height":1280}}]}}]})");
    NSDictionary *release = reply(200, @R"({"releases":[{"id":"fedcba98-7654-3210-fedc-ba9876543210","score":100}]})");
    NSDictionary *images = reply(200, @R"({"images":[{"image":"https://img.example/f.jpg","types":["Front"]}]})");

    NSMutableArray *cases = [NSMutableArray array];
    void (^add)(NSString *, NSArray *, NSArray *) = ^(NSString *source, NSArray *tracks, NSArray *replies) {
        [cases addObject:@{@"source": source, @"tracks": tracks, @"replies": replies}];
    };
    NSArray *failures = @[@{@"failure": @"timeout"}, @{@"failure": @"offline"}, @{@"failure": @"No secure connection."}];
    NSArray *bad = [failures arrayByAddingObjectsFromArray:@[reply(404, @""), reply(500, @"oops"), reply(429, @""), reply(204, @""), ok]];
    for (NSString *source in @[@"itunes", @"deezer"]) {
        for (Dict *r in bad) add(source, @[track], @[r]);
        add(source, @[@{@"artist": @"Hakan Polat"}, @{@"album": @"First Light"}, @{@"albumArtist": @"Polat Trio", @"album": @"First Light"}], @[]);
    }
    add(@"itunes", @[track], @[reply(200, @R"({"results":[{"artworkUrl100":"https://img.example/a/100x100bb.jpg"}]})")]);
    add(@"deezer", @[track], @[reply(200, @R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})")]);
    for (Dict *r in bad) add(@"caa", @[tagged], @[r]);
    add(@"caa", @[tagged], @[images]);
    add(@"caa", @[track], @[release, images]);
    add(@"caa", @[@{@"artist": @"Hakan Polat", @"album": @"First Light", @"releaseId": @"../../evil"}], @[release, images]);
    add(@"caa", @[@{@"artist": @"Hakan Polat", @"album": @"First Light", @"releaseId": @"{01234567-89AB-cdef-0123-456789abcdef}"}], @[release, images]);
    add(@"caa", @[@{@"releaseId": @"01234567-89ab-cdef-0123-456789abcdef"}], @[images]);
    add(@"caa", @[@{@"artist": @"Hakan Polat"}, @{@"albumArtist": @"Polat Trio", @"album": @"First Light"}], @[]);
    for (Dict *r in [failures arrayByAddingObjectsFromArray:@[reply(503, @""), reply(500, @""), reply(200, @"{}"), reply(200, @R"({"releases":[{"id":"no-uuid"}]})")]]) add(@"caa", @[track], @[r]);
    add(@"tidal", @[@{@"artist": @"Hakan Polat"}], @[]);
    add(@"tidal", @[track], @[token, ids, albums]);
    add(@"tidal", @[track, track], @[token, ids, albums, ids, albums]);
    add(@"tidal", @[track, track], @[token2, ids, albums, ids, albums]);
    add(@"tidal", @[track, track], @[shortToken, ids, albums, token, ids, albums]);
    for (Dict *r in [failures arrayByAddingObjectsFromArray:@[reply(400, @""), reply(200, @"{}")]]) add(@"tidal", @[track], @[r]);
    for (Dict *r in bad) add(@"tidal", @[track], @[token, r]);
    for (Dict *r in bad) add(@"tidal", @[track], @[token, ids, r]);
    add(@"tidal", @[track, track], @[token, reply(401, @""), token2, ids, albums]);
    add(@"tidal", @[track, track], @[token, ids, reply(401, @""), token2, ids, albums]);
    return cases;
}

static Dict *Reference(void) {
    NSMutableArray *parsed = [NSMutableArray array], *queries = [NSMutableArray array], *searches = [NSMutableArray array];
    for (NSArray *c in ParserCases()) [parsed addObject:@{@"parser": c[0], @"reply": c[1], @"result": Parsed(c[0], c[1])}];
    for (NSArray *n in Names()) {
        NSMutableDictionary *q = [@{@"artist": n[0], @"album": n[1]} mutableCopy];
        q[@"musicbrainz"] = [[MusicBrainzProvider sharedInstance] searchURLForArtist:n[0] album:n[1]].absoluteString;
        NSArray *tracks = @[@{@"artist": n[0], @"album": n[1]}];
        q[@"itunes"] = Searched(@"itunes", tracks, @[@{@"status": @404}])[@"requests"][0][@"url"];
        q[@"deezer"] = Searched(@"deezer", tracks, @[@{@"status": @404}])[@"requests"][0][@"url"];
        q[@"tidal"] = Searched(@"tidal", tracks, @[@{@"status": @200, @"body": @R"({"access_token":"t"})"}, @{@"status": @404}])[@"requests"][1][@"url"];
        [queries addObject:q];
    }
    for (Dict *c in SearchCases()) {
        NSMutableDictionary *s = [c mutableCopy];
        [s addEntriesFromDictionary:Searched(c[@"source"], c[@"tracks"], c[@"replies"])];
        [searches addObject:s];
    }
    return @{@"parsed": parsed, @"queries": queries, @"searches": searches};
}

int main(void) {
    @autoreleasepool {
        Exchange([NSURLSessionConfiguration class], @selector(defaultSessionConfiguration), @selector(recordedConfiguration));
        Exchange([NSLocale class], @selector(currentLocale), @selector(recordedLocale));
        SetTidalCredentials(@"client", @"s3cret:ž");

        Dict *now = Reference();
        NSMutableString *text = [NSMutableString string];    // a line for each case
        for (NSString *part in @[@"parsed", @"queries", @"searches"]) {
            [text appendFormat:@"%@\n\"%@\": [", text.length ? @"]," : @"{", part];
            for (Dict *c in now[part]) {
                NSData *line = [NSJSONSerialization dataWithJSONObject:c options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:NULL];
                [text appendFormat:@"%@\n%@", c == [now[part] firstObject] ? @"" : @",", [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding]];
            }
        }
        [text appendString:@"]\n}\n"];
        NSData *written = [text dataUsingEncoding:NSUTF8StringEncoding];
        if (const char *path = getenv("ALBUMART_RECORD")) return [written writeToFile:@(path) atomically:YES] ? 0 : 1;

        NSString *file = [[@(__FILE__) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"../../../core/album_art/tests/fixtures/sources.json"];
        Dict *reference = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] options:0 error:NULL];
        now = [NSJSONSerialization JSONObjectWithData:written options:0 error:NULL];
        for (NSString *part in @[@"parsed", @"queries", @"searches"]) {
            TEST_CONTEXT(part.UTF8String);
            CHECK_EQ([now[part] count], [reference[part] count], "cases");
            for (NSUInteger i = 0; i < [now[part] count]; i++) {
                const BOOL same = [now[part][i] isEqual:reference[part][i]];
                CHECK_TRUE(same, "as recorded");
                if (!same) printf("%s\n", [now[part][i] description].UTF8String);
            }
        }
        SetTidalCredentials(@"client", @"");
        CHECK_FALSE([TidalProvider sharedInstance].isConfigured, "no secret");
        SetTidalCredentials(@"", @"secret");
        CHECK_FALSE([TidalProvider sharedInstance].isConfigured, "no client");
        CHECK_EQ([Searched(@"tidal", @[@{@"artist": @"a", @"album": @"b"}], @[])[@"outcomes"][0][@"code"] integerValue], ArtworkFetchErrorAPIError, "not configured");
    }
    return test_summary("OnlineSourcesTests");
}
