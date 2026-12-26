//
//  SimPlaylistTrackMenu.h
//  foo_simplaylist_mac
//
//  The track context menu, from core/simplaylist/TrackMenu.h's list: its own items and their order, around the host's commands, which UI/SimPlaylistContextMenu.mm
//  makes from the SDK:
//  - where links are live (unified-search design S43, K6), Go to Album "X" and Go to Artist "Y" of the clicked track, and
//    Go to with a submenu of its year, BPM and genres (S48), the ones it has; for a track of a source's own, the album and
//    artist there under Local's (S51) and, for a single track, its radio (S50); and a separator first;
//  - with Browsing on, outside the Browser, Show in Browser and a separator (p7-design W16, K14);
//  - Reload Info, Remove but for the Browser's panel with Browsing on (S43, K1), a disabled row for each reload still
//    running, a separator;
//  - the Sort submenu ("Sort", or "Sort Selection" with two or more tracks selected) and the Display Style item, then a
//    separator after whichever there is;
//  - the host's commands and the decorators' actions;
//  - a separator and Focus Playing Now.
//  With Browsing off, every install's state (Browsing is built but hidden, D250), the items, their titles and their order
//  are 7e6fc44's. What the menu needs to know is asked of the source, in a fixed order.
//
//  SDK-free (Scripts/check_sdk_free.sh), so Tests/SimPlaylistTrackMenuTests.mm builds it window-less.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/TrackMenu.h"
#include "../Core/CoreNames.h"

#include <vector>

NS_ASSUME_NONNULL_BEGIN

@protocol SimPlaylistTrackMenuTarget <NSObject>
// An item of core's list was chosen. Its tag is its id there.
- (void)trackMenuItemClicked:(NSMenuItem *)sender;
@end

@interface SimPlaylistTrackMenu : NSObject

// A new menu with no autoenabling, its items' target held weakly, as an NSMenuItem holds it. hostItems go where the host's
// commands do; styleItem is the Display Style item, for a list that has one.
+ (NSMenu *)menuWithItems:(const std::vector<jl::MenuItem> &)items
                   target:(id<SimPlaylistTrackMenuTarget>)target
                hostItems:(NSArray<NSMenuItem *> *)hostItems
                styleItem:(nullable NSMenuItem *)styleItem;

// The id in core's list of an item made here; 0 for any other.
+ (int)idOf:(NSMenuItem *)item;

- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
