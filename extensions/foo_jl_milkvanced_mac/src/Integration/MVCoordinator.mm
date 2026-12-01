//
//  MVCoordinator.mm
//  foo_jl_milkvanced_mac
//

#import "MVCoordinator.h"
#import "MVConfig.h"
#import "../UI/MVVisualizerView.h"
#import "../UI/MVWindowController.h"
#import <objc/runtime.h>

#include "../Core/RendererSelectCore.h"
#include "../fb2k_sdk.h"

#include <vector>

static NSString *const kMVElsewhereMessage = @"Visualizer is showing elsewhere";
static NSString *const kMVShowHereTitle = @"Show Here";
static NSString *const kMVInWindowMessage = @"Visualizer is open in its own window";
static NSString *const kMVBringBackTitle = @"Bring Back";

static const void *kMVShownSeqKey = &kMVShownSeqKey;
static const void *kMVSentinelKey = &kMVSentinelKey;

@interface MVCoordinator ()
- (void)mv_registeredViewDeallocated;
@end

// Attached to each registered view; its dealloc runs when the view is freed, so a view
// that vanishes without viewWentAway still triggers a reconcile (async, on main).
@interface MVViewDeallocSentinel : NSObject
@end

@implementation MVViewDeallocSentinel
- (void)dealloc {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[MVCoordinator shared] mv_registeredViewDeallocated];
    });
}
@end

// In a window, not hidden, window on screen, not miniaturised and not fully occluded.
static BOOL MVViewIsVisible(NSView *v) {
    NSWindow *w = v.window;
    if (!w || v.isHiddenOrHasHiddenAncestor) return NO;
    if (!w.isVisible || w.isMiniaturized) return NO;
    return (w.occlusionState & NSWindowOcclusionStateVisible) != 0;
}

@implementation MVCoordinator {
    NSHashTable<MVVisualizerView *> *_views;   // weak
    __weak MVVisualizerView *_active;
    uint64_t _seq;
}

+ (instancetype)shared {
    static MVCoordinator *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[MVCoordinator alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _views = [NSHashTable weakObjectsHashTable];
    }
    return self;
}

static BOOL MVCoordinatorUsable(void) {
    if (g_mvShutDown.load()) return NO;
    NSCAssert(NSThread.isMainThread, @"MVCoordinator is main-thread only");
    return NSThread.isMainThread;
}

- (void)mv_registeredViewDeallocated {
    if (!MVCoordinatorUsable()) return;
    [self mv_reconcile];
}

- (void)mv_bump:(MVVisualizerView *)v {
    if (!objc_getAssociatedObject(v, kMVSentinelKey))
        objc_setAssociatedObject(v, kMVSentinelKey, [[MVViewDeallocSentinel alloc] init],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(v, kMVShownSeqKey, @(++_seq), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)viewBecameVisible:(MVVisualizerView *)v {
    if (!v || !MVCoordinatorUsable()) return;
    [_views addObject:v];
    [self mv_bump:v];
    [self mv_reconcile];
}

- (void)viewWentAway:(MVVisualizerView *)v {
    if (!v || !MVCoordinatorUsable()) return;
    [_views removeObject:v];
    if (_active == v) _active = nil;
    if (v.isActiveRenderer) [v setActiveRenderer:NO];
    [v showOverlayMessage:nil buttonTitle:nil action:nil];
    [self mv_reconcile];
}

- (void)claim:(MVVisualizerView *)v {
    if (!v || !MVCoordinatorUsable()) return;
    [_views addObject:v];
    [self mv_bump:v];
    [self mv_reconcile];
}

- (void)setWindowView:(MVVisualizerView *)windowView {
    if (!MVCoordinatorUsable()) return;
    MVVisualizerView *old = _windowView;
    if (old == windowView) return;
    _windowView = windowView;
    if (old) {
        [_views removeObject:old];
        if (_active == old) _active = nil;
        if (old.isActiveRenderer) [old setActiveRenderer:NO];
        [old showOverlayMessage:nil buttonTitle:nil action:nil];
    }
    if (windowView) {
        [_views addObject:windowView];
        [self mv_bump:windowView];
    }
    [self mv_reconcile];
}

- (void)viewVisibilityChanged:(MVVisualizerView *)v {
    if (!MVCoordinatorUsable()) return;
    if (v && ![_views containsObject:v]) return;   // not shown yet (or went away)
    [self mv_reconcile];
}

- (void)mv_reconcile {
    NSArray<MVVisualizerView *> *views = _views.allObjects;
    std::vector<milk::RendererCandidate> candidates;
    candidates.reserve(views.count);
    int current = -1;
    int windowIndex = -1;
    MVVisualizerView *windowView = _windowView;
    for (NSUInteger i = 0; i < views.count; i++) {
        MVVisualizerView *v = views[i];
        NSNumber *seq = objc_getAssociatedObject(v, kMVShownSeqKey);
        candidates.push_back({(bool)MVViewIsVisible(v), seq.unsignedLongLongValue});
        if (v == _active) current = (int)i;
        if (v == windowView) windowIndex = (int)i;
    }
    int winner = milk::pickActiveRenderer(candidates, current, windowIndex);
    MVVisualizerView *active = winner >= 0 ? views[(NSUInteger)winner] : nil;
    static int diagLines = 0;   // TEMPORARY diagnostics
    if (diagLines < 40) {
        diagLines++;
        NSMutableString *line = [NSMutableString stringWithFormat:@"reconcile: %lu views, current=%d window=%d -> winner=%d;",
                                 (unsigned long)views.count, current, windowIndex, winner];
        for (NSUInteger i = 0; i < views.count; i++) {
            MVVisualizerView *v = views[i];
            NSWindow *w = v.window;
            [line appendFormat:@" [%lu %p visible=%d seq=%llu window=%d hidden=%d winVisible=%d mini=%d occlusionVisible=%d active=%d]",
                (unsigned long)i, v, (int)candidates[i].visible, candidates[i].shownSeq, w != nil,
                (int)v.isHiddenOrHasHiddenAncestor, (int)w.isVisible, (int)w.isMiniaturized,
                (int)((w.occlusionState & NSWindowOcclusionStateVisible) != 0), (int)v.isActiveRenderer];
        }
        if (!g_mvShutDown.load()) FB2K_console_formatter() << "[MilkVanced diag] " << line.UTF8String;
    }
    _active = active;

    // Deactivate first so two views never render at once.
    for (MVVisualizerView *v in views) {
        if (v == active) continue;
        if (v.isActiveRenderer) [v setActiveRenderer:NO];
        if (windowIndex >= 0) {
            // While the window is open it owns rendering; "Bring Back" closes it.
            [v showOverlayMessage:kMVInWindowMessage buttonTitle:kMVBringBackTitle action:^{
                [[MVWindowController shared] closeWindow];
            }];
        } else if (active) {
            __weak MVVisualizerView *weakView = v;
            [v showOverlayMessage:kMVElsewhereMessage buttonTitle:kMVShowHereTitle action:^{
                MVVisualizerView *strong = weakView;
                if (strong) [[MVCoordinator shared] claim:strong];
            }];
        } else {
            [v showOverlayMessage:nil buttonTitle:nil action:nil];
        }
    }
    if (active) {
        // nil external message restores the view's own state (no-presets note or nothing).
        [active showOverlayMessage:nil buttonTitle:nil action:nil];
        if (!active.isActiveRenderer) [active setActiveRenderer:YES];
    }
}

@end
