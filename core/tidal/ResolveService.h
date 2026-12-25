//
//  TidalResolveService.h
//  foo_jl_tidal_mac
//
//  Albums, playlists, artists, track radios and queries to playable tidal://track/ URLs,
//  in order, without blocking: the resolve() of SimPlaylist's TIDAL source
//  provider. Foundation-only with injected dependencies, like
//  JLTidalSearchService; +shared is in TidalSharedServices.mm.
//
//  The answer arrives on the main queue, one hop after the call at least, and
//  never once foobar2000 is quitting. Nothing here waits on the album track
//  store.
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalSearchService.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalSourceMapping.h"

@class JLTidalAlbumArtistStore;

NS_ASSUME_NONNULL_BEGIN

/// What to resolve: a kind and TIDAL's id for it (the query text for
/// ts_kind_query, tidal::radioId for ts_kind_mix; an album or artist also takes
/// tidal::ofTrackID).
@interface JLTidalResolveRef : NSObject
@property (nonatomic, readonly) tidal::ts_kind kind;
@property (nonatomic, copy, readonly) NSString *identifier;
+ (instancetype)refWithKind:(tidal::ts_kind)kind identifier:(NSString *)identifier;
@end

@interface JLTidalResolveResult : NSObject
/// tidal://track/<id>, refs in the order given, each container's tracks in
/// its own order.
@property (nonatomic, copy, readonly) NSArray<NSString *> *locations;
/// The tracks fetched for album, playlist, artist, radio and query refs, by
/// location. A track ref's location is not in it: nothing was fetched.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, JLTidalTrack *> *tracksByLocation;
/// Refs that gave nothing: a failed fetch, an empty or malformed id, an
/// unsupported kind. They are skipped.
@property (nonatomic, readonly) NSUInteger failedRefCount;
/// "2 of 5 items could not be resolved", or nil when none failed.
@property (nonatomic, copy, readonly, nullable) NSString *message;
@end

typedef void (^JLTidalResolveCompletion)(JLTidalResolveResult * _Nullable result, NSError * _Nullable error);

/// Most tracks a query ref resolves to, across search pages.
static const NSUInteger kTidalResolveQueryMaxTracks = 300;

@interface JLTidalResolveService : NSObject

/// `albumArtists` says which album artists are known and must be told of the
/// records `api` fetches (its albumNoter). Without one no album record is
/// asked for.
- (instancetype)initWithAPI:(JLTidalAPI *)api
               sessionCheck:(JLTidalSessionCheck)sessionCheck
                trackSeeder:(nullable JLTidalTrackSeeder)trackSeeder
               albumArtists:(nullable JLTidalAlbumArtistStore *)albumArtists NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

/// Track refs pass through; albums fetch every page of their tracks,
/// playlists every page of theirs, artists their top 50 tracks, a track's
/// radio up to 100 with the track itself first, queries up to
/// kTidalResolveQueryMaxTracks across search pages. The album or artist of a
/// track is looked up first. An album whose artist isn't known has its record
/// fetched next to its tracks, and is done when both have answered; a record
/// that fails changes nothing else. Fetched tracks are seeded into the metadata cache
/// before delivery.
///
/// - Signed out: JLTidalErrorNotAuthenticated, no request.
/// - Every ref failed: the first failure's error, with the result.
/// - A track without a radio: JLTidalErrorNoRadio for that ref.
/// - Cancel: JLTidalErrorCancelled at once; requests still running are
///   cancelled and no further page starts.
- (JLTidalOperationHandle *)resolveRefs:(NSArray<JLTidalResolveRef *> *)refs
                             completion:(JLTidalResolveCompletion)completion;

@end

@interface JLTidalResolveService (Shared)
/// The component's service, on JLTidalAPI shared's -sourceClient: SimPlaylist's
/// search source is its only user, so its requests take the source gate.
+ (instancetype)shared;
@end

NS_ASSUME_NONNULL_END
