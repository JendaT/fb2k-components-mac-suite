//
//  SVSpotifyClient.h
//  foo_jl_shellvanced_mac
//
//  Optional Spotify artist-photo source (client-credentials flow). Objective-C++ header: import
//  from .mm only. Only artist names and Spotify ids ever leave the machine.
//
//  Rate limiting is deliberately conservative (a dev app was once blocked for 24 h after ~70
//  quick searches): ONE serialized queue, >= 2.0 s between requests, and on HTTP 429 the
//  Retry-After block is persisted (spotify-block.json in the artist cache dir) and all Spotify
//  use stops until it passes.
//

#pragma once

#import <Foundation/Foundation.h>
#include <vector>

#include "SpotifyMatchCore.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SVSpotifyStatus) {
    SVSpotifyStatusOK = 0,
    SVSpotifyStatusFailed,      // network / server / parse problem: retry later
    SVSpotifyStatusBlocked,     // rate-limited (429); persisted until Retry-After passes
    SVSpotifyStatusAuthFailed,  // credentials rejected; disabled until credentials change
    SVSpotifyStatusUnavailable, // never returned by the client: the resolver skipped Spotify (not configured/blocked)
    SVSpotifyStatusBudget,      // request budget (rolling 24 h / per-run cap) exhausted: no request was made; retry later
};

@interface SVSpotifyClient : NSObject

+ (instancetype)shared;

/// Credentials stored, not rate-limit blocked, and not rejected. Thread-safe, no network.
@property (nonatomic, readonly) BOOL isAvailable;
@property (nonatomic, readonly) BOOL isBlocked;
/// Blocked by a 429 or stopped after repeated failures (as opposed to not configured / rejected).
@property (nonatomic, readonly) BOOL isTemporarilyUnavailable;

/// All calls below are queued on ONE serialized worker. `urgent` jobs jump to the front of the queue
/// (artist page header / the most recently requested artist). Completions run on the worker (not main).
- (void)searchArtist:(NSString *)name urgent:(BOOL)urgent
          completion:(void (^)(std::vector<spmatch::Candidate> candidates, SVSpotifyStatus status))completion;

/// One page (10 entries) of GET /artists/{id}/albums for `groups` ("album,single" or "appears_on,compilation").
/// Each item: {"id", "name", "artists": [credited artist names]}. `hasNext` = more pages exist.
- (void)albumsPageForArtistId:(NSString *)artistId groups:(NSString *)groups page:(int)page urgent:(BOOL)urgent
                   completion:(void (^)(NSArray<NSDictionary *> *_Nullable items, BOOL hasNext,
                                        SVSpotifyStatus status))completion;

/// Titles of the tracks on album `albumId` credited to `artistId` (matched by Spotify id; up to 2 pages
/// of 50). Only the album id is sent.
- (void)tracksForAlbumId:(NSString *)albumId creditedTo:(NSString *)artistId urgent:(BOOL)urgent
              completion:(void (^)(NSArray<NSString *> *_Nullable titles, SVSpotifyStatus status))completion;

/// Spotify image CDN (https, *.scdn.co only, redirects re-checked; no token, not on the API queue).
- (void)downloadImageAtURL:(NSURL *)url completion:(void (^)(NSData *_Nullable data))completion;

/// Fetches a token with the given values (nothing is stored); jumps to the front of the queue.
/// `message` is "OK" or an error text.
- (void)testClientId:(NSString *)clientId secret:(NSString *)secret
          completion:(void (^)(BOOL ok, NSString *message))completion;

/// Applied immediately: drops the cached token, auth-failed/session-disabled flags and bumps `generation`.
/// The persisted rate-limit block is cleared only when `newClientId` is non-empty and differs from the
/// Client ID that caused the block (so Remove, or a secret-only change, keeps it).
- (void)credentialsChangedWithNewClientId:(nullable NSString *)newClientId;

/// Incremented by every credentialsChanged; pipelines started under an older value must not persist
/// Spotify negatives / cover-like files.
@property (nonatomic, readonly) NSUInteger generation;

/// API requests (token requests included, image downloads not) are budgeted over a rolling 24 h, persisted in
/// spotify-budget.json (shared by every process using this client): kDailyBudget = 120, of which the last
/// kUrgentReserve = 30 only serve urgent jobs. An exhausted budget completes the job with
/// SVSpotifyStatusBudget without a network call.
@property (nonatomic, readonly) NSInteger budgetRemaining;  // of the full daily budget
/// Optional cap on API requests made by this process (0 = none); same status when reached.
@property (nonatomic) NSInteger sessionRequestCap;
@property (nonatomic, readonly) NSInteger sessionRequestCount;
/// Seconds-since-1970 the persisted 429 block lasts until (0 = none).
@property (nonatomic, readonly) NSTimeInterval blockedUntil;
/// Called (worker thread) with a one-line description of every 429: Retry-After and the first 300 characters
/// of the body. Never contains credentials.
@property (nonatomic, copy, nullable) void (^rateLimitLogger)(NSString *line);

@end

NS_ASSUME_NONNULL_END
