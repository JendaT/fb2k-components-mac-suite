//
//  SimPlaylistMenuSearch.h
//  foo_simplaylist_mac
//
//  Cmd+Shift+F, "go to the search field" (unified-search design S37, H5; Cmd+F's rule until then, 2.5, S29). One local
//  key monitor takes it in a window with a SimPlaylist panel or a jl_search element, whatever has the focus
//  (Integration/SearchPageShortcut.h), and goes step by step (searchPageStep):
//    1. A jl_search the user can see in that window: its field, the text selected.
//    2. None: the shell is asked to show its jl_search page (shared/jl_search_page.h), and step 1 is tried again on the
//       next run-loop turn.
//    3. Still none: the main-menu item foobar2000's search command is, found by its title, since the host's own command
//       for it resolves but reports itself disabled and opens nothing (DEVLOG, M8). The walk goes one level down,
//       through each top item's submenu in menu order, and takes every item whose title has "search" in it, in any case,
//       and that has an action, enabled or not (D45). The first one found runs; the probe's M8 step (OpenPathProbe.mm)
//       logs them all through the same walk.
//  The elements register here, weakly; one counts only while its view is in that window, the window visible, and neither
//  the view nor an ancestor hidden, so one on a hidden shell page doesn't (KB 15 section 3). Cmd+F in a panel finds in its
//  playlist (H4, SimPlaylistController+Find.h); in jl_search's own field it selects the field's text
//  (isSearchKeyEquivalent). Tests/SimPlaylistMenuSearchTests.mm holds the rules.
//
//  Back to the results (S43): Backspace in a Browser panel that is no jl_search's own goes to the element in its window
//  whose Show the Browser holds (backOwner), on a hidden shell page too: the page is then asked for as above, and the
//  element tried again on the next run-loop turn (backStep). It never runs foobar2000's search.
//
//  Go to the album or artist (S43, K6): the element that runs a navigation from a panel (navigationOwner), among those the
//  user can reach (searchReachable), by core/simplaylist/BrowserLinks.h's order.
//
//  The steps and the keys are core/simplaylist/SearchKeys.h's. AppKit only, no SDK. Main thread.
//

#pragma once

#import <AppKit/AppKit.h>

#include "simplaylist/BrowserLinks.h"
#include "simplaylist/SearchKeys.h"
#include "../Core/CoreNames.h"
#include "../../../../shared/mac/Bridge.h"

#include <optional>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// A search item: its title has "search" in it, in any case, and it has an action. Enabled or not.
inline bool isSearchMenuItem(NSMenuItem *item) {
    return [item.title localizedCaseInsensitiveContainsString:@"search"] && item.action;
}

// Each search item in the submenus of menu's top items, in menu order. A top item itself is never one, nor is an item
// in a submenu's own submenus. Setting *stop ends the walk. Nothing for a nil menu.
inline void eachSearchMenuItem(NSMenu *_Nullable menu, void (NS_NOESCAPE ^visit)(NSMenuItem *item, BOOL *stop)) {
    for (NSMenuItem *topItem in menu.itemArray) {
        NSMenu *submenu = topItem.submenu;
        if (!submenu) continue;
        for (NSMenuItem *item in submenu.itemArray) {
            if (!isSearchMenuItem(item)) continue;
            BOOL stop = NO;
            visit(item, &stop);
            if (stop) return;
        }
    }
}

}  // namespace simplaylist

// A jl_search element, as the registry sees it.
@protocol SimPlaylistSearchFieldOwner <NSObject>
- (nullable NSView *)searchFieldOwnerView;  // nil until its view loads
- (void)focusField;                         // its field first responder, the text selected
@optional
- (BOOL)canGoBackFromBrowser;  // the Browser holds its last Show (S43)
- (BOOL)showSourceFromBrowser:(NSInteger)delta;  // the search's other source into the Browser, the focus left (S46); NO: not its key
- (void)backFromBrowser;       // its results again, with the focus where the Show came from; nothing unless it can
- (void)navigateTo:(const BrowserLinks::Navigation &)navigation;  // the album's or artist's tracks into the Browser (K6)
// Its page was asked for and no Browser panel came up, and the user hasn't seen it since (K6).
- (BOOL)pageUnanswered;
@end

namespace simplaylist {

// The registry: every element that registered and is still alive, in the order they registered (a hash table's order
// is its hashes', so two in one window would be picked at random). Weak. Main thread.
inline NSPointerArray *searchFieldOwners() {
    static NSPointerArray *owners = [NSPointerArray weakObjectsPointerArray];
    return owners;
}

inline void registerSearchFieldOwner(id<SimPlaylistSearchFieldOwner> owner) {
    if (!owner) return;
    NSPointerArray *owners = searchFieldOwners();
    for (NSUInteger i = 0; i < owners.count; i++) {
        if ([owners pointerAtIndex:i] == (__bridge void *)owner) return;
    }
    // Drops the released ones first. compact only removes entries once a NULL has been added: a known NSPointerArray quirk.
    [owners addPointer:NULL];
    [owners compact];
    [owners addPointer:(__bridge void *)owner];
}

// Whether some of the view's own bounds survive its ancestors' clipping. With clipsToBounds NO (the default since the
// macOS 14 SDK) visibleRect isn't limited to the view's bounds: a 200x100 view in a 400x300 window reports 400x300, so a
// view collapsed to no size or moved out of sight still reads non-empty; intersected with its bounds it doesn't
// (knowledge_base/17).
inline bool viewHasVisibleArea(NSView *_Nonnull view) {
    return !NSIsEmptyRect(NSIntersectionRect(view.bounds, view.visibleRect));
}

// Whether the user can see the view in that window: in it, the window visible, nothing on the way up hidden, and some of
// it not clipped away (a pane collapsed to no size doesn't count).
inline bool searchFieldOwnerShowsIn(NSView *_Nullable view, NSWindow *_Nullable window) {
    return view && window && view.window == window && window.isVisible && !view.isHiddenOrHasHiddenAncestor &&
           viewHasVisibleArea(view);
}

// The element Cmd+Shift+F focuses in that window: the first registered one the user can see there, or nil.
inline id<SimPlaylistSearchFieldOwner> _Nullable visibleSearchFieldOwner(NSWindow *_Nullable window) {
    if (!window) return nil;
    for (id<SimPlaylistSearchFieldOwner> owner in searchFieldOwners().allObjects) {  // allObjects skips the released
        if (searchFieldOwnerShowsIn([owner searchFieldOwnerView], window)) return owner;
    }
    return nil;
}

// Back's element in that window: the first registered one there whose Show the Browser holds, shown or not; nil for none.
inline id<SimPlaylistSearchFieldOwner> _Nullable backOwner(NSWindow *_Nullable window) {
    if (!window) return nil;
    for (id<SimPlaylistSearchFieldOwner> owner in searchFieldOwners().allObjects) {
        if ([owner searchFieldOwnerView].window != window) continue;
        if ([owner respondsToSelector:@selector(canGoBackFromBrowser)] && [owner canGoBackFromBrowser]) return owner;
    }
    return nil;
}

// Whether a navigation may go through that element (S43, K6). pageUnanswered is asked only where it counts: a jl_search
// on screen forgets as it answers.
inline bool searchReachable(id<SimPlaylistSearchFieldOwner> _Nullable owner, bool browserVisible) {
    if (![owner respondsToSelector:@selector(navigateTo:)]) return false;
    NSView *view = [owner searchFieldOwnerView];
    jl::simplaylist::SearchPlace place{.inVisibleWindow = view.window.isVisible == YES, .hidden = view.isHiddenOrHasHiddenAncestor == YES};
    if (jl::simplaylist::asksForPageAnswer(place, browserVisible)) {
        place.pageUnanswered = [owner respondsToSelector:@selector(pageUnanswered)] && [owner pageUnanswered];
    }
    return jl::simplaylist::searchReachable(place, browserVisible);
}

inline bool anySearchReachable(bool browserVisible) {
    for (id<SimPlaylistSearchFieldOwner> owner in searchFieldOwners().allObjects) {
        if (searchReachable(owner, browserVisible)) return true;
    }
    return false;
}

// The element that runs a navigation from that panel, by BrowserLinks::pickElement's order; nil for none reachable.
// showsBrowser: the panel shows the Browser playlist. browserVisible: the user can see a Browser panel, that one included.
inline id<SimPlaylistSearchFieldOwner> _Nullable navigationOwner(NSView *_Nullable panel, bool showsBrowser, bool browserVisible) {
    NSArray<id<SimPlaylistSearchFieldOwner>> *owners = searchFieldOwners().allObjects;
    std::vector<BrowserLinks::ElementPlace> places;
    for (id<SimPlaylistSearchFieldOwner> owner in owners) {
        BrowserLinks::ElementPlace place;
        place.reachable = searchReachable(owner, browserVisible);
        if (place.reachable) {
            NSView *view = [owner searchFieldOwnerView];
            place.embedsPanel = view && [panel isDescendantOf:view];
            place.holdsShow = [owner respondsToSelector:@selector(canGoBackFromBrowser)] && [owner canGoBackFromBrowser];
            place.inPanelWindow = panel.window && view.window == panel.window;
            place.visible = searchFieldOwnerShowsIn(view, panel.window);
        }
        places.push_back(place);
    }
    const std::optional<size_t> at = BrowserLinks::pickElement(places, showsBrowser);
    return at ? owners[*at] : nil;
}

// A key event as SearchKeys.h reads it: its first character without the modifiers, whatever they make of it. No key for a
// dead one, for any other event and for nil.
inline jl::KeyInput searchKeyInput(NSEvent *_Nullable event) {
    if (event.type != NSEventTypeKeyDown && event.type != NSEventTypeKeyUp) return {};
    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length == 0) return {};
    const unichar first = [characters characterAtIndex:0];
    const jl::Key key = first == NSDeleteCharacter || first == NSBackspaceCharacter ? jl::Key::Backspace
                        : first == NSDeleteFunctionKey                              ? jl::Key::Delete
                                                                                    : jl::Key::Character;
    return {.key = key, .text = jl::str(characters), .modifiers = jl::modifiers(event.modifierFlags), .repeat = event.isARepeat == YES};
}

// A key event of Backspace, or with forward also forward delete; any modifiers.
inline bool isDeleteKeyEvent(NSEvent *_Nullable event, bool forward) {
    return isDeleteKey(searchKeyInput(event), forward);
}

// Back's key in a panel showing the Browser: a fresh press of Backspace.
inline bool isBackKey(NSEvent *_Nullable event) {
    return event.type == NSEventTypeKeyDown && isBackToResultsKey(searchKeyInput(event));
}

// Cmd+F, as a key equivalent: the F key with Command alone of the four modifiers. jl_search's field takes it.
inline bool isSearchKeyEquivalent(NSEvent *_Nullable event) {
    return event.type == NSEventTypeKeyDown && isSearchFieldKey(searchKeyInput(event));
}

// Cmd+Shift+F (design S37): the F key with Command and Shift alone of the four.
inline bool isSearchPageShortcut(NSEvent *_Nullable event) {
    return event.type == NSEventTypeKeyDown && isSearchPageKey(searchKeyInput(event));
}

// The first search item: the one Cmd+Shift+F's last step runs. nil when there's none.
inline NSMenuItem *_Nullable firstSearchMenuItem(NSMenu *_Nullable menu) {
    __block NSMenuItem *first = nil;
    eachSearchMenuItem(menu, ^(NSMenuItem *item, BOOL *stop) {
        first = item;
        *stop = YES;
    });
    return first;
}

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
