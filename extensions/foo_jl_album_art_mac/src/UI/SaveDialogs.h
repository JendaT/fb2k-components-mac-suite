//
//  SaveDialogs.h
//  foo_jl_album_art_mac
//
//  What album_art/PanelSave.h needs of this Mac: alerts, file panels, JPEGs,
//  the files, the tags and the remembered choice
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "album_art/PanelSave.h"

NS_ASSUME_NONNULL_BEGIN

/// For one save. Without a window the dialogs are on their own
JL_HIDDEN std::shared_ptr<jl::album_art::SaveHost> AlbumArtSaveHost(NSWindow *_Nullable window);

JL_HIDDEN std::shared_ptr<jl::album_art::SaveChoice> AlbumArtSaveChoice(void);

NS_ASSUME_NONNULL_END
