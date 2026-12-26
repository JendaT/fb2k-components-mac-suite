//
//  SimPlaylistPanelMenu.h
//  foo_simplaylist_mac
//
//  A menu of core's panel controller (core/simplaylist/fb2k/PanelView.h, PanelMenu) as an NSMenu: core's items, the host's
//  commands at their slot, what the layout offers ahead of them, and what core hears while it is open. SDK. Main thread.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/fb2k/PanelView.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistPanelMenu : NSObject <NSMenuDelegate>

// layoutMenu: what a click there would have opened without ours, nil for none.
- (instancetype)initWithMenu:(jl::simplaylist::PanelMenu)menu layoutMenu:(nullable NSMenu *)layoutMenu NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// nil: the host made no menu for the tracks, so there is none.
@property (nonatomic, readonly, nullable) NSMenu *menu;

// Opens it there and tells core what was chosen, once, also when there is no menu.
- (void)showAtScreenPoint:(NSPoint)point;

@end

NS_ASSUME_NONNULL_END
