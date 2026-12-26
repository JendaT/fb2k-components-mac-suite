//
//  PlaybackControlsCustomizePanel.h
//  foo_jl_playback_controls_ext
//
//  The floating window with the palette and the inspector, there as long as a
//  panel is edited.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "PlaybackControlsPanelView.h"

NS_ASSUME_NONNULL_BEGIN

@interface PlaybackControlsCustomizePanel : NSPanel

// Edits the arrangement that the panel shows. Until that ends the window uses the view's onShown and onEditingEnded. If the
// panel is edited already its window comes to the front.
+ (void)customize:(PlaybackControlsPanelView *)view model:(jl::playback_controls::PanelModel &)model;

@end

// Below the panel, else above it or beside it, and in the middle if there is no room at all. All on the screen.
NSRect PlaybackControlsPlaceBeside(NSRect panel, NSSize window, NSRect screen);

NS_ASSUME_NONNULL_END
