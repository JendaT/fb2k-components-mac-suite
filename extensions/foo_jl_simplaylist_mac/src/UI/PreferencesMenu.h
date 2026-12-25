//
//  PreferencesMenu.h
//  foo_simplaylist_mac
//
//  The right-click menu of a panel's own strips that had none (S46): the band and the bar around the search field. The menu
//  the click would have opened without them, which the nearest view above gives (JL Shell's for its panels), copied, then
//  "SimPlaylist Preferences…"; that item alone where no view above has a menu.
//
//  SDK-free: checked by Scripts/check_sdk_free.sh. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/PreferencesMenu.h"

namespace simplaylist {

inline NSString *_Nonnull const kPreferencesMenuTitle = @(jl::simplaylist::kPreferencesMenuText);

inline NSMenu *_Nonnull menuWithPreferences(NSView *_Nonnull view, NSEvent *_Nonnull event, id _Nonnull target,
                                            SEL _Nonnull action) {
    NSMenu *menu = nil;
    for (NSView *above = view.superview; above && !menu; above = above.superview) {
        menu = [[above menuForEvent:event] copy];  // a copy: it may be the view's one menu, which keeps its own items
    }
    if (!menu) {
        menu = [[NSMenu alloc] initWithTitle:@""];
    } else if (menu.numberOfItems > 0) {
        [menu addItem:[NSMenuItem separatorItem]];
    }
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:kPreferencesMenuTitle action:action keyEquivalent:@""];
    item.target = target;
    [menu addItem:item];
    return menu;
}

}  // namespace simplaylist
