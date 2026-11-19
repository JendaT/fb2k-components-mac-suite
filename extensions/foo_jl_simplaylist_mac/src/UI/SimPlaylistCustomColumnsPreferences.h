//
//  SimPlaylistCustomColumnsPreferences.h
//  foo_simplaylist_mac
//
//  Custom Columns preferences page (child of SimPlaylist preferences)
//

#pragma once

#import <Cocoa/Cocoa.h>

@class SimPlaylistCustomColumnsControls;

@interface SimPlaylistCustomColumnsController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>

#if SIMPLAYLIST_PROBE
// The page's controls as laid out (UI/SimPlaylistPrefsPage.h), for the probe's prefs trial: nil until the view loads.
- (SimPlaylistCustomColumnsControls *)probeControls;
#endif

@end
