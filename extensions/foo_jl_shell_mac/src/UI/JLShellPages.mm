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

#include "shell/ShellGeometry.h"
#include "shell/fb2k/ShellContext.h"

#include <sys/resource.h>

// Diagnostics (meter=1): process CPU over three 5-second windows after each
// page switch. Comparing pages while a track plays shows what hidden pages cost.
static const NSTimeInterval kCPUWindow = 5.0;
static const NSInteger kCPUWindows = 3;

static double JLShellProcessCPUSeconds(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage) != 0) return 0;
    return (double)usage.ru_utime.tv_sec + usage.ru_utime.tv_usec / 1e6
         + (double)usage.ru_stime.tv_sec + usage.ru_stime.tv_usec / 1e6;
}

static NSString* JLShellPageTitle(NSString* element) {
    static NSDictionary<NSString*, NSString*>* titles = @{
        @"simplaylist": @"Playlist",
        @"playlist": @"Playlist",  // foobar2000's playlist view, a Preferences choice for the Playlist page
        @"jl_search": @"Browser",  // SimPlaylist's search element, the "SimPlaylist with Browser" choice's page
        @"albumart_ext": @"Now Playing",
        @"spectrum": @"Spectrum",
        @"vectorscope": @"Vectorscope",
        @"biography": @"Biography",
        @"jl_fileinfo": @"File Info",  // SimPlaylist's File Info panel, the inspector's second page (B2)
        @"queue_manager": @"Queue",
        @"plorg": @"Playlists",
        @"playlist-picker": @"Playlists",
    };
    return titles[element] ?: JLShellElementDisplayName(element) ?: element;
}

NSArray<NSString*>* JLShellPageTitles(NSArray<NSString*>* elements, NSArray<NSString*>* titles) {
    NSMutableArray<NSString*>* resolved = [NSMutableArray array];
    for (NSUInteger i = 0; i < elements.count; ++i) {
        NSString* given = i < titles.count ? titles[i] : nil;
        [resolved addObject:given.length ? given : JLShellPageTitle(elements[i])];
    }
    return [resolved copy];
}

/// The header's empty space shows the shell menu, and drags the window
/// under Compact (dragsWindow).
@interface JLShellPagesHeaderView : NSView
@property (nonatomic) BOOL dragsWindow;
@property (nonatomic) BOOL glass;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* symbol;
@property (nonatomic) CGFloat leadingRoom;
@property (nonatomic) CGFloat trailingRoom;
@property (nonatomic) CGFloat buttonRoom;
@end

@implementation JLShellPagesHeaderView

// Draw the label directly so the entire title remains a window drag and menu
// target. Compact's cutouts have no fill, so keep the sheen within the panel.
- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    const CGFloat scale = MAX(self.window.backingScaleFactor, 1);
    const CGFloat left = MAX(12, self.leadingRoom);
    const CGFloat right = NSWidth(b) - MAX(10, self.buttonRoom);
    if (!self.leadingRoom && !self.trailingRoom && !JLShellIncreaseContrast()) {
        NSColor* white = NSColor.whiteColor;
        NSGradient* glow = [[NSGradient alloc] initWithStartingColor:[white colorWithAlphaComponent:self.glass ? 0.095 : 0.042]
                                                        endingColor:[white colorWithAlphaComponent:0]];
        [glow drawInRect:b angle:self.glass ? -105 : -90];
    }
    [NSColor.separatorColor setFill];
    NSRectFillUsingOperation(NSMakeRect(self.leadingRoom, 0, MAX(0, NSWidth(b) - self.leadingRoom - self.trailingRoom),
                                       1 / scale), NSCompositingOperationSourceOver);
    if (!self.title.length || right - left < 18) return;
    CGFloat x = left;
    if (self.symbol.length) {
        JLShellDrawSymbol(self.symbol, NSMakeRect(x, NSMidY(b) - 7.5, 15, 15), NSColor.secondaryLabelColor);
        x += 21;
    }
    if (right - x < 42) return;
    NSMutableParagraphStyle* paragraph = [NSMutableParagraphStyle new];
    paragraph.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary* attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
                            NSForegroundColorAttributeName: NSColor.secondaryLabelColor,
                            NSParagraphStyleAttributeName: paragraph};
    CGFloat height = ceil([self.title sizeWithAttributes:attrs].height);
    [self.title drawInRect:NSMakeRect(x, floor(NSMidY(b) - height / 2), right - x, height) withAttributes:attrs];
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

@implementation JLShellPagesViewController {
    NSArray<NSString*>* _elements;
    NSString* _slot;
    BOOL _lazy;
    NSMutableArray<JLShellSlotViewController*>* _pages;  // one per element once the view loads
    JLShellPagesHeaderView* _header;
    JLShellSlotView* _pageArea;
    NSLayoutConstraint* _headerHeight;
    NSLayoutConstraint* _switcherLeading;    // at least max(8, leadingReserve) from the header's leading edge
    NSLayoutConstraint* _switcherTrailing;   // at least max(8, trailingReserve) from the header's trailing edge
    NSLayoutConstraint* _accessoryTrailing;  // the trailing accessory, left of the corner accessory
    NSSegmentedControl* _switcher;
    NSInteger _selected;
    BOOL _overlayPinned;    // the overlay's view is in the page area
    BOOL _overlayVisible;   // what applyOverlayShown last did, for the log line
    BOOL _diagnostics;
    BOOL _loggedSafeArea;
    NSTimer* _cpuTimer;
    double _cpuStart;
    CFTimeInterval _wallStart;
    NSInteger _cpuSamples;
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
        _elements = [elements copy] ?: @[];
        _slot = [slot copy] ?: @"page";
        _lazy = lazy;
        _diagnostics = diagnostics;
        _titles = JLShellPageTitles(_elements, titles);
        _pages = [NSMutableArray array];
        _selected = -1;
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
    _header.leadingRoom = _leadingReserve;
    _header.trailingRoom = _trailingReserve;
    _header.glass = _glassHeader;
    const BOOL singleSide = [_slot isEqualToString:@"sidebar"] || [_slot isEqualToString:@"inspector"];
    if (_titles.count == 1 && (singleSide || [_slot isEqualToString:@"drawer"])) {
        _header.title = _titles.firstObject;
        NSString* name = _elements.firstObject;
        if ([name isEqualToString:@"biography"]) _header.symbol = @"person";
        else if ([name isEqualToString:@"jl_fileinfo"]) _header.symbol = @"info.circle";
        else if ([name isEqualToString:@"plorg"] || [name isEqualToString:@"playlist-picker"]) _header.symbol = @"music.note.list";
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

    if (_elements.count > 1) {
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
                                                                                constant:MAX(8, _leadingReserve)];
        _switcherTrailing = [_switcher.trailingAnchor constraintLessThanOrEqualToAnchor:_header.trailingAnchor
                                                                               constant:-MAX(8, _trailingReserve)];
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

    if (_elements.count == 0) {
        [pageArea showPlaceholder:@"No pages configured"];
    } else {
        for (NSString* element in _elements) {
            JLShellSlotViewController* page = [[JLShellSlotViewController alloc] initWithElementName:element slot:_slot];
            page.pinning = _elementPinning;
            [_pages addObject:page];
            if (!_lazy) [self loadPageAtIndex:(NSInteger)_pages.count - 1];  // instantiates the component
        }
        [self selectPage:[self initialSelection]];
    }

    // Last, over the pages or the placeholder: an overlay set before the view loaded.
    if (_overlay) [self pinOverlay];
}

/// The remembered page, or the first.
- (NSInteger)initialSelection {
    if (!_selectionKey.length) return 0;
    const std::string saved = jl::shell::config().loadString(_selectionKey.UTF8String, "");
    if (saved.empty()) return 0;
    const NSUInteger index = [_elements indexOfObject:[NSString stringWithUTF8String:saved.c_str()] ?: @""];
    return index == NSNotFound ? 0 : (NSInteger)index;
}

- (NSArray<NSString*>*)elements {
    return _elements;
}

- (NSInteger)selectedIndex {
    return _selected;
}

- (nullable NSString*)selectedElement {
    return (_selected >= 0 && _selected < (NSInteger)_elements.count) ? _elements[(NSUInteger)_selected] : nil;
}

- (BOOL)isPageLoaded:(NSInteger)index {
    return index >= 0 && index < (NSInteger)_pages.count && _pages[(NSUInteger)index].parentViewController == self;
}

/// Adds page `index` as a child, hidden, and pins it into the page area:
/// loading its view instantiates the element.
- (void)loadPageAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_pages.count || [self isPageLoaded:index]) return;
    JLShellSlotViewController* page = _pages[(NSUInteger)index];
    [self addChildViewController:page];
    page.view.hidden = YES;  // loads the view and instantiates the component
    // Below an overlay, should a page load after it (content pages are eager,
    // so today none does).
    if (_overlayPinned) [_pageArea addSubview:page.view positioned:NSWindowBelow relativeTo:_overlay.view];
    JLShellPinView(page.view, _pageArea);
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    if (!active || !_lazy || !self.isViewLoaded || _selected < 0) return;
    [self loadPageAtIndex:_selected];
    _pages[(NSUInteger)_selected].view.hidden = [self overlayCovers];
}

- (JLShellSlotViewController*)slotAtIndex:(NSUInteger)index {
    return index < _pages.count ? _pages[index] : nil;
}

- (void)tearDown {
    for (NSInteger i = 0; i < (NSInteger)_pages.count; ++i) {
        if ([self isPageLoaded:i]) [_pages[(NSUInteger)i] tearDown];
    }
}

- (void)setTrailingAccessory:(NSView*)accessory {
    if (accessory == _trailingAccessory) return;
    // Its constraints go with it; a view that moved to another header stays there.
    if (_trailingAccessory.superview == _header) [_trailingAccessory removeFromSuperview];
    _trailingAccessory = accessory;
    _accessoryTrailing = nil;
    if (self.isViewLoaded) [self installAccessory];
}

/// The trailing accessory's distance from the header's trailing edge: 8,
/// and the corner accessory's reserve when there is one; at least the
/// trailing reserve (a notch).
- (CGFloat)accessoryInset {
    return MAX(8 + (_cornerAccessory ? jl::shell::kCompactButtonReserve : 0), _trailingReserve);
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
                                                                                      constant:-8]];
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
                                                                                      constant:-8]];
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
    if (!_switcher || _elements.count != 2 || ![_slot isEqualToString:@"page"] ||
        ![_elements[1] isEqualToString:@"albumart_ext"] ||
        !([_elements[0] isEqualToString:@"simplaylist"] || [_elements[0] isEqualToString:@"playlist"])) return;
    const CGFloat room = NSWidth(_header.bounds) - MAX(8, _leadingReserve) - _header.buttonRoom;
    const CGFloat text = [_titles[0] sizeWithAttributes:@{NSFontAttributeName:_switcher.font}].width +
                         [_titles[1] sizeWithAttributes:@{NSFontAttributeName:_switcher.font}].width;
    const BOOL icons = room >= text + 110;
    if (icons == ([_switcher imageForSegment:0] != nil)) return;
    NSImageSymbolConfiguration* config = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightMedium];
    for (NSInteger i = 0; i < 2; ++i) {
        NSImage* image = icons ? [NSImage imageWithSystemSymbolName:i ? @"opticaldisc" : @"music.note.list"
                                           accessibilityDescription:nil] : nil;
        [_switcher setImage:[image imageWithSymbolConfiguration:config] forSegment:i];
    }
}

- (void)updateHeaderRoom {
    const CGFloat buttons = [self accessoryInset] + (_trailingAccessory ? NSWidth(_trailingAccessory.frame) + 8 : 0);
    if (_header.leadingRoom == _leadingReserve && _header.trailingRoom == _trailingReserve &&
        _header.buttonRoom == buttons) return;
    _header.leadingRoom = _leadingReserve;
    _header.trailingRoom = _trailingReserve;
    _header.buttonRoom = buttons;
    _header.needsDisplay = YES;
}

/// A single drawer tab gets a label when a header is otherwise needed.
- (void)syncHeader {
    const BOOL shown = _switcher != nil || _trailingAccessory != nil || _cornerAccessory != nil || _forcesHeader;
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
    _switcherLeading.constant = MAX(8, _leadingReserve);
    [self updateHeaderRoom];
}

- (void)setTrailingReserve:(CGFloat)trailingReserve {
    _trailingReserve = MAX(0, trailingReserve);
    _switcherTrailing.constant = -MAX(8, _trailingReserve);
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
    _overlayPinned = NO;
    if (overlay) {
        [self addChildViewController:overlay];
        if (self.isViewLoaded) [self pinOverlay];
    }
    if (self.isViewLoaded) [self applyOverlayShown];
}

/// Pins the overlay over every page, hidden until applyOverlayShown shows it.
- (void)pinOverlay {
    NSView* view = _overlay.view;  // loads the slot, which instantiates its element
    view.hidden = YES;
    [_pageArea addSubview:view];   // last: above the pages and the placeholder
    JLShellPinView(view, _pageArea);
    _overlayPinned = YES;
    [self applyOverlayShown];
}

- (void)setOverlayShown:(BOOL)overlayShown {
    _overlayShown = overlayShown;
    if (self.isViewLoaded) [self applyOverlayShown];
}

/// The overlay is wanted and in the page area.
- (BOOL)overlayCovers {
    return _overlayShown && _overlay && _overlayPinned;
}

/// The overlay over the page area, or the selected page with its segment.
- (void)applyOverlayShown {
    const BOOL covers = [self overlayCovers];
    if (_overlayPinned) _overlay.view.hidden = !covers;
    if ([self isPageLoaded:_selected]) _pages[(NSUInteger)_selected].view.hidden = covers;
    [self syncSegment];
    if (covers != _overlayVisible) {
        _overlayVisible = covers;
        // Hidden, not removed (a removed overlay is moving to other pages).
        if (covers) {
            JLShellLog([NSString stringWithFormat:@"%@: %@ over the pages", _slot, _overlay.elementName]);
        } else if (_overlay && _selected >= 0) {
            JLShellLog([NSString stringWithFormat:@"%@: %@", _slot, _titles[(NSUInteger)_selected]]);
        }
    }
}

/// The selected page's segment; none while the overlay covers the pages.
- (void)syncSegment {
    if (!_switcher) return;
    const NSInteger segment = [self overlayCovers] ? -1 : _selected;
    _switcher.selectedSegment = segment;
    // -1 may not take on every system's control: deselect explicitly too.
    if (segment < 0) {
        for (NSInteger i = 0; i < _switcher.segmentCount; ++i) [_switcher setSelected:NO forSegment:i];
    }
}

#pragma mark - Switching

/// A click on the switcher: the only selection that is remembered. While
/// the overlay is shown, the owner hides it first (the playlist is one
/// click away), then the clicked page is selected, even the one that was.
- (void)switchPage:(NSSegmentedControl*)sender {
    const NSInteger index = sender.selectedSegment;
    if ([self overlayCovers] && _overlayDismissHandler) _overlayDismissHandler();
    [self selectPage:index];
    if (_selectionKey.length && _selected >= 0) {
        jl::shell::config().saveString(_selectionKey.UTF8String, _elements[(NSUInteger)_selected].UTF8String);
    }
}

/// As switchPage: does for a click, without remembering the page.
- (BOOL)showPageAtIndex:(NSInteger)index {
    if (!self.isViewLoaded || index < 0 || index >= (NSInteger)_pages.count) return NO;
    if ([self overlayCovers] && _overlayDismissHandler) _overlayDismissHandler();
    [self selectPage:index];
    return YES;
}

- (void)selectPage:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_pages.count || index == _selected) return;
    if (_lazy && _active) [self loadPageAtIndex:index];  // its first selection while active
    const BOOL covered = [self overlayCovers];
    for (NSInteger i = 0; i < (NSInteger)_pages.count; ++i) {
        if ([self isPageLoaded:i]) _pages[(NSUInteger)i].view.hidden = (i != index) || covered;
    }
    _selected = index;
    [self syncSegment];
    // Content pages, and tabs with a switcher; a side's single page needs no line.
    if (_switcher || [_slot isEqualToString:@"page"]) {
        JLShellLog([NSString stringWithFormat:@"%@: %@", _slot, _titles[(NSUInteger)index]]);
    }
    if (_diagnostics) [self startCPUSampling];
    if (_pageSelectionHandler) _pageSelectionHandler(_elements[(NSUInteger)index]);
}

- (void)startCPUSampling {
    [_cpuTimer invalidate];
    _cpuSamples = 0;
    _cpuStart = JLShellProcessCPUSeconds();
    _wallStart = CACurrentMediaTime();
    __weak JLShellPagesViewController* weakSelf = self;
    _cpuTimer = [NSTimer scheduledTimerWithTimeInterval:kCPUWindow repeats:YES block:^(NSTimer* timer) {
        [weakSelf sampleCPU];
    }];
}

- (void)sampleCPU {
    const double cpu = JLShellProcessCPUSeconds();
    const CFTimeInterval now = CACurrentMediaTime();
    const double elapsed = now - _wallStart;
    const double percent = elapsed > 0 ? 100.0 * (cpu - _cpuStart) / elapsed : 0;
    _cpuStart = cpu;
    _wallStart = now;
    bool playing = false;
    try {
        playing = playback_control::get()->is_playing();
    } catch (...) {
    }
    JLShellLog([NSString stringWithFormat:@"cpu on page %@: %.1f%% of one core over %.1f s (%@)",
                _titles[(NSUInteger)_selected], percent, elapsed,
                playing ? @"playing" : @"stopped"]);
    if (++_cpuSamples >= kCPUWindows) {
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
