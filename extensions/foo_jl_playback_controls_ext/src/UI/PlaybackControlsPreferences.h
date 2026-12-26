//
//  PlaybackControlsPreferences.h
//  foo_jl_playback_controls_ext
//
//  The preferences page: the arrangements with a live preview to edit them in,
//  which panel uses which, and how all panels behave. Its texts and rules are in
//  core/playback_controls/ControlsPreferences.h.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "playback_controls/PanelModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackControlsPreferences : NSViewController

// The player is the preview's. shellInstalled: JL Shell's player bar and top band can be set also before they were shown.
- (instancetype)initWithShared:(const jl::playback_controls::PanelShared &)shared
                        player:(std::unique_ptr<jl::playback_controls::Player>)player
                shellInstalled:(BOOL)shellInstalled NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)name bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// At first a sheet on the page's window
- (void)setPrompts:(std::shared_ptr<jl::Prompts>)prompts;

@end

NS_ASSUME_NONNULL_END
