//
//  TidalSearchService.h
//  foo_jl_tidal_mac
//
//  TIDAL search without UI: the browser panel's search goes through it, and
//  SimPlaylist's search element will. Foundation-only; its dependencies are
//  injected, so it runs in the unit tests (Tests/SearchServiceTests.mm).
//  +shared wires the real ones (TidalSharedServices.mm).
//
//  Every answer arrives on the main queue, at least one hop after the call,
//  including the signed-out and empty-query answers; none arrives once
//  foobar2000 is quitting. The API's NSError passes through unchanged.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../API/TidalRequestHandle.h"
#import "../Core/TidalModels.h"
#import "../Core/TidalSearchResults.h"

@class JLTidalAPI;

NS_ASSUME_NONNULL_BEGIN

/// `generation` is the caller's, handed back untouched: the service never
/// compares it, the caller drops stale answers.
typedef void (^JLTidalSearchServiceCompletion)(JLTidalSearchResults * _Nullable results,
                                               NSError * _Nullable error,
                                               NSUInteger generation);

/// Whether a usable session exists (JLTidalAuthService -hasSession).
typedef BOOL (^JLTidalSessionCheck)(void);

/// Fills the metadata cache from tracks already in hand
/// (JLTidalStreamResolver -seedMetadataForTracks:).
typedef void (^JLTidalTrackSeeder)(NSArray<JLTidalTrack *> *tracks);

@interface JLTidalSearchService : NSObject

- (instancetype)initWithAPI:(JLTidalAPI *)api
               sessionCheck:(JLTidalSessionCheck)sessionCheck
                trackSeeder:(nullable JLTidalTrackSeeder)trackSeeder NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;

/// One page of results for every kind in `kinds`, `limit` per kind.
///
/// - Signed out: JLTidalErrorNotAuthenticated, no request.
/// - Empty text or no kinds: empty results, no request.
/// - One kind: the request the browser has always sent.
/// - Several kinds: one /v1/search request for all of them. If TIDAL refuses
///   it (JLTidalErrorInvalidResponse, e.g. HTTP 400) or leaves a requested
///   kind out, the missing kinds are asked for one request per kind.
///
/// Track results are seeded into the metadata cache before delivery.
/// Cancelling answers JLTidalErrorCancelled at once (one main-queue hop) and
/// cancels the requests still running.
- (JLTidalOperationHandle *)searchText:(NSString *)text
                                 kinds:(JLTidalSearchKinds)kinds
                                 limit:(NSInteger)limit
                                offset:(NSInteger)offset
                            generation:(NSUInteger)generation
                            completion:(JLTidalSearchServiceCompletion)completion;

@end

@interface JLTidalSearchService (Shared)
/// The browser panel's service: JLTidalAPI shared, the auth service's
/// session, the stream resolver's metadata cache.
+ (instancetype)shared;
/// SimPlaylist's search source's: the same on JLTidalAPI shared's
/// -sourceClient, so its requests take the source gate.
+ (instancetype)sharedForSource;
@end

NS_ASSUME_NONNULL_END
