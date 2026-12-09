//
//  JLShellMenu.h
//  foo_jl_shell
//
//  The shell menu (right-click on the shell's own surfaces: margins, gaps,
//  bands, and anything hosted that doesn't handle the click). The shell's
//  controller builds it; views find the controller up the responder chain,
//  so every surface shows the same menu for the shell it belongs to.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol JLShellMenuProvider <NSObject>
/// The menu for this shell, or nil when it has none (tabs mode).
- (nullable NSMenu*)shellMenu;
@optional
/// The visualisation pane's own menu (its toggle's right-click), or nil.
- (nullable NSMenu*)paneMenu;
@end

/// Asks the first JLShellMenuProvider up the responder chain from
/// `responder` (included) for its menu. Nil outside a shell.
NSMenu* _Nullable JLShellMenuFor(NSResponder* responder);

/// The same walk, asking for paneMenu. Nil outside a shell, or when the
/// provider has no pane menu.
NSMenu* _Nullable JLShellPaneMenuFor(NSResponder* responder);

NS_ASSUME_NONNULL_END
