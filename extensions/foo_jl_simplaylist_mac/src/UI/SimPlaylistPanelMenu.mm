//
//  SimPlaylistPanelMenu.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistPanelMenu.h"
#import "SimPlaylistHostCommands.h"
#include "../Integration/SDKGuard.h"
#include "../Core/CoreNames.h"
#include "../../../../shared/mac/Bridge.h"
#include "simplaylist/StyleMenu.h"

#include <algorithm>
#include <utility>
#include <vector>

using jl::MenuItem;
using jl::simplaylist::PanelMenu;

namespace {

// A heading is a disabled item: AppKit's own has another font, and needs macOS 14.
void prepare(std::vector<MenuItem> &items) {
    for (MenuItem &item : items) {
        if (item.kind == MenuItem::Kind::Heading) {
            item.kind = MenuItem::Kind::Command;
            item.id = 0;
            item.enabled = false;
        }
        if (jl::simplaylist::styleChoiceOf(item.id)) item.indent = 1;
        prepare(item.children);
    }
}

NSString *keyText(const jl::KeyInput &key) { return key.key == jl::Key::Return ? @"\r" : jl::ns(key.text); }

NSEventModifierFlags maskOf(unsigned modifiers) {
    return (modifiers & jl::ModPrimary ? NSEventModifierFlagCommand : 0) | (modifiers & jl::ModAlt ? NSEventModifierFlagOption : 0) |
           (modifiers & jl::ModShift ? NSEventModifierFlagShift : 0);
}

}  // namespace

@implementation SimPlaylistPanelMenu {
    PanelMenu _asked;
    SimPlaylistHostCommands *_hostCommands;
    NSMapTable<NSMenu *, NSNumber *> *_ids;   // core's ids of its submenus; 0 for the menu itself
    NSMutableSet<NSMenuItem *> *_foreign;     // the host's and the layout's, whose tags are not core's ids
    int _taken;
}

- (instancetype)initWithMenu:(PanelMenu)asked layoutMenu:(nullable NSMenu *)layoutMenu {
    self = [super init];
    if (self) {
        _asked = std::move(asked);
        _ids = [NSMapTable strongToStrongObjectsMapTable];
        _foreign = [NSMutableSet set];
        [self makeWithLayoutMenu:layoutMenu];
    }
    return self;
}

- (void)makeWithLayoutMenu:(nullable NSMenu *)layoutMenu {
    std::vector<MenuItem> items = _asked.items;
    NSArray<NSMenuItem *> *hostItems = nil;
    if (_asked.host) {
        _hostCommands = [[SimPlaylistHostCommands alloc] init];
        hostItems = [_hostCommands itemsForTracks:_asked.host->tracks];
        if (!hostItems) return;
        if (_asked.host->made) _asked.host->made(items);
    }
    prepare(items);

    NSInteger slot = -1;
    if (_asked.host) {
        const auto at = std::ranges::find_if(items, [&](const MenuItem &item) { return item.id == _asked.host->slot; });
        if (at != items.end()) {
            slot = at - items.begin();
            items.erase(at);
        }
    }
    __weak SimPlaylistPanelMenu *weakSelf = self;
    NSMenu *menu = jl::menu(items, [weakSelf](int id) {
        SimPlaylistPanelMenu *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_taken = id;
#if SIMPLAYLIST_PROBE
        if (strongSelf->_unshown && strongSelf->_asked.chosen) strongSelf->_asked.chosen(id);
#endif
    });
    for (const jl::simplaylist::MenuKey &key : _asked.keys) {
        NSMenuItem *item = [menu itemWithTag:key.id];
        item.keyEquivalent = keyText(key.key);
        item.keyEquivalentModifierMask = maskOf(key.key.modifiers);
    }
    [self hear:menu as:0 items:items];
    if (slot >= 0) {
        for (NSMenuItem *item in hostItems) {
            [_foreign addObject:item];
            [menu insertItem:item atIndex:slot++];
        }
    }
    if (layoutMenu.numberOfItems > 0) {
        NSMenu *ahead = [layoutMenu copy];   // it may be the view's one menu, which keeps its own items
        NSInteger at = 0;
        for (NSMenuItem *item in [ahead.itemArray copy]) {
            [ahead removeItem:item];
            [_foreign addObject:item];
            [menu insertItem:item atIndex:at++];
        }
        [menu insertItem:[NSMenuItem separatorItem] atIndex:at];
    }
    _menu = menu;
}

- (void)hear:(NSMenu *)menu as:(int)number items:(const std::vector<MenuItem> &)items {
    [_ids setObject:@(number) forKey:menu];
    menu.delegate = self;
    NSInteger at = 0;
    for (const MenuItem &item : items) {
        if (NSMenu *submenu = [menu itemAtIndex:at++].submenu) [self hear:submenu as:item.id items:item.children];
    }
}

- (void)showAtScreenPoint:(NSPoint)point {
    simplaylist::runGuarded("Panel menu", ^{
        [self->_menu popUpMenuPositioningItem:nil atLocation:point inView:nil];
        [self->_hostCommands menuClosed];
    });
    if (const auto chosen = std::exchange(_asked.chosen, nullptr)) chosen(_taken);
}

- (int)idOf:(nullable NSMenuItem *)item {
    return item && ![_foreign containsObject:item] ? (int)item.tag : 0;
}

#pragma mark - While it is open

- (void)menuWillOpen:(NSMenu *)menu {
    if (NSNumber *number = [_ids objectForKey:menu]; number && _asked.submenu) _asked.submenu(number.intValue, true);
}

- (void)menu:(NSMenu *)menu willHighlightItem:(nullable NSMenuItem *)item {
    if (_asked.highlighted) _asked.highlighted([self idOf:item]);
}

- (void)menuDidClose:(NSMenu *)menu {
    if (NSNumber *number = [_ids objectForKey:menu]; number && _asked.submenu) _asked.submenu(number.intValue, false);
}

@end
