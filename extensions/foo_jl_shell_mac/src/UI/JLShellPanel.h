//
//  JLShellPanel.h
//  foo_jl_shell
//
//  The window-mode look (P11): a canvas behind everything and the regions as
//  rounded panels on it, kGap apart. Glass: a behind-window blur canvas and
//  translucent panels. Solid: an opaque canvas and opaque panels. Tabs mode
//  uses neither. The look variants (P12-6) set the panels' radius and, for
//  Clear glass, a lighter fill and hairline; the canvas is the same.
//
//  A panel has no inset: the hosted slot fills it and takes its rounded
//  corners, so opaque components (Album Art; Plorg with its transparent
//  option off) read as cards, and SimPlaylist reaches the edges.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "shell/ShellLook.h"

@class JLShellSlotViewController;

NS_ASSUME_NONNULL_BEGIN

/// The root's first subview, filling it. Glass: an NSVisualEffectView
/// (UnderWindowBackground, behind the window, follows the window's active
/// state). Solid: a layer filled with the canvas colour. A look change
/// replaces this view, nothing else. Right-clicking it shows the shell menu.
@interface JLShellCanvasView : NSView
- (instancetype)initWithFrame:(NSRect)frameRect look:(jl::shell::Look)look NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder*)coder NS_UNAVAILABLE;
@property (nonatomic, readonly) jl::shell::Look look;
/// Recheck Increase Contrast on the existing Glass canvas.
- (void)refreshTint;
/// A mouse-down in the gaps drags the window (the Compact titlebar, P13c).
@property (nonatomic) BOOL dragsWindow;
@end

/// A rounded panel: the look's radius (12, or 18 with Large corners) with
/// continuous corners, clipping, the panel fill of its look and a
/// one-device-pixel hairline inside its edge.
///
/// Compact's notches (P15): with a notch set, the fill and the hairline
/// follow the notched outline (core/shell/ShellGeometry.h, notchedOutline), drawn
/// by two shape layers, the fill behind the content and the hairline above
/// it; the panel's own corners stay continuous, a notch's are circular. The
/// clipping stays the rounded rectangle, so a corner button in a header
/// stays visible in its notch. Without a notch the layer draws as before.
@interface JLShellPanelView : NSView
@property (nonatomic) jl::shell::EffectiveLook look;
/// The notches cut out of the top-leading and top-trailing corners: width
/// in from the side, height down from the top; NSZeroSize (or either side
/// 0) for none.
@property (nonatomic, readonly) NSSize leadingNotch;
@property (nonatomic, readonly) NSSize trailingNotch;
- (void)setLeadingNotch:(NSSize)leading trailingNotch:(NSSize)trailing;
@end

/// Sets `look` on every JLShellPanelView in `view`'s tree, `view` included.
/// Stops at JLShellSlotView, so it never descends into hosted components.
JL_HIDDEN void JLShellRestylePanels(NSView* view, const jl::shell::EffectiveLook& look);

/// A panel holding one child controller that fills it.
@interface JLShellPanelViewController : NSViewController
- (instancetype)initWithLook:(const jl::shell::EffectiveLook&)look;
/// A panel hosting the element named `elementName` with jl_slot=`slot`.
- (instancetype)initWithElementName:(NSString*)elementName
                               slot:(NSString*)slot
                               look:(const jl::shell::EffectiveLook&)look;
/// Applied to the view when it is loaded, and kept for when it loads (a
/// side that is off at launch loads only when first shown).
@property (nonatomic) jl::shell::EffectiveLook look;
/// The view's notches (JLShellPanelView), kept the same way.
- (void)setLeadingNotch:(NSSize)leading trailingNotch:(NSSize)trailing;
/// Replaces the child: the old one leaves the window first, so it gets its
/// disappear callbacks while still a child.
- (void)showChild:(nullable NSViewController*)child;
/// The slot of a panel made with initWithElementName:, once loaded.
@property (nonatomic, readonly, nullable) JLShellSlotViewController* slotController;
@end

NS_ASSUME_NONNULL_END
