//
//  BCWishlistParser.mm
//

#import "BCWishlistParser.h"
#include "LinkCore.h"

@implementation BCWishlistPage
- (instancetype)init {
    if ((self = [super init])) { _fanId = @""; _itemCount = -1; }
    return self;
}
@end

@implementation BCWishlistItem
- (instancetype)init {
    if ((self = [super init])) { _key = @""; _title = @""; _artist = @""; _streamable = -1; }
    return self;
}
@end

@implementation BCWishlistList
- (instancetype)init {
    if ((self = [super init])) { _items = @[]; _lastToken = @""; }
    return self;
}
@end

static NSString *Str(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [v stringValue];
    return @"";
}

static NSString *Trim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// Digits only, 1 to 20 of them; else "".
static NSString *Digits(id v) {
    NSString *s = Str(v);
    if (s.length == 0 || s.length > 20) return @"";
    for (NSUInteger i = 0; i < s.length; i++) {
        const unichar c = [s characterAtIndex:i];
        if (c < '0' || c > '9') return @"";
    }
    return s;
}

static BOOL Truthy(id v) {
    return [v isKindOfClass:NSNumber.class] && [v boolValue];
}

static id JSONRoot(NSData *data) {
    return data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

@implementation BCWishlistParser

+ (NSString *)htmlUnescape:(NSString *)s {
    if ([s rangeOfString:@"&"].location == NSNotFound) return s;
    NSMutableString *out = [NSMutableString stringWithCapacity:s.length];
    NSUInteger i = 0;
    while (i < s.length) {
        NSRange amp = [s rangeOfString:@"&" options:0 range:NSMakeRange(i, s.length - i)];
        if (amp.location == NSNotFound) { [out appendString:[s substringFromIndex:i]]; break; }
        if (amp.location > i) [out appendString:[s substringWithRange:NSMakeRange(i, amp.location - i)]];
        i = amp.location;
        NSRange semi = [s rangeOfString:@";" options:0 range:NSMakeRange(i, MIN((NSUInteger)10, s.length - i))];
        if (semi.location == NSNotFound) { [out appendString:@"&"]; i++; continue; }
        NSString *name = [s substringWithRange:NSMakeRange(i + 1, semi.location - i - 1)];
        NSString *rep = nil;
        if ([name isEqualToString:@"quot"]) rep = @"\"";
        else if ([name isEqualToString:@"amp"]) rep = @"&";
        else if ([name isEqualToString:@"lt"]) rep = @"<";
        else if ([name isEqualToString:@"gt"]) rep = @">";
        else if ([name isEqualToString:@"apos"]) rep = @"'";
        else if (name.length > 1 && [name characterAtIndex:0] == '#') {
            const BOOL hex = [name characterAtIndex:1] == 'x' || [name characterAtIndex:1] == 'X';
            NSString *num = [name substringFromIndex:hex ? 2 : 1];
            NSScanner *sc = [NSScanner scannerWithString:num];
            unsigned long long code = 0;
            const BOOL ok = num.length > 0 && (hex ? [sc scanHexLongLong:&code] : [sc scanUnsignedLongLong:&code]) && sc.isAtEnd;
            if (ok && code > 0 && code <= 0x10FFFF && !(code >= 0xD800 && code <= 0xDFFF)) {
                const UTF32Char ch = (UTF32Char)code;
                rep = [[NSString alloc] initWithBytes:&ch length:4 encoding:NSUTF32LittleEndianStringEncoding];
            }
        }
        if (!rep) { [out appendString:@"&"]; i++; continue; }
        [out appendString:rep];
        i = semi.location + 1;
    }
    return out;
}

+ (BCWishlistPage *)pageFromHTML:(NSData *)html {
    if (html.length == 0) return nil;
    NSString *text = [[NSString alloc] initWithData:html encoding:NSUTF8StringEncoding];
    if (!text) return nil;
    NSRange marker = [text rangeOfString:@"id=\"pagedata\""];
    if (marker.location == NSNotFound) return nil;
    NSRange tagStart = [text rangeOfString:@"<" options:NSBackwardsSearch range:NSMakeRange(0, marker.location)];
    const NSUInteger from = tagStart.location == NSNotFound ? 0 : tagStart.location;
    NSRange attr = [text rangeOfString:@"data-blob=\"" options:0 range:NSMakeRange(from, text.length - from)];
    if (attr.location == NSNotFound) return nil;
    const NSUInteger valueStart = NSMaxRange(attr);
    NSRange close = [text rangeOfString:@"\"" options:0 range:NSMakeRange(valueStart, text.length - valueStart)];
    if (close.location == NSNotFound) return nil;
    NSString *blob = [self htmlUnescape:[text substringWithRange:NSMakeRange(valueStart, close.location - valueStart)]];
    id root = JSONRoot([blob dataUsingEncoding:NSUTF8StringEncoding]);
    if (![root isKindOfClass:NSDictionary.class]) return nil;

    BCWishlistPage *page = [[BCWishlistPage alloc] init];
    id fan = root[@"fan_data"];
    if ([fan isKindOfClass:NSDictionary.class]) page.fanId = Digits(fan[@"fan_id"]);
    id wish = root[@"wishlist_data"];
    if ([wish isKindOfClass:NSDictionary.class]) {
        id count = wish[@"item_count"];
        if ([count isKindOfClass:NSNumber.class]) page.itemCount = MAX((NSInteger)0, [count integerValue]);
        page.hidden = Truthy(wish[@"hidden"]);
    }
    return page;
}

+ (BCWishlistList *)listFromData:(NSData *)data {
    id root = JSONRoot(data);
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    id items = root[@"items"];
    if (![items isKindOfClass:NSArray.class]) return nil;
    // "more_available" must be a JSON boolean: without it a cut-short list could pass for the whole one.
    id more = root[@"more_available"];
    if (![more isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)more) != CFBooleanGetTypeID()) return nil;
    BCWishlistList *list = [[BCWishlistList alloc] init];
    NSMutableArray<BCWishlistItem *> *out = [NSMutableArray array];
    for (id d in (NSArray *)items) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        NSString *type = Str(d[@"tralbum_type"]);
        NSString *tid = Digits(d[@"tralbum_id"]);
        if (tid.length == 0 || !([type isEqualToString:@"a"] || [type isEqualToString:@"t"])) continue;
        BCWishlistItem *it = [[BCWishlistItem alloc] init];
        it.key = [NSString stringWithFormat:@"%@:%@", type, tid];
        it.title = Str(d[@"item_title"]);
        it.artist = Str(d[@"band_name"]);
        id n = d[@"num_streamable_tracks"];
        if ([n isKindOfClass:NSNumber.class]) it.streamable = MAX((NSInteger)0, [n integerValue]);
        [out addObject:it];
    }
    list.items = out;
    list.more = [more boolValue];
    list.lastToken = Str(root[@"last_token"]);
    return list;
}

+ (BCAlbum *)albumFromDetailsData:(NSData *)data key:(NSString *)key {
    id root = JSONRoot(data);
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    if (key.length < 3 || [key characterAtIndex:1] != ':') return nil;
    NSString *keyId = Digits([key substringFromIndex:2]);
    if (keyId.length == 0 || ![Digits(root[@"id"]) isEqualToString:keyId]) return nil;
    id tracks = root[@"tracks"];
    if (![tracks isKindOfClass:NSArray.class]) return nil;

    NSString *title = Trim(Str(root[@"title"]));
    NSString *artist = Trim(Str(root[@"tralbum_artist"]));
    id band = root[@"band"];
    NSString *seller = [band isKindOfClass:NSDictionary.class] ? Trim(Str(band[@"name"])) : @"";
    if (artist.length == 0) artist = seller;
    NSString *art = Digits(root[@"art_id"]);
    NSString *year = @"";
    id release = root[@"release_date"];
    if ([release isKindOfClass:NSNumber.class] && [release longLongValue] > 0) {
        const time_t t = (time_t)[release longLongValue];
        struct tm parts;
        if (gmtime_r(&t, &parts)) year = [NSString stringWithFormat:@"%d", parts.tm_year + 1900];
    }
    const BOOL single = [key hasPrefix:@"t:"];

    BCAlbum *a = [[BCAlbum alloc] init];
    a.albumId = key;
    a.rawTitle = title; a.title = title;
    a.rawArtist = artist; a.artist = artist;
    a.coverArt = art;
    a.year = year;
    NSMutableArray<BCSong *> *songs = [NSMutableArray array];
    NSUInteger index = 0;
    for (id td in (NSArray *)tracks) {
        index++;
        if (![td isKindOfClass:NSDictionary.class]) continue;
        NSString *tid = Digits(td[@"track_id"]);
        const std::string path = bclink::trackPath(std::string("t:") + (tid.UTF8String ?: ""));
        if (tid.length == 0 || path.empty()) continue;
        id streams = td[@"streaming_url"];
        id link = [streams isKindOfClass:NSDictionary.class] ? streams[@"mp3-128"] : nil;
        if (![link isKindOfClass:NSString.class] || [(NSString *)link length] == 0) continue;
        if ([td[@"is_streamable"] isKindOfClass:NSNumber.class] && ![td[@"is_streamable"] boolValue]) continue;
        BCSong *s = [[BCSong alloc] init];
        s.songId = [@"t:" stringByAppendingString:tid];
        s.path = [NSString stringWithUTF8String:path.c_str()];
        s.rawTitle = Trim(Str(td[@"title"])); s.title = s.rawTitle;
        NSString *by = Trim(Str(td[@"band_name"]));
        s.rawArtist = by.length ? by : artist; s.artist = s.rawArtist;
        s.rawAlbumArtist = artist; s.albumArtist = artist;
        s.album = title;
        s.coverArt = art;
        s.year = year;
        NSInteger number = [td[@"track_num"] isKindOfClass:NSNumber.class] ? [td[@"track_num"] integerValue] : 0;
        s.number = number > 0 ? number : (single ? 1 : (NSInteger)index);
        s.duration = [td[@"duration"] isKindOfClass:NSNumber.class] ? MAX(0.0, [td[@"duration"] doubleValue]) : 0;
        [songs addObject:s];
    }
    a.songs = songs;
    a.songCount = (NSInteger)songs.count;
    NSString *page = Str(root[@"bandcamp_url"]);
    return [BCResponseParser albumWithDisplayNames:a label:seller pageURL:page];
}

+ (NSString *)streamingURLFromDetailsData:(NSData *)data songId:(NSString *)songId {
    id root = JSONRoot(data);
    if (![root isKindOfClass:NSDictionary.class] || ![songId hasPrefix:@"t:"]) return @"";
    NSString *want = Digits([songId substringFromIndex:2]);
    id tracks = root[@"tracks"];
    if (want.length == 0 || ![tracks isKindOfClass:NSArray.class]) return @"";
    for (id td in (NSArray *)tracks) {
        if (![td isKindOfClass:NSDictionary.class] || ![Digits(td[@"track_id"]) isEqualToString:want]) continue;
        id streams = td[@"streaming_url"];
        id link = [streams isKindOfClass:NSDictionary.class] ? streams[@"mp3-128"] : nil;
        return [link isKindOfClass:NSString.class] ? link : @"";
    }
    return @"";
}

+ (NSDictionary<NSString *, NSString *> *)streamingURLsFromDetailsData:(NSData *)data {
    id root = JSONRoot(data);
    if (![root isKindOfClass:NSDictionary.class]) return @{};
    id tracks = root[@"tracks"];
    if (![tracks isKindOfClass:NSArray.class]) return @{};
    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    for (id td in (NSArray *)tracks) {
        if (![td isKindOfClass:NSDictionary.class]) continue;
        NSString *tid = Digits(td[@"track_id"]);
        id streamable = td[@"is_streamable"];
        if (tid.length == 0 || ([streamable isKindOfClass:NSNumber.class] && ![streamable boolValue])) continue;
        id streams = td[@"streaming_url"];
        id link = [streams isKindOfClass:NSDictionary.class] ? streams[@"mp3-128"] : nil;
        if ([link isKindOfClass:NSString.class] && [link length]) out[[@"t:" stringByAppendingString:tid]] = link;
    }
    return out;
}

@end
