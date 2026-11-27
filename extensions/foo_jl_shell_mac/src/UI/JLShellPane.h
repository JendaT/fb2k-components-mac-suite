//
//  JLShellPane.h
//  foo_jl_shell
//
//  The visualisation pane's contents (P11-10): one rounded panel per
//  visualisation, side by side, kPaneItemGap apart, placed by frame from
//  jlshell::paneItemFrames (Core/ShellGeometry.h): Spectrum takes what
//  Vectorscope's square leaves. Each panel hosts its element with
//  jl_slot=pane. The view itself is transparent; right-clicking the gaps
//  shows the shell menu.
//
//  Folding the pane is the column's job (UI/JLShellColumn.h); the panels
//  stay in the window while folded, hidden, so the visualisers pause and
//  keep their streams.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/ShellSettings.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLShellPaneViewController : NSViewController
/// `elements` are layout names in pane order (enabled, resolving).
- (instancetype)initWithElements:(NSArray<NSString*>*)elements look:(jlshell::Look)look;
/// Setting another list keeps the panels of the elements that stay, tears
/// down the others and adds the new ones, in the new order.
@property (nonatomic, copy) NSArray<NSString*>* elements;
/// Applied to every panel, and kept for panels added later.
@property (nonatomic) jlshell::Look look;
/// The first visualiser's own view (its panel when it couldn't be hosted),
/// for the first-build check; nil before the view loads or with no element.
@property (nonatomic, readonly, nullable) NSView* firstVisualiserView;
/// Removes every hosted visualiser, each view leaving the window first.
/// Call before removing the pane itself.
- (void)tearDown;
@end

NS_ASSUME_NONNULL_END
