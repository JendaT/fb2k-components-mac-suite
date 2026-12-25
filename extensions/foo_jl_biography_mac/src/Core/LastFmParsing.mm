//
//  LastFmParsing.mm
//  foo_jl_biography_mac
//
//  Pure parsing/sanitization of Last.fm artist.getinfo responses
//

#import "LastFmParsing.h"
#import "BiographyData.h"
#import "Bridge.h"
#import "../API/BiographyAPIConstants.h"

@implementation LastFmParsing

+ (NSDictionary *)parseArtistInfoResponse:(NSDictionary *)response {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];

    // Artist name (may be corrected)
    result[@"name"] = response[@"name"] ?: @"";

    // MusicBrainz ID
    if (response[@"mbid"] && [response[@"mbid"] length] > 0) {
        result[@"mbid"] = response[@"mbid"];
    }

    // Biography
    NSDictionary *bio = response[@"bio"];
    if (bio) {
        NSString *content = bio[@"content"];
        NSString *summary = bio[@"summary"];

        // Clean up HTML from biography
        if (content.length > 0) {
            result[@"biography"] = [self cleanBiographyText:content];
        }
        if (summary.length > 0) {
            result[@"biographySummary"] = [self cleanBiographyText:summary];
        }
    }

    // Tags (SEC-6: guard intermediate access)
    NSDictionary *tagsContainer = response[@"tags"];
    NSArray *tags = [tagsContainer isKindOfClass:[NSDictionary class]] ? tagsContainer[@"tag"] : nil;
    if ([tags isKindOfClass:[NSArray class]] && tags.count > 0) {
        NSMutableArray *tagNames = [NSMutableArray array];
        for (NSDictionary *tag in tags) {
            if ([tag isKindOfClass:[NSDictionary class]] && tag[@"name"]) {
                [tagNames addObject:tag[@"name"]];
            }
        }
        result[@"tags"] = [tagNames copy];
    }

    // Images (get largest available)
    NSArray *images = response[@"image"];
    if ([images isKindOfClass:[NSArray class]]) {
        NSURL *imageURL = nil;
        for (NSDictionary *image in [images reverseObjectEnumerator]) {
            NSString *urlString = image[@"#text"];
            if (urlString.length > 0) {
                imageURL = [NSURL URLWithString:urlString];
                if (imageURL) break;
            }
        }
        if (imageURL) {
            result[@"imageURL"] = imageURL;
        }
    }

    // Stats
    NSDictionary *stats = response[@"stats"];
    if (stats) {
        result[@"listeners"] = @([stats[@"listeners"] integerValue]);
        result[@"playcount"] = @([stats[@"playcount"] integerValue]);
    }

    // Similar artists (if included) (SEC-6: guard intermediate access)
    NSDictionary *similarContainer = response[@"similar"];
    NSArray *similar = [similarContainer isKindOfClass:[NSDictionary class]] ? similarContainer[@"artist"] : nil;
    if ([similar isKindOfClass:[NSArray class]]) {
        result[@"similarArtists"] = similar;
    }

    return [result copy];
}

+ (NSString *)cleanBiographyText:(NSString *)text {
    if (!text) return nil;

    // SEC-8: Cap text length to prevent oversized API responses from filling cache
    static const NSUInteger kMaxBiographyLength = 50000;
    if (text.length > kMaxBiographyLength) {
        text = [text substringToIndex:kMaxBiographyLength];
    }

    // Cache regex (PERF-8)
    static NSRegularExpression *htmlRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        htmlRegex = [NSRegularExpression regularExpressionWithPattern:@"<[^>]+>"
                                                             options:0
                                                               error:nil];
    });

    // Decode HTML entities FIRST, then strip tags (SEC-4: prevents &lt;script&gt; bypass)
    NSString *decoded = text;
    decoded = [decoded stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    decoded = [decoded stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    decoded = [decoded stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    decoded = [decoded stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    decoded = [decoded stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
    decoded = [decoded stringByReplacingOccurrencesOfString:@"&nbsp;" withString:@" "];

    // Remove HTML tags after entity decode
    NSString *cleaned = [htmlRegex stringByReplacingMatchesInString:decoded
                                                            options:0
                                                              range:NSMakeRange(0, decoded.length)
                                                       withTemplate:@""];

    // Trim whitespace
    cleaned = [cleaned stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    // Remove "Read more on Last.fm" suffix
    NSRange readMoreRange = [cleaned rangeOfString:@"Read more on Last.fm"
                                           options:NSCaseInsensitiveSearch | NSBackwardsSearch];
    if (readMoreRange.location != NSNotFound) {
        cleaned = [[cleaned substringToIndex:readMoreRange.location]
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }

    return cleaned;
}

+ (BiographyData *)biographyDataFromArtistInfoResponse:(NSDictionary *)response
                                            artistName:(NSString *)artistName {

    NSDictionary *parsed = [self parseArtistInfoResponse:response];

    // Use corrected name if available
    jl::biography::Biography data{.artistName = jl::str([parsed[@"name"] length] > 0 ? parsed[@"name"] : artistName)};
    data.mbid = jl::optStr(parsed[@"mbid"]);
    data.biography = jl::optStr(parsed[@"biography"]);
    data.summary = jl::optStr(parsed[@"biographySummary"]);
    data.source = jl::biography::BiographySource::LastFm;
    data.language = "en";

    // Skip Last.fm default placeholder (star icon)
    NSURL *imageURL = parsed[@"imageURL"];
    if (imageURL && ![imageURL.absoluteString containsString:kLastFmPlaceholderHash]) {
        data.imageUrl = jl::str(imageURL.absoluteString);
        data.imageSource = jl::biography::BiographySource::LastFm;
    }

    if (NSArray *tags = parsed[@"tags"]) {
        data.tags.emplace();
        // A name that isn't text would stop the label that shows it.
        for (id tag in tags) if ([tag isKindOfClass:[NSString class]]) data.tags->push_back(jl::str(tag));
    }

    data.listeners = [parsed[@"listeners"] integerValue];
    data.playcount = [parsed[@"playcount"] integerValue];

    NSArray *similarRaw = parsed[@"similarArtists"];
    if (similarRaw.count > 0) {
        data.similar.emplace();
        for (NSDictionary *artistDict in similarRaw) {
            NSString *name = artistDict[@"name"];
            if (name.length > 0) {
                NSURL *thumbURL = nil;
                NSArray *images = artistDict[@"image"];
                if ([images isKindOfClass:[NSArray class]]) {
                    for (NSDictionary *img in images) {
                        if ([img[@"size"] isEqualToString:@"medium"]) {
                            NSString *urlStr = img[@"#text"];
                            if (urlStr.length > 0) {
                                thumbURL = [NSURL URLWithString:urlStr];
                            }
                            break;
                        }
                    }
                }
                id mbid = artistDict[@"mbid"];
                data.similar->push_back({jl::str(name), jl::optStr(thumbURL.absoluteString),
                                         [mbid isKindOfClass:[NSString class]] ? jl::optStr(mbid) : std::nullopt});
            }
        }
    }

    data.fetchedAt = jl::fromUnixSeconds([NSDate date].timeIntervalSince1970);
    return [[BiographyData alloc] initWithCore:std::move(data)];
}

@end
