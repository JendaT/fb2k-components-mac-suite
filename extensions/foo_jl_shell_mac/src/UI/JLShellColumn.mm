//
//  JLShellColumn.mm
//  foo_jl_shell
//

#import "JLShellColumn.h"
#import "JLShellHost.h"
#import "JLShellPages.h"
#import "JLShellPane.h"
#import "JLShellPanel.h"

@implementation JLShellColumnViewController {
    NSArray<NSString*>* _paneElements;
    JLShellPanelViewController* _contentPanel;
    JLShellPagesViewController* _pages;
    JLShellPaneViewController* _pane;
}

- (instancetype)initWithLook:(jlshell::Look)look paneElements:(NSArray<NSString*>*)paneElements {
    if ((self = [super initWithOpenKey:jlshell::keys::kPaneOpen heightKey:jlshell::keys::kPaneHeight logName:@"pane"])) {
        _look = look;
        _paneElements = [paneElements copy] ?: @[];
        self.toggle.accessibilityLabel = @"Visualisations";
        self.showTip = @"Show Visualisations";
        self.hideTip = @"Hide Visualisations";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_pages) [_contentPanel showChild:_pages];
    if (_paneElements.count) [self addPane];
}

#pragma mark - JLShellFoldViewController

- (NSViewController*)topController {
    _contentPanel = [[JLShellPanelViewController alloc] initWithLook:_look];
    return _contentPanel;
}

- (NSString*)foldLogDetail {
    return [_paneElements componentsJoinedByString:@", "];
}

/// The first-build check: a folded pane must keep its visualisers in the
/// window, hidden, or they would drop their streams (expected yes/yes).
- (void)foldDidFirstCollapse {
    NSView* visualiser = _pane.firstVisualiserView;
    JLShellLog([NSString stringWithFormat:@"pane: collapsed; visualiser window=%@ hidden=%@",
                visualiser.window ? @"yes" : @"no", visualiser.isHiddenOrHasHiddenAncestor ? @"yes" : @"no"]);
}

#pragma mark - Pages and look

- (void)showPages:(JLShellPagesViewController*)pages {
    JLShellPagesViewController* old = _pages;
    _pages = pages;
    if (old && old != pages) {
        old.trailingAccessory = nil;  // the toggle leaves the old header
        [old tearDown];               // each element leaves the window first, as the pane's do
    }
    pages.trailingAccessory = self.hasPane ? self.toggle : nil;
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
            [self removePane];
        } else if (_pane) {
            _pane.elements = elements;
        } else {
            [self addPane];
        }
    }
    _pages.trailingAccessory = self.hasPane ? self.toggle : nil;
    [self syncToggle];
}

- (void)addPane {
    _pane = [[JLShellPaneViewController alloc] initWithElements:_paneElements look:_look];
    [self setBottomController:_pane];
}

- (void)removePane {
    if (!_pane) return;
    [_pane tearDown];  // each visualiser leaves the window first, while still a child
    [self setBottomController:nil];
    _pane = nil;
}

- (void)preparePane {
    [self prepareFold];
}

- (BOOL)isPaneOpen {
    return self.open;
}

- (IBAction)togglePane:(id)sender {
    [self toggleFold:sender];
}

@end
