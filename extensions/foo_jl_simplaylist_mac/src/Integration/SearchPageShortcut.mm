//
//  SearchPageShortcut.mm
//  foo_simplaylist_mac
//
//  See SearchPageShortcut.h.
//

#import "SearchPageShortcut.h"

#import "PlaylistCallbacks.h"
#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistMenuSearch.h"
#include "../../../../shared/jl_search_page.h"

namespace simplaylist {

namespace {

id g_monitor = nil;  // the monitor while installed; main thread only

// The shell asked for its jl_search page in that window, and next run on the next run-loop turn.
void requestPageThen(NSWindow *window, void (^next)(void)) {
    [[NSNotificationCenter defaultCenter] postNotificationName:@(kJLSearchPageRequest) object:window];
    dispatch_async(dispatch_get_main_queue(), next);
}

// One step, with whether the shell has been asked this time. The core's search item runs through the responder chain
// as its menu would.
bool runStep(NSWindow *window, bool pageRequested) {
    id<SimPlaylistSearchFieldOwner> owner = visibleSearchFieldOwner(window);
    switch (searchPageStep(owner != nil, pageRequested)) {
        case SearchPageStep::FocusField:
            [owner focusField];
            return true;
        case SearchPageStep::RequestPage: {
            requestPageThen(window, ^{
                runStep(window, true);
            });
            return false;
        }
        case SearchPageStep::CoreSearch: {
            NSMenuItem *item = firstSearchMenuItem([NSApp mainMenu]);
            if (item) [NSApp sendAction:item.action to:item.target from:item];
            return false;
        }
    }
    return false;
}

// One step of Back, as runStep.
void runBackStep(NSWindow *window, bool pageRequested) {
    id<SimPlaylistSearchFieldOwner> owner = backOwner(window);
    switch (backStep(owner != nil, searchFieldOwnerShowsIn([owner searchFieldOwnerView], window), pageRequested)) {
        case BackStep::Back:
            [owner backFromBrowser];
            return;
        case BackStep::RequestPage: {
            requestPageThen(window, ^{
                runBackStep(window, true);
            });
            return;
        }
        case BackStep::Nothing:
            return;
    }
}

}  // namespace

bool searchPageShortcutOwns(NSWindow *window) {
    if (!window) return false;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        if (controller.isViewLoaded && controller.view.window == window) return true;
    }
    for (id<SimPlaylistSearchFieldOwner> owner in searchFieldOwners().allObjects) {
        if ([owner searchFieldOwnerView].window == window) return true;
    }
    return false;
}

bool runSearchPageShortcut(NSWindow *window) {
    if (!window) return false;
    return runStep(window, false);
}

void runBackToResults(NSWindow *window) {
    if (window) runBackStep(window, false);
}

void installSearchPageShortcut() {
    if (g_monitor) return;
    g_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                      handler:^NSEvent *_Nullable(NSEvent *event) {
        if (!isSearchPageShortcut(event)) return event;
        NSWindow *window = event.window;
        if (!searchPageShortcutOwns(window)) return event;
        runSearchPageShortcut(window);
        return nil;
    }];
}

void stopSearchPageShortcut() {
    if (!g_monitor) return;
    [NSEvent removeMonitor:g_monitor];
    g_monitor = nil;
}

}  // namespace simplaylist
