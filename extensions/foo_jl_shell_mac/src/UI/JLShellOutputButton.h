//
//  JLShellOutputButton.h
//  foo_jl_shell
//
//  The shell's corner button under the Compact titlebar (P13c, D402): with
//  foobar2000's toolbar hidden, its two selectors move here. A borderless
//  image button (SF Symbol hifispeaker, "Audio" where it is missing) whose
//  menu, opened on mouse-down, lists:
//  - Output Device: one radio item per device output_manager_v2 lists, the
//    configured one checked; choosing one sets it;
//  - DSP Preset: dsp_config_manager_v2's presets, the selected one checked;
//    choosing one selects it.
//  A missing manager shows "Not available" in its section. The menu is
//  rebuilt each time it opens, on the main thread; while it is open, a
//  device or DSP change (the output callback, held from init until
//  tearDown, and the DSP callback's notification) updates it. Every
//  service lookup is guarded by the quit flag.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLShellOutputButton : NSButton
/// kCompactButtonWidth x kCompactButtonHeight (28 x 24), sized by constraints.
- (instancetype)init;
/// 24 in a header, 20 in a top band's strip; the width stays 28.
@property (nonatomic) CGFloat buttonHeight;
/// The open menu (for tests and offscreen renders): built as on open.
- (NSMenu*)builtMenu;
/// Drops the output callback and the observers (leaving Compact, quit).
/// Called by dealloc too.
- (void)tearDown;
@end

NS_ASSUME_NONNULL_END
