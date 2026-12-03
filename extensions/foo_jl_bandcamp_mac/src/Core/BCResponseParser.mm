//
//  BCResponseParser.mm
//

#import "BCResponseParser.h"
#include "LinkCore.h"

@implementation BCSong
- (instancetype)init {
    if ((self = [super init])) {
        _songId = @""; _path = @""; _title = @""; _artist = @""; _album = @""; _albumArtist = @"";
        _coverArt = @""; _genre = @""; _year = @"";
    }
    return self;
}
@end

@implementation BCAlbum
- (instancetype)init {
    if ((self = [super init])) {
        _albumId = @""; _title = @""; _artist = @""; _coverArt = @""; _genre = @"";
        _year = @""; _created = @""; _songs = @[];
    }
    return self;
}
@end

// String or number as a string; anything else is "".
static NSString *Str(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSNumber.class]) return [v stringValue];
    return @"";
}

static double Num(id v) {
    if ([v isKindOfClass:NSNumber.class]) return [v doubleValue];
    if ([v isKindOfClass:NSString.class]) return [v doubleValue];
    return 0;
}

static NSDictionary *ResponseDict(NSData *data) {
    if (data.length == 0) return nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    id resp = root[@"subsonic-response"];
    return [resp isKindOfClass:NSDictionary.class] ? resp : nil;
}

// A JSON value that may be one object or an array of objects.
static NSArray<NSDictionary *> *Objects(id v) {
    if ([v isKindOfClass:NSDictionary.class]) return @[v];
    if (![v isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id o in (NSArray *)v) if ([o isKindOfClass:NSDictionary.class]) [out addObject:o];
    return out;
}

static BCAlbum *AlbumFrom(NSDictionary *d) {
    NSString *aid = Str(d[@"id"]);
    if (aid.length == 0) return nil;
    BCAlbum *a = [[BCAlbum alloc] init];
    a.albumId = aid;
    a.title = Str(d[@"name"]);
    a.artist = Str(d[@"artist"]);
    a.coverArt = Str(d[@"coverArt"]);
    a.genre = Str(d[@"genre"]);
    a.created = Str(d[@"created"]);
    a.songCount = (NSInteger)Num(d[@"songCount"]);
    return a;
}

static BCSong *SongFrom(NSDictionary *d) {
    NSString *sid = Str(d[@"id"]);
    const std::string path = bclink::trackPath(sid.UTF8String ?: "");
    if (path.empty()) return nil;
    BCSong *s = [[BCSong alloc] init];
    s.songId = sid;
    s.path = [NSString stringWithUTF8String:path.c_str()];
    s.title = Str(d[@"title"]);
    s.artist = Str(d[@"artist"]);
    s.album = Str(d[@"album"]);
    s.coverArt = Str(d[@"coverArt"]);
    s.genre = Str(d[@"genre"]);
    s.year = Str(d[@"year"]);
    s.number = (NSInteger)Num(d[@"track"]);
    s.duration = Num(d[@"duration"]);
    s.size = (long long)Num(d[@"size"]);
    return s;
}

@implementation BCResponseParser

+ (BCResult)resultForStatus:(NSInteger)status data:(NSData *)data {
    if (status == 500) return BCResultBadLogin;
    if (status != 200) return BCResultServerError;
    if (data.length == 0) return BCResultServerError;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class]) return BCResultServerError;
    id resp = root[@"subsonic-response"];
    if (![resp isKindOfClass:NSDictionary.class]) return BCResultUnsupported;
    if ([Str(resp[@"status"]) isEqualToString:@"failed"]) {
        id err = resp[@"error"];
        const NSInteger code = [err isKindOfClass:NSDictionary.class] ? (NSInteger)Num(err[@"code"]) : 0;
        return (code == 40 || code == 41) ? BCResultBadLogin : BCResultServerError;
    }
    return BCResultOK;
}

+ (NSArray<BCAlbum *> *)albumsFromListData:(NSData *)data {
    NSDictionary *resp = ResponseDict(data);
    if (!resp) return nil;
    id list = resp[@"albumList2"];
    if (![list isKindOfClass:NSDictionary.class]) return nil;
    NSMutableArray<BCAlbum *> *out = [NSMutableArray array];
    for (NSDictionary *d in Objects(list[@"album"])) {
        BCAlbum *a = AlbumFrom(d);
        if (a) [out addObject:a];
    }
    return out;
}

+ (BCAlbum *)albumFromData:(NSData *)data {
    NSDictionary *resp = ResponseDict(data);
    id d = resp[@"album"];
    if (![d isKindOfClass:NSDictionary.class]) return nil;
    BCAlbum *a = AlbumFrom(d);
    if (!a) return nil;
    NSMutableArray<BCSong *> *songs = [NSMutableArray array];
    for (NSDictionary *sd in Objects(d[@"song"])) {
        BCSong *s = SongFrom(sd);
        if (!s) continue;
        s.albumArtist = a.artist;
        [songs addObject:s];
        if (a.year.length == 0 && s.year.length > 0) a.year = s.year;
    }
    a.songs = songs;
    return a;
}

@end
