//
//  PlaybackControlsController.h
//  foo_jl_playback_controls_ext
//
//  Main controller for playback controls UI element
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Joins the view to core's PanelModel, which holds the state and decides.
@interface PlaybackControlsController : NSViewController

// The dictionary that foobar2000's layout or JL Shell hands over at instantiate
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params;

// "Customize Controls...". JL Shell's menu calls it by this name: the panel has no menu in the shell's bar.
- (void)playbackControlsCustomize:(nullable id)sender;

@end

NS_ASSUME_NONNULL_END
