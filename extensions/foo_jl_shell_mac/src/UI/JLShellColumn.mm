//
//  JLShellColumn.mm
//  foo_jl_shell
//

#import "JLShellColumn.h"
#import "JLShellHost.h"
#import "JLShellPages.h"
#import "JLShellPane.h"
#import "JLShellPanel.h"
#import "JLShellSlot.h"

#include "Bridge.h"
#include "shell/ColumnContents.h"
#include "shell/fb2k/ShellContext.h"

#include <memory>

@implementation JLShellColumnViewController {
    std::unique_ptr<jl::shell::ColumnContents> _contents;
    JLShellSlotViewController* _overlay;   // created with the first overlay name, kept until the column goes
    JLShellPanelViewController* _contentPanel;
    JLShellPaneViewController* _pane;
}

- (instancetype)initWithLook:(const jl::shell::EffectiveLook&)look
                paneElements:(NSArray<NSString*>*)paneElements
                        keep:(NSArray<NSString*>*)keep
                     overlay:(NSString*)overlay {
    if ((self = [super initWithOpenKey:jl::shell::keys::kPaneOpen heightKey:jl::shell::keys::kPaneHeight logName:@"pane"])) {
        _look = look;
        _contents = std::make_unique<jl::shell::ColumnContents>(jl::shell::config(), jl::strs(paneElements), jl::strs(keep),
                                                                jl::str(overlay));
        [self takeOverlay];
        self.toggle.accessibilityLabel = jl::ns(jl::shell::ColumnContents::kToggleName);
        self.toggle.offersPaneMenu = YES;
        self.showTip = jl::ns(jl::shell::ColumnContents::kShowTip);
        self.hideTip = jl::ns(jl::shell::ColumnContents::kHideTip);
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_pages) [_contentPanel showChild:_pages];
    if (!_contents->elements().empty()) [self addPane];
}

#pragma mark - JLShellFoldViewController

- (NSViewController*)topController {
    _contentPanel = [[JLShellPanelViewController alloc] initWithLook:_look];
    return _contentPanel;
}

/// The overlay shows with the pane, at once; the pane keeps its animation.
- (void)foldWillOpen {
    _pages.overlayShown = _contents->overlayShown(true);
}

- (void)foldDidChange {
    [self syncOverlay];
}

- (NSString*)foldLogDetail {
    return [jl::ns(_contents->elements()) componentsJoinedByString:@", "];
}

/// The first-build check: a folded pane must keep its visualisers in the
/// window, hidden, or they would drop their streams (expected yes/yes).
- (void)foldDidFirstCollapse {
    NSView* visualiser = _pane.firstVisualiserView;
    JLShellLog([NSString stringWithFormat:@"pane: collapsed; visualiser window=%@ hidden=%@",
                visualiser.window ? @"yes" : @"no", visualiser.isHiddenOrHasHiddenAncestor ? @"yes" : @"no"]);
}

#pragma mark - Pages and look

- (JLShellPanelViewController*)contentPanel {
    return _contentPanel;
}

- (void)showPages:(JLShellPagesViewController*)pages {
    JLShellPagesViewController* old = _pages;
    _pages = pages;
    if (old && old != pages) {
        old.trailingAccessory = nil;  // the toggle leaves the old header
        [old tearDown];               // each element leaves the window first, as the pane's do
        // Then the overlay moves to the new pages (after the teardown, so no
        // old page is shown again on its way out): it leaves the window here
        // and comes back with them, so its next show waits for a new stream.
        old.overlay = nil;
        old.overlayDismissHandler = nil;
        old.pageSelectionHandler = nil;
    }
    pages.trailingAccessory = self.hasPane ? self.toggle : nil;
    __weak JLShellColumnViewController* weakSelf = self;
    pages.overlayDismissHandler = ^{
        // A page clicked over the overlay: the pane folds, which hides it.
        JLShellColumnViewController* strongSelf = weakSelf;
        if (strongSelf.open) [strongSelf toggleFold:nil];
    };
    pages.pageSelectionHandler = ^(NSString* element) {
        [weakSelf followPage:element];
    };
    pages.overlay = _overlay;
    [self syncOverlay];
    if (self.isViewLoaded) [_contentPanel showChild:pages];
}

- (void)setLook:(jl::shell::EffectiveLook)look {
    _look = look;
    _contentPanel.look = look;
    _pane.look = look;
}

#pragma mark - Fold per page (S2)

- (std::vector<std::string>)pageElements {
    return jl::strs(_pages.elements);
}

/// The page selected: the pane opens or folds as that page wants, without
/// writing its fold.
- (void)followPage:(NSString*)element {
    if (const auto wanted = _contents->foldForPage([self pageElements], jl::str(element))) {
        [self setOpen:*wanted reason:[NSString stringWithFormat:@"page %@", element]];
    }
}

#pragma mark - Pane

- (BOOL)hasPane {
    return _contents->hasPane();
}

- (void)setPaneElements:(NSArray<NSString*>*)paneElements keep:(NSArray<NSString*>*)keep overlay:(NSString*)overlay {
    const auto change = _contents->set(jl::strs(paneElements), jl::strs(keep), jl::str(overlay));
    if (!change.any()) return;
    if (change.overlay) [self takeOverlay];
    if (change.pane && self.isViewLoaded) {
        if (_contents->elements().empty()) {
            [self removePane];
        } else if (_pane) {
            [_pane setElements:paneElements keep:keep];
        } else {
            [self addPane];
        }
    }
    _pages.trailingAccessory = self.hasPane ? self.toggle : nil;
    [self syncOverlay];
    [self syncToggle];
}

/// The slot for the overlay's element, created or replaced as needed.
- (void)takeOverlay {
    using Slot = jl::shell::ColumnContents::OverlaySlot;
    const auto current = _overlay ? std::optional<std::string>(jl::str(_overlay.elementName)) : std::nullopt;
    const Slot slot = _contents->overlaySlot(current);
    if (slot == Slot::Keep) return;
    if (slot == Slot::Replace) {
        [_overlay tearDown];  // its element leaves the window first, while still a child
        _pages.overlay = nil;
    }
    _overlay = [[JLShellSlotViewController alloc] initWithElementName:jl::ns(_contents->overlay()) slot:@"page"];
    _pages.overlay = _overlay;  // pinned now, or when the pages load
}

- (void)syncOverlay {
    _pages.overlayShown = _contents->overlayShown(self.open);
}

- (void)addPane {
    _pane = [[JLShellPaneViewController alloc] initWithElements:jl::ns(_contents->elements())
                                                              keep:jl::ns(_contents->keep())
                                                              look:_look];
    [self setBottomController:_pane];
}

- (void)removePane {
    if (!_pane) return;
    [_pane tearDown];  // each visualiser, parked ones too, leaves the window first, while still a child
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

/// With nothing to show (no pane elements, no overlay) nothing flips: the
/// base's no-bottom flip is for the overlay alone.
- (IBAction)toggleFold:(id)sender {
    if (!self.hasPane) {
        [self syncToggle];
        return;
    }
    const bool shared = _contents->sharedOpen();  // before the toggle writes it
    [super toggleFold:sender];
    _contents->rememberFold([self pageElements], jl::str(_pages.selectedElement), self.open, shared);
}

@end
