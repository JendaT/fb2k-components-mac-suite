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

#include "shell/ShellLook.h"

NS_ASSUME_NONNULL_BEGIN

/// True on macOS 26 and later, when this build knows NSGlassEffectView.
BOOL JLShellHasLiquidGlass(void);

/// Increase Contrast is on in System Settings.
BOOL JLShellIncreaseContrast(void);

/// The look to draw for the stored one and its variants on this system
/// right now (Reduce Transparency, Increase Contrast, Liquid Glass).
/// Hidden, as every function with a core type in its name: nothing of core
/// may be exported (core/common/Base.h).
JL_HIDDEN jl::shell::EffectiveLook JLShellCurrentLook(jl::shell::Look stored, jl::shell::Corners corners,
                                                      jl::shell::GlassStyle glass);

/// Draw a template symbol centered in a square without changing the source image.
void JLShellDrawSymbol(NSString* name, NSRect box, NSColor* tint);

/// A soft highlight behind a selected drawer button or the audio menu.
void JLShellDrawButtonWell(NSRect bounds, NSColor* tint, CGFloat radius, BOOL selected);

/// The opaque Refined canvas.
NSColor* JLShellCanvasColor(void);

/// Panel fill: controlBackgroundColor, Album Art Classic's own fill (so its
/// page is seamless in Solid). Hero draws its own background from the art,
/// or none without art. At alpha 0.62 for Glass, 0.40 for Clear glass.
JL_HIDDEN NSColor* JLShellPanelFillColor(const jl::shell::EffectiveLook& look);

/// The hairline inside a panel's edge: black 0.07 light, white 0.08 dark;
/// with Clear glass black 0.10 light, white 0.12 dark; 0.25 under Increase
/// Contrast (which never draws Clear).
NSColor* JLShellHairlineColor(BOOL clear);

NS_ASSUME_NONNULL_END
