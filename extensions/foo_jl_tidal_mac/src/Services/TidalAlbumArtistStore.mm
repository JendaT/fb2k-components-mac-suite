//
//  TidalAlbumArtistStore.mm
//  foo_jl_tidal_mac
//

#import "TidalAlbumArtistStore.h"
#import "../API/TidalAPI.h"
#import "../Core/TidalErrors.h"
#import "../Core/TidalModels.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"

// Two short strings an album; this only bounds a long session.
static const NSUInteger kMaxAlbumArtists = 2000;

@implementation JLTidalAlbumArtistStore {
    JLTidalAPI *_api;
    NSCache<NSString *, NSString *> *_artists;  // "" = the album has none; thread-safe itself
    // @synchronized(self):
    NSMutableDictionary<NSString *, NSMutableArray<JLTidalAlbumArtistCompletion> *> *_waiting;
    NSMutableArray<NSString *> *_queue;  // albums still to ask for, oldest first
    BOOL _asking;
}

- (instancetype)initWithAPI:(JLTidalAPI *)api {
    if ((self = [super init])) {
        _api = api;
        _artists = [[NSCache alloc] init];
        _artists.countLimit = kMaxAlbumArtists;
        _waiting = [NSMutableDictionary dictionary];
        _queue = [NSMutableArray array];
    }
    return self;
}

- (NSString *)cachedArtistForAlbumID:(NSString *)albumID {
    if (albumID.length == 0) return nil;
    NSString *artist = [_artists objectForKey:albumID];
    return artist.length > 0 ? artist : nil;
}

- (BOOL)hasAnswerForAlbumID:(NSString *)albumID {
    return albumID.length > 0 && [_artists objectForKey:albumID] != nil;
}

- (void)noteAlbums:(NSArray<JLTidalAlbum *> *)albums {
    @synchronized (self) {
        for (JLTidalAlbum *album in albums) {
            if (album.artist.length > 0) [_artists setObject:album.artist forKey:album.albumID];
        }
    }
}

- (void)lookUpArtistForAlbumID:(NSString *)albumID completion:(JLTidalAlbumArtistCompletion)completion {
    if (albumID.length == 0) {
        completion(nil);
        return;
    }
    NSString *known = nil;
    @synchronized (self) {
        known = [_artists objectForKey:albumID];
        if (!known) {
            NSMutableArray<JLTidalAlbumArtistCompletion> *waiting = _waiting[albumID];
            if (!waiting) {
                waiting = [NSMutableArray array];
                _waiting[albumID] = waiting;
                [_queue addObject:albumID];
            }
            [waiting addObject:[completion copy]];
        }
    }
    if (known) {
        completion(known.length > 0 ? known : nil);
        return;
    }
    [self askForNext];
}

- (void)askForNext {
    NSString *albumID = nil;
    @synchronized (self) {
        if (_asking || _queue.count == 0) return;
        _asking = YES;
        albumID = _queue.firstObject;
        [_queue removeObjectAtIndex:0];
    }
    if (tidal::isQuitting()) {
        [self endAlbumID:albumID artist:nil];
        return;
    }
    [_api getAlbumForAlbumID:albumID completion:^(JLTidalAlbum *album, NSError *error) {
        if (error) {
            tidal::logDebug([[NSString stringWithFormat:@"Album %@ artist not fetched: %@",
                              albumID, error.localizedDescription] UTF8String]);
        }
        const BOOL noAlbum = [error.domain isEqualToString:JLTidalErrorDomain] &&
                             error.code == JLTidalErrorTrackNotFound;
        NSString *artist = album ? (album.artist ?: @"") : (noAlbum ? @"" : nil);
        [self endAlbumID:albumID artist:artist];
    }];
}

// `artist` is remembered unless nil; "" doesn't replace an artist noted
// meanwhile.
- (void)endAlbumID:(NSString *)albumID artist:(NSString *)artist {
    NSArray<JLTidalAlbumArtistCompletion> *waiting = nil;
    @synchronized (self) {
        if (artist.length > 0 || (artist && ![_artists objectForKey:albumID])) [_artists setObject:artist forKey:albumID];
        waiting = _waiting[albumID];
        [_waiting removeObjectForKey:albumID];
        _asking = NO;
    }
    for (JLTidalAlbumArtistCompletion completion in waiting) completion(artist.length > 0 ? artist : nil);
    [self askForNext];
}

@end
