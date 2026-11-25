//
//  JLShellController.mm
//  foo_jl_shell
//

#import "JLShellController.h"
#import "JLShellFrameMeter.h"
#import "JLShellHost.h"
#import "JLShellPages.h"
#import "JLShellSlot.h"
#import "JLShellTransport.h"

#include "../Integration/ComponentInfo.h"

// Geometry policy (docs/design/2026-10-30-jl-shell.md, section 4.2).
static const CGFloat kSidebarMin = 200, kSidebarMax = 320, kSidebarInitial = 240;
static const CGFloat kInspectorMin = 220, kInspectorMax = 380, kInspectorInitial = 280;
static const CGFloat kContentMin = 320;
static const NSLayoutPriority kSideHolding = 260;   // sidebar and inspector keep their width...
static const NSLayoutPriority kContentHolding = 250; // ...so window resizing goes to the content
static const CGFloat kTransportHeight = 56, kTransportControlsWidth = 240, kTransportMargin = 12;

#pragma mark - Root view

@protocol JLShellRootViewDelegate <NSObject>
- (void)shellRootViewDidMoveToWindow:(NSWindow*)window;
@end

/// Root view: reports window resizes to the frame meter and, when asked,
/// switches the host window to a full-bleed titlebar, restoring it when the
/// shell leaves the window.
@interface JLShellRootView : NSView
@property (nonatomic, weak, nullable) id<JLShellRootViewDelegate> delegate;
@property (nonatomic, strong, nullable) JLShellFrameMeter* meter;
@property (nonatomic) BOOL fullBleed;
@end

@implementation JLShellRootView {
    __weak NSWindow* _chromeWindow;
    BOOL _addedFullSizeContent;
    BOOL _savedTitlebarTransparent;
    NSWindowTitleVisibility _savedTitleVisibility;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        JLShellMakeFlexible(self);
    }
    return self;
}

- (void)dealloc {
    [_meter stop];
    [self restoreChrome];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed && self.inLiveResize) [self.meter noteActivity:@"window resize"];
}

- (void)viewWillMoveToWindow:(NSWindow*)newWindow {
    if (newWindow != self.window) {
        [self.meter stop];
        [self restoreChrome];
    }
    [super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSWindow* window = self.window;
    if (!window) return;
    if (self.fullBleed) [self applyChrome];
    [self.delegate shellRootViewDidMoveToWindow:window];
}

- (void)applyChrome {
    NSWindow* window = self.window;
    if (!window || _chromeWindow == window) return;
    _chromeWindow = window;
    _addedFullSizeContent = (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0;
    _savedTitlebarTransparent = window.titlebarAppearsTransparent;
    _savedTitleVisibility = window.titleVisibility;
    window.styleMask |= NSWindowStyleMaskFullSizeContentView;
    window.titlebarAppearsTransparent = YES;
    window.titleVisibility = NSWindowTitleHidden;
    JLShellLog(@"chrome: full-bleed titlebar on");
}

- (void)restoreChrome {
    NSWindow* window = _chromeWindow;
    _chromeWindow = nil;
    if (!window) return;
    // Undo only what the shell changed; the window may have gained other
    // style bits (full screen) in the meantime.
    if (_addedFullSizeContent) window.styleMask &= ~NSWindowStyleMaskFullSizeContentView;
    window.titlebarAppearsTransparent = _savedTitlebarTransparent;
    window.titleVisibility = _savedTitleVisibility;
    JLShellLog(@"chrome: restored");
}

@end

#pragma mark - Parameters

static NSString* JLShellParam(NSDictionary<NSString*, NSString*>* params, NSString* key, NSString* fallback) {
    id value = params[key];
    if (![value isKindOfClass:[NSString class]]) return fallback;
    NSString* trimmed = [(NSString*)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return trimmed.length ? trimmed : fallback;
}

static BOOL JLShellIsNone(NSString* value) {
    return value.length == 0 || [value caseInsensitiveCompare:@"none"] == NSOrderedSame;
}

static NSArray<NSString*>* JLShellSplitList(NSString* list) {
    NSMutableArray<NSString*>* items = [NSMutableArray array];
    for (NSString* part in [list componentsSeparatedByString:@","]) {
        NSString* trimmed = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (trimmed.length && !JLShellIsNone(trimmed)) [items addObject:trimmed];
    }
    return items;
}

#pragma mark - Controller

@interface JLShellController () <JLShellRootViewDelegate>
@end

@implementation JLShellController {
    NSDictionary<NSString*, NSString*>* _params;
    NSSplitViewController* _split;
    NSSplitViewItem* _sidebarItem;
    NSSplitViewItem* _inspectorItem;
    JLShellFrameMeter* _meter;
    BOOL _appliedInitialWidths;
    BOOL _tabsMode;
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)parameters {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _params = [parameters copy] ?: @{};
        // mode=tabs: the shell as a tab manager inside a classic layout.
        _tabsMode = [JLShellParam(_params, @"mode", @"window") caseInsensitiveCompare:@"tabs"] == NSOrderedSame;
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView {
    JLShellRootView* root = [[JLShellRootView alloc] initWithFrame:NSMakeRect(0, 0, 1100, 720)];
    root.delegate = self;
    // In tabs mode the shell is one element among others: never touch the window.
    root.fullBleed = !_tabsMode &&
        [JLShellParam(_params, @"chrome", @"standard") caseInsensitiveCompare:@"fullbleed"] == NSOrderedSame;
    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    JLShellRootView* root = (JLShellRootView*)self.view;

    // Tabs mode defaults to pages only and no meter; each can still be set.
    NSString* sidebar = JLShellParam(_params, @"sidebar", _tabsMode ? @"none" : @"plorg");
    NSArray<NSString*>* pages = JLShellSplitList(JLShellParam(_params, @"pages", @"simplaylist,albumart_ext,spectrum"));
    NSString* inspector = JLShellParam(_params, @"inspector", _tabsMode ? @"none" : @"biography");
    NSString* controls = JLShellParam(_params, @"controls", _tabsMode ? @"none" : @"playback_controls");
    NSString* seekbar = JLShellParam(_params, @"seekbar", _tabsMode ? @"none" : @"waveform-seekbar");
    const BOOL meterOn = ![JLShellParam(_params, @"meter", _tabsMode ? @"0" : @"1") isEqualToString:@"0"];

    // Page labels in page order; an empty entry keeps the default label.
    NSMutableArray<NSString*>* titles = [NSMutableArray array];
    NSString* titleList = JLShellParam(_params, @"titles", @"");
    if (titleList.length) {
        for (NSString* part in [titleList componentsSeparatedByString:@","]) {
            [titles addObject:[part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
        }
    }

    JLShellLog([NSString stringWithFormat:@"%s starting (%@ mode): sidebar=%@ pages=%@ inspector=%@ controls=%@ seekbar=%@ chrome=%@ meter=%@",
                SHELL_VERSION, _tabsMode ? @"tabs" : @"window", sidebar, [pages componentsJoinedByString:@","], inspector,
                controls, seekbar, root.fullBleed ? @"fullbleed" : @"standard", meterOn ? @"on" : @"off"]);

    // Spike instrument: what the core actually passes (user keys only, or more?).
    NSMutableArray<NSString*>* pairs = [NSMutableArray array];
    for (NSString* key in [_params.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", key, _params[key]]];
    }
    JLShellLog([NSString stringWithFormat:@"layout parameters received: %@",
                pairs.count ? [pairs componentsJoinedByString:@" "] : @"none"]);

    // --- Split: sidebar | pages | inspector -------------------------------
    _split = [[NSSplitViewController alloc] init];
    (void)_split.view;                // load first so the split view exists
    _split.splitView.vertical = YES;  // side by side

    if (!JLShellIsNone(sidebar)) {
        JLShellSlotViewController* slot = [[JLShellSlotViewController alloc] initWithElementName:sidebar slot:@"sidebar"];
        _sidebarItem = [NSSplitViewItem sidebarWithViewController:slot];
        _sidebarItem.minimumThickness = kSidebarMin;
        _sidebarItem.maximumThickness = kSidebarMax;
        _sidebarItem.holdingPriority = kSideHolding;
        _sidebarItem.canCollapse = YES;
        [_split addSplitViewItem:_sidebarItem];
    }

    JLShellPagesViewController* pagesController = [[JLShellPagesViewController alloc] initWithPageElements:pages titles:titles];
    NSSplitViewItem* contentItem = [NSSplitViewItem splitViewItemWithViewController:pagesController];
    contentItem.minimumThickness = kContentMin;
    contentItem.holdingPriority = kContentHolding;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) {
        // Let content extend beneath the floating glass sidebar (KB 13). The
        // pages stay inside the safe area, so nothing hides under the glass.
        contentItem.automaticallyAdjustsSafeAreaInsets = YES;
    }
#endif
    [_split addSplitViewItem:contentItem];

    if (!JLShellIsNone(inspector)) {
        JLShellSlotViewController* slot = [[JLShellSlotViewController alloc] initWithElementName:inspector slot:@"inspector"];
        _inspectorItem = [NSSplitViewItem inspectorWithViewController:slot];
        _inspectorItem.minimumThickness = kInspectorMin;
        _inspectorItem.maximumThickness = kInspectorMax;
        _inspectorItem.holdingPriority = kSideHolding;
        _inspectorItem.canCollapse = YES;
        [_split addSplitViewItem:_inspectorItem];
    }

    [self addChildViewController:_split];
    NSView* splitView = _split.view;
    splitView.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:splitView];

    // --- Transport: a fixed region, not a split ----------------------------
    NSString* controlsName = JLShellIsNone(controls) ? nil : controls;
    NSString* seekbarName = JLShellIsNone(seekbar) ? nil : seekbar;
    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
        [splitView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [splitView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [splitView.topAnchor constraintEqualToAnchor:root.topAnchor],
    ]];

    if (controlsName || seekbarName) {
        JLShellTransportViewController* transport =
            [[JLShellTransportViewController alloc] initWithControls:controlsName
                                                             seekbar:seekbarName
                                                       controlsWidth:kTransportControlsWidth
                                                              height:kTransportHeight];
        [self addChildViewController:transport];
        NSView* bar = transport.view;
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:bar];
        [constraints addObjectsFromArray:@[
            [splitView.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-kTransportMargin],
            [bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kTransportMargin],
            [bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-kTransportMargin],
            [bar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-kTransportMargin],
            [bar.heightAnchor constraintEqualToConstant:kTransportHeight],
        ]];
    } else {
        [constraints addObject:[splitView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]];
    }
    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:constraints];

    // --- Frame meter --------------------------------------------------------
    if (meterOn) {
        _meter = [[JLShellFrameMeter alloc] initWithView:root];
        root.meter = _meter;
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(splitDidResize:)
                                                   name:NSSplitViewDidResizeSubviewsNotification
                                                 object:_split.splitView];
    }
}

- (void)splitDidResize:(NSNotification*)notification {
    NSWindow* window = self.view.window;
    if (window.inLiveResize) {
        [_meter noteActivity:@"window resize"];
    } else if (NSEvent.pressedMouseButtons & 1) {
        // Only a drag counts: initial sizing, setPosition and collapse
        // animations resize the subviews too, with no mouse button down.
        [_meter noteActivity:@"divider drag"];
    }
}

#pragma mark - JLShellRootViewDelegate

- (void)shellRootViewDidMoveToWindow:(NSWindow*)window {
    if (_appliedInitialWidths) return;
    // Wait one turn of the run loop so the split view has its real width.
    __weak JLShellController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf applyInitialWidths];
    });
}

- (void)applyInitialWidths {
    if (_appliedInitialWidths) return;
    NSSplitView* splitView = _split.splitView;
    const CGFloat width = NSWidth(splitView.bounds);
    // Too narrow for the defaults: leave NSSplitViewController's own sizing.
    if (width < kSidebarInitial + kContentMin + kInspectorInitial) return;
    _appliedInitialWidths = YES;

    NSInteger divider = 0;
    if (_sidebarItem) {
        [splitView setPosition:kSidebarInitial ofDividerAtIndex:divider];
        divider++;
    }
    if (_inspectorItem) {
        [splitView setPosition:width - kInspectorInitial - splitView.dividerThickness ofDividerAtIndex:divider];
    }
    JLShellLog([NSString stringWithFormat:@"initial widths applied (shell width %.0f)", width]);
}

@end
