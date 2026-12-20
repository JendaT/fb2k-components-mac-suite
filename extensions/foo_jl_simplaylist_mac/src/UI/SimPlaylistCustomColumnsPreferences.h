//
//  SimPlaylistCustomColumnsPreferences.h
//  foo_simplaylist_mac
//
//  The Columns and Custom Columns preferences pages (children of SimPlaylist preferences): UI/SimPlaylistColumnsPage over
//  the stored documents, and their registration
//

#pragma once

#import <Cocoa/Cocoa.h>

@class SimPlaylistColumnsPage;

// A page as Preferences makes it: Columns (K3) with showsLists, otherwise Custom Columns.
SimPlaylistColumnsPage *SimPlaylistMakeColumnsPage(BOOL showsLists);
