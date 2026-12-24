//
//  JLShellWindowChrome.mm
//  foo_jl_shell
//

#import "JLShellWindowChrome.h"
#import "JLShellHost.h"

#include "shell/ChromeLedger.h"
#include "shell/ShellGeometry.h"

#import <objc/runtime.h>

#include <atomic>

NSString* const JLShellWindowChromeDidChangeNotification = @"JLShellWindowChromeDidChange";
NSString* const JLShellWillQuitNotification = @"JLShellWillQuit";

static std::atomic<bool> g_quitting{false};
static char kRecordKey;
static void* const kLayoutRectContext = (void*)&kLayoutRectContext;

BOOL JLShellIsQuitting(void) {
    return g_quitting.load() ? YES : NO;
}

uint64_t JLShellNextChromeOwner(void) {
    static uint64_t next = 0;  // main thread only
    return ++next;
}

/// Every live record, for the quit restore. Weak: the window owns its record.
static NSHashTable<JLShellWindowChrome*>* JLShellChromeRecords(void) {
    static NSHashTable<JLShellWindowChrome*>* records;
    if (!records) records = [NSHashTable weakObjectsHashTable];
    return records;
}

static NSRect JLShellButtonFrame(NSWindow* window, NSWindowButton which) {
    NSButton* button = [window standardWindowButton:which];
    if (!button || !button.superview) return NSZeroRect;
    return [button convertRect:button.bounds toView:nil];
}

static const char* JLShellTitlebarName(jl::shell::Titlebar titlebar) {
    return jl::shell::titlebarToStored(titlebar);
}

@interface JLShellWindowChrome ()
- (void)restoreToolbar;
@end

@implementation JLShellWindowChrome {
    __weak NSWindow* _window;
    jl::shell::ChromeLedger _ledger;
    BOOL _observing;
    BOOL _applying;  // the record is changing the window: the layout-rect observer ignores it
    BOOL _closed;    // the window closed with the shell in it; applied again when it is shown again
    jl::shell::Titlebar _applied;
    // Full-bleed's changes, saved when first made.
    BOOL _styled;
    BOOL _addedFullSizeContent;
    BOOL _savedTitlebarTransparent;
    NSWindowTitleVisibility _savedTitleVisibility;
    // The toolbar the record hid.
    __weak NSToolbar* _hiddenToolbar;
    BOOL _hiddenByShell;
    BOOL _savedAutosaves;
    // The window buttons as last measured, from the window's top-left
    // (close, miniaturize, zoom): a resize alone doesn't change them.
    jl::shell::SlotFrame _buttonsFromTop[3];
}

+ (instancetype)chromeOfWindow:(NSWindow*)window {
    return window ? objc_getAssociatedObject(window, &kRecordKey) : nil;
}

+ (instancetype)requestOnWindow:(NSWindow*)window owner:(uint64_t)owner titlebar:(jl::shell::Titlebar)titlebar {
    JLShellWindowChrome* record = [self chromeOfWindow:window];
    if (!record) {
        record = [[self alloc] initWithWindow:window];
        objc_setAssociatedObject(window, &kRecordKey, record, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [JLShellChromeRecords() addObject:record];
        [record startObserving];
    }
    record->_ledger.request(owner, titlebar);
    [record applyEffective];
    return record;
}

- (instancetype)initWithWindow:(NSWindow*)window {
    if ((self = [super init])) {
        _window = window;
        _applied = jl::shell::Titlebar::Standard;
        [self measure];
    }
    return self;
}

- (void)dealloc {
    [self stopObserving];
}

- (void)releaseOwner:(uint64_t)owner {
    JLShellWindowChrome* keep = self;  // detaching drops the window's reference
    const size_t before = _ledger.owners();
    const bool last = _ledger.release(owner);
    if (_ledger.owners() == before) return;  // not an owner
    if (last) {
        [keep applyEffective];  // no owner: the originals
        [keep detach];
    } else {
        [keep applyEffective];
    }
}

#pragma mark - State

- (jl::shell::Titlebar)effectiveTitlebar {
    return _ledger.effective().value_or(jl::shell::Titlebar::Standard);
}

- (BOOL)isCompact {
    return self.effectiveTitlebar == jl::shell::Titlebar::Compact;
}

- (BOOL)isYielded {
    return _ledger.yielded() ? YES : NO;
}

#pragma mark - Applying

/// Makes the window show the effective titlebar, changing only what differs:
/// the style first, then the toolbar; undone in reverse order.
- (void)applyEffective {
    NSWindow* window = _window;
    if (!window) return;
    const jl::shell::Titlebar want = self.effectiveTitlebar;
    _applying = YES;
    if (want == jl::shell::Titlebar::Standard) {
        [self showToolbar];
        [self unstyle:window];
    } else {
        [self style:window];
        if (want == jl::shell::Titlebar::Compact) {
            // Never hidden again once quitting (the quit restore showed it).
            if (!JLShellIsQuitting()) [self hideToolbar:window];
        } else {
            [self showToolbar];
        }
    }
    _applying = NO;
    if (want != _applied) {
        _applied = want;
        switch (want) {
            case jl::shell::Titlebar::Standard:
                JLShellLog(@"chrome: restored");
                break;
            case jl::shell::Titlebar::FullBleed:
                JLShellLog(@"chrome: full-bleed titlebar on");
                break;
            case jl::shell::Titlebar::Compact:
                JLShellLog(_hiddenByShell ? @"chrome: compact titlebar on, toolbar hidden"
                                          : @"chrome: compact titlebar on (no visible toolbar to hide)");
                break;
        }
    }
    [self measure];
    [self postChange];
}

- (void)style:(NSWindow*)window {
    if (_styled) return;
    _styled = YES;
    _addedFullSizeContent = (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0;
    _savedTitlebarTransparent = window.titlebarAppearsTransparent;
    _savedTitleVisibility = window.titleVisibility;
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    window.titlebarAppearsTransparent = YES;
    window.titleVisibility = NSWindowTitleHidden;
}

- (void)unstyle:(NSWindow*)window {
    if (!_styled) return;
    _styled = NO;
    // Undo only what the shell changed; the window may have gained other
    // style bits (full screen) in the meantime.
    if (_addedFullSizeContent) window.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
    window.titlebarAppearsTransparent = _savedTitlebarTransparent;
    window.titleVisibility = _savedTitleVisibility;
}

- (BOOL)windowInFullScreen:(NSWindow*)window {
    return (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
}

/// Hides a visible toolbar: autosave off first, so foobar2000's stored
/// state never records it hidden (even after a crash), and the frame kept.
- (void)hideToolbar:(NSWindow*)window {
    NSToolbar* toolbar = window.toolbar;
    if (!toolbar || !toolbar.visible) return;
    _savedAutosaves = toolbar.autosavesConfiguration;
    toolbar.autosavesConfiguration = NO;
    const NSRect frame = window.frame;
    toolbar.visible = NO;
    if (![self windowInFullScreen:window] && !NSEqualRects(window.frame, frame)) [window setFrame:frame display:NO];
    _hiddenToolbar = toolbar;
    _hiddenByShell = YES;
}

/// Shows the toolbar the record hid, if it is still the window's: frame
/// kept, then its autosave back.
- (void)showToolbar {
    if (!_hiddenByShell) return;
    NSWindow* window = _window;
    NSToolbar* toolbar = _hiddenToolbar;
    _hiddenByShell = NO;
    _hiddenToolbar = nil;
    if (!toolbar) return;
    if (window && window.toolbar == toolbar && !toolbar.visible) {
        const NSRect frame = window.frame;
        toolbar.visible = YES;
        if (![self windowInFullScreen:window] && !NSEqualRects(window.frame, frame)) [window setFrame:frame display:NO];
    }
    toolbar.autosavesConfiguration = _savedAutosaves;
}

/// Shows the toolbar the record hid, unseen by the layout-rect observer
/// (quit, window close).
- (void)restoreToolbar {
    _applying = YES;
    [self showToolbar];
    _applying = NO;
}

#pragma mark - Observing

- (void)startObserving {
    NSWindow* window = _window;
    if (_observing || !window) return;
    _observing = YES;
    [window addObserver:self forKeyPath:@"contentLayoutRect" options:0 context:kLayoutRectContext];
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[
             NSWindowDidResizeNotification, NSWindowDidEndLiveResizeNotification, NSWindowWillEnterFullScreenNotification,
             NSWindowDidEnterFullScreenNotification, NSWindowWillExitFullScreenNotification,
             NSWindowDidExitFullScreenNotification, NSWindowDidChangeBackingPropertiesNotification
         ]) {
        [center addObserver:self selector:@selector(windowGeometryChanged:) name:name object:window];
    }
    [center addObserver:self selector:@selector(windowWillClose:) name:NSWindowWillCloseNotification object:window];
    for (NSNotificationName name in @[
             NSWindowDidBecomeKeyNotification, NSWindowDidBecomeMainNotification, NSWindowDidChangeOcclusionStateNotification
         ]) {
        [center addObserver:self selector:@selector(windowMayBeShownAgain:) name:name object:window];
    }
}

- (void)stopObserving {
    if (!_observing) return;
    _observing = NO;
    NSWindow* window = _window;
    @try {
        [window removeObserver:self forKeyPath:@"contentLayoutRect" context:kLayoutRectContext];
    } @catch (NSException*) {
    }
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/// The record leaves the window: observers off, out of the quit list and
/// off the window. The caller holds a strong reference.
- (void)detach {
    [self stopObserving];
    [JLShellChromeRecords() removeObject:self];
    NSWindow* window = _window;
    if (window && objc_getAssociatedObject(window, &kRecordKey) == self) {
        objc_setAssociatedObject(window, &kRecordKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

- (void)observeValueForKeyPath:(NSString*)keyPath
                      ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id>*)change
                       context:(void*)context {
    if (context != kLayoutRectContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    if (_applying) return;
    JLShellWindowChrome* keep = self;
    if ([keep reapplyIfShownAgain]) return;  // measured and posted
    [keep noticeToolbarShownByHost];
    if ([keep measure]) [keep postChange];
}

/// Don't fight: a toolbar visible under Compact means Compact yields, the
/// shell's own hidden one shown again (foobar2000's View menu) or one it
/// never hid (hidden by the user before Compact, then shown; or set up by
/// foobar2000 after the request).
- (void)noticeToolbarShownByHost {
    NSWindow* window = _window;
    NSToolbar* current = window.toolbar;
    if (_hiddenByShell) {
        NSToolbar* toolbar = _hiddenToolbar;
        if (toolbar && current == toolbar && !toolbar.visible) return;  // still hidden
        _hiddenByShell = NO;
        _hiddenToolbar = nil;
        toolbar.autosavesConfiguration = _savedAutosaves;
    }
    // Nothing shown, not Compact (or yielded already), or the quit or close
    // restore showed it.
    if (!current.visible || !self.isCompact || JLShellIsQuitting() || _closed) return;
    _ledger.yieldCompact();
    _applied = self.effectiveTitlebar;
    JLShellLog(@"chrome: toolbar shown by foobar2000; compact yields");
    [self measure];
    [self postChange];
}

- (void)windowGeometryChanged:(NSNotification*)notification {
    if (_applying) return;  // applyEffective measures and posts once, at its end
    if ([self reapplyIfShownAgain]) return;
    if ([self measure]) [self postChange];
}

/// The window closes, the shell still in it: foobar2000 keeps its main
/// window and shows it again from the Dock or the Window menu. The toolbar
/// the record hid is shown (autosave back); the style, the requests and the
/// record stay.
- (void)windowWillClose:(NSNotification*)notification {
    _closed = YES;
    [self restoreToolbar];
}

- (void)windowMayBeShownAgain:(NSNotification*)notification {
    [self reapplyIfShownAgain];
}

/// A closed window visible again gets the effective titlebar again
/// (Compact hides the toolbar again; a yield stands). YES when it did.
- (BOOL)reapplyIfShownAgain {
    if (!_closed) return NO;
    NSWindow* window = _window;
    if (!window.visible) return NO;
    _closed = NO;
    [self applyEffective];
    return YES;
}

- (void)postChange {
    NSWindow* window = _window;
    if (!window) return;
    [NSNotificationCenter.defaultCenter postNotificationName:JLShellWindowChromeDidChangeNotification object:window];
}

#pragma mark - Measuring

- (NSRect)closeButtonFrame {
    return JLShellButtonFrame(_window, NSWindowCloseButton);
}

- (NSRect)miniaturizeButtonFrame {
    return JLShellButtonFrame(_window, NSWindowMiniaturizeButton);
}

- (NSRect)zoomButtonFrame {
    return JLShellButtonFrame(_window, NSWindowZoomButton);
}

/// Measures the window buttons and the full-screen state; YES when any
/// changed. The buttons are compared from the window's top, so a resize
/// that leaves them in place in the titlebar is no change.
- (BOOL)measure {
    NSWindow* window = _window;
    const double height = window ? NSHeight(window.frame) : 0;
    const NSWindowButton which[3] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
    BOOL changed = NO;
    for (int i = 0; i < 3; ++i) {
        const NSRect r = JLShellButtonFrame(window, which[i]);
        const jl::shell::SlotFrame fromTop = jl::shell::frameFromWindowTop({NSMinX(r), NSMinY(r), NSWidth(r), NSHeight(r)}, height);
        if (!(fromTop == _buttonsFromTop[i])) changed = YES;
        _buttonsFromTop[i] = fromTop;
    }
    NSButton* zoomButton = [window standardWindowButton:NSWindowZoomButton];
    const BOOL hidden = !zoomButton || zoomButton.hidden;
    const BOOL fullScreen = window ? [self windowInFullScreen:window] : NO;
    if (hidden != _buttonsHidden || fullScreen != _fullScreen) changed = YES;
    _buttonsHidden = hidden;
    _fullScreen = fullScreen;
    return changed;
}

/// Main-menu items (with their path) whose action is `action`.
static void JLShellCollectMenuItems(NSMenu* menu, NSString* path, SEL action, NSMutableArray<NSString*>* out) {
    for (NSMenuItem* item in menu.itemArray) {
        NSString* itemPath = path.length ? [NSString stringWithFormat:@"%@ > %@", path, item.title] : item.title;
        if (item.action == action) [out addObject:[NSString stringWithFormat:@"%@ (%@)", itemPath, NSStringFromSelector(action)]];
        if (item.submenu) JLShellCollectMenuItems(item.submenu, itemPath, action, out);
    }
}

- (NSString*)measurementText {
    NSWindow* window = _window;
    if (!window) return @"no window";
    const CGFloat titlebar = NSHeight(window.frame) - NSMaxY(window.contentLayoutRect);
    NSToolbar* toolbar = window.toolbar;
    NSString* toolbarText = toolbar ? [NSString stringWithFormat:@"toolbar %@ (visible %@, display mode %ld, autosave %@%@)",
                                       toolbar.identifier, toolbar.visible ? @"yes" : @"no", (long)toolbar.displayMode,
                                       toolbar.autosavesConfiguration ? @"on" : @"off",
                                       _hiddenByShell ? @", hidden by the shell" : @""]
                                    : @"no toolbar";
    NSMutableArray<NSString*>* items = [NSMutableArray array];
    JLShellCollectMenuItems(NSApp.mainMenu, @"", @selector(toggleToolbarShown:), items);
    JLShellCollectMenuItems(NSApp.mainMenu, @"", @selector(runToolbarCustomizationPalette:), items);
    return [NSString stringWithFormat:@"titlebar %.0f pt (effective %s%@%@); %@; toolbar menu items: %@", titlebar,
            JLShellTitlebarName(self.effectiveTitlebar), _ledger.yielded() ? @", yielded" : @"",
            _fullScreen ? @", full screen" : @"", toolbarText,
            items.count ? [items componentsJoinedByString:@", "] : @"none"];
}

@end

void JLShellPerformWindowDrag(NSView* view, NSEvent* event) {
    NSWindow* window = view.window;
    if (!window) return;
    if (event.clickCount == 2) {
        NSString* action = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
        if ([action isEqualToString:@"Minimize"]) {
            [window performMiniaturize:nil];
        } else if (![action isEqualToString:@"None"]) {
            [window performZoom:nil];  // Maximize or Fill, the default
        }
        return;
    }
    [window performWindowDragWithEvent:event];
}

void JLShellBeginQuit(void) {
    g_quitting.store(true);
    for (JLShellWindowChrome* record in [JLShellChromeRecords() allObjects]) [record restoreToolbar];
    [NSNotificationCenter.defaultCenter postNotificationName:JLShellWillQuitNotification object:nil];
}
