//
//  SVNowPlayingViewController.h
//  foo_jl_shellvanced_mac
//
//  Now Playing page (Spotify's "Now Playing view"): the current track's cover,
//  large and centred, on a gradient tinted from the art, with the album name at
//  the top left. Follows playback (cross-fade on track change); with nothing
//  playing it keeps the last track, with no track at all a placeholder note.
//  Objective-C header (Cocoa only); the implementation is Objective-C++.
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface SVNowPlayingViewController : NSViewController

/// The shell shows / hides the page. Art is only loaded while shown; a track
/// change while hidden is picked up (without animation) on the next show.
- (void)setShown:(BOOL)shown;

/// Called when the user clicks the full screen button (top right). The shell decides what happens;
/// the page never touches the window.
@property (nonatomic, copy, nullable) void (^onToggleFullScreen)(void);

/// Switches the button's icon / label between "Full Screen" and "Exit Full Screen".
- (void)setFullScreenActive:(BOOL)active;

@end

NS_ASSUME_NONNULL_END
