//
//  SimPlaylistHeaderSortMenu.h
//  foo_simplaylist_mac
//
//  The column header menu's sort block (p9-design P9-7, N4) as menu items: core/simplaylist/ColumnSort.h's headerSortItems, in its
//  order, each enabled and checked as it says. "Sort Ascending by “Name”" and "Sort Descending by “Name”" send sortAction
//  with the item's tag 0 or 1 (descending); "Undo Sort", only while the panel's mark is live and its sort made an undo
//  point, sends undoAction and shows ⌘Z, the host's undo it stands for. The menu's own items (Stretch, the column list)
//  follow after the caller's separator.
//
//  SDK-free (Scripts/check_sdk_free.sh), and tested window-less by Tests/SimPlaylistHeaderSortMenuTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "simplaylist/ColumnSort.h"
#include "../Core/CoreNames.h"

#include <vector>

NS_ASSUME_NONNULL_BEGIN

// A sort item's tag: which way it sorts.
typedef NS_ENUM(NSInteger, SimPlaylistHeaderSortTag) {
    SimPlaylistHeaderSortTagAscending = 0,
    SimPlaylistHeaderSortTagDescending = 1,
    SimPlaylistHeaderSortTagUndo = 2,
};

@interface SimPlaylistHeaderSortMenu : NSObject

// New items each call, an item being in one menu only. target is set on each; menus that pop them should have
// autoenablesItems NO, or AppKit enables every item with a target and an action whatever it's told.
+ (NSArray<NSMenuItem *> *)itemsFor:(const std::vector<simplaylist::HeaderSortItem> &)items
                             target:(nullable id)target
                         sortAction:(SEL)sortAction
                         undoAction:(SEL)undoAction;

@end

NS_ASSUME_NONNULL_END
