//
//  JLShellGapSplitView.h
//  foo_jl_shell
//
//  The split view of the shell's panels: every divider is an empty kGap
//  (8 pt) gap, so the panels on either side read as separate cards. The
//  divider still drags and shows the resize cursor. Right-clicking a gap
//  shows the shell menu.
//
//  Host it with JLShellGapSplitViewController, never by setting it on a
//  plain NSSplitViewController (see below).
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellGapSplitView : NSSplitView
@end

/// An NSSplitViewController whose splitView is a JLShellGapSplitView, set
/// before the view loads (NSSplitViewController.h).
///
/// Found on macOS 27 (scratch experiments, P11-8): with a split view set on
/// the controller, as opposed to the one it creates itself,
/// - AppKit asks splitView:shouldHideDividerAtIndex: about dividers that
///   don't exist (0 with no items; 0 and -1 with one item), and the
///   controller's own answer throws NSRangeException, which AppKit turns
///   into a crash. A shell with only the content panel would crash.
/// - The controller never hides an edge divider beside a collapsed item, so
///   a hidden sidebar would leave an 8 pt gap at the window's edge.
/// This subclass answers for dividers that don't exist (hidden) and hides a
/// divider exactly when an item beside it is collapsed, the rule
/// NSSplitViewController.h documents for its own split view.
@interface JLShellGapSplitViewController : NSSplitViewController
- (instancetype)initWithVertical:(BOOL)vertical;
@end

NS_ASSUME_NONNULL_END
