//
//  JLShellPages.mm
//  foo_jl_shell
//

#import "JLShellPages.h"
#import "JLShellTheme.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellSlot.h"
#import "JLShellWindowChrome.h"

#include "Bridge.h"
#include "shell/PageHeader.h"
#include "shell/PageSwitcher.h"
#include "shell/ShellGeometry.h"
#include "shell/ShellPalette.h"
#include "shell/fb2k/ShellContext.h"

#include <sys/resource.h>

/// For the diagnostics' CPU samples (jl::shell::PageCpuSampler).
static double JLShellProcessCPUSeconds(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0) return 0;
    return (double)usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6
         + (double)usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6;
}

static NSArray<NSString*>* JLShellPageTitles(NSArray<NSString*>* elements, NSArray<NSString*>* titles) {
    return jl::ns(jl::shell::pageTitles(jl::strs(elements), jl::strs(titles), [](const std::string& element) {
        return jl::str(JLShellElementDisplayName(jl::ns(element)));
    }));
}

static NSString* JLShellPageSymbol(jl::shell::PageIcon icon) {
    switch (icon) {
        case jl::shell::PageIcon::None: return nil;
        case jl::shell::PageIcon::Person: return @"person";
        case jl::shell::PageIcon::Info: return @"info.circle";
        case jl::shell::PageIcon::Playlists: return @"music.note.list";
    }
    return nil;
}

/// The header's empty space shows the shell menu, and drags the window
/// under Compact (dragsWindow).
@interface JLShellPagesHeaderView : NSView
@property (nonatomic) BOOL dragsWindow;
@property (nonatomic) BOOL glass;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* symbol;
@property (nonatomic) jl::shell::HeaderRooms rooms;
@end

@implementation JLShellPagesHeaderView

// Draw the label directly so the entire title remains a window drag and menu
// target. Compact's cutouts have no fill, so keep the sheen within the panel.
- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    const CGFloat scale = MAX(self.window.backingScaleFactor, 1);
    const jl::shell::HeaderDrawing drawing =
        jl::shell::headerDrawing(NSWidth(b), self.rooms, self.title.length > 0, self.symbol.length > 0, JLShellIncreaseContrast());
    if (drawing.sheen) {
        const jl::shell::HeaderSheen sheen = jl::shell::headerSheen(self.glass);
        NSColor* white = NSColor.whiteColor;
        NSGradient* glow = [[NSGradient alloc] initWithStartingColor:[white colorWithAlphaComponent:sheen.alpha]
                                                        endingColor:[white colorWithAlphaComponent:0]];
        [glow drawInRect:b angle:sheen.angle];
    }
    [NSColor.separatorColor setFill];
    NSRectFillUsingOperation(NSMakeRect(drawing.separator.x, 0, drawing.separator.width, 1 / scale), NSCompositingOperationSourceOver);
    if (drawing.icon) {
        const CGFloat size = drawing.icon->width;
        JLShellDrawSymbol(self.symbol, NSMakeRect(drawing.icon->x, NSMidY(b) - size / 2, size, size), NSColor.secondaryLabelColor);
    }
    if (!drawing.title) return;
    NSMutableParagraphStyle* paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary* attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
                            NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
                            NSParagraphStyleAttributeName: paragraph};
    CGFloat height = ceil([self.title sizeWithAttributes:attrs].height);
    [self.title drawInRect:NSMakeRect(drawing.title->x, jl::shell::headerTitleStart(NSHeight(b), height), drawing.title->width, height)
            withAttributes:attrs];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)mouseDown:(NSEvent*)event {
    if (self.dragsWindow) {
        JLShellPerformWindowDrag(self, event);
        return;
    }
    [super mouseDown:event];
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    return JLShellMenuFor(self) ?: [super menuForEvent:event];
}

@end

@interface JLShellPagesViewController ()
- (void)createPage:(NSString*)element;
- (void)loadPageAtIndex:(NSUInteger)index belowOverlay:(BOOL)below;
- (void)pinOverlay;
- (void)showSegment:(NSInteger)segment;
- (void)startCPUSampling;
@end

namespace {

/// What jl::shell::PageSwitcher asks of the view.
class PagesHost final : public jl::shell::PageSwitcher::Host {
public:
    explicit PagesHost(JLShellPagesViewController* owner) : _owner(owner) {}

    void createPage(const std::string& element) override { [_owner createPage:jl::ns(element)]; }
    void loadPage(std::size_t index, bool belowOverlay) override { [_owner loadPageAtIndex:index belowOverlay:belowOverlay]; }
    void setPageHidden(std::size_t index, bool hidden) override { [_owner slotAtIndex:index].view.hidden = hidden; }
    void tearDownPage(std::size_t index) override { [[_owner slotAtIndex:index] tearDown]; }
    void pinOverlay() override { [_owner pinOverlay]; }
    void setOverlayHidden(bool hidden) override { _owner.overlay.view.hidden = hidden; }
    void dismissOverlay() override {
        JLShellPagesViewController* owner = _owner;
        if (owner.overlayDismissHandler) owner.overlayDismissHandler();
    }
    void showSegment(int index) override { [_owner showSegment:index]; }
    void startCpuSampling() override { [_owner startCPUSampling]; }
    void pageSelected(const std::string& element) override {
        JLShellPagesViewController* owner = _owner;
        if (owner.pageSelectionHandler) owner.pageSelectionHandler(jl::ns(element));
    }

private:
    __weak JLShellPagesViewController* _owner;
};

}  // namespace

@implementation JLShellPagesViewController {
    std::unique_ptr<PagesHost> _host;
    std::unique_ptr<jl::shell::PageSwitcher> _model;
    NSString* _slot;
    NSMutableArray<JLShellSlotViewController*>* _pages;  // one per element once the view loads
    JLShellPagesHeaderView* _header;
    JLShellSlotView* _pageArea;
    NSLayoutConstraint* _headerHeight;
    NSLayoutConstraint* _switcherLeading;    // at least max(8, leadingReserve) from the header's leading edge
    NSLayoutConstraint* _switcherTrailing;   // at least max(8, trailingReserve) from the header's trailing edge
    NSLayoutConstraint* _accessoryTrailing;  // the trailing accessory, left of the corner accessory
    NSSegmentedControl* _switcher;
    BOOL _diagnostics;
    BOOL _loggedSafeArea;
    NSTimer* _cpuTimer;
    jl::shell::PageCpuSampler _cpuSampler;
    CGFloat _pageCornerLeading;   // the page area's top corners (P15 R1), 0 for square
    CGFloat _pageCornerTrailing;
}

- (instancetype)initWithPageElements:(NSArray<NSString*>*)elements
                              titles:(NSArray<NSString*>*)titles
                         diagnostics:(BOOL)diagnostics {
    return [self initWithPageElements:elements titles:titles slot:@"page" lazy:NO diagnostics:diagnostics];
}

- (instancetype)initWithPageElements:(NSArray<NSString*>*)elements
                              titles:(NSArray<NSString*>*)titles
                                slot:(NSString*)slot
                                lazy:(BOOL)lazy
                         diagnostics:(BOOL)diagnostics {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _slot = [slot copy] ?: @"page";
        _diagnostics = diagnostics;
        _titles = JLShellPageTitles(elements ?: @[], titles);
        _pages = [NSMutableArray array];
        _host = std::make_unique<PagesHost>(self);
        _model = std::make_unique<jl::shell::PageSwitcher>(*_host, jl::shell::config(), jl::shell::shellLog(),
                                                           jl::shell::PageSwitcher::Setup{
                                                               .elements = jl::strs(elements),
                                                               .titles = jl::strs(_titles),
                                                               .slot = jl::str(_slot),
                                                               .lazy = lazy == YES,
                                                               .diagnostics = diagnostics == YES,
                                                           });
    }
    return self;
}

- (void)loadView {
    self.view = [[JLShellSlotView alloc] initWithFrame:NSMakeRect(0, 0, 480, 400)];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSView* root = self.view;

    _header = [[JLShellPagesHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 480, jl::shell::kHeaderHeight)];
    _header.translatesAutoresizingMaskIntoConstraints = NO;
    _header.dragsWindow = _dragsWindow;
    _header.rooms = {.leading = _leadingReserve, .trailing = _trailingReserve};
    _header.glass = _glassHeader;
    if (const auto label = jl::shell::singlePageLabel(jl::str(_slot), _model->elements(), _model->titles())) {
        _header.title = jl::ns(label->title);
        _header.symbol = JLShellPageSymbol(label->icon);
        _header.accessibilityLabel = _header.title;
    }
    JLShellMakeFlexible(_header);
    [root addSubview:_header];

    // A hosted view may paint past its bounds: from macOS 14 a view doesn't
    // clip unless told, and AppKit gives a drawing view a content layer wider
    // than the view, so one that fills its dirtyRect (Album Art, Last.fm)
    // paints outside its edges (docs/TROUBLESHOOTING.md, "Stale Pixels", on
    // dev/simplaylist). The header is translucent. The page
    // area clips, and sits below the header, so the switcher and the
    // accessory stay visible on every page.
    JLShellSlotView* pageArea = [[JLShellSlotView alloc] initWithFrame:root.bounds];
    pageArea.translatesAutoresizingMaskIntoConstraints = NO;
    pageArea.clipsToBounds = YES;
    [root addSubview:pageArea positioned:NSWindowBelow relativeTo:_header];
    _pageArea = pageArea;

    // Tabs mode: pages and the header stay inside the safe area (on macOS
    // 26 the content extends beneath the floating sidebar). Window mode pins
    // them to the bounds (P13c): the top-row guide keeps the columns below a
    // Full-bleed titlebar, and under Compact the forced header covers the
    // titlebar strip, so hosted components never sit under it either way.
    NSLayoutGuide* safe = root.safeAreaLayoutGuide;
    NSLayoutXAxisAnchor* leading = _pinsToBounds ? root.leadingAnchor : safe.leadingAnchor;
    NSLayoutXAxisAnchor* trailing = _pinsToBounds ? root.trailingAnchor : safe.trailingAnchor;
    NSLayoutYAxisAnchor* top = _pinsToBounds ? root.topAnchor : safe.topAnchor;
    NSLayoutYAxisAnchor* bottom = _pinsToBounds ? root.bottomAnchor : safe.bottomAnchor;
    _headerHeight = [_header.heightAnchor constraintEqualToConstant:0];
    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
        [_header.leadingAnchor constraintEqualToAnchor:leading],
        [_header.trailingAnchor constraintEqualToAnchor:trailing],
        [_header.topAnchor constraintEqualToAnchor:top],
        _headerHeight,
        [pageArea.topAnchor constraintEqualToAnchor:_header.bottomAnchor],
        [pageArea.leadingAnchor constraintEqualToAnchor:leading],
        [pageArea.trailingAnchor constraintEqualToAnchor:trailing],
        [pageArea.bottomAnchor constraintEqualToAnchor:bottom],
    ]];

    if (_titles.count > 1) {
        _switcher = [NSSegmentedControl segmentedControlWithLabels:_titles
                                                      trackingMode:NSSegmentSwitchTrackingSelectOne
                                                            target:self
                                                            action:@selector(switchPage:)];
        _switcher.controlSize = NSControlSizeRegular;
        _switcher.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
        _switcher.segmentStyle = _glassHeader ? NSSegmentStyleCapsule : NSSegmentStyleRounded;
        for (NSInteger i = 0; i < _switcher.segmentCount; ++i) {
            [_switcher setToolTip:_titles[(NSUInteger)i] forSegment:i];
        }
        _switcher.translatesAutoresizingMaskIntoConstraints = NO;
        [_header addSubview:_switcher];
        // Centred, and never past 8 pt from the edges; unconstrained in
        // width, so it never pushes the content area.
        NSLayoutConstraint* centred = [_switcher.centerXAnchor constraintEqualToAnchor:_header.centerXAnchor];
        centred.priority = NSLayoutPriorityDefaultHigh - 1;  // shift before compressing the labels
        // Past the window buttons' room under Compact (leadingReserve), and
        // clear of a trailing notch (trailingReserve).
        _switcherLeading = [_switcher.leadingAnchor constraintGreaterThanOrEqualToAnchor:_header.leadingAnchor
                                                                                constant:jl::shell::switcherMargin(_leadingReserve)];
        _switcherTrailing = [_switcher.trailingAnchor constraintLessThanOrEqualToAnchor:_header.trailingAnchor
                                                                               constant:-jl::shell::switcherMargin(_trailingReserve)];
        [constraints addObjectsFromArray:@[
            [_switcher.centerYAnchor constraintEqualToAnchor:_header.centerYAnchor],
            centred,
            _switcherLeading,
            _switcherTrailing,
        ]];
    }
    for (NSLayoutConstraint* constraint in constraints) {
        if (constraint.priority > 999) constraint.priority = 999;
    }
    [NSLayoutConstraint activateConstraints:constraints];
    [self installAccessory];
    [self installCornerAccessory];
    [self applyPageCorners];

    if (_titles.count == 0) [pageArea showPlaceholder:jl::ns(jl::shell::kNoPagesText)];
    _model->start();  // an overlay set before the view loaded goes over the pages or the placeholder
}

- (NSArray<NSString*>*)elements {
    return jl::ns(_model->elements());
}

- (NSInteger)selectedIndex {
    return _model->selected();
}

- (nullable NSString*)selectedElement {
    return _model->selected() < 0 ? nil : jl::ns(_model->selectedElement());
}

- (void)setSelectionKey:(NSString*)selectionKey {
    _selectionKey = [selectionKey copy];
    _model->setSelectionKey(jl::str(_selectionKey));
}

- (BOOL)isActive {
    return _model->active();
}

- (void)setActive:(BOOL)active {
    _model->setActive(active == YES);
}

- (JLShellSlotViewController*)slotAtIndex:(NSUInteger)index {
    return index < _pages.count ? _pages[index] : nil;
}

- (void)createPage:(NSString*)element {
    JLShellSlotViewController* page = [[JLShellSlotViewController alloc] initWithElementName:element slot:_slot];
    page.pinning = _elementPinning;
    [_pages addObject:page];
}

- (void)loadPageAtIndex:(NSUInteger)index belowOverlay:(BOOL)below {
    JLShellSlotViewController* page = _pages[index];
    [self addChildViewController:page];
    page.view.hidden = YES;  // loads the view and instantiates the component
    if (below) [_pageArea addSubview:page.view positioned:NSWindowBelow relativeTo:_overlay.view];
    JLShellPinView(page.view, _pageArea);
}

- (void)tearDown {
    _model->tearDown();
}

- (void)setTrailingAccessory:(NSView*)accessory {
    if (accessory == _trailingAccessory) return;
    // Its constraints go with it; a view that moved to another header stays there.
    if (_trailingAccessory.superview == _header) [_trailingAccessory removeFromSuperview];
    _trailingAccessory = accessory;
    _accessoryTrailing = nil;
    if (self.isViewLoaded) [self installAccessory];
}

- (CGFloat)accessoryInset {
    return jl::shell::accessoryInset(_cornerAccessory != nil, _trailingReserve);
}

/// Puts the accessory in the header, and the header in or out.
- (void)installAccessory {
    NSView* accessory = _trailingAccessory;
    if (accessory) {
        accessory.translatesAutoresizingMaskIntoConstraints = NO;
        [_header addSubview:accessory];
        _accessoryTrailing = [accessory.trailingAnchor constraintEqualToAnchor:_header.trailingAnchor
                                                                      constant:-[self accessoryInset]];
        NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
            _accessoryTrailing,
            [accessory.centerYAnchor constraintEqualToAnchor:_header.centerYAnchor],
        ]];
        if (_switcher) {
            [constraints addObject:[_switcher.trailingAnchor constraintLessThanOrEqualToAnchor:accessory.leadingAnchor
                                                                                      constant:-jl::shell::kHeaderSpacing]];
        }
        for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
        [NSLayoutConstraint activateConstraints:constraints];
    }
    [self syncHeader];
}

- (void)setCornerAccessory:(NSView*)corner {
    // The same view again is a no-op, unless it moved to another container meanwhile.
    if (corner == _cornerAccessory && (!corner || !self.isViewLoaded || corner.superview == _header)) return;
    if (_cornerAccessory.superview == _header) [_cornerAccessory removeFromSuperview];
    _cornerAccessory = corner;
    if (self.isViewLoaded) [self installCornerAccessory];
}

/// Puts the corner accessory at the header's trailing edge and moves the
/// trailing accessory left of it (or back).
- (void)installCornerAccessory {
    NSView* corner = _cornerAccessory;
    if (corner && corner.superview != _header) {
        corner.translatesAutoresizingMaskIntoConstraints = NO;
        [_header addSubview:corner];
        NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
            [corner.trailingAnchor constraintEqualToAnchor:_header.trailingAnchor constant:-jl::shell::kGap],
            [corner.centerYAnchor constraintEqualToAnchor:_header.centerYAnchor],
        ]];
        if (_switcher) {
            [constraints addObject:[_switcher.trailingAnchor constraintLessThanOrEqualToAnchor:corner.leadingAnchor
                                                                                      constant:-jl::shell::kHeaderSpacing]];
        }
        for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
        [NSLayoutConstraint activateConstraints:constraints];
    }
    _accessoryTrailing.constant = -[self accessoryInset];
    [self syncHeader];
}

- (void)setGlassHeader:(BOOL)glass {
    _glassHeader = glass;
    _header.glass = glass;
    _header.needsDisplay = YES;
    _switcher.segmentStyle = glass ? NSSegmentStyleCapsule : NSSegmentStyleRounded;
}

// Keep the native segmented control for keyboard navigation and VoiceOver.
// Only add symbols to the familiar two-page switcher when both labels fit.
- (void)viewDidLayout {
    [super viewDidLayout];
    if (!_switcher || !jl::shell::switcherMayHaveIcons(jl::str(_slot), _model->elements())) return;
    const CGFloat text = [_titles[0] sizeWithAttributes:@{NSFontAttributeName:_switcher.font}].width +
                         [_titles[1] sizeWithAttributes:@{NSFontAttributeName:_switcher.font}].width;
    const BOOL icons = jl::shell::switcherIconsFit(NSWidth(_header.bounds), _leadingReserve, _header.rooms.buttons, text);
    if (icons == ([_switcher imageForSegment:0] != nil)) return;
    NSImageSymbolConfiguration* config = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightMedium];
    for (NSInteger i = 0; i < 2; ++i) {
        NSImage* image = icons ? [NSImage imageWithSystemSymbolName:i ? @"opticaldisc" : @"music.note.list"
                                           accessibilityDescription:nil] : nil;
        [_switcher setImage:[image imageWithSymbolConfiguration:config] forSegment:i];
    }
}

- (void)updateHeaderRoom {
    const std::optional<double> accessory =
        _trailingAccessory ? std::optional<double>(NSWidth(_trailingAccessory.frame)) : std::nullopt;
    const jl::shell::HeaderRooms rooms{_leadingReserve, _trailingReserve, jl::shell::accessoryRoom([self accessoryInset], accessory)};
    if (_header.rooms == rooms) return;
    _header.rooms = rooms;
    _header.needsDisplay = YES;
}

/// A single drawer tab gets a label when a header is otherwise needed.
- (void)syncHeader {
    const BOOL shown = jl::shell::headerShown(_titles.count, _trailingAccessory != nil, _cornerAccessory != nil, _forcesHeader == YES);
    [self updateHeaderRoom];
    _header.hidden = !shown;
    _headerHeight.constant = shown ? jl::shell::kHeaderHeight : 0;
}

- (void)setForcesHeader:(BOOL)forcesHeader {
    if (forcesHeader == _forcesHeader) return;
    _forcesHeader = forcesHeader;
    if (self.isViewLoaded) [self syncHeader];
}

- (void)setDragsWindow:(BOOL)dragsWindow {
    _dragsWindow = dragsWindow;
    _header.dragsWindow = dragsWindow;
}

- (void)setLeadingReserve:(CGFloat)leadingReserve {
    _leadingReserve = MAX(0, leadingReserve);
    _switcherLeading.constant = jl::shell::switcherMargin(_leadingReserve);
    [self updateHeaderRoom];
}

- (void)setTrailingReserve:(CGFloat)trailingReserve {
    _trailingReserve = MAX(0, trailingReserve);
    _switcherTrailing.constant = -jl::shell::switcherMargin(_trailingReserve);
    [self updateHeaderRoom];
    _accessoryTrailing.constant = -[self accessoryInset];
}

- (void)setPageCornerRadiusLeading:(CGFloat)leading trailing:(CGFloat)trailing {
    leading = MAX(0, leading);
    trailing = MAX(0, trailing);
    if (leading == _pageCornerLeading && trailing == _pageCornerTrailing) return;
    _pageCornerLeading = leading;
    _pageCornerTrailing = trailing;
    [self applyPageCorners];
}

/// The page area's top corners: the larger radius on each rounded one
/// (still inside the outline), circular like a notch's corners; square
/// when neither is set. The page area isn't flipped, so its top corners are
/// the layer's MaxY ones (checked offscreen).
- (void)applyPageCorners {
    if (!_pageArea) return;
    const BOOL flipped = _pageArea.isFlipped;
    CACornerMask corners = 0;
    if (_pageCornerLeading > 0) corners |= flipped ? kCALayerMinXMinYCorner : kCALayerMinXMaxYCorner;
    if (_pageCornerTrailing > 0) corners |= flipped ? kCALayerMaxXMinYCorner : kCALayerMaxXMaxYCorner;
    if (!corners && !_pageArea.wantsLayer) return;  // never rounded: leave it as it was built
    _pageArea.wantsLayer = YES;
    CALayer* layer = _pageArea.layer;
    layer.cornerRadius = corners ? MAX(_pageCornerLeading, _pageCornerTrailing) : 0;
    layer.maskedCorners = corners ? corners
                                  : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner |
                                     kCALayerMaxXMaxYCorner);
    layer.cornerCurve = kCACornerCurveCircular;
    layer.masksToBounds = YES;  // it clips anyway (clipsToBounds); the rounding needs the mask
}

- (void)viewDidAppear {
    [super viewDidAppear];
    if (!_diagnostics || _loggedSafeArea) return;
    _loggedSafeArea = YES;
    // Once, after the split view has settled. A left inset near the sidebar's
    // width means the content extends beneath the floating sidebar.
    __weak JLShellPagesViewController* weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        JLShellPagesViewController* strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.view.window) return;
        const NSEdgeInsets insets = strongSelf.view.safeAreaInsets;
        JLShellLog([NSString stringWithFormat:@"content safe area insets: left %.0f, right %.0f, top %.0f, bottom %.0f (content width %.0f)",
                    insets.left, insets.right, insets.top, insets.bottom, NSWidth(strongSelf.view.bounds)]);
    });
}

#pragma mark - Overlay

- (void)setOverlay:(JLShellSlotViewController*)overlay {
    if (overlay == _overlay) return;
    JLShellSlotViewController* old = _overlay;
    if (old) {
        if (old.viewLoaded) [old.view removeFromSuperview];
        [old removeFromParentViewController];
    }
    _overlay = overlay;
    if (overlay) [self addChildViewController:overlay];
    _model->setOverlay(overlay ? std::optional<std::string>(jl::str(overlay.elementName)) : std::nullopt);
}

- (void)pinOverlay {
    NSView* view = _overlay.view;  // loads the slot, which instantiates its element
    view.hidden = YES;
    [_pageArea addSubview:view];   // last: above the pages and the placeholder
    JLShellPinView(view, _pageArea);
}

- (BOOL)overlayShown {
    return _model->overlayShown();
}

- (void)setOverlayShown:(BOOL)overlayShown {
    _model->setOverlayShown(overlayShown == YES);
}

- (BOOL)overlayCovers {
    return _model->overlayCovers();
}

- (void)showSegment:(NSInteger)segment {
    _switcher.selectedSegment = segment;
    // -1 may not take on every system's control: deselect explicitly too.
    if (segment < 0) {
        for (NSInteger i = 0; i < _switcher.segmentCount; ++i) [_switcher setSelected:NO forSegment:i];
    }
}

#pragma mark - Switching

- (void)switchPage:(NSSegmentedControl*)sender {
    _model->click(static_cast<int>(sender.selectedSegment));
}

- (BOOL)showPageAtIndex:(NSInteger)index {
    return index <= INT_MAX && index >= 0 && _model->showPage(static_cast<int>(index));
}

- (void)startCPUSampling {
    [_cpuTimer invalidate];
    _cpuSampler.start(JLShellProcessCPUSeconds(), CACurrentMediaTime());
    __weak JLShellPagesViewController* weakSelf = self;
    _cpuTimer = [NSTimer scheduledTimerWithTimeInterval:jl::shell::PageCpuSampler::kWindow repeats:YES block:^(NSTimer* timer) {
        [weakSelf sampleCPU];
    }];
}

- (void)sampleCPU {
    jl::shell::shellLog().line(_cpuSampler.sample(JLShellProcessCPUSeconds(), CACurrentMediaTime(), _model->selectedTitle(),
                                                  jl::shell::playing().value_or(false)));
    if (_cpuSampler.finished()) {
        [_cpuTimer invalidate];
        _cpuTimer = nil;
    }
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [_cpuTimer invalidate];
    _cpuTimer = nil;
}

- (void)dealloc {
    [_cpuTimer invalidate];
}

@end
