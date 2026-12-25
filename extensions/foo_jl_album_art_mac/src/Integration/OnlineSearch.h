//
//  OnlineSearch.h
//  foo_jl_album_art_mac
//

#pragma once

#import <Foundation/Foundation.h>
#include "album_art/ArtworkSearch.h"
#include "album_art/PictureLoader.h"

NS_ASSUME_NONNULL_BEGIN

/// A panel's search over the online sources, which all panels share
JL_HIDDEN std::shared_ptr<jl::album_art::OnlineSearch> AlbumArtNewOnlineSearch(jl::album_art::SearchEvents events);

/// Whether there is a network, as far as the system has said
bool AlbumArtOnline(void);

/// Loads the pictures that the sources have found
JL_HIDDEN std::shared_ptr<jl::album_art::PictureLoader> AlbumArtPictureLoader(void);

/// The system's log: names of files, but no paths
JL_HIDDEN std::shared_ptr<jl::Log> AlbumArtLog(void);

NS_ASSUME_NONNULL_END
