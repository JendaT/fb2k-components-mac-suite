//
//  BCResolver.h
//  Decides for every purchased song whether the local file plays or the stream, by matching the
//  catalogue with the foobar2000 library. Main thread only; the work runs in the background and
//  the latest run wins.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread when the published albums or the status text changed.
extern NSNotificationName const BCResolverDidChangeNotification;   // "fb2k.remoteAlbumsDidChange"
/// Posted on the main thread when the published wishlist albums or the wishlist's status text changed.
/// Never posted for a change of the purchases alone, and the one above never for the wishlist.
extern NSNotificationName const BCResolverWishlistDidChangeNotification;   // "fb2k.remoteWishlistDidChange"

@interface BCResolver : NSObject

+ (instancetype)shared;

/// Immutable snapshot, never nil. Album and track keys are listed in `jl_remote_albums_api.h`.
@property (readonly) NSArray<NSDictionary *> *albums;
@property (readonly) NSString *statusText;      // the catalogue's, "" when fine
/// The wishlist albums matched with the library (same keys as `albums`); immutable snapshot, never nil.
@property (readonly) NSArray<NSDictionary *> *wishlistAlbums;
@property (readonly) NSString *wishlistStatusText;   // the wishlist's, "" when fine

/// Starts listening to the catalogue and runs the first match. Once, from the initquit hook.
- (void)start;
/// A library callback: (re)starts the 2 s timer. Cheap; safe to call for thousands of items.
- (void)libraryChanged;
/// Stops the timer and ignores any run in flight.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
