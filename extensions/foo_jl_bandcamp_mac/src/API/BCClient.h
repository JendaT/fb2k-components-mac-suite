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
/// Sends the album id only, no login. The data is set for HTTP 200.
- (BCResult)publicAlbumDetails:(NSString *)albumId
                          data:(NSData *_Nullable *_Nonnull)data
                   isCancelled:(BOOL (^)(void))cancelled;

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
