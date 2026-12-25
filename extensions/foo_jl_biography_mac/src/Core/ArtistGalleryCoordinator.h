//
//  ArtistGalleryCoordinator.h
//  foo_jl_biography_mac
//
//  core's GalleryLookup for the controller
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class ArtistImage;
@class ArtistGalleryData;
@class ArtistGalleryCoordinator;

#pragma mark - Delegate

@protocol ArtistGalleryCoordinatorDelegate <NSObject>

/// Called when images have been fetched and are ready to display
- (void)coordinator:(ArtistGalleryCoordinator *)coordinator
    didUpdateImages:(NSArray<ArtistImage *> *)images;

/// Called when loading starts
- (void)coordinatorDidStartLoading:(ArtistGalleryCoordinator *)coordinator;

/// Called when loading finishes (success or failure)
- (void)coordinatorDidFinishLoading:(ArtistGalleryCoordinator *)coordinator;

@optional

/// Called if all sources fail
- (void)coordinator:(ArtistGalleryCoordinator *)coordinator
   didFailWithError:(NSError *)error;

@end

#pragma mark - ArtistGalleryCoordinator

/// The delegate is called on the main thread, never inside a call of these.
@interface ArtistGalleryCoordinator : NSObject

@property (nonatomic, weak, nullable) id<ArtistGalleryCoordinatorDelegate> delegate;

/// Currently loading artist name (the last one if idle)
@property (nonatomic, copy, readonly, nullable) NSString *currentArtistName;

/// Whether a fetch is currently in progress
@property (nonatomic, assign, readonly) BOOL isLoading;

/// Last fetched gallery data (may be from cache)
@property (nonatomic, strong, readonly, nullable) ArtistGalleryData *galleryData;

/// Fetch images for an artist
/// @param artistName Artist name
/// @param mbid MusicBrainz ID (without it Fanart.tv isn't asked)
/// @param fallbackImageURL Last.fm artist image URL as fallback (can be nil)
/// @note Cancels any in-flight request for a different artist
- (void)fetchImagesForArtist:(NSString *)artistName
                        mbid:(nullable NSString *)mbid
            fallbackImageURL:(nullable NSURL *)fallbackImageURL;

/// Cancel current fetch
- (void)cancelCurrentFetch;

@end

NS_ASSUME_NONNULL_END
