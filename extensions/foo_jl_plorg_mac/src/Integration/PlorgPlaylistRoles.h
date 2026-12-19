//
//  PlorgPlaylistRoles.h
//  foo_plorg_mac
//
//  The two playlists SimPlaylist's Browsing owns, Browser and Now Playing
//  (the play router's owner keys, shared/JLPlayRouterCore.h). The tree
//  marks them with a badge. Only while Browsing is on (jl.browsing.enabled
//  = 1): with it off they are ordinary playlists.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PlorgPlaylistRole) {
    PlorgPlaylistRoleNone = 0,
    PlorgPlaylistRoleBrowser,
    PlorgPlaylistRoleNowPlaying,
};

// Posted on the main thread when the mode or an owner key changes.
FOUNDATION_EXTERN NSNotificationName const PlorgPlaylistRolesChangedNotification;

// Main thread. foobar2000 playlist name -> role (NSNumber of PlorgPlaylistRole),
// nil when no playlist has a role.
FOUNDATION_EXTERN NSDictionary<NSString *, NSNumber *> *_Nullable PlorgPlaylistRolesByName(void);

// From plorg's initquit: start watches the three keys, stop lets them go
// while the core is still there.
FOUNDATION_EXTERN void PlorgPlaylistRolesStart(void);
FOUNDATION_EXTERN void PlorgPlaylistRolesStop(void);

NS_ASSUME_NONNULL_END
