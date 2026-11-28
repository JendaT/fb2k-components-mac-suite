//
//  SVSoundCloudClient.h
//  foo_jl_shellvanced_mac
//
//  SDK-free SoundCloud api-v2 client using the public web client_id (harvested from soundcloud.com's
//  JavaScript bundles, the same approach as Soundklaut). Objective-C++ header: import from .mm only.
//
//  Privacy: only artist names, the user's own profile URL and numeric SoundCloud ids are ever sent.
//  Track/album titles are never sent; they are compared locally.
//
//  Pacing: ONE serialized worker, at most 4 requests per second. On HTTP 429 all SoundCloud work stops and
//  the block (Retry-After, default 1 h) is persisted in soundcloud-block.json. On 401/403 the client_id is
//  re-harvested once and the request retried once.
//

#pragma once

#import <Foundation/Foundation.h>
#include <vector>

#include "SoundCloudMatchCore.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SVSoundCloudStatus) {
    SVSoundCloudStatusOK = 0,
    SVSoundCloudStatusFailed,    // network / server / parse / client_id problem: retry later, record nothing
    SVSoundCloudStatusBlocked,   // 429 seen (now or earlier); persisted until Retry-After passes
    SVSoundCloudStatusNotFound,  // 404
};

@interface SVSoundCloudClient : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL isBlocked;
/// Seconds-since-1970 the persisted 429 block lasts until (0 = none).
@property (nonatomic, readonly) NSTimeInterval blockedUntil;
/// HTTP requests made by this process (page + bundles + API).
@property (nonatomic, readonly) NSInteger requestCount;
/// Called (worker thread) with one-line events: client_id harvests and 429s. Never contains the client_id.
@property (nonatomic, copy, nullable) void (^logger)(NSString *line);
/// Where the followings cache lives (default: soundcloud-follows.json in the artist cache directory).
@property (nonatomic, copy) NSURL *followsCacheURL;

/// All calls are queued on the serialized worker; completions run on the worker (not main).
- (void)searchUsers:(NSString *)name
         completion:(void (^)(std::vector<scmatch::Profile> users, SVSoundCloudStatus status))completion;

/// One user object by numeric id (GET /users/{id}); only the id is sent. NotFound = the account is gone (404).
- (void)userWithId:(long long)userId
        completion:(void (^)(scmatch::Profile user, SVSoundCloudStatus status))completion;

/// Titles of the user's latest tracks (limit 50). Only the numeric id is sent.
- (void)tracksOfUserId:(long long)userId
            completion:(void (^)(NSArray<NSString *> *_Nullable titles, SVSoundCloudStatus status))completion;

/// The accounts the owner of `profileURL` follows. Cached in followsCacheURL for 7 days (a different profile
/// URL invalidates it). `refreshed` tells whether the network was used.
- (void)followingsForProfileURL:(NSString *)profileURL
                     completion:(void (^)(std::vector<scmatch::Profile> users, BOOL refreshed, SVSoundCloudStatus status))completion;

/// Cached followings only (no network); empty when none cached or the profile differs.
- (std::vector<scmatch::Profile>)cachedFollowingsForProfileURL:(NSString *)profileURL;

/// Avatar CDN download (https, *.sndcdn.com only, redirects re-checked; not on the API queue).
- (void)downloadImageAtURL:(NSURL *)url completion:(void (^)(NSData *_Nullable data))completion;

@end

NS_ASSUME_NONNULL_END
