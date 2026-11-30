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
/// - Overflow (drawer tabs): leading and top == at 999; trailing and bottom
///   >= at 999, plus == at kOverflowPinPriority (249). The view is always at
///   least the slot's size, and its own size never moves a split or the
///   window: anything bigger extends past the slot's right and bottom edges,
///   where a clipping ancestor (the pages' page area) cuts it off. A view
///   whose subviews resist compression above 249 overflows rather than
///   truncating.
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
