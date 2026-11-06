//
//  PlaylistImport.h
//  foo_simplaylist_mac
//
//  Async import of files, folders and URLs into a playlist.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../fb2k_sdk.h"
#include "../Core/PlaylistRef.h"

namespace simplaylist {

// Both go by ref: an import can take a long time, and by the end the playlist's number may name
// another one. If the playlist has been removed by then, the tracks are dropped.

// keepOrder: the URLs arrive in an order the source chose (a TIDAL browser
// drag: albums in list order, a playlist in playlist order) and are inserted
// as given instead of sorted.
void importURLsAsync(const PlaylistRef &playlist, t_size insertAt, NSArray<NSURL*>* urls, bool keepOrder);

// Import files using foobar2000 native paths (supports file://, mac-volume://, etc.)
void importFb2kPathsAsync(const PlaylistRef &playlist, t_size insertAt, NSArray<NSString*>* fb2kPaths);

}  // namespace simplaylist
