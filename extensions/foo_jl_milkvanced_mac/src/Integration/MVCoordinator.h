//
//  MVCoordinator.h
//  foo_jl_milkvanced_mac
//
//  Single-renderer rule: only one MVVisualizerView renders at a time. The most
//  recently shown visible view is active; every other registered view shows
//  "Visualizer is showing elsewhere" with a "Show Here" button that claims it.
//  Main thread only. After g_mvShutDown every method is a no-op.
//  Views are held weakly; a view that disappears without viewWentAway is dropped.
//  While the standalone window is open (windowView set) its view always renders, even
//  when the window is miniaturised or occluded (then nobody draws); every other view
//  shows "Visualizer is open in its own window" with "Bring Back", which closes it.
//

#pragma once

#import <Cocoa/Cocoa.h>

@class MVVisualizerView;

NS_ASSUME_NONNULL_BEGIN

@interface MVCoordinator : NSObject

+ (instancetype)shared;

// The view was shown (appeared, unhidden): registers it and makes it the most recently shown.
- (void)viewBecameVisible:(MVVisualizerView *)v;
// The view left the screen (disappeared, hidden): unregisters and deactivates it.
- (void)viewWentAway:(MVVisualizerView *)v;
// "Show Here": makes v the most recently shown view.
- (void)claim:(MVVisualizerView *)v;
// Window occlusion / miniaturise changed: re-evaluates without changing the shown order.
- (void)viewVisibilityChanged:(MVVisualizerView *)v;

// The standalone window's view: set when the window opens, nil when it closes
// (the most recently shown visible view then resumes).
@property (nonatomic, weak, nullable) MVVisualizerView *windowView;

@end

NS_ASSUME_NONNULL_END
