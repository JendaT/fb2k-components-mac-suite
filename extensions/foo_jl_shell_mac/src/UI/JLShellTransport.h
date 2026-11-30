//
//  JLShellTransport.h
//  foo_jl_shell
//
//  A band: a fixed-height strip (not a split) holding the regions on one
//  edge, the playback controls and/or the seekbar. Sizes in
//  Core/ShellGeometry.h: the bottom bar is 76 pt with 60 pt slots, the top
//  band 136 pt with 120 pt slots. Both slots get jl_slot=slotFor(edge).
//
//  The band's view is a plain container: subview 0 is the surface (Liquid
//  Glass, the panel fill of the look, or tabs mode's vibrancy before macOS
//  26; Core/ShellLook.h), subview 1 the content holding the slots. A look
//  change (including Large corners or Clear glass, P12-6) replaces the
//  surface only, so the hosted views never leave the window.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/ShellLook.h"
#include "../Core/ShellPlan.h"

NS_ASSUME_NONNULL_BEGIN

/// The top-offset rule (Core/ShellGeometry.h, topOffset): `view`'s top at
/// least kGap below `root`'s top and at least at the root's safe-area top
/// (both 999), kGap below the top when nothing pushes it (500). Returned
/// inactive.
NSArray<NSLayoutConstraint*>* JLShellTopOffsetConstraints(NSView* view, NSView* root);

@interface JLShellBandViewController : NSViewController
/// `controls` and `seekbar` are layout names; nil leaves that region out.
/// Together, the controls get kControlsWidth and the seekbar the rest;
/// one region alone spans the band.
- (instancetype)initWithControls:(nullable NSString*)controls
                         seekbar:(nullable NSString*)seekbar
                            edge:(jlshell::Edge)edge
                           style:(const jlshell::BandStyle&)style;
@property (nonatomic, readonly) jlshell::Edge edge;
/// The surface, its radius and Clear flag. Setting another style replaces
/// subview 0 only.
@property (nonatomic) jlshell::BandStyle style;
/// Adds the band's view to `root`, kGap from its leading and trailing edges,
/// with the edge's height, kGap above the bottom (Bottom) or placed by the
/// top-offset rule (Top). The band owns these constraints.
- (void)placeInView:(NSView*)root;
/// Takes the band's view out of its superview, so its slots get their
/// disappear callbacks while still children, and drops its placement.
/// Then remove the controller from its parent.
- (void)removeFromView;
@end

NS_ASSUME_NONNULL_END
