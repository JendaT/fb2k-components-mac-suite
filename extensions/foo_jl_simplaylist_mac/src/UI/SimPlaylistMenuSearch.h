//
//  SimPlaylistMenuSearch.h
//  foo_simplaylist_mac
//
//  The main-menu item Cmd+F runs: foobar2000's search command, found by its title, since the host's own command for it
//  resolves but reports itself disabled and opens nothing (DEVLOG, M8). The walk goes one level down, through each top
//  item's submenu in menu order, and takes every item whose title has "search" in it, in any case, and that has an
//  action, enabled or not (D45). The controller runs the first one it finds; the probe's M8 step (OpenPathProbe.mm)
//  logs them all through the same walk. Tests/SimPlaylistMenuSearchTests.mm holds the rule.
//
//  Since U2-3 (unified-search design 2.5, S29), Cmd+F first asks searchKeyAction: with a jl_search the user can see in the
//  panel's window, it focuses that element's field, its text selected; otherwise it runs the search item as before. The
//  elements register here, weakly; one counts only while its view is in that window, the window visible, and neither the
//  view nor an ancestor hidden, so one on a hidden shell page doesn't (KB 15 section 3).
//
//  AppKit only, no SDK. Main thread.
//

#pragma once

#import <AppKit/AppKit.h>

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

// What Cmd+F does in a SimPlaylist panel or inside a jl_search (design 2.5).
enum class SearchKeyAction {
    FocusField,  // the window's jl_search field, its text selected
    CoreSearch,  // foobar2000's search item, as before U2-3
};

inline SearchKeyAction searchKeyAction(bool hasSearchInWindow) {
    return hasSearchInWindow ? SearchKeyAction::FocusField : SearchKeyAction::CoreSearch;
}

}  // namespace simplaylist

// A jl_search element, as the registry sees it.
@protocol SimPlaylistSearchFieldOwner <NSObject>
- (nullable NSView *)searchFieldOwnerView;  // nil until its view loads
- (void)focusField;                         // its field first responder, the text selected
@end

namespace simplaylist {

// The registry: every element that registered and is still alive. Main thread.
inline NSHashTable<id<SimPlaylistSearchFieldOwner>> *searchFieldOwners() {
    static NSHashTable<id<SimPlaylistSearchFieldOwner>> *owners = [NSHashTable weakObjectsHashTable];
    return owners;
}

inline void registerSearchFieldOwner(id<SimPlaylistSearchFieldOwner> owner) {
    if (owner) [searchFieldOwners() addObject:owner];
}

// Whether the user can see the view in that window.
inline bool searchFieldOwnerShowsIn(NSView *_Nullable view, NSWindow *_Nullable window) {
    return view && window && view.window == window && window.isVisible && !view.isHiddenOrHasHiddenAncestor;
}

// The element Cmd+F focuses in that window: the first registered one the user can see there, or nil.
inline id<SimPlaylistSearchFieldOwner> _Nullable visibleSearchFieldOwner(NSWindow *_Nullable window) {
    if (!window) return nil;
    for (id<SimPlaylistSearchFieldOwner> owner in searchFieldOwners().allObjects) {
        if (searchFieldOwnerShowsIn([owner searchFieldOwnerView], window)) return owner;
    }
    return nil;
}

// Cmd+F, as a key equivalent: the F key with Command alone of the four modifiers.
inline bool isSearchKeyEquivalent(NSEvent *_Nullable event) {
    if (event.type != NSEventTypeKeyDown) return false;
    const NSEventModifierFlags four = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption |
                                      NSEventModifierFlagControl;
    return (event.modifierFlags & four) == NSEventModifierFlagCommand &&
           [event.charactersIgnoringModifiers caseInsensitiveCompare:@"f"] == NSOrderedSame;
}

// The first search item: the one Cmd+F runs. nil when there's none.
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
