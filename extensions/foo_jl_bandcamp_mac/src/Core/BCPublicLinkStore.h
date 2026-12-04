//
//  BCPublicLinkStore.h
//  Streaming links of wishlist songs, held in memory only (never written to disk or logged). One details answer
//  holds the links of every song of its album, so the songs of an album share one details call. Foundation only.
//

#pragma once

#import <Foundation/Foundation.h>
#import "BCResponseParser.h"

NS_ASSUME_NONNULL_BEGIN

/// How long a held streaming link is used (to be confirmed against what Bandcamp really allows).
static const NSTimeInterval kBCPublicLinkLifetime = 10 * 60;

/// Fills `links` (song id "t:<digits>" -> streaming link) with one details call; returns its result.
typedef BCResult (^BCLinkFetch)(NSDictionary<NSString *, NSString *> *_Nullable *_Nonnull links);

@interface BCPublicLinkStore : NSObject   // thread-safe

- (instancetype)initWithLifetime:(NSTimeInterval)lifetime clock:(NSTimeInterval (^)(void))clock;

/// Keeps the links (song id -> link) from now on.
- (void)rememberLinks:(NSDictionary<NSString *, NSString *> *)links;
/// The held link of a song, nil when none or older than the lifetime.
- (nullable NSString *)heldLinkForSong:(NSString *)songId;
/// Forgets the link of a song (the server refused it).
- (void)dropLinkForSong:(NSString *)songId;

/// Blocking. The held link, else the result of ONE `fetch` per `group` that every caller of the same group at the same
/// time shares (the callers that wait do not call `fetch`). `wasHeld` tells whether the link was already held.
/// Cancelled callers return ServerError; a caller whose leader was cancelled takes over. A fetch that gave no link for
/// the song answers Unsupported.
- (BCResult)linkForSong:(NSString *)songId
                  group:(NSString *)group
                  fetch:(BCLinkFetch)fetch
            isCancelled:(BOOL (^)(void))cancelled
                   link:(NSString *_Nullable *_Nonnull)link
                wasHeld:(BOOL *)wasHeld;

@end

NS_ASSUME_NONNULL_END
