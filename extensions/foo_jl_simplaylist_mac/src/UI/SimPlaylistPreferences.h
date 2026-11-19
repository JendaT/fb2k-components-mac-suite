//
//  SimPlaylistPreferences.h
//  foo_simplaylist_mac
//
//  Preferences page for SimPlaylist
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistPrefsControls;

@interface SimPlaylistPreferencesController : NSViewController

#if SIMPLAYLIST_PROBE
// The page's controls as laid out (UI/SimPlaylistPrefsPage.h), for the probe's prefs trial: nil until the view loads.
- (nullable SimPlaylistPrefsControls *)probeControls;
#endif

@end

// Opens the preferences window at SimPlaylist's page (ui_control::show_preferences): a role panel's [Turn On...] (W14,
// p7-design D226). Main thread.
void SimPlaylistShowPreferencesPage(void);

NS_ASSUME_NONNULL_END
