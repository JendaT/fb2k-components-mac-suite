//
//  JLShellSlot.h
//  foo_jl_shell
//
//  A slot is one region of the shell. It sizes the hosted component, never
//  the other way round (knowledge_base/15_SHELL_READINESS.md, section 1).
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// How a hosted view is pinned into its slot.
/// - Fit: all four edges == at 999; the slot decides the view's size.
/// - Overflow (drawer tabs): leading and top == at 999; trailing == at
///   kOverflowPinWidthPriority (259) and bottom == at
///   kOverflowPinHeightPriority (250.5), just below the side column's
///   holding priorities (core/shell/ShellGeometry.h), so the view's own size never
///   moves a split or the window. The view is the slot's size unless its
///   subviews ask otherwise above those priorities: content that resists
///   compression overflows rather than truncating, extending past the slot's
///   right and bottom edges, where a clipping ancestor (the pages' page area)
///   cuts it off; content that hugs (a label tied to the top and bottom,
///   750 down) keeps its own size at the slot's top left. Default hugging
///   (250, a label's 251 across) still fills.
typedef NS_ENUM(NSInteger, JLShellSlotPinning) {
    JLShellSlotPinningFit,
    JLShellSlotPinningOverflow,
};

/// Flexible container: no intrinsic size, hugging and compression 1.
@interface JLShellSlotView : NSView
/// Replaces the content with `view`, pinned to the safe area's edges at 999.
- (void)hostView:(NSView*)view;
/// Replaces the content with `view`, pinned to the safe area per `pinning`.
- (void)hostView:(NSView*)view pinning:(JLShellSlotPinning)pinning;
/// Replaces the content with a centred, wrapping message.
- (void)showPlaceholder:(NSString*)text;
@end

/// Hosts one component, found by its layout name, in a JLShellSlotView.
/// The component is instantiated when the view loads, with
/// jl_host=shell and jl_slot=<slot> as its layout parameters.
@interface JLShellSlotViewController : NSViewController
- (instancetype)initWithElementName:(NSString*)elementName slot:(NSString*)slot;
@property (nonatomic, readonly, copy) NSString* elementName;
@property (nonatomic, readonly, copy) NSString* slot;
@property (nonatomic, readonly, strong, nullable) NSViewController* hostedController;
/// How the component's view is pinned; set before the view loads. Default Fit.
@property (nonatomic) JLShellSlotPinning pinning;
/// Removes the hosted component: its view leaves the window first, so it
/// gets its disappear callbacks while still a child, then the controller.
/// Call before removing the slot itself.
- (void)tearDown;
@end

NS_ASSUME_NONNULL_END
