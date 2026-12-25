//
//  PlaybackControlsController.h
//  foo_jl_playback_controls_ext
//
//  Main controller for playback controls UI element
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Notification posted when playback state changes
extern NSNotificationName const PlaybackControlsStateDidChangeNotification;

// Joins the views to core's ControlsPanel, which holds the state and decides.
@interface PlaybackControlsController : NSViewController

// The dictionary that foobar2000's layout or JL Shell hands over at instantiate
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params;

@end

NS_ASSUME_NONNULL_END
