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
//  so the root view forwards viewDidHide / viewDidUnhide (sent for hidden ancestors too).
//

#import "MVPanelController.h"
#import "MVVisualizerView.h"
#import "MVWindowController.h"
#import "../Integration/MVConfig.h"
#import "../Integration/MVCoordinator.h"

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
    [root addSubview:_visualizerView];
    self.view = root;
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self mv_reportShown];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self mv_reportGone];
}

#pragma mark - Reports

- (void)mv_reportShown {
    if (g_mvShutDown.load() || !_visualizerView || !self.view.window) return;
    if (self.view.isHiddenOrHasHiddenAncestor) return;
    [[MVCoordinator shared] viewBecameVisible:_visualizerView];
}

- (void)mv_reportGone {
    if (g_mvShutDown.load() || !_visualizerView) return;
    [[MVCoordinator shared] viewWentAway:_visualizerView];
}

- (void)mv_rootDidHide { [self mv_reportGone]; }
- (void)mv_rootDidUnhide { [self mv_reportShown]; }

- (void)mv_rootDidMoveToWindow:(NSWindow *)window {
    [self mv_removeWindowObservers];
    if (g_mvShutDown.load()) return;
    if (!window) {
        [self mv_reportGone];   // removed from its window without viewDidDisappear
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
    [self mv_reportShown];   // hosts that don't send viewDidAppear
}

- (void)mv_windowVisibilityChanged {
    if (g_mvShutDown.load() || !_visualizerView) return;
    [[MVCoordinator shared] viewVisibilityChanged:_visualizerView];
}

- (void)mv_removeWindowObservers {
    for (id o in _windowObservers) [[NSNotificationCenter defaultCenter] removeObserver:o];
    [_windowObservers removeAllObjects];
}

@end
