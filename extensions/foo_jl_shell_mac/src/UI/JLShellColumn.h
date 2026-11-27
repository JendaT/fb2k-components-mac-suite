//
//  JLShellColumn.h
//  foo_jl_shell
//
//  The content column (window mode, P11-10): the pages panel over the
//  visualisation pane, in a horizontal NSSplitViewController whose divider
//  is an 8 pt gap that drags (JLShellGapSplitView). Sizes in
//  Core/ShellGeometry.h: pages at least 160 tall (holding 250), the pane at
//  least 120 (holding 251, so window height changes go to the pages).
//
//  A toggle in the pages header (top right) folds the pane open or shut,
//  animated unless Reduce Motion is on. Folded means collapsed, not
//  destroyed: the visualisers stay in the window, hidden, so they pause and
//  keep their streams, and the first open is instant. The pane opens at half
//  the column unless its height was dragged; open state and height are
//  remembered (pane_open, pane_height). The pane and its toggle are there
//  only while some visualisation is enabled and installed.
//
//  Opening never changes the window's size (D358): the height is fitted to
//  the column first, and in a column too short for both minimums (under
//  288) the pane opens at half of it, with both minimums lowered until the
//  pane folds or the window grows enough for them.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/ShellSettings.h"

@class JLShellPagesViewController;

NS_ASSUME_NONNULL_BEGIN

@interface JLShellColumnViewController : NSViewController
/// `paneElements`: the plan's pane (enabled, resolving, candidate order);
/// empty means no pane and no toggle.
- (instancetype)initWithLook:(jlshell::Look)look paneElements:(NSArray<NSString*>*)paneElements;
/// The content panel and the pane's panels; kept for panels added later.
@property (nonatomic) jlshell::Look look;
/// Shows `pages` in the content panel, replacing the previous pages; the
/// toggle moves to the new pages' header.
- (void)showPages:(JLShellPagesViewController*)pages;
/// Another list rebuilds the pane's panels; empty removes the pane and its
/// toggle; from none to some the pane is created folded, then sized as
/// preparePane says (at once if the shell's window point has passed), and
/// it comes back open if it was left open (pane_open is kept meanwhile).
- (void)setPaneElements:(NSArray<NSString*>*)paneElements;
/// Call once the shell has been in its window for a run loop turn: sizes the
/// pane to its remembered height (or half the column), fitted to the column,
/// and leaves it open if it was left open, folded otherwise. Waits for the
/// column's first layout with a height if there is none yet.
- (void)preparePane;
@property (nonatomic, readonly) BOOL hasPane;
@property (nonatomic, readonly, getter=isPaneOpen) BOOL paneOpen;
/// Folds the pane open or shut (the toggle and the shell menu).
- (IBAction)togglePane:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
