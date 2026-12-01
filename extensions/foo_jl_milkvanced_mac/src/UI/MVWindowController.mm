//
//  MVWindowController.mm
//  foo_jl_milkvanced_mac
//

#import "MVWindowController.h"
#import "MVVisualizerView.h"
#import "../Integration/MVConfig.h"
#import "../Integration/MVCoordinator.h"

NSNotificationName const MVToggleVisualizerWindowNotification = @"fb2k.toggleVisualizerWindow";

static NSString *const kMVWindowTitle = @"Visualizer";
static NSString *const kMVWindowAutosaveName = @"MilkVancedWindow";

// Esc leaves full screen; ⌘W and ⇧⌥⌘V close (handled here so foobar2000's main menu can't take them).
@interface MVVisualizerWindow : NSWindow
@end

@implementation MVVisualizerWindow

static BOOL MVIsFullScreen(NSWindow *w) {
    return (w.styleMask & NSWindowStyleMaskFullScreen) != 0;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown) {
        NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                          NSEventModifierFlagControl | NSEventModifierFlagShift);
        if (mods == NSEventModifierFlagCommand &&
            [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"w"]) {
            [self performClose:nil];
            return YES;
        }
        // ⇧⌥⌘V toggles from here too (ShellVanced only sees it while its own window is key).
        if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagShift) &&
            [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"v"]) {
            [self performClose:nil];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53 && MVIsFullScreen(self)) {   // Esc
        [self toggleFullScreen:nil];
        return;
    }
    [super keyDown:event];
}

- (void)cancelOperation:(id)sender {
    if (MVIsFullScreen(self)) [self toggleFullScreen:nil];
}

@end

@interface MVWindowController () <NSWindowDelegate>
@end

@implementation MVWindowController {
    MVVisualizerWindow *_window;
    MVVisualizerView *_view;     // non-nil while the window is open
    id _toggleObserver;
    BOOL _shutDown;
}

+ (instancetype)shared {
    static MVWindowController *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[MVWindowController alloc] init]; });
    return shared;
}

static BOOL MVWindowUsable(MVWindowController *self_) {
    if (g_mvShutDown.load() || self_->_shutDown) return NO;
    return NSThread.isMainThread;
}

- (void)install {
    if (_toggleObserver || !MVWindowUsable(self)) return;
    __weak MVWindowController *weakSelf = self;
    _toggleObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:MVToggleVisualizerWindowNotification object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *) { [weakSelf toggleWindow]; }];
}

- (BOOL)isOpen {
    return _view != nil;
}

- (void)toggleWindow {
    if (!MVWindowUsable(self)) return;
    if (_view) [self closeWindow];
    else [self showWindow];
}

- (MVVisualizerWindow *)mv_window {
    if (_window) return _window;
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    _window = [[MVVisualizerWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 500)
                                                    styleMask:style
                                                      backing:NSBackingStoreBuffered
                                                        defer:YES];
    _window.releasedWhenClosed = NO;
    _window.title = kMVWindowTitle;
    _window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    _window.tabbingMode = NSWindowTabbingModeDisallowed;
    _window.restorable = NO;
    _window.contentMinSize = NSMakeSize(320, 200);
    _window.backgroundColor = [NSColor blackColor];
    _window.delegate = self;
    [_window center];
    // Restores the saved frame (same display) when there is one, and saves changes from now on.
    [_window setFrameAutosaveName:kMVWindowAutosaveName];
    [_window setFrameUsingName:kMVWindowAutosaveName];
    return _window;
}

- (void)showWindow {
    if (!MVWindowUsable(self)) return;
    NSWindow *w = [self mv_window];
    if (_view) {
        if (w.isMiniaturized) [w deminiaturize:nil];
        [w makeKeyAndOrderFront:nil];
        [w makeFirstResponder:_view];   // opening the window is deliberate: preset keys go to it
        return;
    }
    NSView *content = w.contentView;
    _view = [[MVVisualizerView alloc] initWithFrame:content ? content.bounds : NSMakeRect(0, 0, 800, 500)];
    w.contentView = _view;
    [w makeKeyAndOrderFront:nil];
    [MVCoordinator shared].windowView = _view;   // window wins; panels show "Bring Back"
    [w makeFirstResponder:_view];
}

- (void)closeWindow {
    if (!MVWindowUsable(self) || !_view) return;
    [_window close];   // -> windowWillClose:
}

- (void)windowWillClose:(NSNotification *)notification {
    [self mv_dropView];
}

// Hands rendering back (most recently shown visible view resumes) and releases the
// view, which destroys its projectM instance.
- (void)mv_dropView {
    MVVisualizerView *view = _view;
    if (!view) return;
    _view = nil;
    if (!g_mvShutDown.load()) [MVCoordinator shared].windowView = nil;
    _window.contentView = [[NSView alloc] initWithFrame:view.frame];
}

- (void)shutdown {
    if (_shutDown) return;
    _shutDown = YES;
    if (_toggleObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_toggleObserver];
        _toggleObserver = nil;
    }
    if (!_window) return;
    _window.delegate = nil;
    // Drop the view before ordering out so the coordinator doesn't activate a panel
    // moments before teardown; MVVisualizerShutdownAll handles the panels.
    MVVisualizerView *view = _view;
    _view = nil;
    if (view) _window.contentView = [[NSView alloc] initWithFrame:view.frame];
    [_window orderOut:nil];
}

@end
