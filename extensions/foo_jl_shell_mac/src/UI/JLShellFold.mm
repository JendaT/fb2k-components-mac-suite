//
//  JLShellFold.mm
//  foo_jl_shell
//

#import "JLShellFold.h"
#import "JLShellTheme.h"
#import "JLShellGapSplitView.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellTransport.h"

#include "shell/ShellGeometry.h"
#include "shell/fb2k/ShellContext.h"

#include <cmath>
#include <string>

static const NSTimeInterval kFoldAnimation = 0.2;
static const NSTimeInterval kHeightSaveDelay = 0.3;  // after the last divider drag step
static const CGFloat kToggleWidth = 28;
static const CGFloat kToggleHeight = 24;
static const CGFloat kToggleSymbolSize = 15;

/// Only a drag counts as the user sizing the bottom: the window isn't being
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

/// An SF Symbol's alignment insets (4 top, 3 bottom at 15 pt) would grow the
/// button's frame past 28 x 24 (found offscreen: 28.5 x 30.5), and resetting
/// the image's alignment rect doesn't help; the frame is the alignment rect
/// here.
@implementation JLShellFoldToggle

- (void)useSymbol:(NSString*)name {
    NSImage* image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
                     ?: [NSImage imageWithSystemSymbolName:@"rectangle.bottomhalf.inset.filled" accessibilityDescription:nil];
    NSImageSymbolConfiguration* config =
        [NSImageSymbolConfiguration configurationWithPointSize:kToggleSymbolSize weight:NSFontWeightMedium];
    self.image = [image imageWithSymbolConfiguration:config] ?: image;
    self.imagePosition = NSImageOnly;
    self.title = @"";
}

- (void)drawRect:(NSRect)dirtyRect {
    if (self.state == NSControlStateValueOn || self.highlighted) {
        JLShellDrawButtonWell(self.bounds, NSColor.controlAccentColor, 7, YES);
    }
    [super drawRect:dirtyRect];
}

- (NSEdgeInsets)alignmentRectInsets {
    return NSEdgeInsetsZero;
}

- (nullable NSMenu*)toggleMenu {
    return self.offersPaneMenu ? JLShellPaneMenuFor(self) : JLShellMenuFor(self);
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    return [self toggleMenu] ?: [super menuForEvent:event];
}

- (BOOL)accessibilityPerformShowMenu {
    NSMenu* menu = [self toggleMenu];
    if (!menu) return NO;
    const NSPoint below = NSMakePoint(0, self.isFlipped ? NSHeight(self.bounds) : 0);
    [menu popUpMenuPositioningItem:nil atLocation:below inView:self];
    return YES;
}

@end

@implementation JLShellFoldViewController {
    std::string _openKey;
    std::string _heightKey;
    NSString* _logName;
    JLShellGapSplitViewController* _split;  // top over bottom
    NSViewController* _bottom;
    NSSplitViewItem* _topItem;
    NSSplitViewItem* _bottomItem;
    BOOL _prepareRequested;      // the shell's window point has passed
    BOOL _prepared;              // the bottom item has been sized
    BOOL _prepareRetryPending;
    BOOL _loggedCollapse;        // the first-fold hook, once per controller
    BOOL _minimumsLowered;       // open in a column too short for the usual minimums
    BOOL _minimumsRestorePending;
    CGFloat _knownHeight;        // the open bottom's height before a drag
    NSUInteger _toggleCount;     // which toggle an animation's completion belongs to
    NSLayoutConstraint* _splitBottom;  // to the root's bottom, or kGap above the footer
}

- (instancetype)initWithOpenKey:(const char*)openKey heightKey:(const char*)heightKey logName:(NSString*)logName {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _openKey = openKey ? openKey : "";
        _heightKey = heightKey ? heightKey : "";
        _logName = [logName copy] ?: @"fold";
        _open = jl::shell::config().loadInt(_openKey.c_str(), 0) != 0;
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

    _split = [[JLShellGapSplitViewController alloc] initWithVertical:NO];  // stacked: top above, bottom below
    (void)_split.view;

    NSSplitViewItem* topItem = [NSSplitViewItem splitViewItemWithViewController:[self topController]];
    topItem.minimumThickness = jl::shell::kPagesMinHeight;
    topItem.holdingPriority = jl::shell::kPagesHolding;
    [_split addSplitViewItem:topItem];
    _topItem = topItem;

    [self addChildViewController:_split];
    // Pinned on all four sides; the bottom moves above the controls' footer
    // while the column holds it (footerBand).
    NSView* root = self.view;
    NSView* splitView = _split.view;
    splitView.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:splitView];
    _splitBottom = [splitView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor];
    NSArray<NSLayoutConstraint*>* edges = @[
        [splitView.topAnchor constraintEqualToAnchor:root.topAnchor],
        [splitView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [splitView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        _splitBottom,
    ];
    for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:edges];

    // Divider drags (the remembered height).
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(splitDidResize:)
                                               name:NSSplitViewDidResizeSubviewsNotification
                                             object:_split.splitView];
}

- (void)viewDidLayout {
    [super viewDidLayout];
    // The window point came before the column had a height: size the bottom
    // now, one turn later so the split isn't changed from inside its layout.
    if (!_prepareRequested || _prepared || !_bottomItem || _prepareRetryPending) return;
    if (NSHeight(self.view.bounds) <= 0) return;
    _prepareRetryPending = YES;
    __weak JLShellFoldViewController* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        JLShellFoldViewController* strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_prepareRetryPending = NO;
        [strongSelf prepareFold];
    });
}

#pragma mark - Toggle

- (JLShellFoldToggle*)makeToggle {
    JLShellFoldToggle* toggle = [[JLShellFoldToggle alloc] initWithFrame:NSMakeRect(0, 0, kToggleWidth, kToggleHeight)];
    [toggle setButtonType:NSButtonTypePushOnPushOff];
    toggle.bordered = NO;
    [toggle useSymbol:@"waveform"];
    // The well and tint show the state. Keep native button tracking and AX.
    ((NSButtonCell*)toggle.cell).showsStateBy = NSNoCellMask;
    toggle.target = self;
    toggle.action = @selector(toggleFold:);
    // A push-on-push-off button is a toggle to accessibility, with its
    // on/off state as the value. The subclass sets the label.
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [toggle.widthAnchor constraintEqualToConstant:kToggleWidth],
        [toggle.heightAnchor constraintEqualToConstant:kToggleHeight],
    ]];
    return toggle;
}

- (void)syncToggle {
    _toggle.state = _open ? NSControlStateValueOn : NSControlStateValueOff;
    _toggle.contentTintColor = _open ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    _toggle.toolTip = _open ? _hideTip : _showTip;
    _toggle.needsDisplay = YES;
}

- (void)setShowTip:(NSString*)showTip {
    _showTip = [showTip copy];
    [self syncToggle];
}

- (void)setHideTip:(NSString*)hideTip {
    _hideTip = [hideTip copy];
    [self syncToggle];
}

#pragma mark - Bottom

- (BOOL)hasBottom {
    return _bottomItem != nil;
}

- (void)setBottomController:(NSViewController*)bottom {
    if (!self.isViewLoaded) return;
    if (!bottom) {
        if (!_bottomItem) return;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveFoldHeight) object:nil];
        [_split removeSplitViewItem:_bottomItem];
        _bottomItem = nil;
        _bottom = nil;
        _prepared = NO;
        [self notifyDidChange];
        return;
    }
    if (_bottomItem) return;  // replacing isn't supported (see the header)

    // The item goes in uncollapsed, so its view loads, then folds at once,
    // with nothing drawn in between; prepareFold sizes it. Loading creates
    // what the bottom creates up front: the pane's visualisers (so its first
    // open is instant with versions that keep their stream while hidden), but
    // no drawer tab (lazy pages wait for foldWillOpen).
    _bottom = bottom;
    NSSplitViewItem* item = [NSSplitViewItem splitViewItemWithViewController:bottom];
    item.minimumThickness = jl::shell::kPaneMinHeight;
    item.holdingPriority = jl::shell::kPaneHolding;
    item.canCollapse = NO;  // a drag never folds it; only the toggle does
    // The top gives way when the bottom unfolds. AppKit drops this
    // preference and grows the window when the height it restores doesn't
    // fit (NSSplitViewItem.h), so every unfold goes through unfoldAt:.
    item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    [_split addSplitViewItem:item];
    item.collapsed = YES;
    _bottomItem = item;
    _prepared = NO;
    if (_prepareRequested) [self prepareFold];
    [self notifyDidChange];
}

- (void)prepareFold {
    _prepareRequested = YES;
    if (!_bottomItem || _prepared || !self.isViewLoaded) return;
    NSWindow* window = self.view.window;
    if (!window) return;
    // Measure at the real height: the turn after reaching the window can
    // come before the window's first layout pass.
    [window layoutIfNeeded];
    const CGFloat column = NSHeight(_split.splitView.bounds);
    if (column <= 0) return;  // viewDidLayout tries again
    _prepared = YES;

    // One synchronous block, nothing drawn in between: unfold at the wanted
    // height, then fold again unless it was left open. AppKit restores this
    // height on the next unfold.
    const CGFloat height = [self wantedHeight];
    if (_open && [self respondsToSelector:@selector(foldWillOpen)]) [self foldWillOpen];
    [self unfoldAt:height];
    if (!_open) {
        _bottomItem.collapsed = YES;
        [_split.splitView layoutSubtreeIfNeeded];
        [self restoreUsualMinimums];
    } else {
        _knownHeight = [self currentHeight];
    }
    [self syncToggle];
    NSString* detail = [self respondsToSelector:@selector(foldLogDetail)] ? [self foldLogDetail] : nil;
    JLShellLog([NSString stringWithFormat:@"%@: %@ at %.0f pt of a %.0f pt column%@", _logName,
                _open ? @"open" : @"folded, opens", height, column,
                detail ? [NSString stringWithFormat:@" (%@)", detail] : @""]);
    if (!_open) [self noteCollapsed];
    [self notifyDidChange];
}

- (IBAction)toggleFold:(id)sender {
    [self flipRemembering:YES reason:nil];
}

- (void)setOpen:(BOOL)open reason:(NSString*)reason {
    if (open == _open) return;
    if (_bottomItem && !_prepared) {
        // Not sized yet: prepareFold opens it or leaves it folded, as wanted.
        if (open && [self respondsToSelector:@selector(foldWillOpen)]) [self foldWillOpen];
        _open = open;
        [self syncToggle];
        JLShellLog([NSString stringWithFormat:@"%@: %@ (%@)", _logName, open ? @"open" : @"folded", reason ?: @"set"]);
        [self notifyDidChange];
        return;
    }
    [self flipRemembering:NO reason:reason];
}

/// The toggle's flip; `remember` writes the open key (a toggle), otherwise
/// the log line names `reason`.
- (void)flipRemembering:(BOOL)remember reason:(nullable NSString*)reason {
    NSString* logSuffix = remember ? @"" : [NSString stringWithFormat:@" (%@)", reason ?: @"set"];
    if (!_bottomItem) {
        // Nothing to unfold (the column's overlay with no pane elements):
        // the wanted state flips, and the subclass shows what it means.
        const BOOL open = !_open;
        if (open && [self respondsToSelector:@selector(foldWillOpen)]) [self foldWillOpen];
        _open = open;
        if (remember) jl::shell::config().saveInt(_openKey.c_str(), open ? 1 : 0);
        [self syncToggle];
        JLShellLog([NSString stringWithFormat:@"%@: %@%@", _logName, open ? @"open" : @"folded", logSuffix]);
        [self notifyDidChange];
        return;
    }
    if (!_prepared) [self prepareFold];
    const BOOL open = !_open;
    if (open && [self respondsToSelector:@selector(foldWillOpen)]) [self foldWillOpen];
    _open = open;
    [self syncToggle];

    NSSplitViewItem* item = _bottomItem;
    const NSUInteger toggle = ++_toggleCount;
    const BOOL animate = self.view.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (open) {
        // The height comes from the column as it is now, before anything
        // unfolds (design, toggle step 1).
        const CGFloat height = [self wantedHeight];
        if (animate) {
            [self fitFoldedAt:height];
            // Animated under constraints too, like unfoldAt:. AppKit's own
            // animated unfold (PreferResizingSiblingsWithFixedSplitView)
            // judges the fit against the tallest minimum anywhere in the
            // window, not this column's: with another column's fold open
            // (its minimum 160 + 8 + 120), it grows the window by the whole
            // height plus the gap even when this column holds it (found
            // offscreen, P12: sidebar drawer open, pane opened in a 600 pt
            // window: +242 pt). The constraint animation never moves the
            // window and still animates.
            item.collapseBehavior = NSSplitViewItemCollapseBehaviorUseConstraints;
            __weak JLShellFoldViewController* weakSelf = self;
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
                context.duration = kFoldAnimation;
                item.animator.collapsed = NO;
            } completionHandler:^{
                JLShellFoldViewController* strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_toggleCount != toggle) return;  // toggled again meanwhile
                item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
                [strongSelf foldDidEnd:YES];
            }];
        } else {
            [self unfoldAt:height];
            [self foldDidEnd:YES];
        }
    } else if (animate) {
        // A fold may start before an animated open's completion has run.
        item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
        __weak JLShellFoldViewController* weakSelf = self;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
            context.duration = kFoldAnimation;
            item.animator.collapsed = YES;
        } completionHandler:^{
            [weakSelf foldDidEnd:NO];
        }];
    } else {
        item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
        item.collapsed = YES;
        [_split.splitView layoutSubtreeIfNeeded];
        [self foldDidEnd:NO];
    }
    if (remember) jl::shell::config().saveInt(_openKey.c_str(), open ? 1 : 0);
    JLShellLog([NSString stringWithFormat:@"%@: %@%@", _logName, open ? @"open" : @"folded", logSuffix]);
    [self notifyDidChange];
}

- (void)notifyDidChange {
    if ([self respondsToSelector:@selector(foldDidChange)]) [self foldDidChange];
}

/// Unfolds the bottom `height` tall in one synchronous block, and the window
/// keeps its size (D358):
/// - The minimums are set for this height first (openPaneMinimums). In a
///   column too short for the usual 160 + 8 + 120 they are lowered while the
///   bottom is open, since AppKit grows the window to honour minimums.
/// - AppKit's own unfold restores the height the bottom folded at. When that
///   height and the top's minimum don't fit the column, it grows the window
///   by the whole height plus the gap, and a maximumThickness cap on the
///   bottom doesn't change that (found offscreen: folded at 384, opened in a
///   356 pt column: +392 pt). A constraint unfold, at the bottom's holding
///   priority, can't move the window, which holds its size at a higher
///   priority: the bottom gets what the column gives (found offscreen: no
///   growth in any case), then the divider sets the height.
- (void)unfoldAt:(CGFloat)height {
    NSSplitView* splitView = _split.splitView;
    const CGFloat column = NSHeight(splitView.bounds);
    if (column <= 0) {  // no layout yet, so no window to grow
        _bottomItem.collapsed = NO;
        return;
    }
    [self setOpenMinimumsForHeight:height column:column];
    _bottomItem.collapseBehavior = NSSplitViewItemCollapseBehaviorUseConstraints;
    _bottomItem.collapsed = NO;
    [splitView layoutSubtreeIfNeeded];
    _bottomItem.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    [self setBottomHeight:height];
    [splitView layoutSubtreeIfNeeded];
}

/// The minimums for a bottom open `height` tall in a column `column` tall
/// (openPaneMinimums): the usual ones when they fit, otherwise lowered until
/// it folds or the window grows enough for them.
- (void)setOpenMinimumsForHeight:(CGFloat)height column:(CGFloat)column {
    const jl::shell::PaneMinimums minimums = jl::shell::openPaneMinimums(height, column);
    _topItem.minimumThickness = minimums.pages;
    _bottomItem.minimumThickness = minimums.pane;
    _minimumsLowered = !(minimums == jl::shell::PaneMinimums{});
    if (_minimumsLowered) {
        JLShellLog([NSString stringWithFormat:@"%@: a %.0f pt column is short for both minimums; pages %.0f, pane %.0f "
                                              @"while open",
                    _logName, column, minimums.pages, minimums.pane]);
    }
}

- (void)fitOpenFoldToColumn:(CGFloat)column {
    [self fitOpenFoldToColumn:column footer:_footerBand != nil];
}

- (void)fitOpenFoldToColumn:(CGFloat)column footer:(BOOL)footer {
    // The split itself still has the height it had when the column was
    // hidden (or before a band or the footer changed), so the column comes
    // from the caller.
    const CGFloat fold = jl::shell::foldHeight(column, footer);
    if (!_bottomItem || !_prepared || !_open || _bottomItem.collapsed || fold <= 0) return;
    [self setOpenMinimumsForHeight:jl::shell::paneHeight(jl::shell::config().loadInt(_heightKey.c_str(), 0), fold) column:fold];
}

#pragma mark - Footer

- (CGFloat)footerReserve {
    return _footerBand ? jl::shell::kColumnFooterReserve : 0;
}

- (void)setFooterBand:(JLShellBandViewController*)band column:(CGFloat)column {
    if (band == _footerBand) return;
    (void)self.view;  // loads the split and _splitBottom
    NSView* root = self.view;
    NSView* splitView = _split.view;
    JLShellBandViewController* old = _footerBand;
    if (old) {
        // Out of the window first, so its slot gets the disappear callbacks
        // while still a child.
        [old removeFromView];
        [old removeFromParentViewController];
        _footerBand = nil;
    }
    // An open bottom first gets the minimums for the column it is about to
    // have, so the change never grows the window.
    if (band && column > 0) [self fitOpenFoldToColumn:column footer:YES];

    [_splitBottom setActive:NO];
    if (band) {
        _footerBand = band;
        [self addChildViewController:band];
        [band placeInView:root];  // loads it: the controls are hosted now
        _splitBottom = [splitView.bottomAnchor constraintEqualToAnchor:band.view.topAnchor constant:-jl::shell::kGap];
    } else {
        _splitBottom = [splitView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor];
    }
    _splitBottom.priority = 999;
    _splitBottom.active = YES;
}

/// Before the animated open: AppKit animates to the height the bottom
/// folded at, which a window resize, a preset switch or leaving full screen
/// may have left too tall for the column. So the folded bottom is set to
/// `height` first, unfolded and folded again with nothing drawn, and keeps
/// the minimums for it; the animated unfold then restores this height.
- (void)fitFoldedAt:(CGFloat)height {
    [self unfoldAt:height];
    _bottomItem.collapsed = YES;
    [_split.splitView layoutSubtreeIfNeeded];
}

/// The usual minimums. A folded bottom doesn't count, so the top's 160 is
/// all the column must hold.
- (void)restoreUsualMinimums {
    _minimumsRestorePending = NO;
    if (!_minimumsLowered) return;
    _minimumsLowered = NO;
    _topItem.minimumThickness = jl::shell::kPagesMinHeight;
    _bottomItem.minimumThickness = jl::shell::kPaneMinHeight;
}

- (void)foldDidEnd:(BOOL)open {
    if (open != _open || !_bottomItem) return;  // toggled again meanwhile, or removed
    if (open) {
        // Safety net only: the bottom was fitted to the column before it
        // opened, but the column may have changed during the animation.
        const CGFloat wanted = [self wantedHeight];
        if (fabs([self currentHeight] - wanted) > 1) [self setBottomHeight:wanted];
        _knownHeight = [self currentHeight];
    } else {
        [self restoreUsualMinimums];
        [self noteCollapsed];
    }
}

/// The first fold, once per controller.
- (void)noteCollapsed {
    if (_loggedCollapse || !_bottomItem) return;
    _loggedCollapse = YES;
    if ([self respondsToSelector:@selector(foldDidFirstCollapse)]) [self foldDidFirstCollapse];
}

#pragma mark - Height

/// The remembered height, or half the column, fitted to the column.
- (CGFloat)wantedHeight {
    const CGFloat column = NSHeight(_split.splitView.bounds);
    return jl::shell::paneHeight(jl::shell::config().loadInt(_heightKey.c_str(), 0), column);
}

/// The split view's arranged subview that holds the bottom.
- (nullable NSView*)bottomArrangedView {
    if (!_bottom.viewLoaded) return nil;
    NSView* view = _bottom.view;
    for (NSView* arranged in _split.splitView.arrangedSubviews) {
        if (view == arranged || [view isDescendantOf:arranged]) return arranged;
    }
    return nil;
}

- (CGFloat)currentHeight {
    return NSHeight([self bottomArrangedView].frame);
}

/// Through the divider: the top gets what the bottom and the gap leave.
- (void)setBottomHeight:(CGFloat)height {
    NSSplitView* splitView = _split.splitView;
    [splitView setPosition:NSHeight(splitView.bounds) - splitView.dividerThickness - height ofDividerAtIndex:0];
}

- (void)splitDidResize:(NSNotification*)notification {
    if (!_bottomItem || _bottomItem.collapsed || !_prepared) return;
    if (_minimumsLowered && !_minimumsRestorePending && jl::shell::columnHoldsPane(NSHeight(_split.splitView.bounds))) {
        // The window has grown enough for the usual minimums: back to them,
        // one turn later so the split isn't changed from inside its layout.
        _minimumsRestorePending = YES;
        __weak JLShellFoldViewController* weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            JLShellFoldViewController* strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_minimumsRestorePending) return;
            if (!jl::shell::columnHoldsPane(NSHeight(strongSelf->_split.splitView.bounds))) {
                strongSelf->_minimumsRestorePending = NO;  // shorter again meanwhile
                return;
            }
            [strongSelf restoreUsualMinimums];
        });
    }
    const CGFloat height = [self currentHeight];
    if (!JLShellIsDividerDrag(self.view.window)) {
        _knownHeight = height;  // the window, an animation or setPosition
        return;
    }
    // A side's divider drag changes the column's width, not the bottom's height.
    if (fabs(height - _knownHeight) < 0.5) return;
    // Default run loop mode: fires once the drag has ended.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveFoldHeight) object:nil];
    [self performSelector:@selector(saveFoldHeight) withObject:nil afterDelay:kHeightSaveDelay];
}

- (void)saveFoldHeight {
    if (!_bottomItem || _bottomItem.collapsed) return;
    const CGFloat height = [self currentHeight];
    _knownHeight = height;
    const long long stored = llround(height);
    if (stored <= 0 || stored == jl::shell::config().loadInt(_heightKey.c_str(), 0)) return;
    jl::shell::config().saveInt(_heightKey.c_str(), stored);
    JLShellLog([NSString stringWithFormat:@"%@ height remembered: %lld", _logName, stored]);
}

@end
