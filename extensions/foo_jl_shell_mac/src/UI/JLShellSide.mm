//
//  JLShellSide.mm
//  foo_jl_shell
//

#import "JLShellSide.h"
#import "JLShellHost.h"
#import "JLShellPages.h"
#import "JLShellPanel.h"
#import "JLShellSlot.h"

#include "Bridge.h"
#include "shell/DrawerModel.h"

@implementation JLShellSideViewController {
    BOOL _inspector;
    NSArray<NSString*>* _drawerElements;
    JLShellPagesViewController* _topPages;     // the side's elements, a page each
    JLShellPanelViewController* _topPanel;
    JLShellPanelViewController* _drawerPanel;  // only while the drawer has tabs
    JLShellPagesViewController* _drawerPages;
}

- (instancetype)initWithElementNames:(NSArray<NSString*>*)elements
                                slot:(NSString*)slot
                      drawerElements:(NSArray<NSString*>*)tabs
                           inspector:(BOOL)inspector
                                look:(const jl::shell::EffectiveLook&)look {
    self = [super initWithOpenKey:inspector ? jl::shell::keys::kInspectorDrawerOpen : jl::shell::keys::kSidebarDrawerOpen
                        heightKey:inspector ? jl::shell::keys::kInspectorDrawerHeight : jl::shell::keys::kSidebarDrawerHeight
                          logName:inspector ? @"inspector drawer" : @"sidebar drawer"];
    if (self) {
        _inspector = inspector;
        _look = look;
        _drawerElements = [tabs copy] ?: @[];
        // Eager, as content pages: every element is created with the side.
        _topPages = [[JLShellPagesViewController alloc] initWithPageElements:elements
                                                                      titles:@[]
                                                                        slot:slot
                                                                        lazy:NO
                                                                 diagnostics:NO];
        _topPages.pinsToBounds = YES;  // window mode only (P13c)
        [self refreshDrawerChrome];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [_topPanel showChild:_topPages];  // instantiates the side's elements
    if (_drawerElements.count) [self addDrawer];
}

#pragma mark - JLShellFoldViewController

- (NSViewController*)topController {
    _topPanel = [[JLShellPanelViewController alloc] initWithLook:_look];
    return _topPanel;
}

/// Opening (a click, or launch with the drawer left open) creates the
/// selected tab's element, and later each tab's on its first selection;
/// on a hidden side that waits for the side to be shown.
- (void)foldWillOpen {
    if (_sideShown) _drawerPages.active = YES;
}

- (void)setSideShown:(BOOL)sideShown {
    if (_sideShown == sideShown) return;
    _sideShown = sideShown;
    if (jl::shell::drawerTabsActive(self.open, sideShown)) _drawerPages.active = YES;
}

#pragma mark - Drawer

- (BOOL)hasDrawer {
    return _drawerElements.count > 0;
}

- (JLShellPanelViewController*)topPanel {
    return _topPanel;
}

- (JLShellSlotViewController*)sideSlot {
    return [_topPages slotAtIndex:0];
}

- (JLShellPagesViewController*)makeDrawerPages:(NSArray<NSString*>*)tabs {
    JLShellPagesViewController* pages = [[JLShellPagesViewController alloc] initWithPageElements:tabs
                                                                                          titles:jl::ns(jl::shell::drawerTabTitles(jl::strs(tabs)))
                                                                                            slot:@"drawer"
                                                                                            lazy:YES
                                                                                     diagnostics:NO];
    pages.selectionKey = @(_inspector ? jl::shell::keys::kInspectorDrawerTab : jl::shell::keys::kSidebarDrawerTab);
    pages.elementPinning = JLShellSlotPinningOverflow;
    pages.pinsToBounds = YES;  // window mode only (P13c)
    return pages;
}

/// The drawer panel with empty lazy pages: no tab's element is created here.
- (void)addDrawer {
    _drawerPages = [self makeDrawerPages:_drawerElements];
    _drawerPanel = [[JLShellPanelViewController alloc] initWithLook:_look];
    [_drawerPanel showChild:_drawerPages];
    [self setBottomController:_drawerPanel];  // prepared now if the window point has passed
}

- (void)setDrawerElements:(NSArray<NSString*>*)tabs {
    NSArray<NSString*>* list = [tabs copy] ?: @[];
    using jl::shell::DrawerChange;
    const DrawerChange change = jl::shell::drawerChange(jl::strs(_drawerElements), jl::strs(list));
    if (change == DrawerChange::Same) return;
    _drawerElements = list;
    if (self.isViewLoaded) {
        if (change == DrawerChange::Remove) {
            [_drawerPages tearDown];  // each tab leaves the window first, while still a child
            [self setBottomController:nil];
            _drawerPanel = nil;
            _drawerPages = nil;
        } else if (change == DrawerChange::ReplaceTabs) {
            // New tabs in the same drawer: the old ones go first.
            [_drawerPages tearDown];
            _drawerPages = [self makeDrawerPages:list];
            [_drawerPanel showChild:_drawerPages];
            _drawerPages.active = jl::shell::drawerTabsActive(self.open, _sideShown);
        } else {
            [self addDrawer];
        }
    }
    [self refreshDrawerChrome];
}

/// The toggle's label and tips, and whether it sits in the element's header.
- (void)refreshDrawerChrome {
    const jl::shell::DrawerToggle toggle = jl::shell::drawerToggle(jl::strs(_drawerElements), [](const std::string& element) {
        return jl::str(JLShellElementDisplayName(jl::ns(element)));
    });
    _drawerTitles = jl::ns(toggle.titles);
    [self.toggle useSymbol:toggle.library ? @"list.bullet.below.rectangle" : @"square.grid.2x2"];
    self.toggle.accessibilityLabel = _drawerTitles;
    self.showTip = jl::ns(toggle.showTip);
    self.hideTip = jl::ns(toggle.hideTip);
    _topPages.trailingAccessory = self.hasDrawer ? self.toggle : nil;
}

#pragma mark - Look and teardown

- (void)setLook:(jl::shell::EffectiveLook)look {
    _look = look;
    _topPanel.look = look;
    _drawerPanel.look = look;
}

- (void)tearDown {
    [self setFooterBand:nil column:0];  // a footer still held (the shell detaches it first)
    [_topPages tearDown];
    [_drawerPages tearDown];
}

@end
