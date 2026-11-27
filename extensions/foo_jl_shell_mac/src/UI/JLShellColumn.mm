//
//  JLShellColumn.mm
//  foo_jl_shell
//

#import "JLShellColumn.h"
#import "JLShellGapSplitView.h"
#import "JLShellHost.h"
#import "JLShellPages.h"
#import "JLShellPane.h"
#import "JLShellPanel.h"

#include "../Core/ShellGeometry.h"
#include "../Integration/ShellConfig.h"

#include <cmath>

static const NSTimeInterval kPaneAnimation = 0.2;
static const NSTimeInterval kHeightSaveDelay = 0.3;  // after the last divider drag step
static const CGFloat kToggleWidth = 28;
static const CGFloat kToggleHeight = 24;
static const CGFloat kToggleSymbolSize = 15;

/// Only a drag counts as the user sizing the pane: the window isn't being
/// resized and the mouse button is down in this app (as the controller's
/// remembered widths).
static BOOL JLShellIsDividerDrag(NSWindow* window) {
    return window && !window.inLiveResize && NSApp.isActive && (NSEvent.pressedMouseButtons & 1) != 0;
}

/// The column's root: transparent and flexible. Not a JLShellSlotView, so
/// the restyle walk (JLShellRestylePanels) goes on into the panels below.
@interface JLShellColumnView : NSView
@end

@implementation JLShellColumnView

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        JLShellMakeFlexible(self);
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

@end

/// The pane toggle. An SF Symbol's alignment insets (4 top, 3 bottom at
/// 15 pt) would grow the button's frame past 28 x 24 (found offscreen:
/// 28.5 x 30.5), and resetting the image's alignment rect doesn't help; the
/// frame is the alignment rect here.
@interface JLShellPaneToggle : NSButton
@end

@implementation JLShellPaneToggle

- (NSEdgeInsets)alignmentRectInsets {
    return NSEdgeInsetsZero;
}

@end

@implementation JLShellColumnViewController {
    NSArray<NSString*>* _paneElements;
    JLShellGapSplitViewController* _split;      // pages panel over the pane
    JLShellPanelViewController* _contentPanel;
    JLShellPagesViewController* _pages;
    JLShellPaneViewController* _pane;
    NSSplitViewItem* _pagesItem;
    NSSplitViewItem* _paneItem;
    NSButton* _toggle;
    BOOL _paneOpen;              // wanted state: remembered, and what the toggle shows
    BOOL _prepareRequested;      // the shell's window point has passed
    BOOL _panePrepared;          // the pane item has been sized
    BOOL _prepareRetryPending;
    BOOL _loggedCollapse;        // the first-build check, once per shell
    CGFloat _knownPaneHeight;    // the open pane's height before a drag
}

- (instancetype)initWithLook:(jlshell::Look)look paneElements:(NSArray<NSString*>*)paneElements {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _look = look;
        _paneElements = [paneElements copy] ?: @[];
        _paneOpen = jlshell_config::loadInt(jlshell::keys::kPaneOpen, 0) != 0;
        _toggle = [self makeToggle];
        [self syncToggle];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView {
    self.view = [[JLShellColumnView alloc] initWithFrame:NSMakeRect(0, 0, 480, 600)];
}

- (void)viewDidLoad {
    [super viewDidLoad];

    _split = [[JLShellGapSplitViewController alloc] initWithVertical:NO];  // stacked: pages above, pane below
    (void)_split.view;

    _contentPanel = [[JLShellPanelViewController alloc] initWithLook:_look];
    NSSplitViewItem* pagesItem = [NSSplitViewItem splitViewItemWithViewController:_contentPanel];
    pagesItem.minimumThickness = jlshell::kPagesMinHeight;
    pagesItem.holdingPriority = jlshell::kPagesHolding;
    [_split addSplitViewItem:pagesItem];
    _pagesItem = pagesItem;

    [self addChildViewController:_split];
    JLShellPinView(_split.view, self.view);

    if (_pages) [_contentPanel showChild:_pages];
    if (_paneElements.count) [self addPaneItem];

    // Pane divider drags (the remembered height).
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(splitDidResize:)
                                               name:NSSplitViewDidResizeSubviewsNotification
                                             object:_split.splitView];
}

- (void)viewDidLayout {
    [super viewDidLayout];
    // The window point came before the column had a height: size the pane
    // now, one turn later so the split isn't changed from inside its layout.
    if (!_prepareRequested || _panePrepared || !_paneItem || _prepareRetryPending) return;
    if (NSHeight(self.view.bounds) <= 0) return;
    _prepareRetryPending = YES;
    __weak JLShellColumnViewController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLShellColumnViewController* strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_prepareRetryPending = NO;
        [strongSelf preparePane];
    });
}

#pragma mark - Toggle

- (NSButton*)makeToggle {
    NSButton* toggle = [[JLShellPaneToggle alloc] initWithFrame:NSMakeRect(0, 0, kToggleWidth, kToggleHeight)];
    [toggle setButtonType:NSButtonTypePushOnPushOff];
    toggle.bordered = NO;
    NSImage* symbol = [NSImage imageWithSystemSymbolName:@"rectangle.bottomhalf.inset.filled" accessibilityDescription:nil]
                          ?: [NSImage imageWithSystemSymbolName:@"chart.bar" accessibilityDescription:nil];
    if (symbol) {
        NSImageSymbolConfiguration* config =
            [NSImageSymbolConfiguration configurationWithPointSize:kToggleSymbolSize weight:NSFontWeightRegular];
        toggle.image = [symbol imageWithSymbolConfiguration:config] ?: symbol;
        toggle.imagePosition = NSImageOnly;
        toggle.title = @"";
    } else {
        toggle.title = @"Vis";
    }
    toggle.target = self;
    toggle.action = @selector(togglePane:);
    // A push-on-push-off button is a toggle to accessibility, with its
    // on/off state as the value.
    toggle.accessibilityLabel = @"Visualisations";
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [toggle.widthAnchor constraintEqualToConstant:kToggleWidth],
        [toggle.heightAnchor constraintEqualToConstant:kToggleHeight],
    ]];
    return toggle;
}

- (void)syncToggle {
    _toggle.state = _paneOpen ? NSControlStateValueOn : NSControlStateValueOff;
    _toggle.contentTintColor = _paneOpen ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    _toggle.toolTip = _paneOpen ? @"Hide Visualisations" : @"Show Visualisations";
}

#pragma mark - Pages and look

- (void)showPages:(JLShellPagesViewController*)pages {
    JLShellPagesViewController* old = _pages;
    _pages = pages;
    if (old && old != pages) old.trailingAccessory = nil;  // the toggle leaves the old header
    pages.trailingAccessory = self.hasPane ? _toggle : nil;
    if (self.isViewLoaded) [_contentPanel showChild:pages];
}

- (void)setLook:(jlshell::Look)look {
    _look = look;
    _contentPanel.look = look;
    _pane.look = look;
}

#pragma mark - Pane

- (BOOL)hasPane {
    return _paneElements.count > 0;
}

- (void)setPaneElements:(NSArray<NSString*>*)paneElements {
    NSArray<NSString*>* elements = [paneElements copy] ?: @[];
    if ([elements isEqualToArray:_paneElements]) return;
    _paneElements = elements;
    if (self.isViewLoaded) {
        if (elements.count == 0) {
            [self removePaneItem];
        } else if (_paneItem) {
            _pane.elements = elements;
        } else {
            [self addPaneItem];
        }
    }
    _pages.trailingAccessory = self.hasPane ? _toggle : nil;
    [self syncToggle];
}

/// Created so that the first open is instant: the item goes in uncollapsed,
/// so its view loads and the visualisers are instantiated, then folds at
/// once, with nothing drawn in between. preparePane sizes it.
- (void)addPaneItem {
    _pane = [[JLShellPaneViewController alloc] initWithElements:_paneElements look:_look];
    NSSplitViewItem* item = [NSSplitViewItem splitViewItemWithViewController:_pane];
    item.minimumThickness = jlshell::kPaneMinHeight;
    item.holdingPriority = jlshell::kPaneHolding;
    item.canCollapse = NO;  // a drag never folds it; only the toggle does
    // The window keeps its size while the pane fits within the pages'
    // minimum; otherwise AppKit breaks the preference (NSSplitViewItem.h).
    item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    [_split addSplitViewItem:item];
    item.collapsed = YES;
    _paneItem = item;
    _panePrepared = NO;
    if (_prepareRequested) [self preparePane];
}

- (void)removePaneItem {
    if (!_paneItem) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(savePaneHeight) object:nil];
    [_pane tearDown];  // each visualiser leaves the window first, while still a child
    [_split removeSplitViewItem:_paneItem];
    _paneItem = nil;
    _pane = nil;
    _panePrepared = NO;
}

- (void)preparePane {
    _prepareRequested = YES;
    if (!_paneItem || _panePrepared || !self.isViewLoaded) return;
    NSWindow* window = self.view.window;
    if (!window) return;
    // Measure at the real height: the turn after reaching the window can
    // come before the window's first layout pass.
    [window layoutIfNeeded];
    NSSplitView* splitView = _split.splitView;
    const CGFloat column = NSHeight(splitView.bounds);
    if (column <= 0) return;  // viewDidLayout tries again
    _panePrepared = YES;

    // Too short for the pages and the pane at their minimums: unfolding now
    // would make AppKit grow the window (found offscreen: 400 -> 524 pt).
    // A folded pane stays as it is; its first open is sized by the safety
    // net in paneFoldDidEnd.
    if (!_paneOpen && !jlshell::columnHoldsPane(column)) {
        JLShellLog([NSString stringWithFormat:@"pane: folded; the %.0f pt column is too short to size it now (%@)",
                    column, [_paneElements componentsJoinedByString:@", "]]);
        [self logCollapsed];
        return;
    }

    // One synchronous block, nothing drawn in between: unfold, size, fold
    // again unless it was left open. AppKit restores this height on the
    // next unfold.
    _paneItem.collapsed = NO;
    [splitView layoutSubtreeIfNeeded];
    const CGFloat height = [self wantedPaneHeight];
    [self setPaneHeight:height];
    if (!_paneOpen) {
        _paneItem.collapsed = YES;
    } else {
        _knownPaneHeight = [self currentPaneHeight];
    }
    [self syncToggle];
    JLShellLog([NSString stringWithFormat:@"pane: %@ at %.0f pt of a %.0f pt column (%@)",
                _paneOpen ? @"open" : @"folded, opens", height, column,
                [_paneElements componentsJoinedByString:@", "]]);
    if (!_paneOpen) [self logCollapsed];
}

- (BOOL)isPaneOpen {
    return _paneOpen;
}

- (IBAction)togglePane:(id)sender {
    if (!_paneItem) {
        [self syncToggle];
        return;
    }
    if (!_panePrepared) [self preparePane];
    const BOOL open = !_paneOpen;
    _paneOpen = open;
    [self syncToggle];
    if (open) [self refitFoldedPane];

    NSSplitViewItem* item = _paneItem;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || !self.view.window) {
        item.collapsed = !open;
        [_split.splitView layoutSubtreeIfNeeded];
        [self paneFoldDidEnd:open];
    } else {
        __weak JLShellColumnViewController* weakSelf = self;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
            context.duration = kPaneAnimation;
            item.animator.collapsed = !open;
        } completionHandler:^{
            [weakSelf paneFoldDidEnd:open];
        }];
    }
    jlshell_config::saveInt(jlshell::keys::kPaneOpen, open ? 1 : 0);
    JLShellLog(open ? @"pane: open" : @"pane: folded");
}

/// AppKit unfolds the pane at the height it had when it folded. When the
/// column has got shorter since (a preset switch, a smaller window, leaving
/// full screen) and that height no longer leaves the pages their minimum,
/// AppKit grows the window by the pane's whole height instead (found
/// offscreen: 720 -> 1022 pt). So the folded pane is sized to the current
/// column first, in one synchronous block with nothing drawn: the pages'
/// minimum let go so the unfold can't grow the window either (it does with
/// the minimum kept: 440 -> 748 pt), the pane sized, the minimum back, the
/// pane folded again. The animated unfold then restores the fitted height.
- (void)refitFoldedPane {
    if (!_paneItem || !_paneItem.collapsed || !_pagesItem) return;
    NSSplitView* splitView = _split.splitView;
    const CGFloat column = NSHeight(splitView.bounds);
    const CGFloat restored = [self currentPaneHeight];
    if (!jlshell::paneNeedsRefit(restored, column)) return;
    const CGFloat height = [self wantedPaneHeight];
    _pagesItem.minimumThickness = 0;
    _paneItem.collapsed = NO;
    [splitView layoutSubtreeIfNeeded];
    [self setPaneHeight:height];
    _pagesItem.minimumThickness = jlshell::kPagesMinHeight;
    [splitView layoutSubtreeIfNeeded];
    _paneItem.collapsed = YES;
    [splitView layoutSubtreeIfNeeded];
    JLShellLog([NSString stringWithFormat:@"pane: refitted from %.0f to %.0f pt for a %.0f pt column", restored, height,
                column]);
}

- (void)paneFoldDidEnd:(BOOL)open {
    if (open != _paneOpen || !_paneItem) return;  // toggled again meanwhile, or removed
    if (open) {
        // Safety net only: AppKit restores the last height, and the column
        // may have changed while the pane was folded (a height that no
        // longer fits was refitted before the unfold).
        const CGFloat wanted = [self wantedPaneHeight];
        if (fabs([self currentPaneHeight] - wanted) > 1) [self setPaneHeight:wanted];
        _knownPaneHeight = [self currentPaneHeight];
    } else {
        [self logCollapsed];
    }
}

/// The first-build check: a folded pane must keep its visualisers in the
/// window, hidden, or they would drop their streams (expected yes/yes).
- (void)logCollapsed {
    if (_loggedCollapse || !_paneItem) return;
    _loggedCollapse = YES;
    NSView* visualiser = _pane.firstVisualiserView;
    JLShellLog([NSString stringWithFormat:@"pane: collapsed; visualiser window=%@ hidden=%@",
                visualiser.window ? @"yes" : @"no", visualiser.isHiddenOrHasHiddenAncestor ? @"yes" : @"no"]);
}

#pragma mark - Height

/// The remembered height, or half the column, fitted to the column.
- (CGFloat)wantedPaneHeight {
    const CGFloat column = NSHeight(_split.splitView.bounds);
    return jlshell::paneHeight(jlshell_config::loadInt(jlshell::keys::kPaneHeight, 0), column);
}

/// The split view's arranged subview that holds the pane.
- (nullable NSView*)paneArrangedView {
    if (!_pane.viewLoaded) return nil;
    NSView* view = _pane.view;
    for (NSView* arranged in _split.splitView.arrangedSubviews) {
        if (view == arranged || [view isDescendantOf:arranged]) return arranged;
    }
    return nil;
}

- (CGFloat)currentPaneHeight {
    return NSHeight([self paneArrangedView].frame);
}

/// Through the divider: the pages get what the pane and the gap leave.
- (void)setPaneHeight:(CGFloat)height {
    NSSplitView* splitView = _split.splitView;
    [splitView setPosition:NSHeight(splitView.bounds) - splitView.dividerThickness - height ofDividerAtIndex:0];
}

- (void)splitDidResize:(NSNotification*)notification {
    if (!_paneItem || _paneItem.collapsed || !_panePrepared) return;
    const CGFloat height = [self currentPaneHeight];
    if (!JLShellIsDividerDrag(self.view.window)) {
        _knownPaneHeight = height;  // the window, an animation or setPosition
        return;
    }
    // A side's divider drag changes the column's width, not the pane's height.
    if (fabs(height - _knownPaneHeight) < 0.5) return;
    // Default run loop mode: fires once the drag has ended.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(savePaneHeight) object:nil];
    [self performSelector:@selector(savePaneHeight) withObject:nil afterDelay:kHeightSaveDelay];
}

- (void)savePaneHeight {
    if (!_paneItem || _paneItem.collapsed) return;
    const CGFloat height = [self currentPaneHeight];
    _knownPaneHeight = height;
    const long long stored = llround(height);
    if (stored <= 0 || stored == jlshell_config::loadInt(jlshell::keys::kPaneHeight, 0)) return;
    jlshell_config::saveInt(jlshell::keys::kPaneHeight, stored);
    JLShellLog([NSString stringWithFormat:@"pane height remembered: %lld", stored]);
}

@end
