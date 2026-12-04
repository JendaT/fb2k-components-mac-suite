//
//  BCStreamStore.h
//  Shared memory of the songs being streamed: one signed link per song, 256 KB blocks cached
//  (128 MB in total), simultaneous requests for a block share one download. Thread-safe.
//  No foobar2000 SDK. No links, ids of the account or login details are ever logged.
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/BCResponseParser.h"
#include "../Core/BlockCore.h"

NS_ASSUME_NONNULL_BEGIN

/// The two server calls the store needs. `BCClient` provides them in the component; tests use a fake.
@protocol BCStreamSource <NSObject>
/// The stream key of a song ("t:<digits>"): "t:<digits>" when it streams through the login (a purchase),
/// "w:<digits>" when through its public link; "" for a bad id. Asked once when a song is opened or
/// preloaded; the key then names the stream everywhere else.
- (NSString *)streamKeyForSong:(NSString *)songId;
/// Signed link for a stream key. The key alone decides login or public. Blocking. `playback`: a song the player is
/// waiting for; otherwise a preload or read-ahead, which may be refused with `BCResultRateLimited` when Bandcamp is
/// limiting requests (it is then dropped, not retried).
- (BCResult)resolveLinkForSong:(NSString *)songId
                      playback:(BOOL)playback
                           url:(NSString *_Nullable *_Nonnull)url
                   isCancelled:(BOOL (^)(void))cancelled;
/// Range request on a link. `data`, `totalSize` and `httpStatus` are set whenever an answer arrived.
- (BCResult)fetchURL:(NSString *)url
               first:(uint64_t)first
                last:(uint64_t)last
                data:(NSData *_Nullable *_Nonnull)data
           totalSize:(uint64_t *)size
          httpStatus:(NSInteger *)status
         isCancelled:(BOOL (^)(void))cancelled;
@end

@interface BCStreamStore : NSObject   // thread-safe

- (instancetype)initWithSource:(id<BCStreamSource>)source;

/// Pause before each of the two retries of a failed block. Default 0.5 s.
@property (atomic) NSTimeInterval retryDelay;
/// Receives short failure messages (no links, no ids).
@property (atomic, copy, nullable) void (^logger)(NSString *message);

/// The stream key to open or preload `songId` ("t:<digits>") with, as the source gives it. "" for a bad id.
/// A song already open keeps the key it got, so it keeps its stream; the next open asks again.
- (NSString *)keyForSong:(NSString *)songId;

/// The file size (of the stream `songId`, a stream key) as the server answers it (learned from the first block). NO on failure or cancel.
- (BOOL)sizeForSong:(NSString *)songId size:(uint64_t *)size isCancelled:(BOOL (^)(void))cancelled;
/// A block (`bcblock::kTailIndex` for the last 64 KB). Null on failure or cancel. A waiting caller's
/// block goes ahead of read-ahead and preloads; reading a block schedules read-ahead of the next ones.
- (bcblock::Data)blockForSong:(NSString *)songId index:(size_t)index isCancelled:(BOOL (^)(void))cancelled;
/// Link, size, block 0 and tail of up to 30 songs, 2 at a time. Ignores paths that aren't
/// `bandcamp://track/`; a newer call replaces the songs still waiting.
- (void)preloadPaths:(NSArray<NSString *> *)paths;

/// Like `preloadPaths:` with one song, but keeps the songs already waiting: the song goes first.
- (void)preloadNextPath:(NSString *)path;

/// Changes whenever a song's file was seen to change on the server (its cached blocks are dropped).
/// An open file that sees a different value must fail instead of reading with its old offsets.
- (uint64_t)generationForSong:(NSString *)songId;

/// YES when a song the player waited for failed lately because Bandcamp was limiting requests (about the last 30 s).
- (BOOL)rateLimitedRecently;

/// Clears the queues, cancels every download, refuses new work and drops the logger. Does not wait.
- (void)shutdown;
/// YES after `shutdown`.
- (BOOL)isShutDown;

@end

@interface BCStreamStore (Shared)
/// Backed by `BCClient`, logging to foobar2000's console.
+ (instancetype)shared;
@end

NS_ASSUME_NONNULL_END
