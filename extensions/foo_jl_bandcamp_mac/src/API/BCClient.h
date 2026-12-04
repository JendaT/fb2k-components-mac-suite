//
//  BCClient.h
//  Bandcamp's Subsonic server over HTTPS. Never follows redirects by itself.
//  No credentials, salts or signed links are ever logged.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/BCResponseParser.h"

NS_ASSUME_NONNULL_BEGIN

@interface BCClient : NSObject

+ (instancetype)shared;

/// Calls `<name>.view` with the stored login. The completion runs on a background queue.
- (void)call:(NSString *)name
      params:(NSDictionary<NSString *, NSString *> *)params
  completion:(void (^)(BCResult, NSData *_Nullable))done;

/// Same with the given login (for testing values typed in the preferences page).
- (void)call:(NSString *)name
      params:(NSDictionary<NSString *, NSString *> *)params
    username:(NSString *)username
    password:(NSString *)password
  completion:(void (^)(BCResult, NSData *_Nullable))done;

/// Blocking, background threads only. Same as `call:` with the stored login; polls `isCancelled`
/// every 50 ms and cancels the request when it turns true (the result is then ServerError, nil data).
- (BCResult)callBlocking:(NSString *)name
                 params:(NSDictionary<NSString *, NSString *> *)params
                   data:(NSData *_Nullable *_Nonnull)data
            isCancelled:(BOOL (^)(void))cancelled;

/// Blocking, background threads only. Bandcamp's public details of an album ("a:<digits>").
/// Sends the album id only, no login. The data is set for HTTP 200. HTTP 429 gives `BCResultRateLimited`: every public
/// request waits for one shared gate (3 s at least after a 429, doubling to 60 s); background requests wait while a song is opened.
- (BCResult)publicAlbumDetails:(NSString *)albumId
                          data:(NSData *_Nullable *_Nonnull)data
                   isCancelled:(BOOL (^)(void))cancelled;

/// Blocking, background threads only. The public page of a fan profile (bandcamp.com/<profile>); no login, no cookies,
/// nothing but the profile name is sent. `profile` must be a bare name (`bcwish::profileName`), else Unsupported.
/// `status` is the HTTP status when an answer arrived (404 for an unknown profile), else 0. The data is set for HTTP 200.
- (BCResult)publicProfilePage:(NSString *)profile
                         data:(NSData *_Nullable *_Nonnull)data
                       status:(NSInteger *)status
                  isCancelled:(BOOL (^)(void))cancelled;

/// Blocking, background threads only. One call of the public wishlist list: sends the fan id, the token and the
/// count (100) only. The data is set for HTTP 200.
- (BCResult)publicWishlistItems:(NSString *)fanId
                          token:(NSString *)token
                           data:(NSData *_Nullable *_Nonnull)data
                    isCancelled:(BOOL (^)(void))cancelled;

/// Blocking, background threads only. Bandcamp's public search for the name of a selling page (type: bands and labels);
/// no login, no cookies, nothing but `name` is sent. The data is set for HTTP 200 (answer: `BCLabelParser`).
/// Background priority: waits for the shared rate gate; HTTP 429 gives `BCResultRateLimited`.
- (BCResult)publicSearchSeller:(NSString *)name
                          data:(NSData *_Nullable *_Nonnull)data
                   isCancelled:(BOOL (^)(void))cancelled;

/// Blocking, background threads only. The public stream link of a song ("t:<digits>") that is not a purchase:
/// takes the song's streaming link from the details of its album (`album`, "a:<digits>" or "t:<digits>"; nil: the song
/// itself) - one details call serves every song of the album, links are held in memory - accepts it only as exactly
/// https://bandcamp.com/stream_redirect, requests it without following and returns its Location, which
/// `bclink::redirectAllowed` has accepted. A held link that is refused is dropped and fetched again once. Never sends
/// the login. `playback`: a song being opened goes before background requests and waits up to 20 s for the rate gate;
/// otherwise (preloads) it is dropped with RateLimited while the gate is closed.
- (BCResult)publicSongLink:(NSString *)songId
                     album:(nullable NSString *)album
                  playback:(BOOL)playback
                       url:(NSString *_Nullable *_Nonnull)url
               isCancelled:(BOOL (^)(void))cancelled;

/// Keeps the streaming links of every song in a public details answer (memory only), so playing them needs no details call.
- (void)rememberPublicDetails:(NSData *)details;

/// Blocking, background threads only. Makes the logged-in call (`stream` or `getCoverArt`) with `id`
/// and returns its redirect target, which `bclink::redirectAllowed` has accepted.
- (BCResult)resolveRedirect:(NSString *)name
              songOrCoverId:(NSString *)identifier
                        url:(NSString *_Nullable *_Nonnull)url
                isCancelled:(BOOL (^)(void))cancelled;

/// Blocking, background threads only. Range request on a signed link; never sends login details.
/// Redirects are followed only when `redirectAllowed` accepts them, at most 3 times.
/// `data` and `httpStatus` are set whenever a response arrived; the result is OK for 200 and 206 only.
- (BCResult)fetchURL:(NSString *)url
               first:(uint64_t)first
                last:(uint64_t)last
                data:(NSData *_Nullable *_Nonnull)data
           totalSize:(uint64_t *)size
          httpStatus:(NSInteger *)status
         isCancelled:(BOOL (^)(void))cancelled;

@end

NS_ASSUME_NONNULL_END
