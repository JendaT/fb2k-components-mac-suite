//
//  SimPlaylistNotifications.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistNotifications.h"

// The string values are unchanged from when they were scattered literals, so a
// build mixing old and new object files still routes correctly.
NSString *const SimPlaylistSettingsChangedNotification = @"SimPlaylistSettingsChanged";
NSString *const SimPlaylistRedrawNeededNotification = @"SimPlaylistRedrawNeeded";
NSString *const SimPlaylistColumnsChangedNotification = @"SimPlaylistCustomColumnsChanged";
NSString *const SimPlaylistColumnsChangedSetKey = @"set";
NSString *const SimPlaylistColumnsChangedList = @"list";
NSString *const SimPlaylistColumnsChangedRows = @"rows";
NSString *const SimPlaylistArtChangedNotification = @"SimPlaylistArtChanged";
NSString *const SimPlaylistArtChangedKey = @"key";
NSString *const SimPlaylistBrowsingChangedNotification = @"SimPlaylistBrowsingChanged";
NSString *const SimPlaylistBrowserKindChangedNotification = @"SimPlaylistBrowserKindChanged";
NSString *const SimPlaylistViewRevealedNotification = @"SimPlaylistViewRevealed";
NSString *const SimPlaylistShellSwitchedNotification = @"SimPlaylistShellSwitched";
NSString *const SimPlaylistShellSwitchRestartFailedKey = @"restartFailed";

BOOL SimPlaylistColumnsChangedIn(NSNotification *notification, NSString *set) {
    id named = notification.userInfo[SimPlaylistColumnsChangedSetKey];
    if ([named isEqual:SimPlaylistColumnsChangedList] || [named isEqual:SimPlaylistColumnsChangedRows]) {
        return [named isEqual:set];
    }
    return YES;
}
