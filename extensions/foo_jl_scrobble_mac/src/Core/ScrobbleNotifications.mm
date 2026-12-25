//
//  ScrobbleNotifications.mm
//  foo_scrobble_mac
//
//  Typed notification name definitions
//

#import "ScrobbleNotifications.h"

// Authentication
NSNotificationName const LastFmAuthStateDidChangeNotification = @"LastFmAuthStateDidChange";
NSNotificationName const LastFmAuthDidSignInNotification = @"LastFmAuthDidSignIn";
NSNotificationName const LastFmAuthDidSignOutNotification = @"LastFmAuthDidSignOut";

// Scrobbling
NSNotificationName const ScrobbleServiceDidScrobbleNotification = @"ScrobbleServiceDidScrobble";
NSNotificationName const ScrobbleServiceNowPlayingDidChangeNotification = @"ScrobbleServiceNowPlayingDidChange";

// Cache
NSNotificationName const ScrobbleCacheDidChangeNotification = @"ScrobbleCacheDidChange";

// Stats
NSNotificationName const ScrobbleStatsDidUpdateNotification = @"ScrobbleStatsDidUpdate";

// Settings
NSNotificationName const ScrobbleSettingsDidChangeNotification = @"ScrobbleSettingsDidChange";

// Streak (for optimistic UI updates)
NSNotificationName const ScrobbleDidSubmitNotification = @"ScrobbleDidSubmit";
NSNotificationName const ScrobbleDidChangeAccountNotification = @"ScrobbleDidChangeAccount";
