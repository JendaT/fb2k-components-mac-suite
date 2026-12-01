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

#include "../Core/ShellLook.h"

@class JLShellSlotViewController;

NS_ASSUME_NONNULL_BEGIN

/// The root's first subview, filling it. Glass: an NSVisualEffectView
/// (UnderWindowBackground, behind the window, follows the window's active
/// state). Solid: a layer filled with the canvas colour. A look change
/// replaces this view, nothing else. Right-clicking it shows the shell menu.
@interface JLShellCanvasView : NSView
- (instancetype)initWithFrame:(NSRect)frameRect look:(jlshell::Look)look NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder*)coder NS_UNAVAILABLE;
@property (nonatomic, readonly) jlshell::Look look;
/// A mouse-down in the gaps drags the window (the Compact titlebar, P13c).
@property (nonatomic) BOOL dragsWindow;
@end

/// A rounded panel: the look's radius (12, or 18 with Large corners) with
/// continuous corners, clipping, the panel fill of its look and a
/// one-device-pixel hairline inside its edge.
@interface JLShellPanelView : NSView
@property (nonatomic) jlshell::EffectiveLook look;
@end

/// Sets `look` on every JLShellPanelView in `view`'s tree, `view` included.
/// Stops at JLShellSlotView, so it never descends into hosted components.
void JLShellRestylePanels(NSView* view, const jlshell::EffectiveLook& look);

/// A panel holding one child controller that fills it.
@interface JLShellPanelViewController : NSViewController
- (instancetype)initWithLook:(const jlshell::EffectiveLook&)look;
/// A panel hosting the element named `elementName` with jl_slot=`slot`.
- (instancetype)initWithElementName:(NSString*)elementName
                               slot:(NSString*)slot
                               look:(const jlshell::EffectiveLook&)look;
/// Applied to the view when it is loaded, and kept for when it loads (a
/// side that is off at launch loads only when first shown).
@property (nonatomic) jlshell::EffectiveLook look;
/// Replaces the child: the old one leaves the window first, so it gets its
/// disappear callbacks while still a child.
- (void)showChild:(nullable NSViewController*)child;
/// The slot of a panel made with initWithElementName:, once loaded.
@property (nonatomic, readonly, nullable) JLShellSlotViewController* slotController;
@end

NS_ASSUME_NONNULL_END
