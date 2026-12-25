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

#include "Bridge.h"
#include "shell/FoldState.h"
#include "shell/ShellGeometry.h"
#include "shell/fb2k/ShellContext.h"

#include <memory>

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
        [NSImageSymbolConfiguration configurationWithPointSize:jl::shell::kFoldToggleSymbolSize weight:NSFontWeightMedium];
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

@interface JLShellFoldViewController ()
- (void)insertBottom;
- (void)takeOutBottom;
- (double)layOutColumn;
- (CGFloat)currentHeight;
- (void)setMinimums:(const jl::shell::PaneMinimums&)minimums;
- (void)setBottomHeight:(CGFloat)height;
- (void)unfoldAt:(CGFloat)height;
- (void)foldAtOnce;
- (void)animateUnfold:(unsigned)flip;
- (void)animateFold;
@property (nonatomic, readonly) NSSplitView* columnView;
@property (nonatomic, readonly) NSSplitViewItem* bottomItem;
@end

namespace {

/// What jl::shell::FoldState asks of the view.
class FoldHost final : public jl::shell::FoldState::Host {
public:
    explicit FoldHost(JLShellFoldViewController* owner) : _owner(owner) {}

    void insertBottom() override { [_owner insertBottom]; }
    void removeBottom() override { [_owner takeOutBottom]; }
    double layOutColumn() override { return [_owner layOutColumn]; }
    double columnHeight() override { return NSHeight(_owner.columnView.bounds); }
    double bottomHeight() override { return [_owner currentHeight]; }
    bool bottomFolded() override { return _owner.bottomItem.collapsed; }
    void setMinimums(const jl::shell::PaneMinimums& minimums) override { [_owner setMinimums:minimums]; }
    void setBottomHeight(double height) override { [_owner setBottomHeight:height]; }
    void unfold(std::optional<double> height) override {
        if (height) {
            [_owner unfoldAt:*height];
        } else {
            _owner.bottomItem.collapsed = NO;
        }
    }
    void fold() override { [_owner foldAtOnce]; }
    bool animates() override {
        JLShellFoldViewController* owner = _owner;
        return owner.view.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    }
    void animateUnfold(unsigned flip) override { [_owner animateUnfold:flip]; }
    void animateFold() override { [_owner animateFold]; }
    void syncToggle() override { [_owner syncToggle]; }
    void willOpen() override {
        JLShellFoldViewController* owner = _owner;
        if ([owner respondsToSelector:@selector(foldWillOpen)]) [owner foldWillOpen];
    }
    void didChange() override {
        JLShellFoldViewController* owner = _owner;
        if ([owner respondsToSelector:@selector(foldDidChange)]) [owner foldDidChange];
    }
    void didFirstFold() override {
        JLShellFoldViewController* owner = _owner;
        if ([owner respondsToSelector:@selector(foldDidFirstCollapse)]) [owner foldDidFirstCollapse];
    }
    std::optional<std::string> detail() override {
        JLShellFoldViewController* owner = _owner;
        return [owner respondsToSelector:@selector(foldLogDetail)] ? jl::optStr([owner foldLogDetail]) : std::nullopt;
    }
    std::shared_ptr<void> keepAlive() override { return std::make_shared<Strong>(Strong{_owner}); }

private:
    struct Strong {
        JLShellFoldViewController* owner;
    };
    __weak JLShellFoldViewController* _owner;
};

}  // namespace

@implementation JLShellFoldViewController {
    std::unique_ptr<FoldHost> _host;
    std::unique_ptr<jl::shell::FoldState> _fold;
    JLShellGapSplitViewController* _split;  // top over bottom
    NSViewController* _bottom;
    NSSplitViewItem* _topItem;
    NSSplitViewItem* _bottomItem;
    NSLayoutConstraint* _splitBottom;  // to the root's bottom, or kGap above the footer
}

- (instancetype)initWithOpenKey:(const char*)openKey heightKey:(const char*)heightKey logName:(NSString*)logName {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _host = std::make_unique<FoldHost>(self);
        _fold = std::make_unique<jl::shell::FoldState>(*_host, jl::shell::config(), jl::shell::shellLog(),
                                                       *jl::shell::platform().executor,
                                                       jl::shell::FoldState::Setup{
                                                           .openKey = openKey ?: "",
                                                           .heightKey = heightKey ?: "",
                                                           .name = jl::str(logName ?: @"fold"),
                                                       });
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
    _fold->laidOut(NSHeight(self.view.bounds));
}

#pragma mark - Toggle

- (JLShellFoldToggle*)makeToggle {
    JLShellFoldToggle* toggle = [[JLShellFoldToggle alloc] initWithFrame:NSMakeRect(0, 0, jl::shell::kFoldToggleWidth, jl::shell::kFoldToggleHeight)];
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
        [toggle.widthAnchor constraintEqualToConstant:jl::shell::kFoldToggleWidth],
        [toggle.heightAnchor constraintEqualToConstant:jl::shell::kFoldToggleHeight],
    ]];
    return toggle;
}

- (BOOL)isOpen {
    return _fold->isOpen();
}

- (void)syncToggle {
    const BOOL open = self.open;
    _toggle.state = open ? NSControlStateValueOn : NSControlStateValueOff;
    _toggle.contentTintColor = open ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    _toggle.toolTip = open ? _hideTip : _showTip;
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
    return _fold->hasBottom();
}

- (NSSplitView*)columnView {
    return _split.splitView;
}

- (NSSplitViewItem*)bottomItem {
    return _bottomItem;
}

- (void)setBottomController:(NSViewController*)bottom {
    if (!self.isViewLoaded) return;
    if (!bottom) {
        _fold->removeBottom();
        return;
    }
    if (_bottomItem) return;  // replacing isn't supported (see the header)
    _bottom = bottom;
    _fold->addBottom();
}

/// The item goes in uncollapsed, so its view loads, then folds at once, with
/// nothing drawn in between; prepareFold sizes it. Loading creates what the
/// bottom creates up front: the pane's visualisers (so its first open is
/// instant with versions that keep their stream while hidden), but no drawer
/// tab (lazy pages wait for foldWillOpen).
- (void)insertBottom {
    NSSplitViewItem* item = [NSSplitViewItem splitViewItemWithViewController:_bottom];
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
}

- (void)takeOutBottom {
    [_split removeSplitViewItem:_bottomItem];
    _bottomItem = nil;
    _bottom = nil;
}

- (void)prepareFold {
    _fold->prepare();
}

/// Measured at the real height: the turn after reaching the window can come
/// before the window's first layout pass.
- (double)layOutColumn {
    if (!self.isViewLoaded || !self.view.window) return 0;
    [self.view.window layoutIfNeeded];
    return NSHeight(_split.splitView.bounds);
}

- (IBAction)toggleFold:(id)sender {
    _fold->toggle();
}

- (void)setOpen:(BOOL)open reason:(NSString*)reason {
    _fold->setOpen(open == YES, jl::optStr(reason));
}

/// Animated under constraints, like unfoldAt:. AppKit's own animated unfold
/// (PreferResizingSiblingsWithFixedSplitView) judges the fit against the
/// tallest minimum anywhere in the window, not this column's: with another
/// column's fold open (its minimum 160 + 8 + 120), it grows the window by the
/// whole height plus the gap even when this column holds it (found
/// offscreen, P12: sidebar drawer open, pane opened in a 600 pt window:
/// +242 pt). The constraint animation never moves the window and still
/// animates.
- (void)animateUnfold:(unsigned)flip {
    NSSplitViewItem* item = _bottomItem;
    item.collapseBehavior = NSSplitViewItemCollapseBehaviorUseConstraints;
    __weak JLShellFoldViewController* weakSelf = self;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
        context.duration = jl::shell::kFoldAnimation;
        item.animator.collapsed = NO;
    } completionHandler:^{
        JLShellFoldViewController* strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_fold->isLatest(flip)) return;  // toggled again meanwhile
        item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
        strongSelf->_fold->animationEnded(true);
    }];
}

- (void)animateFold {
    NSSplitViewItem* item = _bottomItem;
    // A fold may start before an animated open's completion has run.
    item.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    __weak JLShellFoldViewController* weakSelf = self;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext* context) {
        context.duration = jl::shell::kFoldAnimation;
        item.animator.collapsed = YES;
    } completionHandler:^{
        JLShellFoldViewController* strongSelf = weakSelf;
        if (strongSelf) strongSelf->_fold->animationEnded(false);
    }];
}

- (void)foldAtOnce {
    _bottomItem.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    _bottomItem.collapsed = YES;
    [_split.splitView layoutSubtreeIfNeeded];
}

/// Unfolds the bottom `height` tall in one synchronous block, and the window
/// keeps its size (D358). AppKit's own unfold restores the height the bottom
/// folded at. When that height and the top's minimum don't fit the column,
/// it grows the window by the whole height plus the gap, and a
/// maximumThickness cap on the bottom doesn't change that (found offscreen:
/// folded at 384, opened in a 356 pt column: +392 pt). A constraint unfold,
/// at the bottom's holding priority, can't move the window, which holds its
/// size at a higher priority: the bottom gets what the column gives (found
/// offscreen: no growth in any case), then the divider sets the height.
- (void)unfoldAt:(CGFloat)height {
    NSSplitView* splitView = _split.splitView;
    _bottomItem.collapseBehavior = NSSplitViewItemCollapseBehaviorUseConstraints;
    _bottomItem.collapsed = NO;
    [splitView layoutSubtreeIfNeeded];
    _bottomItem.collapseBehavior = NSSplitViewItemCollapseBehaviorPreferResizingSiblingsWithFixedSplitView;
    [self setBottomHeight:height];
    [splitView layoutSubtreeIfNeeded];
}

- (void)setMinimums:(const jl::shell::PaneMinimums&)minimums {
    _topItem.minimumThickness = minimums.pages;
    _bottomItem.minimumThickness = minimums.pane;
}

- (void)fitOpenFoldToColumn:(CGFloat)column {
    [self fitOpenFoldToColumn:column footer:_footerBand != nil];
}

- (void)fitOpenFoldToColumn:(CGFloat)column footer:(BOOL)footer {
    _fold->fitOpen(column, footer == YES);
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

#pragma mark - Height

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
    _fold->resized(JLShellIsDividerDrag(self.view.window));
}

@end
