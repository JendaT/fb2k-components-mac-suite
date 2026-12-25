//
//  RemoteArtworkSearchController.h
//  foo_jl_album_art_mac
//
//  jl::album_art::ArtworkSearch for the Objective-C code
//

#pragma once

#import <Foundation/Foundation.h>
#import "TrackMetadata.h"
#import "ArtworkResult.h"
#include "album_art/ArtworkSearch.h"

NS_ASSUME_NONNULL_BEGIN

@protocol RemoteArtworkSearchDelegate;

/// Asks several sources for the pictures of an album. Main thread only
@interface RemoteArtworkSearchController : NSObject

/// Told on the main thread, never from inside a call
@property (weak, nullable) id<RemoteArtworkSearchDelegate> delegate;

- (instancetype)initWithSources:(jl::album_art::ArtworkSources)sources
                       executor:(std::shared_ptr<jl::Executor>)executor
                         online:(std::function<bool()>)online
                            log:(std::shared_ptr<jl::Log>)log NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// Ends an existing search first
- (void)searchForArtworkWithMetadata:(TrackMetadata *)metadata;

/// The delegate gets no further callbacks
- (void)cancel;

@end

#pragma mark - Delegate Protocol

@protocol RemoteArtworkSearchDelegate <NSObject>

- (void)searchDidStart;

/// @param message Human-readable progress message (e.g., "Searching iTunes, Deezer")
- (void)searchDidUpdateProgress:(NSString *)message;

/// Called when results are found (may be called multiple times as sources respond)
/// @param results All so far, without duplicates
- (void)searchDidFindResults:(NSArray<ArtworkResult *> *)results;

/// @param error In ArtworkFetchErrorDomain
- (void)searchDidFailWithError:(NSError *)error;

/// Called when all sources have responded or the time has run out
- (void)searchDidComplete;

@end

NS_ASSUME_NONNULL_END
