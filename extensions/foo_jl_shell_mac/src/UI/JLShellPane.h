//
//  JLShellPane.h
//  foo_jl_shell
//
//  The visualisation pane's contents (P11-10): one rounded panel per
//  visualisation, side by side, kPaneItemGap apart, placed by frame from
//  jl::shell::paneItemFrames (core/shell/ShellGeometry.h): Spectrum takes what
//  Vectorscope's square leaves. Each panel hosts its element with
//  jl_slot=pane. The view itself is transparent; right-clicking the gaps
//  shows the shell menu.
//
//  Folding the pane is the column's job (UI/JLShellColumn.h); the panels
//  stay in the window while folded, hidden, so the visualisers pause and
//  (versions recent enough for the shell) keep their streams.
//
//  Pane modes (P12-5): a panel whose element a mode switch takes out of the
//  pane is parked when it is in the kept list: hidden, still a child and in
//  the window, out of the frame layout, so it pauses and, if its version
//  keeps its stream while hidden, comes back at once when the mode returns. That lasts while the pane is
//  there: the column removes it, parked panels included, when a mode leaves
//  it no element (UI/JLShellColumn.h).
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "shell/ShellLook.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLShellPaneViewController : NSViewController
/// `elements` are layout names in pane order; `keep` names the elements
/// whose panels are parked rather than torn down when they leave the pane.
- (instancetype)initWithElements:(NSArray<NSString*>*)elements
                            keep:(NSArray<NSString*>*)keep
                            look:(const jl::shell::EffectiveLook&)look;
@property (nonatomic, readonly, copy) NSArray<NSString*>* elements;
@property (nonatomic, readonly, copy) NSArray<NSString*>* keep;
/// Another list reuses the panels of the elements that stay or come back
/// from parking, adds the new ones in the new order, parks the panels of
/// elements that leave but are in `keep`, and tears down the rest (parked
/// ones included).
- (void)setElements:(NSArray<NSString*>*)elements keep:(NSArray<NSString*>*)keep;
/// Applied to every panel, and kept for panels added later.
@property (nonatomic) jl::shell::EffectiveLook look;
/// The first visualiser's own view (its panel when it couldn't be hosted),
/// for the first-build check; nil before the view loads or with no element.
@property (nonatomic, readonly, nullable) NSView* firstVisualiserView;
/// Removes every hosted visualiser, parked ones included, each view leaving
/// the window first. Call before removing the pane itself.
- (void)tearDown;
@end

NS_ASSUME_NONNULL_END
