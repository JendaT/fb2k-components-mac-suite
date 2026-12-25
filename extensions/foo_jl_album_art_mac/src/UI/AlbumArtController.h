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

#ifdef __cplusplus
#include "../fb2k_sdk.h"
#endif

NS_ASSUME_NONNULL_BEGIN

// Posted on main after Album Art writes a setting (a view choice, Slideshow or
// its interval). Every panel reads its settings again.
extern NSNotificationName const JLAlbumArtSettingsChangedNotification;

@interface AlbumArtController : NSViewController <AlbumArtViewDelegate, AlbumArtHeroViewDelegate, RemoteArtworkSearchDelegate, ArtworkLightboxDelegate, ArtworkSaveDelegate>

// Initialize with layout parameters
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params NS_DESIGNATED_INITIALIZER;

// The controller is always constructed with layout parameters; there is no
// nib or archive to load it from
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil
                         bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// From jl::album_art::ArtPanels (its ArtPanel says when), on main.
- (void)trackSourceChanged;
- (void)releaseTracksForQuit;
- (void)playingTrackInfoChanged;

#ifdef __cplusplus
- (void)tracksDidChange:(metadb_handle_list_cref)items;

// Shows a track. Classic fetches as it always has; Hero refetches, keeping the
// shown image type if the track still has it (refresh, saves).
- (void)handleNewTrack:(metadb_handle_ptr)track;
#endif
- (void)handlePlaybackStop;

// Navigation
- (void)navigateToPreviousType;
- (void)navigateToNextType;

// Refresh artwork (e.g., after type change)
- (void)refreshArtwork;

// Remote artwork search
- (void)fetchMissingArtwork;
- (void)cancelSearch;

@end

NS_ASSUME_NONNULL_END
