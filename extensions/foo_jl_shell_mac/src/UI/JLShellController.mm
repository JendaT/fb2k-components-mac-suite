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

#include "../Core/ShellLayoutParams.h"
#include "../Core/ShellPlan.h"
#include "../Core/ShellSettings.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/ShellConfig.h"
#include "../Integration/ShellGuids.h"

// Geometry policy (docs/design/2026-10-30-jl-shell.md, section 4.2).
static const CGFloat kSidebarMin = 200, kSidebarMax = 320, kSidebarInitial = 240;
static const CGFloat kInspectorMin = 220, kInspectorMax = 380, kInspectorInitial = 280;
static const CGFloat kContentMin = 320;
static const NSLayoutPriority kSideHolding = 260;   // sidebar and inspector keep their width...
static const NSLayoutPriority kContentHolding = 250; // ...so window resizing goes to the content
static const CGFloat kTransportHeight = 56, kTransportControlsWidth = 240, kTransportMargin = 12;
static const NSTimeInterval kSideAnimation = 0.2;

#pragma mark - Helpers

static NSString* JLShellString(const std::string& text) {
    return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

/// The layout parameters as plain strings; anything that is not a string
/// key with a string value is skipped.
static std::map<std::string, std::string> JLShellParameterMap(NSDictionary* params) {
    std::map<std::string, std::string> map;
    if (![params isKindOfClass:[NSDictionary class]]) return map;
    for (id key in params) {
        id value = params[key];
        if (![key isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]]) continue;
        const char* k = [(NSString*)key UTF8String];
        const char* v = [(NSString*)value UTF8String];
        if (k && v) map[k] = v;
    }
    return map;
}

static std::function<bool(const std::string&)> JLShellResolver(void) {
    return [](const std::string& name) {
        NSString* text = [NSString stringWithUTF8String:name.c_str()];
        return text != nil && JLShellElementResolves(text);
    };
}

static NSString* JLShellRegionText(const std::optional<jlshell::Region>& region) {
    return region ? JLShellString(region->element) : @"none";
}

static void JLShellShowPreferences(void) {
    try {
        auto ui = ui_control::get();
        if (ui.is_valid()) ui->show_preferences(g_guid_jl_shell_prefs_page);
    } catch (...) {
        JLShellLog(@"could not open Preferences");
        return;
    }
    // Already open behind other windows: show_preferences switches the page
    // but leaves the window there (found in Waveform Seekbar), so bring it forward.
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSWindow* window in NSApp.windows) {
            if (window.isVisible &&
                [window.title rangeOfString:@"Preferences" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [window makeKeyAndOrderFront:nil];
                break;
            }
        }
    });
}

#pragma mark - Root view

@protocol JLShellRootViewDelegate <NSObject>
- (void)shellRootViewDidMoveToWindow:(NSWindow*)window;
@end

/// Root view: reports window resizes to the frame meter, offers the shell
/// menu on a right-click nothing else handles and, when asked, switches the
/// host window to a full-bleed titlebar, restoring it when the shell leaves
/// the window or full-bleed is turned off.
@interface JLShellRootView : NSView
@property (nonatomic, weak, nullable) id<JLShellRootViewDelegate> delegate;
@property (nonatomic, strong, nullable) JLShellFrameMeter* meter;
@property (nonatomic) BOOL fullBleed;
@property (nonatomic) BOOL showsShellMenu;
- (void)applyChrome;
- (void)restoreChrome;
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

- (NSMenu*)menuForEvent:(NSEvent*)event {
    if (!self.showsShellMenu) return [super menuForEvent:event];
    NSMenu* menu = [[NSMenu alloc] initWithTitle:@"JL Shell"];
    NSMenuItem* item = [menu addItemWithTitle:@"JL Shell Preferences…"
                                       action:@selector(showShellPreferences:)
                                keyEquivalent:@""];
    item.target = self;
    return menu;
}

- (void)showShellPreferences:(id)sender {
    JLShellShowPreferences();
}

@end

#pragma mark - Content

/// The content split item's controller. A split item's controller can't be
/// replaced while the item is in the split (NSSplitViewItem.h), so the pages
/// live one level down and are swapped here.
@interface JLShellContentViewController : NSViewController
- (void)showPages:(nullable JLShellPagesViewController*)pages;
@end

@implementation JLShellContentViewController {
    JLShellPagesViewController* _pages;
}

- (void)loadView {
    self.view = [[JLShellSlotView alloc] initWithFrame:NSMakeRect(0, 0, 480, 400)];
}

- (void)showPages:(JLShellPagesViewController*)pages {
    JLShellPagesViewController* old = _pages;
    _pages = pages;
    if (old) {
        [old.view removeFromSuperview];  // disappear callbacks while still a child
        [old removeFromParentViewController];
    }
    if (pages) {
        [self addChildViewController:pages];
        JLShellPinView(pages.view, self.view);
    }
}

@end

#pragma mark - Controller

@interface JLShellController () <JLShellRootViewDelegate>
@end

@implementation JLShellController {
    NSDictionary<NSString*, NSString*>* _params;
    jlshell::LayoutParams _layout;
    jlshell::ShellPlan _plan;     // what is built
    jlshell::Preset _preset;      // for log lines; the plan holds the result
    NSSplitViewController* _split;
    NSSplitViewItem* _sidebarItem;
    NSSplitViewItem* _inspectorItem;
    JLShellContentViewController* _content;
    JLShellTransportViewController* _band;
    NSLayoutConstraint* _splitBottom;
    JLShellFrameMeter* _meter;
    BOOL _appliedInitialWidths;
    BOOL _applyPending;
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)parameters {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _params = [parameters isKindOfClass:[NSDictionary class]] ? [parameters copy] : @{};
        _layout = jlshell::parseLayoutParams(JLShellParameterMap(_params));
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView {
    JLShellRootView* root = [[JLShellRootView alloc] initWithFrame:NSMakeRect(0, 0, 1100, 720)];
    root.delegate = self;
    // In tabs mode the shell is one element among others: it never touches
    // the window, and no Preferences apply to it.
    root.showsShellMenu = !_layout.tabs;
    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    JLShellRootView* root = (JLShellRootView*)self.view;

    // Tabs mode reads no Preferences (D347).
    const jlshell::ShellSettings settings = _layout.tabs ? jlshell::ShellSettings() : jlshell_config::loadSettings();
    _preset = settings.preset;
    _plan = jlshell::makePlan(settings, _layout, JLShellResolver());
    root.fullBleed = _plan.fullBleed;

    if (_plan.meter) {
        JLShellEnableFileLog();
        static dispatch_once_t censusOnce;
        dispatch_once(&censusOnce, ^{
            JLShellLogElementCensus();
        });
    }
    [self logStart];

    [self buildSplit];
    [self buildBandForPlan:_plan];

    // --- Frame meter (meter=1) ----------------------------------------------
    if (_plan.meter) {
        _meter = [[JLShellFrameMeter alloc] initWithView:root];
        root.meter = _meter;
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(splitDidResize:)
                                                   name:NSSplitViewDidResizeSubviewsNotification
                                                 object:_split.splitView];
    }

    if (!_plan.tabs) {
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(settingsChanged:)
                                                   name:JLShellSettingsChangedNotification
                                                 object:nil];
    }
}

- (void)logStart {
    NSMutableArray<NSString*>* pages = [NSMutableArray array];
    for (const jlshell::Region& page : _plan.pages) [pages addObject:JLShellString(page.element)];
    NSString* mode = _plan.tabs ? @"tabs mode"
                                : [NSString stringWithFormat:@"window mode, preset=%s", jlshell::presetToStored(_preset)];
    JLShellLog([NSString stringWithFormat:@"%s starting (%@): sidebar=%@%@ pages=%@ inspector=%@%@ controls=%@ seekbar=%@ full-bleed=%@ meter=%@",
                SHELL_VERSION, mode,
                JLShellRegionText(_plan.sidebar), (_plan.sidebar && !_plan.sidebarShown) ? @" (hidden)" : @"",
                pages.count ? [pages componentsJoinedByString:@","] : @"none",
                JLShellRegionText(_plan.inspector), (_plan.inspector && !_plan.inspectorShown) ? @" (hidden)" : @"",
                JLShellRegionText(_plan.controls), JLShellRegionText(_plan.seekbar),
                _plan.fullBleed ? @"on" : @"off", _plan.meter ? @"on" : @"off"]);

    if (_plan.meter) {
        // What the core actually passes (user keys only, or more?).
        NSMutableArray<NSString*>* keys = [NSMutableArray array];
        for (id key in _params) {
            if ([key isKindOfClass:[NSString class]]) [keys addObject:key];
        }
        NSMutableArray<NSString*>* pairs = [NSMutableArray array];
        for (NSString* key in [keys sortedArrayUsingSelector:@selector(compare:)]) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@", key, _params[key]]];
        }
        JLShellLog([NSString stringWithFormat:@"layout parameters received: %@",
                    pairs.count ? [pairs componentsJoinedByString:@" "] : @"none"]);
    }

    if (!_plan.tabs) {
        if (_layout.chromeGiven) JLShellLog(@"chrome= is ignored; full-bleed is in Preferences");
        if (_preset != jlshell::Preset::LayoutLine && jlshell::hasRegionKeys(_layout)) {
            JLShellLog(@"layout line region settings ignored: preset is not From the layout line");
        }
    }

    if (!_plan.leftOut.empty()) {
        NSMutableArray<NSString*>* names = [NSMutableArray array];
        for (const std::string& name : _plan.leftOut) [names addObject:JLShellString(name)];
        JLShellLog([NSString stringWithFormat:@"left out (not installed): %@", [names componentsJoinedByString:@", "]]);
    }
}

#pragma mark - Building

- (void)buildSplit {
    NSView* root = self.view;

    _split = [[NSSplitViewController alloc] init];
    (void)_split.view;                // load first so the split view exists
    _split.splitView.vertical = YES;  // side by side

    if (_plan.sidebar) {
        _sidebarItem = [self sideItemFor:*_plan.sidebar inspector:NO shown:_plan.sidebarShown];
        [_split addSplitViewItem:_sidebarItem];
    }

    _content = [[JLShellContentViewController alloc] initWithNibName:nil bundle:nil];
    [_content showPages:[self pagesForPlan:_plan]];
    NSSplitViewItem* contentItem = [NSSplitViewItem splitViewItemWithViewController:_content];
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

    if (_plan.inspector) {
        _inspectorItem = [self sideItemFor:*_plan.inspector inspector:YES shown:_plan.inspectorShown];
        [_split addSplitViewItem:_inspectorItem];
    }

    [self addChildViewController:_split];
    NSView* splitView = _split.view;
    splitView.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:splitView];
    NSArray<NSLayoutConstraint*>* edges = @[
        [splitView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [splitView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [splitView.topAnchor constraintEqualToAnchor:root.topAnchor],
    ];
    for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:edges];
}

- (NSSplitViewItem*)sideItemFor:(const jlshell::Region&)region inspector:(BOOL)inspector shown:(BOOL)shown {
    JLShellSlotViewController* slot =
        [[JLShellSlotViewController alloc] initWithElementName:JLShellString(region.element)
                                                          slot:inspector ? @"inspector" : @"sidebar"];
    NSSplitViewItem* item = inspector ? [NSSplitViewItem inspectorWithViewController:slot]
                                      : [NSSplitViewItem sidebarWithViewController:slot];
    item.minimumThickness = inspector ? kInspectorMin : kSidebarMin;
    item.maximumThickness = inspector ? kInspectorMax : kSidebarMax;
    item.holdingPriority = kSideHolding;
    // Only Preferences hide a side; a divider drag never collapses one.
    item.canCollapse = NO;
    // The window keeps its size while the side fits within its siblings'
    // minimums; otherwise AppKit breaks the preference (NSSplitViewItem.h).
    item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    // Collapsed before it is added: its view, and so the element, loads only
    // when the side is first shown (NSSplitViewItem.h).
    item.collapsed = !shown;
    return item;
}

- (JLShellPagesViewController*)pagesForPlan:(const jlshell::ShellPlan&)plan {
    NSMutableArray<NSString*>* elements = [NSMutableArray array];
    for (const jlshell::Region& page : plan.pages) [elements addObject:JLShellString(page.element)];
    NSMutableArray<NSString*>* titles = [NSMutableArray array];
    for (const std::string& title : plan.titles) [titles addObject:JLShellString(title)];
    return [[JLShellPagesViewController alloc] initWithPageElements:elements titles:titles diagnostics:plan.meter];
}

/// Tears down the bar, then builds it for `plan` in the same turn. The split's
/// bottom follows: above the bar, or the root's bottom when there is none.
- (void)buildBandForPlan:(const jlshell::ShellPlan&)plan {
    NSView* root = self.view;
    NSView* splitView = _split.view;

    if (_splitBottom) {
        _splitBottom.active = NO;
        _splitBottom = nil;
    }
    if (_band) {
        [_band.view removeFromSuperview];  // disappear callbacks while still a child
        [_band removeFromParentViewController];
        _band = nil;
    }

    // Interim until the top band exists (P11-8): every band region goes in
    // the bottom bar, the 0.2.0 transport.
    NSString* controls = plan.controls ? JLShellString(plan.controls->element) : nil;
    NSString* seekbar = plan.seekbar ? JLShellString(plan.seekbar->element) : nil;
    if (controls || seekbar) {
        _band = [[JLShellTransportViewController alloc] initWithControls:controls
                                                                 seekbar:seekbar
                                                           controlsWidth:kTransportControlsWidth
                                                                  height:kTransportHeight];
        [self addChildViewController:_band];
        NSView* bar = _band.view;
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:bar];
        // These go with the bar when it is removed.
        NSArray<NSLayoutConstraint*>* constraints = @[
            [bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kTransportMargin],
            [bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-kTransportMargin],
            [bar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-kTransportMargin],
            [bar.heightAnchor constraintEqualToConstant:kTransportHeight],
        ];
        for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
        [NSLayoutConstraint activateConstraints:constraints];
        _splitBottom = [splitView.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-kTransportMargin];
    } else {
        _splitBottom = [splitView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor];
    }
    _splitBottom.priority = 999;
    _splitBottom.active = YES;
}

#pragma mark - Live apply

- (void)settingsChanged:(NSNotification*)notification {
    if (_applyPending) return;
    _applyPending = YES;
    // Once per run loop turn, and outside the Preferences page's action.
    __weak JLShellController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf applySettings];
    });
}

- (void)applySettings {
    _applyPending = NO;
    if (_plan.tabs || !_split) return;

    const jlshell::ShellSettings settings = jlshell_config::loadSettings();
    const jlshell::ShellPlan target = jlshell::makePlan(settings, _layout, JLShellResolver());
    const unsigned changes = jlshell::diff(_plan, target);

    // Apply order: Chrome, Restyle, Sidebar, Inspector, Pages, Band, Pane.
    if (changes & jlshell::Chrome) [self applyFullBleed:target.fullBleed];
    // Restyle: the look (Glass or Solid) arrives with P11-9.
    if (changes & (jlshell::SidebarShown | jlshell::SidebarElement)) {
        [self applySide:NO target:target elementChanged:(changes & jlshell::SidebarElement) != 0];
    }
    if (changes & (jlshell::InspectorShown | jlshell::InspectorElement)) {
        [self applySide:YES target:target elementChanged:(changes & jlshell::InspectorElement) != 0];
    }
    if (changes & jlshell::Pages) [_content showPages:[self pagesForPlan:target]];
    // Interim: an edge-only change moves nothing until the top band exists (P11-8).
    if ((changes & jlshell::Band) && (_plan.controls != target.controls || _plan.seekbar != target.seekbar)) {
        [self buildBandForPlan:target];
    }
    // Pane: the visualisation pane arrives with P11-10.

    _plan = target;
    _preset = settings.preset;
    JLShellLog([NSString stringWithFormat:@"apply: %s (preset=%s look=%s full-bleed=%@)",
                jlshell::describeChanges(changes).c_str(), jlshell::presetToStored(settings.preset),
                jlshell::lookToStored(target.look), target.fullBleed ? @"on" : @"off"]);
}

- (void)applyFullBleed:(BOOL)on {
    JLShellRootView* root = (JLShellRootView*)self.view;
    root.fullBleed = on;
    if (on) {
        [root applyChrome];
    } else {
        [root restoreChrome];
    }
}

- (void)applySide:(BOOL)inspector target:(const jlshell::ShellPlan&)target elementChanged:(BOOL)elementChanged {
    const std::optional<jlshell::Region>& region = inspector ? target.inspector : target.sidebar;
    const BOOL shown = inspector ? target.inspectorShown : target.sidebarShown;
    NSSplitViewItem* item = inspector ? _inspectorItem : _sidebarItem;

    if (!elementChanged) {
        [self setSideItem:item shown:shown];
        return;
    }

    // Another element (only between a preset and the layout line): a new item
    // in the same place, collapsed per `shown`, at the old width.
    CGFloat width = inspector ? kInspectorInitial : kSidebarInitial;
    if (item) {
        if (!item.collapsed && item.viewController.viewLoaded) width = NSWidth(item.viewController.view.frame);
        if ([item.viewController isKindOfClass:[JLShellSlotViewController class]]) {
            [(JLShellSlotViewController*)item.viewController tearDown];
        }
        [_split removeSplitViewItem:item];
        item = nil;
    }
    if (region) {
        item = [self sideItemFor:*region inspector:inspector shown:shown];
        [_split insertSplitViewItem:item atIndex:inspector ? (NSInteger)_split.splitViewItems.count : 0];
        if (shown) {
            // One turn later, once the split has laid the new item out.
            __weak JLShellController* weakSelf = self;
            __weak NSSplitViewItem* weakItem = item;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf setWidth:width ofSideItem:weakItem];
            });
        }
    }
    if (inspector) {
        _inspectorItem = item;
    } else {
        _sidebarItem = item;
    }
}

/// Collapses or uncollapses a side, animated unless Reduce Motion is on.
- (void)setSideItem:(NSSplitViewItem*)item shown:(BOOL)shown {
    if (!item || item.collapsed == !shown) return;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        item.collapsed = !shown;
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
        context.duration = kSideAnimation;
        item.animator.collapsed = !shown;
    } completionHandler:nil];
}

/// Sets a shown side's width through its divider: the first item's right
/// divider, or the last item's left one.
- (void)setWidth:(CGFloat)width ofSideItem:(nullable NSSplitViewItem*)item {
    if (!item || item.collapsed) return;
    NSArray<NSSplitViewItem*>* items = _split.splitViewItems;
    const NSUInteger index = [items indexOfObject:item];
    if (index == NSNotFound || items.count < 2) return;
    NSSplitView* splitView = _split.splitView;
    if (index == 0) {
        [splitView setPosition:width ofDividerAtIndex:0];
    } else if (index == items.count - 1) {
        [splitView setPosition:NSWidth(splitView.bounds) - width - splitView.dividerThickness
              ofDividerAtIndex:(NSInteger)index - 1];
    }
}

#pragma mark - Diagnostics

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
    const BOOL sidebar = _sidebarItem && !_sidebarItem.collapsed;
    const BOOL inspector = _inspectorItem && !_inspectorItem.collapsed;
    // Too narrow for the defaults: leave NSSplitViewController's own sizing.
    if (width < (sidebar ? kSidebarInitial : 0) + kContentMin + (inspector ? kInspectorInitial : 0)) return;
    _appliedInitialWidths = YES;

    if (sidebar) [self setWidth:kSidebarInitial ofSideItem:_sidebarItem];
    if (inspector) [self setWidth:kInspectorInitial ofSideItem:_inspectorItem];
    JLShellLog([NSString stringWithFormat:@"initial widths applied (shell width %.0f)", width]);
}

@end
