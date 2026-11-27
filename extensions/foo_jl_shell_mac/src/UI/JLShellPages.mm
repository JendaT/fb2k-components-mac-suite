//
//  JLShellPages.mm
//  foo_jl_shell
//

#import "JLShellPages.h"
#import "JLShellHost.h"
#import "JLShellSlot.h"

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
        @"albumart_ext": @"Now Playing",
        @"spectrum": @"Spectrum",
        @"vectorscope": @"Vectorscope",
        @"biography": @"Biography",
        @"queue_manager": @"Queue",
        @"plorg": @"Playlists",
    };
    return titles[element] ?: JLShellElementDisplayName(element) ?: element;
}

@implementation JLShellPagesViewController {
    NSArray<NSString*>* _elements;
    NSArray<NSString*>* _titles;
    NSMutableArray<JLShellSlotViewController*>* _pages;
    NSSegmentedControl* _switcher;
    NSInteger _selected;
    BOOL _diagnostics;
    BOOL _loggedSafeArea;
    NSTimer* _cpuTimer;
    double _cpuStart;
    CFTimeInterval _wallStart;
    NSInteger _cpuSamples;
}

- (instancetype)initWithPageElements:(NSArray<NSString*>*)elements
                              titles:(NSArray<NSString*>*)titles
                         diagnostics:(BOOL)diagnostics {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _elements = [elements copy];
        _diagnostics = diagnostics;
        NSMutableArray<NSString*>* resolved = [NSMutableArray array];
        for (NSUInteger i = 0; i < elements.count; ++i) {
            NSString* given = i < titles.count ? titles[i] : nil;
            [resolved addObject:given.length ? given : JLShellPageTitle(elements[i])];
        }
        _titles = resolved;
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

    if (_elements.count == 0) {
        [(JLShellSlotView*)root showPlaceholder:@"No pages configured"];
        return;
    }

    JLShellSlotView* pageArea = [[JLShellSlotView alloc] initWithFrame:root.bounds];
    pageArea.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:pageArea];

    // Pages and the switcher stay inside the safe area: when the content
    // extends beneath the floating sidebar or a full-bleed titlebar, hosted
    // components would otherwise draw under the glass.
    NSLayoutGuide* safe = root.safeAreaLayoutGuide;
    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
        [pageArea.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [pageArea.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [pageArea.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
    ]];

    if (_elements.count > 1) {
        _switcher = [NSSegmentedControl segmentedControlWithLabels:_titles
                                                      trackingMode:NSSegmentSwitchTrackingSelectOne
                                                            target:self
                                                            action:@selector(switchPage:)];
        _switcher.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:_switcher];
        // Centred and unconstrained in width: it never pushes the content area.
        [constraints addObjectsFromArray:@[
            [_switcher.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
            [_switcher.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
            [pageArea.topAnchor constraintEqualToAnchor:_switcher.bottomAnchor constant:8],
        ]];
    } else {
        [constraints addObject:[pageArea.topAnchor constraintEqualToAnchor:safe.topAnchor]];
    }
    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:constraints];

    for (NSString* element in _elements) {
        JLShellSlotViewController* page = [[JLShellSlotViewController alloc] initWithElementName:element slot:@"page"];
        [self addChildViewController:page];
        page.view.hidden = YES;              // loads the view and instantiates the component
        JLShellPinView(page.view, pageArea);
        [_pages addObject:page];
    }

    [self selectPage:0];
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

- (void)switchPage:(NSSegmentedControl*)sender {
    [self selectPage:sender.selectedSegment];
}

- (void)selectPage:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_pages.count || index == _selected) return;
    for (NSInteger i = 0; i < (NSInteger)_pages.count; ++i) {
        _pages[(NSUInteger)i].view.hidden = (i != index);
    }
    _selected = index;
    _switcher.selectedSegment = index;
    JLShellLog([NSString stringWithFormat:@"page: %@", _titles[(NSUInteger)index]]);
    if (_diagnostics) [self startCPUSampling];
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
