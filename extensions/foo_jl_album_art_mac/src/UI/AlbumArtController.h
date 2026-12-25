//
//  AlbumArtController.h
//  foo_jl_album_art_mac
//
//  Main controller for Album Art (Extended) component
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "AlbumArtView.h"
#import "AlbumArtHeroView.h"
#import "ArtworkLightboxController.h"
#import "../Core/RemoteArtworkSearchController.h"
#import "../Core/ArtworkSaveController.h"

NS_ASSUME_NONNULL_BEGIN

@interface AlbumArtController : NSViewController <AlbumArtViewDelegate, AlbumArtHeroViewDelegate, RemoteArtworkSearchDelegate, ArtworkLightboxDelegate, ArtworkSaveDelegate>

// Initialize with layout parameters
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params NS_DESIGNATED_INITIALIZER;

// The controller is always constructed with layout parameters; there is no
// nib or archive to load it from
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil
                         bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// Fetches the panel's track again, keeping the shown type
- (void)refreshArtwork;

// Remote artwork search
- (void)fetchMissingArtwork;
- (void)cancelSearch;

@end

NS_ASSUME_NONNULL_END
