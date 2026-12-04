#import "RemoteAlbums.h"
#include "../../../../shared/ArtistNames.h"
#include <string>

#pragma mark - Typed reads

static NSString *StringValue(id v) {
    return [v isKindOfClass:NSString.class] ? (NSString *)v : @"";
}

static BOOL BoolValue(id v) {
    return [v isKindOfClass:NSNumber.class] && [(NSNumber *)v boolValue];
}

static NSUInteger NumberValue(id v) {
    if (![v isKindOfClass:NSNumber.class]) return 0;
    long long n = [(NSNumber *)v longLongValue];
    return n > 0 ? (NSUInteger)n : 0;
}

static NSArray *ArrayValue(id v) {
    return [v isKindOfClass:NSArray.class] ? (NSArray *)v : @[];
}

#pragma mark - Conversion

NSString *RemoteAlbumsFormatDuration(id seconds) {
    if (![seconds isKindOfClass:NSNumber.class]) return @"";
    double value = [(NSNumber *)seconds doubleValue];
    if (!(value > 0)) return @"0:00";
    if (value > 360000000.0) value = 360000000.0;
    long long total = llround(value);
    long long h = total / 3600, m = (total / 60) % 60, s = total % 60;
    if (h > 0) return [NSString stringWithFormat:@"%lld:%02lld:%02lld", h, m, s];
    return [NSString stringWithFormat:@"%lld:%02lld", m, s];
}

/// Tracks with a string path only; nil entries and wrongly typed fields never get through.
static NSArray<NSDictionary *> *ValidTrackDictionaries(NSDictionary *album) {
    NSMutableArray *out = [NSMutableArray array];
    for (id t in ArrayValue(album[@"tracks"])) {
        if (![t isKindOfClass:NSDictionary.class]) continue;
        if (StringValue(t[@"path"]).length == 0) continue;
        [out addObject:t];
    }
    return out;
}

static AlbumTrack *TrackFromDictionary(NSDictionary *t) {
    AlbumTrack *track = [[AlbumTrack alloc] init];
    track.title = StringValue(t[@"title"]);
    track.path = StringValue(t[@"path"]);
    track.duration = RemoteAlbumsFormatDuration(t[@"duration"]);
    track.artistName = StringValue(t[@"artist"]);
    track.trackNumber = NumberValue(t[@"number"]);
    return track;
}

AlbumItem *RemoteAlbumsItemFromDictionary(id dict) {
    if (![dict isKindOfClass:NSDictionary.class]) return nil;
    AlbumItem *album = [[AlbumItem alloc] init];
    album.albumName = StringValue(dict[@"title"]);
    album.artistName = StringValue(dict[@"artist"]);
    album.year = StringValue(dict[@"year"]);
    album.seller = StringValue(dict[@"seller"]);

    NSString *firstPath = nil, *firstLocalPath = nil;
    for (NSDictionary *t in ValidTrackDictionaries(dict)) {
        AlbumTrack *track = TrackFromDictionary(t);
        [album.tracks addObject:track];
        if (!firstPath) firstPath = track.path;
        if (BoolValue(t[@"local"])) {
            if (!firstLocalPath) firstLocalPath = track.path;
        } else {
            album.streams = YES;
        }
    }
    album.trackCount = album.tracks.count;
    album.artPath = firstLocalPath ?: firstPath ?: @"";
    return album;
}

NSArray<AlbumItem *> *RemoteAlbumsConvertInOrder(id dictionaries) {
    if (![dictionaries isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<AlbumItem *> *out = [NSMutableArray array];
    for (id d in (NSArray *)dictionaries) {
        AlbumItem *item = RemoteAlbumsItemFromDictionary(d);
        if (item) [out addObject:item];
    }
    return out;
}

NSArray<AlbumItem *> *RemoteAlbumsConvert(id dictionaries) {
    return AlbumItemsSorted(RemoteAlbumsConvertInOrder(dictionaries));
}

#pragma mark - Merge

static AlbumItem *CopyOfAlbum(AlbumItem *src) {
    AlbumItem *c = [[AlbumItem alloc] init];
    c.artistName = src.artistName;
    c.albumName = src.albumName;
    c.year = src.year;
    c.artPath = src.artPath;
    c.rating = src.rating;
    c.streams = src.streams;
    c.seller = src.seller;
    [c.tracks addObjectsFromArray:src.tracks];
    c.trackCount = c.tracks.count;
    return c;
}

NSArray<AlbumItem *> *RemoteAlbumsMerge(NSArray<AlbumItem *> *library, id dictionaries) {
    if (![dictionaries isKindOfClass:NSArray.class] || [(NSArray *)dictionaries count] == 0) return library;

    // Local path -> index of the library album holding it.
    NSMutableDictionary<NSString *, NSNumber *> *owner = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < library.count; i++) {
        for (AlbumTrack *t in library[i].tracks) {
            if (t.path.length > 0 && !owner[t.path]) owner[t.path] = @(i);
        }
    }

    NSMutableArray<AlbumItem *> *result = [NSMutableArray arrayWithArray:library];
    NSMutableSet<NSNumber *> *copied = [NSMutableSet set];   // indices already replaced by a copy

    for (id d in (NSArray *)dictionaries) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *dict = d;
        NSArray<NSDictionary *> *tracks = ValidTrackDictionaries(dict);

        NSNumber *index = nil;
        if (BoolValue(dict[@"matched"])) {
            for (NSDictionary *t in tracks) {
                if (!BoolValue(t[@"local"])) continue;
                index = owner[StringValue(t[@"path"])];
                if (index) break;
            }
        }
        if (!index) {   // unmatched, or its local album is not in the list: show the remote one
            AlbumItem *item = RemoteAlbumsItemFromDictionary(dict);
            if (item) [result addObject:item];
            continue;
        }

        AlbumItem *current = result[index.unsignedIntegerValue];
        NSMutableSet<NSString *> *have = [NSMutableSet set];
        for (AlbumTrack *t in current.tracks) [have addObject:t.path];
        NSMutableArray<AlbumTrack *> *missing = [NSMutableArray array];
        for (NSDictionary *t in tracks) {
            if (BoolValue(t[@"local"])) continue;
            AlbumTrack *track = TrackFromDictionary(t);
            if ([have containsObject:track.path]) continue;
            [have addObject:track.path];
            [missing addObject:track];
        }
        if (missing.count == 0) continue;

        AlbumItem *copy = [copied containsObject:index] ? current : CopyOfAlbum(current);
        [copied addObject:index];
        [copy.tracks addObjectsFromArray:missing];
        // Track order; a streamed song without a number goes last. Stable, so equal numbers keep
        // library songs first.
        NSUInteger libraryCount = copy.tracks.count - missing.count;
        NSMutableArray<NSNumber *> *order = [NSMutableArray array];
        for (NSUInteger i = 0; i < copy.tracks.count; i++) [order addObject:@(i)];
        NSUInteger (^key)(NSUInteger) = ^NSUInteger(NSUInteger i) {
            NSUInteger n = copy.tracks[i].trackNumber;
            return (i >= libraryCount && n == 0) ? NSUIntegerMax : n;
        };
        NSArray<NSNumber *> *sortedOrder = [order sortedArrayWithOptions:NSSortStable
                                                         usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            NSUInteger ka = key(a.unsignedIntegerValue), kb = key(b.unsignedIntegerValue);
            return ka < kb ? NSOrderedAscending : (ka > kb ? NSOrderedDescending : NSOrderedSame);
        }];
        NSMutableArray<AlbumTrack *> *tracksSorted = [NSMutableArray arrayWithCapacity:sortedOrder.count];
        for (NSNumber *i in sortedOrder) [tracksSorted addObject:copy.tracks[i.unsignedIntegerValue]];
        [copy.tracks setArray:tracksSorted];
        copy.trackCount = copy.tracks.count;
        copy.streams = YES;
        result[index.unsignedIntegerValue] = copy;
    }
    return AlbumItemsSorted(result);
}

#pragma mark - Search

static NSString *Folded(NSString *s) {
    return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch
                                  locale:nil];
}

static NSArray<AlbumItem *> *SearchAlbums(NSArray<AlbumItem *> *albums, NSString *query, BOOL withSeller) {
    if (![query isKindOfClass:NSString.class]) return albums;
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *w in [Folded(query) componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (w.length > 0) [words addObject:w];
    }
    if (words.count == 0) return albums;

    NSMutableArray<AlbumItem *> *out = [NSMutableArray array];
    for (AlbumItem *album in albums) {
        NSString *hay = Folded([NSString stringWithFormat:@"%@ %@ %@", album.albumName ?: @"", album.artistName ?: @"",
                                withSeller ? (album.seller ?: @"") : @""]);
        BOOL all = YES;
        for (NSString *w in words) {
            if ([hay rangeOfString:w].location == NSNotFound) { all = NO; break; }
        }
        if (all) [out addObject:album];
    }
    return out;
}

NSArray<AlbumItem *> *RemoteAlbumsSearch(NSArray<AlbumItem *> *albums, NSString *query) {
    return SearchAlbums(albums, query, NO);
}

NSArray<AlbumItem *> *RemoteAlbumsSearchWithSeller(NSArray<AlbumItem *> *albums, NSString *query) {
    return SearchAlbums(albums, query, YES);
}

#pragma mark - Wishlist section

static BOOL NameMatchesKey(NSString *name, const std::string &key) {
    if (name.length == 0 || key.empty()) return NO;
    for (const std::string &part : artistnames::splitArtists(name.UTF8String ?: "")) {
        if (artistnames::artistKey(part) == key) return YES;
    }
    return NO;
}

static NSString *TitleKey(AlbumItem *a) {
    return [NSString stringWithFormat:@"%s\x1f%@", artistnames::artistKey(a.artistName.UTF8String ?: "").c_str(), Folded(a.albumName ?: @"")];
}

NSArray<AlbumItem *> *RemoteAlbumsWishlistForArtist(id dictionaries, NSString *artist, NSArray<AlbumItem *> *shownAbove) {
    if (![dictionaries isKindOfClass:NSArray.class] || ![artist isKindOfClass:NSString.class]) return @[];
    const std::string key = artistnames::artistKey(artist.UTF8String ?: "");
    if (key.empty()) return @[];

    NSMutableSet<NSString *> *taken = [NSMutableSet set];
    for (AlbumItem *a in shownAbove) [taken addObject:TitleKey(a)];

    NSMutableArray<AlbumItem *> *out = [NSMutableArray array];
    for (id d in (NSArray *)dictionaries) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *dict = d;
        if (BoolValue(dict[@"matched"])) continue;
        AlbumItem *item = RemoteAlbumsItemFromDictionary(dict);
        if (!item) continue;

        BOOL hit = NO;
        if (!artistnames::isVariousArtists(item.artistName.UTF8String ?: "")) hit = NameMatchesKey(item.artistName, key);
        if (!hit) hit = NameMatchesKey(item.seller, key);
        for (AlbumTrack *t in item.tracks) {
            if (hit) break;
            hit = NameMatchesKey(t.artistName, key);
        }
        if (!hit) continue;
        if ([taken containsObject:TitleKey(item)]) continue;
        [out addObject:item];
    }
    return AlbumItemsSorted(out);
}
