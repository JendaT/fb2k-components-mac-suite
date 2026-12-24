//
//  TidalAlbumArtistStore.h
//  foo_jl_tidal_mac
//
//  Album artists by album id. A track's own album object names none; the album
//  record does, "Various Artists" for a compilation.
//
//  Every album record TIDAL sends for something else is noted here (the API
//  client's albumNoter). The record is asked for (GET /v1/albums/<id>) in two
//  cases only: by JLTidalResolveService, next to the tracks of an album whose
//  artist isn't known; and by -lookUpArtistForAlbumID:, on Reload Info, one
//  request per album and one at a time however many tracks are waiting. Radio,
//  artist, playlist and query resolves, first info reads and playback ask for
//  none.
//
//  Foundation-only with an injected client, like JLTidalSearchService; +shared
//  is in TidalSharedServices.mm.
//
//  Thread-safe.
//

#pragma once

#import <Foundation/Foundation.h>

@class JLTidalAPI;
@class JLTidalAlbum;

NS_ASSUME_NONNULL_BEGIN

/// nil: the album names no artist, TIDAL doesn't have it, or the request failed.
typedef void (^JLTidalAlbumArtistCompletion)(NSString * _Nullable artist);

@interface JLTidalAlbumArtistStore : NSObject

- (instancetype)initWithAPI:(JLTidalAPI *)api NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// The album's artist if it is known now. Never waits and never asks TIDAL.
- (nullable NSString *)cachedArtistForAlbumID:(nullable NSString *)albumID;

/// Whether an artist, or that there is none, is known now.
- (BOOL)hasAnswerForAlbumID:(NSString *)albumID;

/// Remembers the artists of these albums. One without an artist is skipped and
/// overwrites nothing.
- (void)noteAlbums:(NSArray<JLTidalAlbum *> *)albums;

/// Asks TIDAL unless the answer is known; tracks of one album share the
/// request. "No artist" and "no such album" are remembered like an artist, any
/// other failure is not, so a later lookup tries again. The completion runs
/// once, inside the call when the answer is known, else on any thread.
- (void)lookUpArtistForAlbumID:(NSString *)albumID completion:(JLTidalAlbumArtistCompletion)completion;

@end

@interface JLTidalAlbumArtistStore (Shared)
/// The component's store, on JLTidalAPI shared: at most one of the shared
/// gate's request slots, never one of the search source's.
+ (instancetype)shared;
@end

NS_ASSUME_NONNULL_END
