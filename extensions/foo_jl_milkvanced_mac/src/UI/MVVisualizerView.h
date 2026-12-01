//
//  MVVisualizerView.h
//  foo_jl_milkvanced_mac
//
//  View rendering MilkDrop presets with libprojectM (through a CAOpenGLLayer), fed
//  by the foobar2000 visualisation stream. Main thread API.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface MVVisualizerView : NSView

- (instancetype)initWithFrame:(NSRect)frameRect;

// Only the active renderer draws (default NO). YES also makes the view first responder.
@property (nonatomic, readonly) BOOL isActiveRenderer;
- (void)setActiveRenderer:(BOOL)active;

// Rescans the preset folder.
- (void)reloadPresets;

// Centered overlay message with an optional button; nil message hides it.
- (void)showOverlayMessage:(nullable NSString *)message
               buttonTitle:(nullable NSString *)title
                    action:(nullable void (^)(void))action;

// Called after the view's own visibility inputs may have changed (moved to a window,
// hidden/unhidden directly or through an ancestor, window occlusion/miniaturise).
@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(void);

// "Open in Window" button (bottom right), shown on hover only when set.
@property (nonatomic, copy, nullable) void (^onOpenInWindow)(void);

@end

// initquit::on_quit: sets g_mvShutDown, stops every live view's display link,
// destroys projectM under the context lock and releases the visualisation streams.
void MVVisualizerShutdownAll(void);

NS_ASSUME_NONNULL_END
