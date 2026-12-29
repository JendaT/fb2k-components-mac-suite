//
//  TabDropReader.h
//  foo_jl_playlist_tabs
//
//  Reads the dropped tracks and files from the pasteboard. AppKit only, no foobar2000 SDK.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playlist_tabs/TabsDrop.h"

NS_ASSUME_NONNULL_BEGIN

// Tracks from SimPlaylist, from the suite's other components and from foobar2000 (Album List, ReFacets), and files
NSArray<NSPasteboardType> *PlaylistTabsDropTypes(void);
jl::playlist_tabs::Drop PlaylistTabsReadDrop(NSPasteboard *pasteboard);

NS_ASSUME_NONNULL_END
