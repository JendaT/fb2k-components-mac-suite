//
//  JLShellTransport.h
//  foo_jl_shell
//
//  A band: a fixed-height strip (not a split) holding the regions on one
//  edge, the playback controls and/or the seekbar. Sizes in
//  core/shell/ShellGeometry.h: the bottom bar is 76 pt with 60 pt slots, the top
//  band 136 pt with 120 pt slots. Both slots get jl_slot=slotFor(edge).
//
//  The band's view is a plain container: subview 0 is the surface (Liquid
//  Glass, the panel fill of the look, or tabs mode's vibrancy before macOS
//  26; core/shell/ShellLook.h), subview 1 the content holding the slots. A look
//  change (including Large corners or Clear glass, P12-6) replaces the
//  surface only, so the hosted views never leave the window.
//
//  A column footer (P13b, Waveform on top) is a band too: Playback Controls
//  alone at the bottom of the sidebar, the middle column or the inspector
//  (UI/JLShellFold.h places it), 76 pt tall with its slot padded 8 pt on
//  every side (core/shell/ShellGeometry.h, columnFooterSlot), with jl_slot=bar so
//  Playback Controls stacks as in the bar. Same surfaces as the bar; it sits
//  on the canvas below the column's panels, so there is never glass on
//  glass, and it clips, so a row wider than the column never draws into a
//  gap.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "shell/ShellLook.h"
#include "shell/ShellPlan.h"

NS_ASSUME_NONNULL_BEGIN

/// The identifier of the shell root's top-row guide (P13c): a layout guide
/// whose top follows the top-offset rule (core/shell/ShellGeometry.h,
/// topOffset): at least kGap below the root's top and at least at its
/// safe-area top (both 999), kGap below the top when nothing pushes it
/// (500). Under Compact the safe-area rule is off, so the top row starts at
/// kGap. The root owns it and its constraints.
extern NSString* const JLShellTopRowGuideIdentifier;

/// `root`'s top-row guide, or nil.
NSLayoutGuide* _Nullable JLShellTopRowGuide(NSView* root);

/// The top row's placement: `view`'s top on the root's top-row guide (999),
/// so a split or top band built at any time follows the current titlebar.
/// Without a guide, the top-offset rule's three constraints themselves.
/// Returned inactive.
NSArray<NSLayoutConstraint*>* JLShellTopOffsetConstraints(NSView* view, NSView* root);

@interface JLShellBandViewController : NSViewController
/// `controls` and `seekbar` are layout names; nil leaves that region out.
/// Together, the controls get kControlsWidth and the seekbar the rest;
/// one region alone spans the band.
- (instancetype)initWithControls:(nullable NSString*)controls
                         seekbar:(nullable NSString*)seekbar
                            edge:(jl::shell::Edge)edge
                           style:(const jl::shell::BandStyle&)style;
/// A column footer holding `controls`; `column` names it in log lines
/// ("sidebar footer").
- (instancetype)initFooterWithControls:(NSString*)controls
                                column:(jl::shell::Column)column
                                 style:(const jl::shell::BandStyle&)style;
@property (nonatomic, readonly) jl::shell::Edge edge;  // Bottom for a footer
@property (nonatomic, readonly, getter=isFooter) BOOL footer;
/// The band holds exactly these regions (nil or empty for none).
- (BOOL)holdsControls:(nullable NSString*)controls seekbar:(nullable NSString*)seekbar;
/// The surface, its radius and Clear flag. Setting another style replaces
/// subview 0 only.
@property (nonatomic) jl::shell::BandStyle style;
/// The top band's strip under Compact (P13c): the band grows by it and its
/// slots stay below it (core/shell/ShellGeometry.h, bandHeight). Set it before
/// placeInView: to start with it; 0 for none. Ignored by other bands.
@property (nonatomic) CGFloat compactStrip;
/// Stop only. Keep the waveform controller loaded for the next track.
@property (nonatomic) BOOL idleWaveform;
/// A mouse-down on the band's empty space (its strip and padding) drags the
/// window (Compact).
@property (nonatomic) BOOL dragsWindow;
/// Compact's notches on the top band's surface (P15): the window buttons
/// and the corner button sit on the window background with the band curving
/// around them. Liquid Glass becomes two glass views in a glass container
/// (core/shell/ShellGeometry.h, notchedGlassParts), merged by the system; a fill
/// surface draws them itself (JLShellPanelView); vibrancy (tabs mode, never
/// Compact) ignores them. Kept across style changes. NSZeroSize for none.
- (void)setLeadingNotch:(NSSize)leading trailingNotch:(NSSize)trailing;
@property (nonatomic, readonly) NSSize leadingNotch;
@property (nonatomic, readonly) NSSize trailingNotch;
/// The view the strip holds at its trailing edge, kGap in, centred
/// `centerFromTop` below the band's top (the shell's corner button, level
/// with the window buttons); nil takes it out.
- (void)setStripAccessory:(nullable NSView*)view centerFromTop:(CGFloat)centerFromTop;
@property (nonatomic, readonly, nullable) NSView* stripAccessory;
/// Adds the band's view to `root`, kGap from its leading and trailing edges,
/// with the edge's height (and the strip), kGap above the bottom (Bottom)
/// or on the root's top-row guide (Top). A footer instead fills `root`'s width at its
/// bottom, 76 pt tall (all at 999). The band owns these constraints.
- (void)placeInView:(NSView*)root;
/// Takes the band's view out of its superview, so its slots get their
/// disappear callbacks while still children, and drops its placement.
/// Then remove the controller from its parent.
- (void)removeFromView;
@end

NS_ASSUME_NONNULL_END
