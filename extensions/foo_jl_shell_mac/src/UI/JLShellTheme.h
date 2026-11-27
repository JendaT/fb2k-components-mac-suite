//
//  JLShellTheme.h
//  foo_jl_shell
//
//  The shell's colour tokens, light and dark (docs/design/2026-10-30-jl-shell.md,
//  P11 section 4). Each is a dynamic NSColor: a layer's CGColor is static, so
//  resolve them in updateLayer inside
//  [self.effectiveAppearance performAsCurrentDrawingAppearance:].
//  The shell never forces an appearance; everything follows the system.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "../Core/ShellLook.h"

NS_ASSUME_NONNULL_BEGIN

/// True on macOS 26 and later, when this build knows NSGlassEffectView.
BOOL JLShellHasLiquidGlass(void);

/// The look to draw for `stored` on this system right now (Reduce
/// Transparency, Liquid Glass).
jlshell::EffectiveLook JLShellCurrentLook(jlshell::Look stored);

/// Solid canvas: #E5E5EA light, #0B0B0C dark.
NSColor* JLShellCanvasColor(void);

/// Panel fill: controlBackgroundColor (Album Art's own fill, so its page is
/// seamless in Solid); at alpha 0.62 for Glass.
NSColor* JLShellPanelFillColor(jlshell::Look look);

/// The hairline inside a panel's edge: black 0.07 light, white 0.08 dark;
/// 0.25 under Increase Contrast.
NSColor* JLShellHairlineColor(void);

NS_ASSUME_NONNULL_END
