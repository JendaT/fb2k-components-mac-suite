//
//  MVPanelController.mm
//  foo_jl_milkvanced_mac
//
//  Visibility reports to MVCoordinator:
//  - viewDidAppear / root unhidden        -> viewBecameVisible: (newest shown view)
//  - root moved into a window             -> viewBecameVisible:
//  - viewDidDisappear / root hidden       -> viewWentAway:
//  - root left its window / dealloc       -> viewWentAway:
//  - window occlusion / (de)miniaturise   -> viewVisibilityChanged: (re-evaluate only)
//  ShellVanced switches pages by hiding them, which NSViewController doesn't report,
//  so the root view forwards viewDidHide / viewDidUnhide (sent for hidden ancestors too),
//  and the visualizer view reports its own hide/unhide/window changes as well.
//  Every trigger runs one idempotent sync (now and again on the next main-queue turn):
//  shown and not yet reported -> viewBecameVisible:, no longer shown -> viewWentAway:,
//  otherwise viewVisibilityChanged:.
//

#import "MVPanelController.h"
#import "MVVisualizerView.h"
#import "MVWindowController.h"
#import "../Integration/MVConfig.h"
#import "../Integration/MVCoordinator.h"
#include "../fb2k_sdk.h"

@class MVPanelRootView;

@interface MVPanelController ()
- (void)mv_rootDidHide;
- (void)mv_rootDidUnhide;
- (void)mv_rootDidMoveToWindow:(NSWindow *)window;
@end

@interface MVPanelRootView : NSView
@property (nonatomic, weak) MVPanelController *owner;
@end

@implementation MVPanelRootView
- (void)viewDidHide {
    [super viewDidHide];
    [self.owner mv_rootDidHide];
}
- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self.owner mv_rootDidUnhide];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self.owner mv_rootDidMoveToWindow:self.window];
}
@end

@implementation MVPanelController {
    MVVisualizerView *_visualizerView;
    NSMutableArray<id> *_windowObservers;
    BOOL _reportedVisible;
    int _diagSyncs;   // TEMPORARY diagnostics
}

- (instancetype)initWithParams:(NSDictionary<NSString *, NSString *> *)params {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _windowObservers = [NSMutableArray array];
    }
    return self;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [self initWithParams:nil];
}

- (void)dealloc {
    [self mv_removeWindowObservers];
    // Released without a disappear callback (layout edit / re-instantiate): hand over now.
    // _visualizerView is still retained here; no weak reference to self is formed.
    if (_visualizerView && NSThread.isMainThread) [self mv_reportGone];
}

- (MVVisualizerView *)visualizerView {
    return _visualizerView;
}

- (void)loadView {
    MVPanelRootView *root = [[MVPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    root.owner = self;
    _visualizerView = [[MVVisualizerView alloc] initWithFrame:root.bounds];
    _visualizerView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _visualizerView.onOpenInWindow = ^{ [[MVWindowController shared] showWindow]; };
    __weak MVPanelController *weakSelf = self;
    _visualizerView.onVisibilityChanged = ^{ [weakSelf mv_syncSoon:@"view"]; };
    [root addSubview:_visualizerView];
    self.view = root;
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self mv_syncSoon:@"viewDidAppear"];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self mv_reportGone];
}

#pragma mark - Reports

// In a window and neither the root nor an ancestor is hidden.
- (BOOL)mv_isShown {
    return _visualizerView && self.view.window && !self.view.isHiddenOrHasHiddenAncestor;
}

- (void)mv_sync:(NSString *)reason {
    if (g_mvShutDown.load() || !_visualizerView) return;
    BOOL shown = [self mv_isShown];
    if (_diagSyncs < 30 && shown != _reportedVisible) {
        _diagSyncs++;
        FB2K_console_formatter() << "[MilkVanced diag] panel sync (" << reason.UTF8String << "): shown=" << (int)shown
                                 << " reported=" << (int)_reportedVisible << " window=" << (self.view.window != nil)
                                 << " rootHidden=" << (int)self.view.hidden
                                 << " hiddenOrAncestor=" << (int)self.view.isHiddenOrHasHiddenAncestor;
    }
    if (shown && !_reportedVisible) {
        _reportedVisible = YES;
        [[MVCoordinator shared] viewBecameVisible:_visualizerView];
    } else if (!shown && _reportedVisible) {
        _reportedVisible = NO;
        [[MVCoordinator shared] viewWentAway:_visualizerView];
    } else if (shown) {
        [[MVCoordinator shared] viewVisibilityChanged:_visualizerView];
    }
}

// Now, and once more on the next main-queue turn (AppKit may still be mid-update).
- (void)mv_syncSoon:(NSString *)reason {
    [self mv_sync:reason];
    __weak MVPanelController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf mv_sync:[reason stringByAppendingString:@"+next"]]; });
}

- (void)mv_reportGone {
    if (g_mvShutDown.load() || !_visualizerView) return;
    _reportedVisible = NO;
    [[MVCoordinator shared] viewWentAway:_visualizerView];
}

- (void)mv_rootDidHide { [self mv_syncSoon:@"rootDidHide"]; }
- (void)mv_rootDidUnhide { [self mv_syncSoon:@"rootDidUnhide"]; }

- (void)mv_rootDidMoveToWindow:(NSWindow *)window {
    [self mv_removeWindowObservers];
    if (g_mvShutDown.load()) return;
    if (!window) {
        [self mv_syncSoon:@"rootLeftWindow"];   // removed from its window without viewDidDisappear
        return;
    }
    __weak MVPanelController *weakSelf = self;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSNotificationName name in @[NSWindowDidChangeOcclusionStateNotification,
                                      NSWindowDidMiniaturizeNotification,
                                      NSWindowDidDeminiaturizeNotification]) {
        [_windowObservers addObject:[nc addObserverForName:name object:window queue:[NSOperationQueue mainQueue]
                                                usingBlock:^(NSNotification *) { [weakSelf mv_windowVisibilityChanged]; }]];
    }
    [self mv_syncSoon:@"rootMovedToWindow"];   // hosts that don't send viewDidAppear
}

- (void)mv_windowVisibilityChanged {
    [self mv_sync:@"windowVisibility"];
}

- (void)mv_removeWindowObservers {
    for (id o in _windowObservers) [[NSNotificationCenter defaultCenter] removeObserver:o];
    [_windowObservers removeAllObjects];
}

@end
