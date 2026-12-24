//
//  ResponseParser.mm
//  foo_jl_tidal_mac
//

#import "ResponseParser.h"
#include "TidalNamespace.h"
#include "tidal/TidalLog.h"

// Server-controlled "items" payloads are consumed by fast enumeration that
// immediately subscripts elements; a non-array container or non-dictionary
// element (error payloads do this) would throw unrecognized selector.
// Guard both levels once, uniformly, in every ...FromItems: method.
static NSArray *JLTidalSafeItemsArray(NSArray *items) {
    return [items isKindOfClass:[NSArray class]] ? items : @[];
}

static BOOL JLTidalIsDictionary(id obj) {
    return [obj isKindOfClass:[NSDictionary class]];
}

static BOOL JLTidalIsString(id obj) {
    return [obj isKindOfClass:[NSString class]];
}

@implementation JLTidalFolderListing

- (instancetype)initWithFolders:(NSArray<JLTidalPlaylistFolder *> *)folders
                  playlistUUIDs:(NSArray<NSString *> *)playlistUUIDs
                         cursor:(NSString *)cursor
             malformedItemCount:(NSInteger)malformedItemCount {
    self = [super init];
    if (self) {
        _folders = [folders copy];
        _playlistUUIDs = [playlistUUIDs copy];
        _cursor = [cursor copy];
        _malformedItemCount = malformedItemCount;
    }
    return self;
}

@end

@implementation JLTidalListingPage

- (instancetype)initWithEntries:(NSArray *)entries itemCount:(NSInteger)itemCount total:(NSInteger)total {
    self = [super init];
    if (self) {
        _entries = [entries copy];
        _itemCount = itemCount;
        _total = total;
    }
    return self;
}

@end

// {"item": {...}, "type": "video"}, or a bare video object ("Music Video").
static BOOL JLTidalIsVideoEntry(NSDictionary *entry) {
    id item = entry[@"item"];
    id types[] = {entry[@"type"], JLTidalIsDictionary(item) ? item[@"type"] : nil};
    for (id type : types) {
        if (JLTidalIsString(type) &&
            [type rangeOfString:@"video" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

@implementation JLTidalResponseParser

+ (NSArray<NSString *> *)trackIDsFromJSONAPIData:(id)data {
    if (![data isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (id entry in (NSArray *)data) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        id identifier = ((NSDictionary *)entry)[@"id"];
        if (JLTidalIsString(identifier) && ((NSString *)identifier).length > 0) {
            [ids addObject:identifier];
        }
    }
    return [ids copy];
}

#pragma mark - OAuth token responses

+ (JLTidalSession *)sessionFromTokenResponse:(NSDictionary *)json
                                  clientKind:(JLTidalClientKind)clientKind {
    NSString *accessToken = json[@"access_token"];
    NSString *refreshToken = json[@"refresh_token"];
    NSNumber *expiresIn = json[@"expires_in"] ?: @(86400);

    if (!accessToken || !refreshToken) {
        return nil;
    }

    // Extract user info if present
    NSDictionary *user = JLTidalIsDictionary(json[@"user"]) ? json[@"user"] : nil;
    id rawUserId = user[@"userId"];
    NSString *userId = (rawUserId && rawUserId != [NSNull null]) ? [rawUserId description] : nil;
    NSString *username = JLTidalIsString(user[@"username"]) ? user[@"username"] : nil;
    NSString *email = JLTidalIsString(user[@"email"]) ? user[@"email"] : nil;
    NSString *countryCode = JLTidalIsString(user[@"countryCode"]) ? user[@"countryCode"] : nil;

    return [[JLTidalSession alloc] initWithAccessToken:accessToken
                                          refreshToken:refreshToken
                                             expiresIn:expiresIn.doubleValue
                                                userId:userId
                                              username:username
                                                 email:email
                                           countryCode:countryCode
                                            clientKind:clientKind];
}

+ (JLTidalSession *)sessionFromRefreshResponse:(NSDictionary *)json
                                currentSession:(JLTidalSession *)currentSession {
    return [self sessionFromRefreshResponse:json
                             currentSession:currentSession
                                 clientKind:currentSession.clientKind];
}

+ (JLTidalSession *)sessionFromRefreshResponse:(NSDictionary *)json
                                currentSession:(JLTidalSession *)currentSession
                                    clientKind:(JLTidalClientKind)clientKind {
    NSString *accessToken = JLTidalIsString(json[@"access_token"]) ? json[@"access_token"] : nil;
    NSString *newRefreshToken = JLTidalIsString(json[@"refresh_token"]) ? json[@"refresh_token"] : nil;
    NSNumber *expiresIn = [json[@"expires_in"] isKindOfClass:[NSNumber class]] ? json[@"expires_in"] : @(86400);

    if (!accessToken) {
        return nil;
    }

    if (newRefreshToken.length > 0) {
        tidal::logDebug("Refresh token rotated");
    }
    // Rotation or not, the kind is carried explicitly: a session rebuilt
    // without it would refresh with the device-code client next time.
    return [[JLTidalSession alloc] initWithAccessToken:accessToken
                                          refreshToken:(newRefreshToken.length > 0
                                                        ? newRefreshToken
                                                        : currentSession.refreshToken)
                                             expiresIn:expiresIn.doubleValue
                                                userId:currentSession.userId
                                              username:currentSession.username
                                                 email:currentSession.email
                                           countryCode:currentSession.countryCode
                                            clientKind:clientKind];
}

+ (JLTidalSession *)session:(JLTidalSession *)session
    byApplyingSessionsResponse:(id)json {
    if (!JLTidalIsDictionary(json)) return session;
    id rawUserId = ((NSDictionary *)json)[@"userId"];
    NSString *userId = nil;
    if ([rawUserId isKindOfClass:[NSNumber class]] || JLTidalIsString(rawUserId)) {
        userId = [rawUserId description];
        if (userId.length == 0) userId = nil;
    }
    id rawCountry = ((NSDictionary *)json)[@"countryCode"];
    NSString *countryCode = (JLTidalIsString(rawCountry) && ((NSString *)rawCountry).length > 0)
        ? rawCountry : nil;
    BOOL addsUserId = session.userId.length == 0 && userId != nil;
    BOOL addsCountry = session.countryCode.length == 0 && countryCode != nil;
    if (!addsUserId && !addsCountry) return session;
    return [session sessionByFillingUserId:userId countryCode:countryCode];
}

#pragma mark - Item lists

+ (NSArray<JLTidalTrack *> *)tracksFromItems:(NSArray *)items {
    NSMutableArray<JLTidalTrack *> *tracks = [NSMutableArray array];
    for (NSDictionary *trackDict in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(trackDict)) continue;
        JLTidalTrack *track = [[JLTidalTrack alloc] initWithDictionary:trackDict];
        if (track) {
            [tracks addObject:track];
        }
    }
    return [tracks copy];
}

+ (NSArray<JLTidalAlbum *> *)albumsFromItems:(NSArray *)items {
    NSMutableArray<JLTidalAlbum *> *albums = [NSMutableArray array];
    for (NSDictionary *albumDict in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(albumDict)) continue;
        JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:albumDict];
        if (album) {
            [albums addObject:album];
        }
    }
    return [albums copy];
}

+ (NSArray<JLTidalArtist *> *)artistsFromItems:(NSArray *)items {
    NSMutableArray<JLTidalArtist *> *artists = [NSMutableArray array];
    for (NSDictionary *artistDict in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(artistDict)) continue;
        JLTidalArtist *artist = [[JLTidalArtist alloc] initWithDictionary:artistDict];
        if (artist) {
            [artists addObject:artist];
        }
    }
    return [artists copy];
}

+ (NSArray<JLTidalPlaylist *> *)playlistsFromItems:(NSArray *)items {
    NSMutableArray<JLTidalPlaylist *> *playlists = [NSMutableArray array];
    for (NSDictionary *playlistDict in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(playlistDict)) continue;
        JLTidalPlaylist *playlist = [[JLTidalPlaylist alloc] initWithDictionary:playlistDict];
        if (playlist) {
            [playlists addObject:playlist];
        }
    }
    return [playlists copy];
}

+ (NSArray<JLTidalTrack *> *)tracksFromWrappedItems:(NSArray *)items {
    NSMutableArray<JLTidalTrack *> *tracks = [NSMutableArray array];
    for (NSDictionary *item in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(item)) continue;
        NSDictionary *trackDict = item[@"item"];
        if (!JLTidalIsDictionary(trackDict)) trackDict = item;

        JLTidalTrack *track = [[JLTidalTrack alloc] initWithDictionary:trackDict];
        if (track) {
            [tracks addObject:track];
        }
    }
    return [tracks copy];
}

+ (NSArray<JLTidalAlbum *> *)albumsFromWrappedItems:(NSArray *)items {
    NSMutableArray<JLTidalAlbum *> *albums = [NSMutableArray array];
    for (NSDictionary *item in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(item)) continue;
        NSDictionary *albumDict = item[@"item"];
        if (!JLTidalIsDictionary(albumDict)) albumDict = item;

        JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:albumDict];
        if (album) {
            [albums addObject:album];
        }
    }
    return [albums copy];
}

// `parse` reads one entry: its model object in an array, or an empty array.
+ (JLTidalListingPage *)pageFromResponse:(id)json
                                  strict:(BOOL)strict
                              skipVideos:(BOOL)skipVideos
                                   parse:(NSArray *(^)(NSArray *entry))parse {
    NSDictionary *response = JLTidalIsDictionary(json) ? json : nil;
    id items = response[@"items"];
    if (![items isKindOfClass:[NSArray class]]) {
        return strict ? nil : [[JLTidalListingPage alloc] initWithEntries:@[] itemCount:0 total:-1];
    }
    NSMutableArray *entries = [NSMutableArray array];
    for (id item in (NSArray *)items) {
        if (skipVideos && JLTidalIsDictionary(item) && JLTidalIsVideoEntry(item)) continue;
        NSArray *parsed = parse(@[item]);
        if (parsed.count == 0 && strict) return nil;
        [entries addObjectsFromArray:parsed];
    }
    id total = response[@"totalNumberOfItems"];
    return [[JLTidalListingPage alloc] initWithEntries:entries
                                             itemCount:(NSInteger)((NSArray *)items).count
                                                 total:[total isKindOfClass:[NSNumber class]] ? [total integerValue] : -1];
}

+ (JLTidalListingPage *)trackPageFromResponse:(id)json strict:(BOOL)strict {
    return [self pageFromResponse:json strict:strict skipVideos:YES
                            parse:^NSArray *(NSArray *entry) { return [self tracksFromWrappedItems:entry]; }];
}

+ (JLTidalListingPage *)albumPageFromResponse:(id)json strict:(BOOL)strict {
    return [self pageFromResponse:json strict:strict skipVideos:NO
                            parse:^NSArray *(NSArray *entry) { return [self albumsFromWrappedItems:entry]; }];
}

+ (JLTidalListingPage *)playlistPageFromResponse:(id)json strict:(BOOL)strict {
    return [self pageFromResponse:json strict:strict skipVideos:NO
                            parse:^NSArray *(NSArray *entry) { return [self playlistsFromItems:entry]; }];
}

#pragma mark - v2 folders listing

static BOOL JLTidalItemHasType(NSDictionary *item, NSString *itemType) {
    id type = item[@"itemType"];
    return JLTidalIsString(type) && [type isEqualToString:itemType];
}

// UUID of a PLAYLIST listing item: data.uuid, else the "trn:playlist:<uuid>"
// suffix. A playlist item's data keys were not captured live, hence the
// fallback. nil when neither yields a value.
static NSString *JLTidalPlaylistUUIDFromFolderItem(NSDictionary *item) {
    id data = item[@"data"];
    if (JLTidalIsDictionary(data)) {
        id uuid = ((NSDictionary *)data)[@"uuid"];
        if (JLTidalIsString(uuid) && [uuid length] > 0) return uuid;
    }
    static NSString * const kPlaylistTRNPrefix = @"trn:playlist:";
    id trn = item[@"trn"];
    if (JLTidalIsString(trn) && [trn hasPrefix:kPlaylistTRNPrefix] &&
        [trn length] > kPlaylistTRNPrefix.length) {
        return [trn substringFromIndex:kPlaylistTRNPrefix.length];
    }
    return nil;
}

+ (NSArray<JLTidalPlaylistFolder *> *)foldersFromItems:(NSArray *)items {
    NSMutableArray<JLTidalPlaylistFolder *> *folders = [NSMutableArray array];
    for (NSDictionary *item in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(item) || !JLTidalItemHasType(item, @"FOLDER")) continue;
        JLTidalPlaylistFolder *folder = [[JLTidalPlaylistFolder alloc] initWithDictionary:item];
        if (folder) {
            [folders addObject:folder];
        }
    }
    return [folders copy];
}

+ (NSArray<NSString *> *)playlistUUIDsFromFolderItems:(NSArray *)items {
    NSMutableArray<NSString *> *uuids = [NSMutableArray array];
    for (NSDictionary *item in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(item) || !JLTidalItemHasType(item, @"PLAYLIST")) continue;
        NSString *uuid = JLTidalPlaylistUUIDFromFolderItem(item);
        if (uuid) [uuids addObject:uuid];
    }
    return [uuids copy];
}

+ (JLTidalFolderListing *)folderListingFromResponse:(id)json {
    if (!JLTidalIsDictionary(json)) return nil;
    id items = ((NSDictionary *)json)[@"items"];
    if (![items isKindOfClass:[NSArray class]]) return nil;

    NSArray<JLTidalPlaylistFolder *> *folders = [self foldersFromItems:items];
    NSArray<NSString *> *uuids = [self playlistUUIDsFromFolderItems:items];

    NSInteger folderItems = 0, playlistItems = 0;
    for (id item in (NSArray *)items) {
        if (!JLTidalIsDictionary(item)) continue;
        if (JLTidalItemHasType(item, @"FOLDER")) folderItems++;
        else if (JLTidalItemHasType(item, @"PLAYLIST")) playlistItems++;
    }
    NSInteger malformed = (folderItems - (NSInteger)folders.count) +
                          (playlistItems - (NSInteger)uuids.count);

    // A number cursor is still a cursor; NSNull, "" and absence end the list.
    id rawCursor = ((NSDictionary *)json)[@"cursor"];
    NSString *cursor = nil;
    if (JLTidalIsString(rawCursor)) {
        cursor = rawCursor;
    } else if ([rawCursor isKindOfClass:[NSNumber class]]) {
        cursor = [rawCursor stringValue];
    }
    if (cursor.length == 0) cursor = nil;

    return [[JLTidalFolderListing alloc] initWithFolders:folders
                                           playlistUUIDs:uuids
                                                  cursor:cursor
                                      malformedItemCount:malformed];
}

+ (NSArray<JLTidalTrack *> *)tracksFromItems:(NSArray *)items
                               matchingISRC:(NSString *)isrc {
    NSMutableArray<JLTidalTrack *> *matches = [NSMutableArray array];
    for (NSDictionary *trackDict in JLTidalSafeItemsArray(items)) {
        if (!JLTidalIsDictionary(trackDict)) continue;
        JLTidalTrack *track = [[JLTidalTrack alloc] initWithDictionary:trackDict];
        // Match ISRC exactly
        if (track && [track.isrc isEqualToString:isrc]) {
            [matches addObject:track];
        }
    }
    return [matches copy];
}

@end
