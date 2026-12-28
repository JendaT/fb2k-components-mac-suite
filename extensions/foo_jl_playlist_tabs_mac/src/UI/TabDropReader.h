//
//  TabDropReader.h
//  foo_jl_playlist_tabs
//
//  Reads what a drag brings. AppKit only, no foobar2000 SDK.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playlist_tabs/TabsDrop.h"

NS_ASSUME_NONNULL_BEGIN

// Rows of SimPlaylist, the suite's track lists, foobar2000's own (Album List, ReFacets) and files
NSArray<NSPasteboardType> *PlaylistTabsDropTypes(void);
jl::playlist_tabs::Drop PlaylistTabsReadDrop(NSPasteboard *pasteboard);

NS_ASSUME_NONNULL_END
