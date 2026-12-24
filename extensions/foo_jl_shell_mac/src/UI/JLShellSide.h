//
//  JLShellSide.h
//  foo_jl_shell
//
//  The sidebar or the inspector in window mode (P12): the side's element in
//  a panel, over a bottom drawer with tabs. The inspector may have several
//  elements (B2: Biography and File Info): pages with a switcher in the
//  same panel. The fold (split, toggle, sizes, never growing the window) is
//  JLShellFoldViewController's (UI/JLShellFold.h), under <side>_drawer_open
//  and <side>_drawer_height; the drawer reuses the pane's metrics
//  (core/shell/ShellGeometry.h).
//
//  - The element's panel gets a 36 pt header with the drawer toggle at its
//    top right while the drawer has tabs; with none, the element fills the
//    panel and there is no toggle. Two or more elements always have the
//    header, with the switcher (UI/JLShellPages.h). All are created when the
//    side first shows, and the first is selected; the selection isn't
//    remembered.
//  - The drawer's tabs are lazy pages (UI/JLShellPages.h, slot "drawer"): a
//    tab's element is created only when the drawer is open, that tab is
//    selected and the side is shown (sideShown), and kept, hidden, until the
//    list changes or the side goes. The selected tab is remembered
//    (<side>_drawer_tab).
//  - Tabs use overflow pins: one bigger than the drawer is clipped at its
//    right and bottom, and never moves a split or the window.
//
//  Tabs mode keeps its bare slot items (D371).
//

#pragma once

#import "JLShellFold.h"

#include "shell/ShellLook.h"

@class JLShellPagesViewController;
@class JLShellPanelViewController;
@class JLShellSlotViewController;

NS_ASSUME_NONNULL_BEGIN

@interface JLShellSideViewController : JLShellFoldViewController
/// `elements` (one or more, page order) are hosted with jl_slot=`slot`
/// ("sidebar" or "inspector"); `tabs` are the plan's drawer list
/// (resolving, tab order), empty for no drawer.
- (instancetype)initWithElementNames:(NSArray<NSString*>*)elements
                                slot:(NSString*)slot
                      drawerElements:(NSArray<NSString*>*)tabs
                           inspector:(BOOL)inspector
                                look:(const jl::shell::EffectiveLook&)look;
/// Both panels; kept for a side that hasn't loaded yet.
@property (nonatomic) jl::shell::EffectiveLook look;
/// The drawer has tabs, so the toggle is shown.
@property (nonatomic, readonly) BOOL hasDrawer;
/// The tab titles joined for a sentence ("Queue and Library"); the toggle's
/// label, and its tooltip after "Show " or "Hide ".
@property (nonatomic, readonly, copy) NSString* drawerTitles;
/// The slot hosting the side's first element, once loaded.
@property (nonatomic, readonly, nullable) JLShellSlotViewController* sideSlot;
/// The side's elements as pages, whose header holds the switcher (two or
/// more), the drawer toggle and, under the Compact titlebar, what the top
/// row needs (P13c).
@property (nonatomic, readonly) JLShellPagesViewController* topPages;
/// The panel holding topPages, once the side has loaded (Compact's
/// notches go on it, P15).
@property (nonatomic, readonly, nullable) JLShellPanelViewController* topPanel;
/// The side's split item is uncollapsed; the controller, which shows and
/// hides sides, keeps it current. A collapsed side stays loaded and in the
/// window, so the drawer creates a tab only while this is YES; turning it
/// on with the drawer open creates the selected tab then.
@property (nonatomic, getter=isSideShown) BOOL sideShown;
/// Another list rebuilds the drawer's tabs (every created tab is torn down
/// first); empty removes the drawer and its toggle; from none to some the
/// drawer is created folded and comes back open if it was left open.
/// Before the view loads it only stores the list.
- (void)setDrawerElements:(NSArray<NSString*>*)tabs;
/// Removes the side's elements, every created tab and a footer it still
/// holds, each view leaving the window first. Call before removing the
/// side's split item.
- (void)tearDown;
@end

NS_ASSUME_NONNULL_END
