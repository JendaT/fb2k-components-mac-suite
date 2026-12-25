//
//  ParsersSideBySideTests.mm
//  foo_jl_biography_mac
//
//  Gives the Foundation parsers and core's the same names, texts and replies, on record and made up, and compares
//

#import "../src/Core/ArtistImage.h"
#import "../src/Core/ArtistNameMatcher.h"
#import "../src/Core/BiographyData.h"
#import "../src/Core/GalleryCacheKeys.h"
#import "../src/Core/GalleryImageParsing.h"
#import "../src/Core/LastFmParsing.h"
#import "../src/Core/MusicBrainzParsing.h"
#import "../src/Core/WikipediaParsing.h"
#import "Bridge.h"
#include "biography/CacheKeys.h"
#include "biography/ImageReplies.h"
#include "biography/LastFmReply.h"
#include "biography/MusicBrainzReply.h"
#include "biography/NameMatching.h"
#include "biography/WikipediaReply.h"

using jl::Json;

static int g_failures = 0;
static int g_checks = 0;

static void check(BOOL ok, NSString *(^what)(void)) {
    g_checks++;
    if (ok || ++g_failures > 40) return;
    printf("FAIL %s\n", what().UTF8String);
}

static NSString *shown(id value) { return value ? [value description] : @"nothing"; }

static void same(id mine, id old, NSString *what, id input) {
    check(mine == old || [mine isEqual:old], ^{ return [NSString stringWithFormat:@"%@ of %@\n  core %@\n  old  %@", what, input, shown(mine), shown(old)]; });
}

static NSString *text(const std::optional<std::string> &s) { return s ? jl::ns(*s) : nil; }

#pragma mark - What each side makes of a value

static NSArray *described(const std::vector<jl::biography::ArtistImage> &images) {
    NSMutableArray *out = [NSMutableArray array];
    for (const auto &i : images) {
        [out addObject:[NSString stringWithFormat:@"%@ %@ %d %d %lld %g %g", jl::ns(i.url), text(i.thumbnailUrl), (int)i.type, (int)i.source,
                        (long long)i.likes, i.originalSize.w, i.originalSize.h]];
    }
    return out;
}

static NSArray *described(NSArray<ArtistImage *> *images) {
    std::vector<jl::biography::ArtistImage> all;
    for (ArtistImage *i in images) all.push_back(i.core);
    return described(all);
}

static NSArray *described(const jl::biography::Biography &b) {
    const auto word = [](const std::optional<std::string> &s) -> id { return text(s) ?: NSNull.null; };
    NSMutableArray *out = [@[word(b.artistName), word(b.mbid), word(b.biography), word(b.summary), word(b.language), word(b.imageUrl), word(b.genre),
                             word(b.country), @((int)b.source), @((int)b.imageSource), @((int)b.imageType), @(b.listeners), @(b.playcount),
                             b.tags ? jl::ns(*b.tags) : NSNull.null, @(b.similar.has_value())] mutableCopy];
    if (b.similar) for (const auto &s : *b.similar) [out addObject:@[word(s.name), word(s.thumbnailUrl), word(s.mbid)]];
    return out;
}

#pragma mark - Comparing

static void compareNames(NSString *returned, NSString *requested) {
    same(@(jl::biography::nameMatches(jl::str(returned), jl::str(requested))), @([ArtistNameMatcher name:returned matchesRequested:requested]),
         @"match", @[returned, requested]);
}

static void compareKeys(NSString *name) {
    same(jl::ns(jl::biography::galleryFileName(jl::str(name))), [GalleryCacheKeys keyForArtist:name], @"gallery", name);
    NSURL *url = [NSURL URLWithString:name];
    if (!url) return;
    for (const bool thumbnail : {true, false}) {
        same(jl::ns(jl::biography::imageFileName(jl::str(url.absoluteString), thumbnail)), [GalleryCacheKeys keyForImageURL:url thumbnail:thumbnail], @"image", name);
    }
}

static void compareCleaning(NSString *s) {
    NSString *old = [LastFmParsing cleanBiographyText:s];
    // Cut through a character of two units, the old text ends with half of it.
    if (s.length > 50000 && CFStringIsSurrogateHighCharacter([s characterAtIndex:49999])) return;
    same(jl::ns(jl::biography::cleanBiographyText(jl::str(s))), old, @"cleaned", s.length > 300 ? [s substringToIndex:300] : s);
}

static void compareId(NSString *s) {
    same(@(jl::biography::isMusicBrainzId(jl::str(s))), @([GalleryImageParsing isValidMBID:s]), @"id", s);
}

/// Every reader gets every reply.
static void compareReply(NSData *data, NSString *requested) {
    id old = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    const auto parsed = jl::parseJson({static_cast<const char *>(data.bytes), data.length});
    NSString *input = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    same(@(static_cast<bool>(parsed)), @(old != nil), @"JSON", input);
    if (!old || !parsed) return;
    const Json &json = parsed.value();
    const std::string name = jl::str(requested);

    NSArray *results = [old isKindOfClass:NSDictionary.class] ? old[@"data"] : old;
    const Json *found = json.asObject() ? json.find("data") : &json;
    id best = [ArtistNameMatcher bestMatchInResults:results forName:requested nameKey:@"name"];
    const Json *mine = found ? jl::biography::bestMatch(*found, name, "name") : nullptr;
    same(mine ? @(mine - found->asArray()->data()) : nil, best ? @([results indexOfObjectIdenticalTo:best]) : nil, @"best match", input);

    if (![old isKindOfClass:NSDictionary.class]) return;
    same(described(jl::biography::fanartTvImages(json)), described([GalleryImageParsing imagesFromFanartTvResponse:old]), @"Fanart.tv", input);
    same(described(jl::biography::audioDbImages(json)), described([GalleryImageParsing imagesFromAudioDbArtist:old]), @"TheAudioDB", input);
    const auto deezer = jl::biography::deezerImage(json);
    ArtistImage *oldDeezer = [GalleryImageParsing imageFromDeezerArtist:old];
    same(deezer ? described(std::vector{*deezer}) : nil, oldDeezer ? described(@[oldDeezer]) : nil, @"Deezer", input);
    same(text(jl::biography::bestMusicBrainzId(json, name)), [MusicBrainzParsing bestMBIDFromSearchResponse:old requestedName:requested], @"search", input);
    same(text(jl::biography::wikidataId(json)), [MusicBrainzParsing wikidataQIDFromArtistResponse:old], @"links", input);
    same(text(jl::biography::articleSummary(json)), [WikipediaParsing summaryExtractFromResponse:old], @"summary", input);
    same(text(jl::biography::englishTitle(json)), [WikipediaParsing enwikiTitleFromWikidataResponse:old], @"title", input);

    const auto artist = jl::biography::readLastFmArtist(json, name, jl::WallTime{});
    NSArray *oldArtist = nil;
    // What stopped the program is refused.
    @try { oldArtist = described([LastFmParsing biographyDataFromArtistInfoResponse:old artistName:requested].core); } @catch (NSException *) {}
    same(artist ? described(*artist) : nil, oldArtist, @"Last.fm", input);
}

#pragma mark - Made up

static uint64_t g_state = 0xB10B10;
static NSUInteger below(NSUInteger n) {
    g_state ^= g_state << 13;
    g_state ^= g_state >> 7;
    g_state ^= g_state << 17;
    return (NSUInteger)(g_state % n);
}
static id one(NSArray *of) { return of[below(of.count)]; }

static NSString *joined(NSArray<NSString *> *pieces, NSUInteger most) {
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger n = below(most + 1); n > 0; n--) [s appendString:one(pieces)];
    return s;
}

/// Without digits: Foundation searches in another way for what begins with one, see core/common/Text.h.
static NSString *name() {
    return joined(@[@"The ", @"the ", @"A ", @"an ", @"Fog", @"fog", @"FOG", @"é", @"e\u0301", @"É", @"\u0301", @" ", @"Quiet", @"ß", @"İ", @"Σ",
                    @"🦊", @"👩‍🎤", @"\u200b", @"\u00a0", @"한", @"\u1112\u1161\u11ab", @"ﬁ", @"x", @"\u200d"], 5);
}

static NSString *address() {
    NSString *s = joined(@[@"https://img.example/", @"HTTP://a.example/", @"img.example", @"/", @"a", @"ü", @" ", @"%20", @"%", @"?", @"#", @"[1]", @":", @"Q12", @"wiki/", @"Q", @"\u0661",
                    @"d41d8cd98f00b204e9800998ecf8427e", @"2a96cbd8b46e442fc41c2b86b821562f", @"\u0301", @"."], 6);
    // NSURL takes an address that begins with a colon, core doesn't. Nobody serves an image there.
    while ([s hasPrefix:@":"]) s = [s substringFromIndex:1];
    return s;
}

static NSString *markup() {
    return joined(@[@"&amp;", @"&lt;", @"&gt;", @"&quot;", @"&#39;", @"&nbsp;", @"amp;", @"lt;", @"&", @"<", @">", @"<b>", @"</a>", @"<a href=\"x\">", @"Read more on Last.fm",
                    @"read MORE on last.FM", @"Read more on La\u017ft.fm", @"Read more on Last.fm\u0301", @"Read more on ", @"Last.fm", @" ", @"\n", @"\u200b", @"\u0301", @"🦊", @"text", @"é",
                    @"&amp\u037e", @"&lt;\u0301", @"\u00a0", @"."], 12);
}

static id wrongly(id value) {
    switch (below(40)) {
        case 0: return NSNull.null;
        case 1: return @5;
        case 2: return @[];
        case 3: return @{};
        case 4: return @"";
        case 5: return @YES;
        default: return value;
    }
}

static NSDictionary *object(NSDictionary<NSString *, id (^)(void)> *fields) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *key in [fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) if (below(5) > 0) out[key] = wrongly(fields[key]());
    return out;
}
static NSArray *array(id (^make)(void)) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger n = below(4); n > 0; n--) [out addObject:wrongly(make())];
    return out;
}

static id count() { return one(@[@"12", @"-3", @" 7x", @"", @"99999999999999999999", @90, @95.5, @-1, @YES, @1e300, @"\u0661\u0662", @"100"]); }
static id mbid() { return one(@[@"0a1b2c3d-1111-2222-3333-444455556666", @"AABBCCDD-1111-2222-3333-444455556666", @"", @"0a1b2c3d", @"0a1b2c3d-1111-2222-3333-444455556666\n"]); }
static id picture() { return object(@{@"#text": ^id { return address(); }, @"size": ^id { return one(@[@"medium", @"large", @"small"]); }}); }
static id pictures() { return array(^{ return picture(); }); }

static NSDictionary *reply(NSString *requested) {
    id (^url)(void) = ^id { return address(); };
    id (^close)(void) = ^id { return below(2) ? requested : name(); };
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    switch (below(6)) {
        case 0: {
            for (NSString *key in @[@"artistbackground", @"artistthumb", @"hdmusiclogo", @"musiclogo", @"musicbanner"]) {
                if (below(3) == 0) all[key] = wrongly(array(^{ return object(@{@"url": url, @"likes": ^{ return count(); }}); }));
            }
            break;
        }
        case 1: {
            for (NSString *key in @[@"strArtistFanart", @"strArtistFanart2", @"strArtistFanart3", @"strArtistFanart4", @"strArtistThumb", @"strArtistLogo",
                                    @"strArtistWideThumb", @"strArtistBanner", @"strArtistCutout", @"strArtistClearart", @"picture_xl", @"picture_big",
                                    @"picture_medium"]) {
                if (below(3) == 0) all[key] = wrongly(address());
            }
            break;
        }
        case 2: {
            all[@"artists"] = wrongly(array(^{ return object(@{@"score": ^{ return count(); }, @"name": close, @"id": ^{ return mbid(); }}); }));
            all[@"data"] = wrongly(array(^{ return object(@{@"name": close}); }));
            break;
        }
        case 3: {
            all[@"relations"] = wrongly(array(^{
                return object(@{@"type": ^id { return one(@[@"wikidata", @"official"]); }, @"url": ^{ return object(@{@"resource": url}); }});
            }));
            break;
        }
        case 4: {
            all[@"type"] = wrongly(one(@[@"standard", @"disambiguation"]));
            all[@"extract"] = wrongly(markup());
            // One entity: the order of several was undefined.
            all[@"entities"] = wrongly(@{@"Q1": wrongly(object(@{@"sitelinks": ^{
                return object(@{@"enwiki": ^{ return object(@{@"title": ^id { return name(); }}); }});
            }}))});
            break;
        }
        default: {
            all = [object(@{
                @"name": ^id { return name(); },
                @"mbid": ^{ return mbid(); },
                @"bio": ^{ return object(@{@"content": ^id { return markup(); }, @"summary": ^id { return markup(); }}); },
                @"tags": ^{ return object(@{@"tag": ^{ return array(^{ return object(@{@"name": ^id { return name(); }}); }); }}); },
                @"image": ^{ return pictures(); },
                @"stats": ^{ return object(@{@"listeners": ^{ return count(); }, @"playcount": ^{ return count(); }}); },
                @"similar": ^{
                    return object(@{@"artist": ^{
                        return array(^{ return object(@{@"name": ^id { return name(); }, @"mbid": ^{ return mbid(); }, @"image": ^{ return pictures(); }}); });
                    }});
                },
            }) mutableCopy];
        }
    }
    return all;
}

#pragma mark - On record

static NSArray<NSDictionary *> *load(NSString *file) {
    NSData *data = [NSData dataWithContentsOfFile:[@JL_FIXTURES stringByAppendingPathComponent:file]];
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}
static NSData *json(id value) { return [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:nil]; }

static void compareRecorded() {
    for (NSDictionary *c in load(@"requests.json")) {
        NSDictionary *in = c[@"in"];
        if (in[@"artist"]) compareReply(json(in[@"artist"]), @"Asked For");
        for (NSDictionary *r in in[@"replies"]) {
            NSData *body = [r[@"body"] ?: @"" dataUsingEncoding:NSUTF8StringEncoding];
            compareReply(body, in[@"name"]);
            // The readers for one artist get the inner object.
            id outer = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
            if (![outer isKindOfClass:NSDictionary.class]) continue;
            for (id value in [outer allValues]) for (id inner in [value isKindOfClass:NSArray.class] ? value : @[value]) compareReply(json(inner), in[@"name"]);
        }
        if (in[@"name"]) compareId(in[@"name"]);
    }
    for (NSDictionary *c in load(@"names.json")) {
        NSDictionary *in = c[@"in"];
        if (in[@"returned"]) compareNames(in[@"returned"], in[@"requested"]);
        for (NSString *key in @[@"name", @"url", @"returned"]) if (in[key]) compareKeys(in[key]);
    }
    for (NSDictionary *c in load(@"cleaning.json")) if (c[@"in"][@"text"]) compareCleaning(c[@"in"][@"text"]);
}

int main() {
    @autoreleasepool {
        compareRecorded();
        for (int i = 0; i < 3000; i++) {
            @autoreleasepool {
                NSString *requested = name();
                compareNames(name(), requested);
                compareNames([NSString stringWithFormat:@"%@%@%@", name(), requested, name()], requested);
                compareKeys(below(2) ? name() : address());
                compareCleaning(markup());
                compareReply(json(reply(requested)), requested);
            }
        }
        for (NSUInteger length = 49990; length <= 50010; length++) {
            NSString *body = [@"" stringByPaddingToLength:length withString:@"a&lt;b&gt;é" startingAtIndex:0];
            compareCleaning(body);
            compareCleaning([body stringByAppendingString:@"Read more on Last.fm"]);
            compareCleaning([body stringByAppendingString:@"🦊🦊🦊"]);
        }
        for (NSString *end in @[@"", @"\n", @"\r", @"\r\n", @"\n\n", @"\n\r", @"\u0085", @"\u2028", @"\u2029", @"\v", @"\f", @" ", @"0", @"\u0301"]) {
            for (NSString *id in @[@"0a1b2c3d-1111-2222-3333-444455556666", @"0A1B2C3D-1111-2222-3333-444455556666", @"0a1b2c3g-1111-2222-3333-444455556666",
                                   @"0a1b2c3d01111-2222-3333-444455556666", @"", @"\uff10a1b2c3d-1111-2222-3333-444455556666"]) compareId([id stringByAppendingString:end]);
        }
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
