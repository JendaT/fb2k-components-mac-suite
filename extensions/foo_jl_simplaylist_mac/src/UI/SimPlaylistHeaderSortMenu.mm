//
//  SimPlaylistHeaderSortMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistHeaderSortMenu.h.
//

#import "SimPlaylistHeaderSortMenu.h"

@implementation SimPlaylistHeaderSortMenu

+ (NSArray<NSMenuItem *> *)itemsFor:(const std::vector<simplaylist::HeaderSortItem> &)items
                             target:(id)target
                         sortAction:(SEL)sortAction
                         undoAction:(SEL)undoAction {
    NSMutableArray<NSMenuItem *> *made = [NSMutableArray arrayWithCapacity:items.size()];
    for (const simplaylist::HeaderSortItem &item : items) {
        NSString *title = [NSString stringWithUTF8String:item.title.c_str()] ?: @"";
        const bool undo = item.kind == simplaylist::HeaderSortItemKind::Undo;
        NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                          action:(undo ? undoAction : sortAction)
                                                   keyEquivalent:(undo ? @"z" : @"")];
        if (undo) menuItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
        switch (item.kind) {
            case simplaylist::HeaderSortItemKind::Ascending:
                menuItem.tag = SimPlaylistHeaderSortTagAscending;
                break;
            case simplaylist::HeaderSortItemKind::Descending:
                menuItem.tag = SimPlaylistHeaderSortTagDescending;
                break;
            case simplaylist::HeaderSortItemKind::Undo:
                menuItem.tag = SimPlaylistHeaderSortTagUndo;
                break;
        }
        menuItem.target = target;
        menuItem.enabled = item.enabled;
        menuItem.state = item.checked ? NSControlStateValueOn : NSControlStateValueOff;
        [made addObject:menuItem];
    }
    return made;
}

@end
