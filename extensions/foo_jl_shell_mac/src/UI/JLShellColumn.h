//
//  JLShellColumn.h
//  foo_jl_shell
//
//  The content column (window mode, P11-10): the pages panel over the
//  visualisation pane. The fold itself (the split, the toggle, sizes,
//  remembered state, never growing the window) is JLShellFoldViewController's
//  (UI/JLShellFold.h), under pane_open and pane_height.
//
//  The toggle sits in the pages header (top right). The pane and its toggle
//  are there only while some visualisation is enabled and installed. Folded,
//  the visualisers stay in the window, hidden, so they pause and keep their
//  streams.
//

#pragma once

#import "JLShellFold.h"

#include "../Core/ShellSettings.h"

@class JLShellPagesViewController;

NS_ASSUME_NONNULL_BEGIN

@interface JLShellColumnViewController : JLShellFoldViewController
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
