//
//  SimPlaylistBehaviorPreferences.h
//  foo_simplaylist_mac
//
//  The Behavior page under SimPlaylist's in Preferences (S47): playback, clicks on links, the library selection, Finder,
//  troubleshooting, and Browsing and Search.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistPrefsControls;

@interface SimPlaylistBehaviorPreferencesController : NSViewController

#if SIMPLAYLIST_PROBE
// The page's controls as laid out (UI/SimPlaylistPrefsPage.h), for the probe's prefs trial: nil until the view loads.
- (nullable SimPlaylistPrefsControls *)probeControls;
#endif

@end

// Opens the preferences window at the Behavior page (ui_control::show_preferences), where Browsing's switch and the search
// settings are: a role panel's [Turn On...] and the search view's Preferences items. Main thread.
void SimPlaylistShowBehaviorPage(void);

NS_ASSUME_NONNULL_END
