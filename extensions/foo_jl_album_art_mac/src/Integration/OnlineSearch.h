//
//  OnlineSearch.h
//  foo_jl_album_art_mac
//

#pragma once

#import <Foundation/Foundation.h>
#include "album_art/ArtworkSearch.h"

NS_ASSUME_NONNULL_BEGIN

/// A panel's search over the online sources, which all panels share
JL_HIDDEN std::shared_ptr<jl::album_art::OnlineSearch> AlbumArtNewOnlineSearch(jl::album_art::SearchEvents events);

/// Whether there is a network, as far as the system has said
bool AlbumArtOnline(void);

/// What the sources download with, for their pictures
JL_HIDDEN std::shared_ptr<jl::HttpClient> AlbumArtOnlineHttp(void);

/// hostExecutor() for what wants to share it
JL_HIDDEN std::shared_ptr<jl::Executor> AlbumArtSharedExecutor(void);

/// The system's log: names of files, but no paths
JL_HIDDEN std::shared_ptr<jl::Log> AlbumArtLog(void);

NS_ASSUME_NONNULL_END
