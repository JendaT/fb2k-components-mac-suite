//
//  JLShellPane.mm
//  foo_jl_shell
//

#import "JLShellPane.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellPanel.h"
#import "JLShellSlot.h"

#include "../Core/ShellGeometry.h"

#include <string>
#include <vector>

#pragma mark - View

/// Transparent and frame-based: places its items from jlshell::paneItemFrames,
/// so the geometry has one source that the tests cover.
@interface JLShellPaneView : NSView
- (void)setItems:(NSArray<NSView*>*)items kinds:(const std::vector<jlshell::PaneKind>&)kinds;
@end

@implementation JLShellPaneView {
    NSArray<NSView*>* _items;
    std::vector<jlshell::PaneKind> _kinds;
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

- (void)setItems:(NSArray<NSView*>*)items kinds:(const std::vector<jlshell::PaneKind>&)kinds {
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
    const std::vector<jlshell::SlotFrame> frames =
        jlshell::paneItemFrames(NSWidth(self.bounds), NSHeight(self.bounds), _kinds);
    for (NSUInteger i = 0; i < _items.count && i < frames.size(); ++i) {
        const jlshell::SlotFrame& frame = frames[i];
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
}

- (instancetype)initWithElements:(NSArray<NSString*>*)elements look:(jlshell::Look)look {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _elements = [elements copy];
        _look = look;
        _panels = [NSMutableArray array];
    }
    return self;
}

- (void)loadView {
    // At its minimum height: a pane first opened before it was sized (a
    // column too short to size it folded) unfolds to this, and in a window
    // too short for it AppKit grows the window by that much.
    self.view = [[JLShellPaneView alloc] initWithFrame:NSMakeRect(0, 0, 480, jlshell::kPaneMinHeight)];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self rebuildPanels];
}

- (void)setElements:(NSArray<NSString*>*)elements {
    if ([elements isEqualToArray:_elements]) return;
    _elements = [elements copy];
    if (self.isViewLoaded) [self rebuildPanels];
}

- (void)setLook:(jlshell::Look)look {
    _look = look;
    for (JLShellPanelViewController* panel in _panels) panel.look = look;
}

- (NSView*)firstVisualiserView {
    JLShellPanelViewController* panel = _panels.firstObject;
    if (!panel) return nil;
    return panel.slotController.hostedController.view ?: panel.view;
}

/// Keeps the panels of elements that stay (their visualisers keep running
/// state and streams), removes the rest, adds what is new.
- (void)rebuildPanels {
    NSMutableDictionary<NSString*, JLShellPanelViewController*>* kept = [NSMutableDictionary dictionary];
    for (JLShellPanelViewController* panel in _panels) {
        NSString* element = panel.slotController.elementName;
        if (element && !kept[element] && [_elements containsObject:element]) {
            kept[element] = panel;
        } else {
            [self removePanel:panel];
        }
    }

    NSMutableArray<JLShellPanelViewController*>* panels = [NSMutableArray array];
    NSMutableArray<NSView*>* views = [NSMutableArray array];
    std::vector<jlshell::PaneKind> kinds;
    for (NSString* element in _elements) {
        JLShellPanelViewController* panel = kept[element];
        if (panel) {
            [kept removeObjectForKey:element];
        } else {
            panel = [self addPanelForElement:element];
        }
        [panels addObject:panel];
        [views addObject:panel.view];
        kinds.push_back(jlshell::paneKindOf(std::string(element.UTF8String ?: "")));
    }
    _panels = panels;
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
    [_panels removeAllObjects];
    _elements = @[];
    if (self.isViewLoaded) [(JLShellPaneView*)self.view setItems:@[] kinds:{}];
}

@end
