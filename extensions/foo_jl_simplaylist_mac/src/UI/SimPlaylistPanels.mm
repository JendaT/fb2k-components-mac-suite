//
//  SimPlaylistPanels.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistPanels.h"
#import "SimPlaylistController.h"
#import "SimPlaylistMenuSearch.h"
#import "../Integration/PlaylistCallbacks.h"

namespace {

NSHashTable<SimPlaylistPanelViewController *> *noted() {
    static NSHashTable *table = [NSHashTable weakObjectsHashTable];
    return table;
}

// Its view in a visible window, neither it nor an ancestor hidden, as a hidden shell page is, and some of it not clipped
// away, as all of a collapsed pane is.
bool onScreen(SimPlaylistPanelViewController *panel) {
    if (!panel.isViewLoaded) return false;
    NSView *view = panel.view;
    return view.window != nil && view.window.isVisible && !view.isHiddenOrHasHiddenAncestor && simplaylist::viewHasVisibleArea(view);
}

}  // namespace

void SimPlaylistNotePanel(SimPlaylistPanelViewController *panel) { [noted() addObject:panel]; }

NSArray<SimPlaylistPanelViewController *> *SimPlaylistPanelsNow(void) {
    NSArray<SimPlaylistPanelViewController *> *others = noted().allObjects;
    return others.count ? [SimPlaylistCallbackManager_controllers() arrayByAddingObjectsFromArray:others]
                        : SimPlaylistCallbackManager_controllers();
}

BOOL SimPlaylistVisibleBrowserPanelExists(void) {
    for (SimPlaylistPanelViewController *panel in SimPlaylistPanelsNow()) {
        if ([panel isBrowserPanel] && onScreen(panel)) return YES;
    }
    return NO;
}

BOOL SimPlaylistBrowserOnScreen(void) {
    for (SimPlaylistPanelViewController *panel in SimPlaylistPanelsNow()) {
        if (onScreen(panel) && ([panel isBrowserPanel] || [panel showsBrowserPlaylist])) return YES;
    }
    return NO;
}

BOOL SimPlaylistViewIsInBrowserPanel(NSView *view) {
    if (!view) return NO;
    for (SimPlaylistPanelViewController *panel in SimPlaylistPanelsNow()) {
        if (panel.isViewLoaded && [view isDescendantOf:panel.view]) return [panel showsBrowserPlaylist];
    }
    return NO;
}
