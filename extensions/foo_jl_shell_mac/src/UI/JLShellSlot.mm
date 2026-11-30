//
//  JLShellSlot.mm
//  foo_jl_shell
//

#import "JLShellSlot.h"
#import "JLShellHost.h"

#include "../Core/ShellGeometry.h"

@implementation JLShellSlotView

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        JLShellMakeFlexible(self);
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)removeContent {
    for (NSView* subview in [self.subviews copy]) {
        [subview removeFromSuperview];
    }
}

- (void)hostView:(NSView*)view {
    [self hostView:view pinning:JLShellSlotPinningFit];
}

- (void)hostView:(NSView*)view pinning:(JLShellSlotPinning)pinning {
    [self removeContent];
    // Shell policy: whatever the component prefers, the slot decides its size.
    JLShellMakeFlexible(view);
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:view];
    // The safe area keeps components clear of window chrome: a full-bleed
    // titlebar above the sidebar, or glass the content extends beneath.
    NSLayoutGuide* safe = self.safeAreaLayoutGuide;
    NSMutableArray<NSLayoutConstraint*>* edges = [NSMutableArray arrayWithArray:@[
        [view.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [view.topAnchor constraintEqualToAnchor:safe.topAnchor],
    ]];
    if (pinning == JLShellSlotPinningOverflow) {
        // At least the slot's size, and exactly it when nothing inside asks
        // for more; below every holding priority, so the view's own size
        // never moves a split or the window (see the header).
        [edges addObjectsFromArray:@[
            [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:safe.trailingAnchor],
            [view.bottomAnchor constraintGreaterThanOrEqualToAnchor:safe.bottomAnchor],
        ]];
        for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
        NSArray<NSLayoutConstraint*>* preferred = @[
            [view.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
            [view.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        ];
        for (NSLayoutConstraint* constraint in preferred) constraint.priority = jlshell::kOverflowPinPriority;
        [edges addObjectsFromArray:preferred];
    } else {
        [edges addObjectsFromArray:@[
            [view.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
            [view.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        ]];
        for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
    }
    [NSLayoutConstraint activateConstraints:edges];
}

- (void)showPlaceholder:(NSString*)text {
    [self removeContent];
    NSTextField* label = [NSTextField wrappingLabelWithString:text];
    label.alignment = NSTextAlignmentCenter;
    label.font = [NSFont systemFontOfSize:12];
    label.textColor = NSColor.secondaryLabelColor;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    JLShellMakeFlexible(label);
    [self addSubview:label];

    NSArray<NSLayoutConstraint*>* constraints = @[
        [label.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:8],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],
    ];
    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:constraints];
}

@end

@implementation JLShellSlotViewController

- (instancetype)initWithElementName:(NSString*)elementName slot:(NSString*)slot {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _elementName = [elementName copy];
        _slot = [slot copy];
    }
    return self;
}

- (void)loadView {
    self.view = [[JLShellSlotView alloc] initWithFrame:NSMakeRect(0, 0, 240, 240)];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    JLShellSlotView* slotView = (JLShellSlotView*)self.view;

    NSString* error = nil;
    NSDictionary<NSString*, NSString*>* params = @{ @"jl_host": @"shell", @"jl_slot": _slot };
    NSViewController* controller = JLShellInstantiateElement(_elementName, params, &error);

    if (controller) {
        _hostedController = controller;
        [self addChildViewController:controller];
        [slotView hostView:controller.view pinning:_pinning];
        JLShellLog([NSString stringWithFormat:@"%@: hosted %@", _slot, _elementName]);
    } else {
        NSString* reason = error ?: @"unavailable";
        [slotView showPlaceholder:[NSString stringWithFormat:@"%@\n%@", _elementName, reason]];
        JLShellLog([NSString stringWithFormat:@"%@: %@ %@", _slot, _elementName, reason]);
    }
}

- (void)tearDown {
    NSViewController* hosted = _hostedController;
    if (!hosted) return;
    _hostedController = nil;
    [hosted.view removeFromSuperview];
    [hosted removeFromParentViewController];
}

@end
