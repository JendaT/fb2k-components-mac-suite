//
//  OnlineSearch.h
//  foo_jl_album_art_mac
//

#pragma once

#import "../Core/RemoteArtworkSearchController.h"
#include "common/Http.h"

NS_ASSUME_NONNULL_BEGIN

/// A panel's search over the online sources, which all panels share
RemoteArtworkSearchController *AlbumArtNewOnlineSearch(void);

/// Whether there is a network, as far as the system has said
bool AlbumArtOnline(void);

/// What the sources download with, for their thumbnails
JL_HIDDEN std::shared_ptr<jl::HttpClient> AlbumArtOnlineHttp(void);

/// hostExecutor() for what wants to share it
JL_HIDDEN std::shared_ptr<jl::Executor> AlbumArtSharedExecutor(void);

NS_ASSUME_NONNULL_END
