//
//  SimPlaylistTrackMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistTrackMenu.h.
//

#import "SimPlaylistTrackMenu.h"
#include "../../../../shared/mac/Bridge.h"

using simplaylist::TrackCommand;

@implementation SimPlaylistTrackMenu

+ (NSMenu *)menuWithItems:(const std::vector<jl::MenuItem> &)items
                   target:(id<SimPlaylistTrackMenuTarget>)target
                hostItems:(NSArray<NSMenuItem *> *)hostItems
                styleItem:(nullable NSMenuItem *)styleItem {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    for (const jl::MenuItem &item : items) {
        const TrackCommand command = (TrackCommand)item.id;
        if (command == TrackCommand::HostCommands) {
            for (NSMenuItem *one in hostItems) [menu addItem:one];
        } else if (command == TrackCommand::StyleMenu) {
            if (styleItem) [menu addItem:styleItem];
        } else {
            [menu addItem:[self itemFor:item target:target]];
        }
    }
    return menu;
}

+ (NSMenuItem *)itemFor:(const jl::MenuItem &)item target:(id<SimPlaylistTrackMenuTarget>)target {
    if (item.kind == jl::MenuItem::Kind::Separator) return [NSMenuItem separatorItem];
    NSMenuItem *made = [[NSMenuItem alloc] initWithTitle:jl::ns(item.title) action:nil keyEquivalent:@""];
    made.enabled = item.enabled;
    if (item.kind == jl::MenuItem::Kind::Submenu) {
        NSMenu *submenu = [[NSMenu alloc] initWithTitle:(TrackCommand)item.id == TrackCommand::SortMenu ? @"Sort" : jl::ns(item.title)];
        submenu.autoenablesItems = NO;
        for (const jl::MenuItem &child : item.children) [submenu addItem:[self itemFor:child target:target]];
        made.submenu = submenu;
        return made;
    }
    if (item.id == 0) return made;  // a row that only says something
    made.tag = item.id;
    made.action = @selector(trackMenuItemClicked:);
    made.target = target;
    if ((TrackCommand)item.id == TrackCommand::ShowInBrowser) {
        // The view's own key (W16), shown here; the item takes it only while the menu is open.
        made.keyEquivalent = @"\r";
        made.keyEquivalentModifierMask = NSEventModifierFlagOption;
    }
    return made;
}

+ (int)idOf:(NSMenuItem *)item {
    return item.action == @selector(trackMenuItemClicked:) ? (int)item.tag : 0;
}

@end
