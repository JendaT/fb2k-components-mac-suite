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

#include "shell/ShellPages.h"
#include "shell/fb2k/ShellContext.h"

#include <string>
#include <vector>

@implementation JLShellColumnViewController {
    NSArray<NSString*>* _paneElements;
    NSArray<NSString*>* _paneKeep;
    NSString* _overlayName;                // "" for none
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
        _paneElements = [paneElements copy] ?: @[];
        _paneKeep = [keep copy] ?: @[];
        _overlayName = @"";
        [self takeOverlayName:overlay];
        self.toggle.accessibilityLabel = @"Visualisations";
        self.toggle.offersPaneMenu = YES;
        self.showTip = @"Show Visualisations (right-click for modes)";
        self.hideTip = @"Hide Visualisations (right-click for modes)";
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

/// The overlay shows with the pane, at once; the pane keeps its animation.
- (void)foldWillOpen {
    _pages.overlayShown = _overlayName.length > 0;
}

- (void)foldDidChange {
    [self syncOverlay];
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

/// Each page keeps its own fold: only in a layout with a Browser page, and
/// not while the pane mode covers the pages (core/shell/ShellPages.h).
- (BOOL)foldFollowsPage {
    if (!self.hasPane || !_pages) return NO;
    std::vector<std::string> elements;
    for (NSString* element in _pages.elements) elements.emplace_back(element.UTF8String ?: "");
    return jl::shell::foldFollowsPage(jl::shell::browserPageIndex(elements) >= 0, _overlayName.length > 0);
}

/// The page selected: the pane opens or folds as that page wants, its own
/// fold or pane_open (the Browser page: folded), without writing either.
- (void)followPage:(NSString*)element {
    if (![self foldFollowsPage]) return;
    const bool shared = jl::shell::config().loadInt(jl::shell::keys::kPaneOpen, 0) != 0;
    const jl::shell::PageFolds folds =
        jl::shell::parsePageFolds(jl::shell::config().loadString(jl::shell::keys::kPaneOpenPages, ""));
    const BOOL wanted = jl::shell::pageWantsPaneOpen(folds, element.UTF8String ?: "", shared);
    [self setOpen:wanted reason:[NSString stringWithFormat:@"page %@", element]];
}

/// After a toggle: the selected page's own fold is the new state, and every
/// other page of the layout without one gets the one it showed before
/// (`shared`: pane_open before the toggle, which the toggle itself has
/// written since), so the toggle moves no other page.
- (void)rememberPageFoldWithShared:(bool)shared {
    if (![self foldFollowsPage]) return;
    NSString* element = _pages.selectedElement;
    if (!element.length) return;
    std::vector<std::string> pages;
    for (NSString* page in _pages.elements) pages.emplace_back(page.UTF8String ?: "");
    const jl::shell::PageFolds folds =
        jl::shell::parsePageFolds(jl::shell::config().loadString(jl::shell::keys::kPaneOpenPages, ""));
    const jl::shell::PageFolds after = jl::shell::foldsAfterToggle(folds, pages, element.UTF8String ?: "", self.open, shared);
    jl::shell::config().saveString(jl::shell::keys::kPaneOpenPages, jl::shell::pageFoldsToStored(after).c_str());
}

#pragma mark - Pane

- (BOOL)hasPane {
    return _paneElements.count > 0 || _overlayName.length > 0;
}

- (void)setPaneElements:(NSArray<NSString*>*)paneElements keep:(NSArray<NSString*>*)keep overlay:(NSString*)overlay {
    NSArray<NSString*>* elements = [paneElements copy] ?: @[];
    NSArray<NSString*>* kept = [keep copy] ?: @[];
    const BOOL paneChanged = ![elements isEqualToArray:_paneElements] || ![kept isEqualToArray:_paneKeep];
    const BOOL overlayChanged = ![(overlay ?: @"") isEqualToString:_overlayName];
    if (!paneChanged && !overlayChanged) return;
    _paneElements = elements;
    _paneKeep = kept;
    if (overlayChanged) [self takeOverlayName:overlay];
    if (paneChanged && self.isViewLoaded) {
        if (elements.count == 0) {
            [self removePane];
        } else if (_pane) {
            [_pane setElements:elements keep:kept];
        } else {
            [self addPane];
        }
    }
    _pages.trailingAccessory = self.hasPane ? self.toggle : nil;
    [self syncOverlay];
    [self syncToggle];
}

/// Records the overlay element. The first name creates the overlay slot;
/// leaving the mode keeps it, hidden, so coming back is instant (with a
/// Spectrogram that keeps its stream while hidden, see the header).
- (void)takeOverlayName:(NSString*)overlay {
    _overlayName = [overlay copy] ?: @"";
    if (!_overlayName.length || [_overlay.elementName isEqualToString:_overlayName]) return;
    if (_overlay) {
        // Another element (no mode asks for one today): the old one goes,
        // its element leaving the window first while still a child.
        [_overlay tearDown];
        _pages.overlay = nil;
    }
    _overlay = [[JLShellSlotViewController alloc] initWithElementName:_overlayName slot:@"page"];
    _pages.overlay = _overlay;  // pinned now, or when the pages load
}

/// The overlay covers the pages exactly while the pane is open in its mode.
- (void)syncOverlay {
    _pages.overlayShown = self.open && _overlayName.length > 0;
}

- (void)addPane {
    _pane = [[JLShellPaneViewController alloc] initWithElements:_paneElements keep:_paneKeep look:_look];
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
    const bool shared = jl::shell::config().loadInt(jl::shell::keys::kPaneOpen, 0) != 0;  // before the toggle writes it
    [super toggleFold:sender];
    [self rememberPageFoldWithShared:shared];
}

@end
