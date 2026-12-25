//
//  PlaylistImport.h
//  foo_simplaylist_mac
//
//  Async import of files, folders and URLs into a playlist.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../fb2k_sdk.h"
#include "simplaylist/PlaylistActionPlan.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

// Both go by ref: an import can take a long time, and by the end the playlist's number may name
// another one. If the playlist has been removed by then, the tracks are dropped.
//
// Where they go is decided when the read is done, by planImportInsert on the playlist's lock and
// count as they are then: nothing goes in if its lock refuses adds by then (the console says so);
// otherwise they go in before insertAt, or at the end if insertAt is nullopt or past the end by
// then, with an undo point, the selection cleared, the new tracks selected and the first of them
// focused. insertAt isn't moved for edits above it while the read runs.

// keepOrder: the URLs arrive in an order the source chose (a TIDAL browser
// drag: albums in list order, a playlist in playlist order) and are inserted
// as given instead of sorted.
void importURLsAsync(const PlaylistRef &playlist, InsertionPoint insertAt, NSArray<NSURL*>* urls, bool keepOrder);

// Import files using foobar2000 native paths (supports file://, mac-volume://, etc.)
void importFb2kPathsAsync(const PlaylistRef &playlist, InsertionPoint insertAt, NSArray<NSString*>* fb2kPaths);

}  // namespace simplaylist
