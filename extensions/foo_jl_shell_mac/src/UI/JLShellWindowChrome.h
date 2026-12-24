//
//  JLShellWindowChrome.h
//  foo_jl_shell
//
//  The host window's titlebar while a shell is in it (P13c, D402-D404): one
//  record per window, attached to the NSWindow, holding the requests of the
//  shells in it (core/shell/ChromeLedger.h) and the window's originals.
//
//  - Standard: the originals. FullBleed: full-size content, a transparent
//    titlebar, the title hidden. Compact: FullBleed, and foobar2000's
//    toolbar hidden while it is on.
//  - Only what the shell changed is undone, in reverse order. The toolbar
//    is hidden with its autosave switched off first, so foobar2000's stored
//    "shown" state never records it hidden, and the window keeps its frame.
//    It is shown again (frame kept, autosave back) when Compact is left, the
//    last shell leaves the window, the window closes, or foobar2000 quits.
//    A toolbar object the shell didn't hide is never touched.
//  - Close: foobar2000 keeps its main window and shows it again (Dock,
//    Window menu) with the shell still in it, so a close keeps the style,
//    the requests and the record; only the toolbar is shown. Visible again
//    (key, main, occlusion, or a layout-rect or geometry change), the
//    window gets the effective titlebar again: Compact hides the toolbar
//    again, a yield stands.
//  - Yield: if a toolbar becomes visible while Compact is in effect
//    (foobar2000's View menu, whether the shell hid it or the user had hidden
//    it before Compact), the shell stops hiding it and Compact acts as
//    Full-bleed until Compact is applied anew (a Preferences change, Compact
//    chosen again in Preferences, or a new shell); the stored setting stays
//    Compact.
//
//  Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "shell/ShellSettings.h"

#include <cstdint>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread, object the NSWindow, when what its record
/// applies changes (the effective titlebar, a yield) or, once a shell has
/// asked, the window buttons move in the titlebar (measured from the
/// window's top, so a resize alone posts nothing) or the full-screen state
/// changes.
extern NSString* const JLShellWindowChromeDidChangeNotification;
/// Posted on the main thread when foobar2000 quits (JLShellBeginQuit).
extern NSString* const JLShellWillQuitNotification;

/// True once foobar2000 has begun quitting: no more service lookups.
BOOL JLShellIsQuitting(void);
/// foobar2000's on_quit: sets the quit flag, shows every toolbar a record
/// hid (visible, then its autosave back), and posts JLShellWillQuitNotification.
void JLShellBeginQuit(void);

/// A new owner id for a shell's requests, unique in the process.
uint64_t JLShellNextChromeOwner(void);

/// A mouse-down on the shell's empty space under Compact (the gaps, the
/// top-row headers, the top band's strip): a double-click does what System
/// Settings says for a titlebar double-click (AppleActionOnDoubleClick:
/// Minimize miniaturizes, None does nothing, anything else zooms); a single
/// click drags the window.
void JLShellPerformWindowDrag(NSView* view, NSEvent* event);

@interface JLShellWindowChrome : NSObject
/// The record of `window`, or nil when no shell has asked.
+ (nullable instancetype)chromeOfWindow:(NSWindow*)window;
/// Records `owner`'s request on `window` (creating its record) and applies
/// what the window should show now. Returns the record.
+ (instancetype)requestOnWindow:(NSWindow*)window owner:(uint64_t)owner titlebar:(jl::shell::Titlebar)titlebar;
- (instancetype)init NS_UNAVAILABLE;
/// Drops `owner`'s request and applies what is left; the last owner
/// restores the originals and detaches the record from the window.
- (void)releaseOwner:(uint64_t)owner;

/// What the window shows: the latest request, a yielded Compact as
/// FullBleed; Standard with no owner.
@property (nonatomic, readonly) jl::shell::Titlebar effectiveTitlebar;
/// effectiveTitlebar is Compact.
@property (nonatomic, readonly, getter=isCompact) BOOL compact;
@property (nonatomic, readonly, getter=isYielded) BOOL yielded;
/// The window is in full screen.
@property (nonatomic, readonly, getter=isFullScreen) BOOL fullScreen;
/// The window buttons' frames in window coordinates (close, miniaturize,
/// zoom), measured when read; NSZeroRect for a missing button.
@property (nonatomic, readonly) NSRect closeButtonFrame;
@property (nonatomic, readonly) NSRect miniaturizeButtonFrame;
@property (nonatomic, readonly) NSRect zoomButtonFrame;
/// No zoom button, or it is hidden.
@property (nonatomic, readonly) BOOL buttonsHidden;
/// For the measurement log: the titlebar height (frame height less the
/// content layout rect's top), the toolbar (identifier, visible, display
/// mode, autosave) and the main-menu items that show the toolbar or
/// customise it.
- (NSString*)measurementText;
@end

NS_ASSUME_NONNULL_END
