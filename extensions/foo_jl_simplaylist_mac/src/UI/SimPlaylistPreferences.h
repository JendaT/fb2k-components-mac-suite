//
//  SimPlaylistPreferences.h
//  foo_simplaylist_mac
//
//  Preferences page for SimPlaylist
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistPreferencesController : NSViewController

@end

// Opens the preferences window at SimPlaylist's page (ui_control::show_preferences): a role panel's [Turn On...] (W14,
// p7-design D226). Main thread.
void SimPlaylistShowPreferencesPage(void);

NS_ASSUME_NONNULL_END
