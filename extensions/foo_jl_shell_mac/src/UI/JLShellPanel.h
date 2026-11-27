//
//  JLShellPanel.h
//  foo_jl_shell
//
//  The window-mode look (P11): a canvas behind everything and the regions as
//  rounded panels on it, kGap apart. Glass: a behind-window blur canvas and
//  translucent panels. Solid: an opaque canvas and opaque panels. Tabs mode
//  uses neither.
//
//  A panel has no inset: the hosted slot fills it and takes its rounded
//  corners, so opaque components (Album Art; Plorg with its transparent
//  option off) read as cards, and SimPlaylist reaches the edges.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/ShellSettings.h"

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
@end

/// A rounded panel: radius 12 with continuous corners, clipping, the panel
/// fill of its look and a one-device-pixel hairline inside its edge.
@interface JLShellPanelView : NSView
@property (nonatomic) jlshell::Look look;
@end

/// Sets `look` on every JLShellPanelView in `view`'s tree, `view` included.
/// Stops at JLShellSlotView, so it never descends into hosted components.
void JLShellRestylePanels(NSView* view, jlshell::Look look);

/// A panel holding one child controller that fills it.
@interface JLShellPanelViewController : NSViewController
- (instancetype)initWithLook:(jlshell::Look)look;
/// A panel hosting the element named `elementName` with jl_slot=`slot`.
- (instancetype)initWithElementName:(NSString*)elementName slot:(NSString*)slot look:(jlshell::Look)look;
/// Applied to the view when it is loaded, and kept for when it loads (a
/// side that is off at launch loads only when first shown).
@property (nonatomic) jlshell::Look look;
/// Replaces the child: the old one leaves the window first, so it gets its
/// disappear callbacks while still a child.
- (void)showChild:(nullable NSViewController*)child;
/// The slot of a panel made with initWithElementName:, once loaded.
@property (nonatomic, readonly, nullable) JLShellSlotViewController* slotController;
@end

NS_ASSUME_NONNULL_END
