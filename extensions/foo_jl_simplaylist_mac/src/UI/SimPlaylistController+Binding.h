//
//  SimPlaylistController+Binding.h
//  foo_simplaylist_mac
//
//  The controller's binding glue (p7-design 3.1, 3.9), in SimPlaylistController+Binding.mm: from W7 the band of a panel
//  that shows a playlist by jl_bind=guid (UI/SimPlaylistRoleBand.h, D224). The band itself, made in -loadView where
//  Core/PanelHostParams.h's showsBand holds, and the state the probe reads, are SimPlaylistController+Private.h's ivars.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone, plain and as the probe build.
//

#pragma once

#import "SimPlaylistController.h"
#include "../Core/PlaylistRef.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistController (Binding)

// The band says what the panel shows now (Core/RoleBandText.h): the playlist on screen by its name, one playlist_get_name,
// or "Playlist not found" when there's none or it's gone (D205). Nothing for a panel with no band. From the panel side's
// showing(), which every open reaches, an empty playlist's and a gone one's included, and from a rename. Main thread.
- (void)refreshBand;

// A playlist a bound panel shows was renamed (the bound callback's, PlaylistCallbacks.mm): this panel's band reads the
// name again if that's the playlist on screen. Main thread.
- (void)handlePlaylistRenamed:(const simplaylist::PlaylistRef &)ref;

@end

NS_ASSUME_NONNULL_END
