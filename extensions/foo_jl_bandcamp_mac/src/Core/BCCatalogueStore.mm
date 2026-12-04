//
//  BCCatalogueStore.mm
//

#import "BCCatalogueStore.h"

static NSString *S(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }

static NSDictionary *SongDict(BCSong *s) {
    return @{ @"id": s.songId, @"title": s.rawTitle, @"artist": s.rawArtist, @"album": s.album,
              @"albumArtist": s.rawAlbumArtist, @"coverArt": s.coverArt, @"genre": s.genre,
              @"year": s.year, @"track": @(s.number), @"duration": @(s.duration), @"size": @(s.size) };
}

static NSDictionary *AlbumDict(BCAlbum *a) {
    NSMutableArray *songs = [NSMutableArray arrayWithCapacity:a.songs.count];
    for (BCSong *s in a.songs) [songs addObject:SongDict(s)];
    return @{ @"id": a.albumId, @"title": a.rawTitle, @"artist": a.rawArtist, @"coverArt": a.coverArt,
              @"labelName": a.labelName, @"pageURL": a.pageURL, @"genre": a.genre, @"year": a.year, @"created": a.created,
              @"songCount": @(a.songCount), @"songs": songs };
}

static NSData *DataFor(NSArray<BCAlbum *> *albums, NSString *_Nullable profile);
static NSArray<BCAlbum *> *AlbumsFrom(NSData *data, NSString *_Nullable profile);

@implementation BCCatalogueStore

+ (NSData *)dataForAlbums:(NSArray<BCAlbum *> *)albums {
    return DataFor(albums, nil);
}

+ (NSData *)dataForAlbums:(NSArray<BCAlbum *> *)albums profile:(NSString *)profile {
    return DataFor(albums, profile);
}

static NSData *DataFor(NSArray<BCAlbum *> *albums, NSString *_Nullable profile) {
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:albums.count];
    for (BCAlbum *a in albums) [list addObject:AlbumDict(a)];
    NSMutableDictionary *root = [@{ @"version": @1, @"albums": list } mutableCopy];
    if (profile) root[@"profile"] = profile;
    return [NSJSONSerialization dataWithJSONObject:root options:0 error:nil];
}

+ (NSArray<BCAlbum *> *)albumsFromData:(NSData *)data {
    return AlbumsFrom(data, nil);
}

+ (NSArray<BCAlbum *> *)albumsFromData:(NSData *)data profile:(NSString *)profile {
    return AlbumsFrom(data, profile);
}

static NSArray<BCAlbum *> *AlbumsFrom(NSData *data, NSString *_Nullable profile) {
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class] || [root[@"version"] integerValue] != 1) return nil;
    if (profile && ![S(root[@"profile"]) isEqualToString:profile]) return nil;
    NSArray *list = root[@"albums"];
    if (![list isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<BCAlbum *> *out = [NSMutableArray array];
    for (NSDictionary *d in list) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        id songs = [d[@"songs"] isKindOfClass:NSArray.class] ? d[@"songs"] : @[];
        NSDictionary *wrapped = @{ @"subsonic-response": @{ @"album": @{
            @"id": S(d[@"id"]), @"name": S(d[@"title"]), @"artist": S(d[@"artist"]),
            @"coverArt": S(d[@"coverArt"]), @"genre": S(d[@"genre"]), @"created": S(d[@"created"]),
            @"songCount": d[@"songCount"] ?: @0, @"song": songs } } };
        NSData *json = [NSJSONSerialization dataWithJSONObject:wrapped options:0 error:nil];
        BCAlbum *a = json ? [BCResponseParser albumFromData:json] : nil;
        if (!a) continue;
        if (a.year.length == 0) a.year = S(d[@"year"]);
        a = [BCResponseParser albumWithDisplayNames:a label:S(d[@"labelName"]) pageURL:S(d[@"pageURL"])];
        [out addObject:a];
    }
    return out;
}

@end
