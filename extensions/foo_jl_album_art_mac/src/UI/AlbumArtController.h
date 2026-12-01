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
#include "../Core/AlbumArtConfig.h"
#include <foobar2000/SDK/foobar2000.h>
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

// From AlbumArtCallbackManager, on main: the track to show may have changed.
// The panel reads it from the manager and shows it, or clears.
- (void)trackSourceChanged;

// From AlbumArtCallbackManager at quit, on main, after the shutdown gate closed:
// let go of every track handle this panel holds.
- (void)releaseTracksForQuit;

// From AlbumArtCallbackManager, on main: the playing track's title or tags may
// have changed. A Hero panel formats its text again (no refetch).
- (void)playingTrackInfoChanged;

#ifdef __cplusplus
// From AlbumArtCallbackManager (metadb_io_callback), on main: these tracks
// changed. A Hero panel showing one of them formats its text again.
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
