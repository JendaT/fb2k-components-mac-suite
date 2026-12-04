#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@interface AlbumViewVancedController : NSViewController

- (void)handleLibraryItemsAdded;
- (void)handleLibraryItemsRemoved;
- (void)handleLibraryItemsModified;

/// Show only albums by (and appearing-on for) this artist; nil restores everything.
/// Hides the search field while set. Called by the ShellVanced panel.
- (void)setArtistFilter:(nullable NSString *)name;

/// Same, and albums holding one of `paths` are listed too, whoever their artist is (a label's releases).
- (void)setArtistFilter:(nullable NSString *)name albumPaths:(nullable NSSet<NSString *> *)paths;

/// When set (non-nil), a single click on an album card opens the album through the
/// handler instead of expanding it inline. nil restores inline expansion.
/// Album dictionary keys (always present, empty string when unknown): @"key" (album artist
/// + U+001F + album title), @"title", @"artist", @"year", @"paths" (NSArray<NSString*> in track order).
- (void)setOpenAlbumHandler:(nullable void (^)(NSDictionary<NSString *, id> *album))handler;

/// YES makes this instance show the albums published by the Bandcamp component
/// (shared/jl_remote_albums_api.h) instead of the library. Works before and after the view loads.
- (void)setRemoteSource:(BOOL)remote;

/// YES makes this instance show the Bandcamp wishlist (jl_remote_wishlist in
/// shared/jl_remote_albums_api.h) instead of the library; search covers title, artist and seller.
/// NO returns to the library, unless another source was set since.
- (void)setWishlistSource:(BOOL)wishlist;

@end

NS_ASSUME_NONNULL_END
