//
//  SaveDialogs.h
//  foo_jl_album_art_mac
//
//  What album_art/PanelSave.h needs of this Mac: alerts, file panels, the
//  Trash, the tags and the remembered choice
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "album_art/PanelSave.h"

NS_ASSUME_NONNULL_BEGIN

/// Starts the save of what was chosen. Without a window the dialogs are on their own
JL_HIDDEN void AlbumArtSave(std::vector<jl::album_art::ChosenPicture> pictures, const jl::album_art::TrackInfo &track, std::uint64_t search,
                            std::shared_ptr<jl::album_art::SavePanel> panel, NSWindow *_Nullable window);

/// The Trash, the tags and what may be written to
JL_HIDDEN std::shared_ptr<jl::album_art::WriteHost> AlbumArtWriteHost(void);

/// The component's settings, with the choice that versions up to 1.2 remembered
JL_HIDDEN std::shared_ptr<jl::SettingsStore> AlbumArtSettings(void);

NS_ASSUME_NONNULL_END
