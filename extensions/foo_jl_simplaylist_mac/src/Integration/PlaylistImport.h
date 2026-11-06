//
//  PlaylistImport.h
//  foo_simplaylist_mac
//
//  Async import of files, folders and URLs into a playlist.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../fb2k_sdk.h"

namespace simplaylist {

// keepOrder: the URLs arrive in an order the source chose (a TIDAL browser
// drag: albums in list order, a playlist in playlist order) and are inserted
// as given instead of sorted.
void importURLsAsync(t_size playlistIndex, t_size insertAt, NSArray<NSURL*>* urls, bool keepOrder);

// Import files using foobar2000 native paths (supports file://, mac-volume://, etc.)
void importFb2kPathsAsync(t_size playlistIndex, t_size insertAt, NSArray<NSString*>* fb2kPaths);

}  // namespace simplaylist
