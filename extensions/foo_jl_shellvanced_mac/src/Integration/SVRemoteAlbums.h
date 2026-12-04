//
//  SVRemoteAlbums.h
//  foo_jl_shellvanced_mac
//
//  Read-only view of the albums the Bandcamp component publishes
//  (shared/jl_remote_albums_api.h). Objective-C++ header: import from .mm only.
//  Every function is MAIN THREAD ONLY and returns nil / empty / NO when the component is absent.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread when the service's albums or status change ("fb2k.remoteAlbumsDidChange").
extern NSNotificationName const SVRemoteAlbumsDidChangeNotification;

/// Posted on the main thread when the wishlist's albums or status change ("fb2k.remoteWishlistDidChange").
extern NSNotificationName const SVWishlistDidChangeNotification;

/// The Bandcamp component is installed.
BOOL SVRemoteAlbumsAvailable(void);

/// Album dictionaries of the service (immutable snapshot), @[] when absent.
NSArray<NSDictionary *> *SVRemoteAlbumList(void);

/// The wishlist service exists (the Bandcamp component is new enough).
BOOL SVWishlistAvailable(void);

/// The wishlist service exists and AlbumViewVanced can show it (-setWishlistSource:): the sidebar row's condition.
BOOL SVWishlistPageAvailable(void);

/// Wishlist album dictionaries (immutable snapshot), @[] when absent. Never mix these into the purchases:
/// the artist index and Play / Shuffle of an artist read SVRemoteAlbumList() only.
NSArray<NSDictionary *> *SVWishlistList(void);

/// Asks the wishlist service to refresh when its albums are old. Call when its page opens, never from the change notification.
void SVWishlistRefreshIfStale(void);

/// The wishlist's spelling of an artist or label name, nil when no wishlist album (not on this Mac) names it.
NSString *_Nullable SVWishlistNameForArtist(NSString *name);

/// How many wishlist albums (not on this Mac) list `name` as artist, song artist or seller.
NSUInteger SVWishlistCountForArtist(NSString *name);

/// Artists and labels only the wishlist has (no compilation credits), without those in `libraryNames`.
NSArray<NSString *> *SVWishlistOnlyArtists(NSArray<NSString *> *libraryNames);

/// Wishlist albums credited to the artist, or sold by the label (not on this Mac).
NSArray<NSDictionary *> *SVWishlistAlbumsByArtist(NSString *name);

/// The purchases or the wishlist hold at least one album: the lists have loaded.
BOOL SVBandcampHasAlbums(void);

/// Sellers of the purchases and the wishlist that are labels (see labelcore::labelSellers), one spelling each,
/// first seen first. Computed again only when either list changes.
NSArray<NSString *> *SVBandcampLabelNames(void);

/// artistnames::artistKey of every artist credited on a wishlist song (the library index knows the others).
NSSet<NSString *> *SVWishlistSongArtistKeys(void);

/// First album matching an album page key (artist, title, year; see shellcore::remoteAlbumMatchesKey).
/// The purchases first, then the wishlist.
NSDictionary *_Nullable SVRemoteAlbumForKey(NSString *key);

/// The album whose tracks contain `path` (a bandcamp:// path or a matched local file). Purchases first, then the wishlist.
NSDictionary *_Nullable SVRemoteAlbumContainingPath(NSString *path);

/// Same, but only the wishlist (an album page uses it for the link to buy; it never merges these songs into a local album).
NSDictionary *_Nullable SVWishlistAlbumContainingPath(NSString *path);

/// The page info dictionary {key, title, artist, year, paths} AlbumViewVanced's cards hand over.
NSDictionary<NSString *, id> *SVRemoteAlbumInfo(NSDictionary *album);

/// path -> track dictionary for the streamed (bandcamp://) paths among `paths`. Purchases first, then the wishlist.
NSDictionary<NSString *, NSDictionary *> *SVRemoteTracksForPaths(NSArray<NSString *> *paths);

/// Asks the service to refresh when its albums are old. Call when a page opens, never from the change notification.
void SVRemoteRefreshIfStale(void);

/// Asks the service to warm up the streamed songs among `paths`; others are ignored.
void SVRemotePreload(NSArray<NSString *> *paths);

/// Every handle is a streamed song (nothing on disk to show in Finder).
BOOL SVAllHandlesRemote(metadb_handle_list_cref handles);

NS_ASSUME_NONNULL_END
