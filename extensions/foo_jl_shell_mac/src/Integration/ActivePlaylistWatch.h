//
//  ActivePlaylistWatch.h
//  foo_jl_shell
//
//  S5: the active playlist's changes, for the shells that show a Browser page
//  (core/shell/ShellPages.h). One playlist callback (flag_on_playlist_activate)
//  exists only while a shell in a window has a Browser page; the last one
//  to stop following, or quitting, releases it. Main thread only.
//
//  A change made while a mouse button is down (plorg activates a playlist
//  while a drag hovers its row) waits for every button to come up, checked
//  every 50 ms meanwhile; it is passed on then only if it still holds (the
//  playlist active then isn't the one active before the change), as the
//  playlist active at mouse-up. Followers read Browsing and the Browser
//  playlist as they are when a change is passed on.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol JLShellActivePlaylistFollower <NSObject>
/// The active playlist changed. `browsingOn`: jl.browsing.enabled is 1;
/// `toBrowser`: the playlist now active is the Browser playlist
/// (jl.browsing.owner.browser), read only while Browsing is on.
- (void)activePlaylistChangedToBrowser:(BOOL)toBrowser browsingOn:(BOOL)browsingOn;
@end

/// Adds `follower` (`follow` YES) or removes it (NO); the callback is created
/// with the first follower and released with the last. Followers aren't
/// retained: remove one before it goes (dealloc). Does nothing to add once
/// foobar2000 is quitting.
void JLShellFollowActivePlaylist(id<JLShellActivePlaylistFollower> follower, BOOL follow);

/// At quit: every follower dropped and the callback released.
void JLShellStopFollowingActivePlaylist(void);

NS_ASSUME_NONNULL_END
