//
//  SVArtistImageProvider.h
//  foo_jl_shellvanced_mac
//
//  Round artist images: SoundCloud photo, Spotify photo, Deezer photo (strict matching), else the newest
//  album's cover, else initials. Photos are fetched lazily on request and
//  cached on disk under ~/Library/Caches/foo_jl_shellvanced/artists/. The permanent SoundCloud id map lives in
//  ~/Library/Application Support/foo_jl_shellvanced/soundcloud-map.json.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Name: @"SVArtistImagesDidChangeNotification". Posted (main thread) when cached artist images changed (a
/// SoundCloud/Spotify photo arrived, a SoundCloud profile banner landed or was removed, or the Spotify
/// credentials changed). Observers should re-request the images they show (imageForArtist:..., and
/// cachedBannerForArtistName: for the banner); nothing else is invalidated.
extern NSNotificationName const SVArtistImagesDidChangeNotification;

@interface SVArtistImageProvider : NSObject

+ (instancetype)shared;

/// Main thread only. `completion` is always called on the main thread, possibly
/// synchronously when the image is already in memory. The image is round-cropped
/// at `points` (resolution independent, Retina-aware); never nil.
- (void)imageForArtist:(NSString *)name
                  size:(CGFloat)points
            completion:(void (^)(NSImage *image))completion;

/// Same, for the artist page header: its lookups jump to the front of the Spotify queue.
- (void)imageForArtist:(NSString *)name
                  size:(CGFloat)points
              priority:(BOOL)priority
            completion:(void (^)(NSImage *image))completion;

/// Main thread only. The SoundCloud profile banner (wide image, long side <= 2000 px) of an artist resolved as
/// Followed / Confirmed / Probable, or nil when there is none (yet). Memory-cached; reads the disk file at most
/// once. When a banner lands later, SVArtistImagesDidChangeNotification is posted: ask again then.
- (nullable NSImage *)cachedBannerForArtistName:(NSString *)name;

/// Main thread only. The SoundCloud profile page (https://soundcloud.com/<slug>) of an artist resolved as
/// Followed / Confirmed / Probable, or nil when there is none (yet) or the slug is not plain. A profile found
/// later is announced with SVArtistImagesDidChangeNotification.
- (nullable NSString *)soundCloudPageURLForArtistName:(NSString *)name;

/// Main thread. Call after the Spotify credentials changed: clears Spotify negatives and cover-like
/// Deezer pictures, drops memory caches and posts SVArtistImagesDidChangeNotification so visible
/// artist images are requested again.
- (void)spotifyCredentialsDidChange;

/// Main thread. Call after the SoundCloud profile URL changed: forgets the followings and SoundCloud
/// misses (sc: negatives) so artists are resolved again, and posts SVArtistImagesDidChangeNotification.
- (void)soundCloudSettingsDidChange;

@end

NS_ASSUME_NONNULL_END
