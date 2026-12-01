//
//  MVWindowController.h
//  foo_jl_milkvanced_mac
//
//  The standalone "Visualizer" window: one MVVisualizerView, created when the window
//  opens and released when it closes. Toggled by the View menu item, the
//  fb2k.toggleVisualizerWindow notification (ShellVanced ⇧⌥⌘V) and panels'
//  "Open in Window". Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const MVToggleVisualizerWindowNotification;   // @"fb2k.toggleVisualizerWindow"

@interface MVWindowController : NSObject

+ (instancetype)shared;

// initquit::on_init: starts observing fb2k.toggleVisualizerWindow.
- (void)install;

@property (nonatomic, readonly) BOOL isOpen;   // open, including miniaturised
- (void)toggleWindow;
- (void)showWindow;    // opens, or brings the open window to the front
- (void)closeWindow;

// initquit::on_quit, before MVVisualizerShutdownAll: drops the window's view without
// handing rendering to a panel. Later calls are no-ops.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
