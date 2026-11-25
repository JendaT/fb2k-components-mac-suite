//
//  JLShellTransport.mm
//  foo_jl_shell
//

#import "JLShellTransport.h"
#import "JLShellHost.h"
#import "JLShellSlot.h"

@implementation JLShellTransportViewController {
    NSString* _controls;
    NSString* _seekbar;
    CGFloat _controlsWidth;
    CGFloat _height;
}

- (instancetype)initWithControls:(NSString*)controls
                         seekbar:(NSString*)seekbar
                   controlsWidth:(CGFloat)controlsWidth
                          height:(CGFloat)height {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _controls = [controls copy];
        _seekbar = [seekbar copy];
        _controlsWidth = controlsWidth;
        _height = height;
    }
    return self;
}

- (void)loadView {
    self.view = [[JLShellSlotView alloc] initWithFrame:NSMakeRect(0, 0, 800, _height)];
}

// The capsule surface. Its content view is pinned to the surface's edges
// with constraints, whatever view hierarchy the glass builds internally.
- (NSView*)makeSurfaceWithContent:(NSView*)content {
    content.translatesAutoresizingMaskIntoConstraints = NO;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:self.view.bounds];
        glass.cornerRadius = _height / 2.0;
        glass.contentView = content;
        if ([content isDescendantOf:glass]) {
            // The glass decides where the content view lives; only add constraints.
            JLShellPinEdges(content, glass);
            JLShellLog(@"transport: glass capsule (NSGlassEffectView)");
        } else {
            // Not in the hierarchy yet, so constraints to the glass would throw.
            content.translatesAutoresizingMaskIntoConstraints = YES;
            content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            content.frame = glass.bounds;
            JLShellLog(@"transport: glass capsule (NSGlassEffectView, content sized by frame)");
        }
        return glass;
    }
#endif
    NSVisualEffectView* vibrancy = [[NSVisualEffectView alloc] initWithFrame:self.view.bounds];
    vibrancy.material = NSVisualEffectMaterialHeaderView;
    vibrancy.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    vibrancy.state = NSVisualEffectStateFollowsWindowActiveState;
    vibrancy.wantsLayer = YES;
    vibrancy.layer.cornerRadius = _height / 2.0;
    vibrancy.layer.masksToBounds = YES;
    JLShellPinView(content, vibrancy);
    JLShellLog(@"transport: vibrancy capsule (pre-macOS 26)");
    return vibrancy;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    NSView* content = [[NSView alloc] initWithFrame:self.view.bounds];
    NSView* surface = [self makeSurfaceWithContent:content];
    JLShellPinView(surface, self.view);

    // The rounded ends clip anything placed right at the edge.
    const CGFloat inset = MAX(16.0, _height * 0.4);
    const CGFloat vertical = 8.0;
    const CGFloat gap = 12.0;

    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray array];
    NSLayoutXAxisAnchor* nextLeading = content.leadingAnchor;
    CGFloat nextConstant = inset;

    if (_controls.length) {
        JLShellSlotViewController* slot = [[JLShellSlotViewController alloc] initWithElementName:_controls slot:@"transport"];
        [self addChildViewController:slot];
        NSView* v = slot.view;
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:v];
        [constraints addObjectsFromArray:@[
            [v.leadingAnchor constraintEqualToAnchor:nextLeading constant:nextConstant],
            [v.topAnchor constraintEqualToAnchor:content.topAnchor constant:vertical],
            [v.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-vertical],
            [v.widthAnchor constraintEqualToConstant:_controlsWidth],
        ]];
        nextLeading = v.trailingAnchor;
        nextConstant = gap;
    }

    if (_seekbar.length) {
        JLShellSlotViewController* slot = [[JLShellSlotViewController alloc] initWithElementName:_seekbar slot:@"transport"];
        [self addChildViewController:slot];
        NSView* v = slot.view;
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:v];
        [constraints addObjectsFromArray:@[
            [v.leadingAnchor constraintEqualToAnchor:nextLeading constant:nextConstant],
            [v.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-inset],
            [v.topAnchor constraintEqualToAnchor:content.topAnchor constant:vertical],
            [v.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-vertical],
        ]];
    }

    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:constraints];
}

@end
