//
//  JLShellPane.mm
//  foo_jl_shell
//

#import "JLShellPane.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellPanel.h"
#import "JLShellSlot.h"

#include "shell/ShellGeometry.h"

#include <string>
#include <vector>

#pragma mark - View

/// Transparent and frame-based: places its items from jl::shell::paneItemFrames,
/// so the geometry has one source that the tests cover.
@interface JLShellPaneView : NSView
- (void)setItems:(NSArray<NSView*>*)items kinds:(const std::vector<jl::shell::PaneKind>&)kinds;
@end

@implementation JLShellPaneView {
    NSArray<NSView*>* _items;
    std::vector<jl::shell::PaneKind> _kinds;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        _items = @[];
        JLShellMakeFlexible(self);
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)setItems:(NSArray<NSView*>*)items kinds:(const std::vector<jl::shell::PaneKind>&)kinds {
    _items = [items copy];
    _kinds = kinds;
    self.needsLayout = YES;
}

- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed) self.needsLayout = YES;
}

- (void)layout {
    [super layout];
    const std::vector<jl::shell::SlotFrame> frames =
        jl::shell::paneItemFrames(NSWidth(self.bounds), NSHeight(self.bounds), _kinds);
    for (NSUInteger i = 0; i < _items.count && i < frames.size(); ++i) {
        const jl::shell::SlotFrame& frame = frames[i];
        NSRect rect = NSMakeRect(frame.x, frame.y, frame.width, frame.height);
        rect = [self backingAlignedRect:rect options:NSAlignAllEdgesNearest];
        if (!NSEqualRects(_items[i].frame, rect)) _items[i].frame = rect;
    }
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    return JLShellMenuFor(self) ?: [super menuForEvent:event];
}

@end

#pragma mark - Controller

@implementation JLShellPaneViewController {
    NSMutableArray<JLShellPanelViewController*>* _panels;  // in _elements order
    NSMutableArray<JLShellPanelViewController*>* _parked;  // hidden, in _keep order
}

- (instancetype)initWithElements:(NSArray<NSString*>*)elements
                            keep:(NSArray<NSString*>*)keep
                            look:(const jl::shell::EffectiveLook&)look {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _elements = [elements copy] ?: @[];
        _keep = [keep copy] ?: @[];
        _look = look;
        _panels = [NSMutableArray array];
        _parked = [NSMutableArray array];
    }
    return self;
}

- (void)loadView {
    // At its minimum height: a pane first opened before it was sized (a
    // column too short to size it folded) unfolds to this, and in a window
    // too short for it AppKit grows the window by that much.
    self.view = [[JLShellPaneView alloc] initWithFrame:NSMakeRect(0, 0, 480, jl::shell::kPaneMinHeight)];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self rebuildPanels];
}

- (void)setElements:(NSArray<NSString*>*)elements keep:(NSArray<NSString*>*)keep {
    NSArray<NSString*>* nextElements = [elements copy] ?: @[];
    NSArray<NSString*>* nextKeep = [keep copy] ?: @[];
    if ([nextElements isEqualToArray:_elements] && [nextKeep isEqualToArray:_keep]) return;
    _elements = nextElements;
    _keep = nextKeep;
    if (self.isViewLoaded) [self rebuildPanels];
}

- (void)setLook:(jl::shell::EffectiveLook)look {
    _look = look;
    for (JLShellPanelViewController* panel in _panels) panel.look = look;
    for (JLShellPanelViewController* panel in _parked) panel.look = look;
}

- (NSView*)firstVisualiserView {
    JLShellPanelViewController* panel = _panels.firstObject;
    if (!panel) return nil;
    return panel.slotController.hostedController.view ?: panel.view;
}

/// Keeps the panels of elements that stay (their visualisers keep running
/// state and streams), unparks those that come back, adds what is new,
/// parks what leaves but is kept, and removes the rest.
- (void)rebuildPanels {
    NSMutableDictionary<NSString*, JLShellPanelViewController*>* existing = [NSMutableDictionary dictionary];
    for (JLShellPanelViewController* panel in [_panels arrayByAddingObjectsFromArray:_parked]) {
        NSString* element = panel.slotController.elementName;
        if (element && !existing[element] && ([_elements containsObject:element] || [_keep containsObject:element])) {
            existing[element] = panel;
        } else {
            [self removePanel:panel];
        }
    }

    NSMutableArray<JLShellPanelViewController*>* panels = [NSMutableArray array];
    NSMutableArray<NSView*>* views = [NSMutableArray array];
    std::vector<jl::shell::PaneKind> kinds;
    for (NSString* element in _elements) {
        JLShellPanelViewController* panel = existing[element];
        if (panel) {
            [existing removeObjectForKey:element];
            panel.view.hidden = NO;  // back from parking: its visualiser resumes
        } else {
            panel = [self addPanelForElement:element];
        }
        [panels addObject:panel];
        [views addObject:panel.view];
        kinds.push_back(jl::shell::paneKindOf(std::string(element.UTF8String ?: "")));
    }

    // What is left is in _keep and out of the pane: hidden, in the window,
    // out of the frame layout, so its visualiser pauses and keeps its stream
    // (a recent enough version; an older one drops it at each hide).
    NSMutableArray<JLShellPanelViewController*>* parked = [NSMutableArray array];
    for (NSString* element in _keep) {
        JLShellPanelViewController* panel = existing[element];
        if (!panel) continue;
        [existing removeObjectForKey:element];
        panel.view.hidden = YES;
        [parked addObject:panel];
    }
    _panels = panels;
    _parked = parked;
    [(JLShellPaneView*)self.view setItems:views kinds:kinds];
}

- (JLShellPanelViewController*)addPanelForElement:(NSString*)element {
    JLShellPanelViewController* panel = [[JLShellPanelViewController alloc] initWithElementName:element
                                                                                           slot:@"pane"
                                                                                           look:_look];
    [self addChildViewController:panel];
    NSView* view = panel.view;  // loads the panel, which instantiates the element
    view.autoresizingMask = NSViewNotSizable;  // placed by frame in -layout
    [self.view addSubview:view];
    return panel;
}

/// The visualiser leaves the window first, while still a child, then the panel.
- (void)removePanel:(JLShellPanelViewController*)panel {
    [panel.slotController tearDown];
    if (panel.viewLoaded) [panel.view removeFromSuperview];
    [panel removeFromParentViewController];
}

- (void)tearDown {
    for (JLShellPanelViewController* panel in _panels) [self removePanel:panel];
    for (JLShellPanelViewController* panel in _parked) [self removePanel:panel];
    [_panels removeAllObjects];
    [_parked removeAllObjects];
    _elements = @[];
    _keep = @[];
    if (self.isViewLoaded) [(JLShellPaneView*)self.view setItems:@[] kinds:{}];
}

@end
