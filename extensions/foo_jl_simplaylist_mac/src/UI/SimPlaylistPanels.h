//
//  SimPlaylistPanels.h
//  foo_simplaylist_mac
//
//  The panels of the process for the parts beside them: the search element, the page shortcut and the welcome sheet.
//  Main thread.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@protocol SimPlaylistPanel <NSObject>
// The list, which has the keys.
@property (nonatomic, readonly) NSView *playlistView;
// The search element a panel is embedded in: its results again, its other source (NO: it has none), its field.
@property (nonatomic, copy, nullable) void (^backToResults)(void);
@property (nonatomic, copy, nullable) BOOL (^switchSource)(NSInteger delta);
@property (nonatomic, copy, nullable) void (^toField)(void);
// The Browser playlist is on the panel now, whatever it is bound to.
- (BOOL)showsBrowserPlaylist;
// It is bound to it, by jl_bind=role:browser.
- (BOOL)isBrowserPanel;
@end

typedef NSViewController<SimPlaylistPanel> SimPlaylistPanelViewController;

// A panel for a layout's words.
SimPlaylistPanelViewController *SimPlaylistMakePanel(NSDictionary *_Nullable words);

// Those that are open, and one more.
NSArray<SimPlaylistPanelViewController *> *SimPlaylistPanelsNow(void);
void SimPlaylistNotePanel(SimPlaylistPanelViewController *panel);

// Whether any Browser panel can be seen: Show in Browser is offered, and Option+Return shows, only then. A jl_search with
// jl_browser=none has no panel of its own, so it doesn't count.
BOOL SimPlaylistVisibleBrowserPanelExists(void);

// The same, or any other panel on screen that shows the Browser playlist now, one that follows the active playlist among
// them: where a navigation clicked in such a panel can land.
BOOL SimPlaylistBrowserOnScreen(void);

// Whether a view is in a panel that shows the Browser playlist, its header, band and scrollers included: where a click, a
// key or the focus is the user acting in the Browser.
BOOL SimPlaylistViewIsInBrowserPanel(NSView *_Nullable view);

NS_ASSUME_NONNULL_END
