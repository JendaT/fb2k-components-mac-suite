//
//  SimPlaylistStyleMenu.h
//  foo_simplaylist_mac
//
//  The Display Style menu (p6-design 2.7, D180): a "Display Style" submenu for the track and column header menus, and a
//  menu of its own with the same items for empty space in Rows and Grid. Three sections from Core/DisplayStyleOptions.h,
//  each a disabled title item with its style's options indented under it; one check mark, on the option the host's
//  settings show. Choosing an option tells the host once, with its index in kDisplayStyleChoices; the host stores it and
//  tells every panel.
//
//  SDK-free (Scripts/check_sdk_free.sh), and tested window-less by Tests/SimPlaylistStyleMenuTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../Core/SimPlaylistSettings.h"

NS_ASSUME_NONNULL_BEGIN

@protocol SimPlaylistStyleMenuHost <NSObject>
// The settings the check mark goes by, read each time a menu is built.
- (simplaylist::SimPlaylistSettings)styleMenuCurrentSettings;
// An option was chosen: its index in kDisplayStyleChoices.
- (void)styleMenuCommitChoice:(NSInteger)choice;
@end

@interface SimPlaylistStyleMenu : NSObject

// The host is held weakly. The items target this object, so keep it for as long as a menu built from it can be open.
- (instancetype)initWithHost:(id<SimPlaylistStyleMenuHost>)host NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// A new "Display Style" item with the submenu, each call: an item can be in one menu only.
- (NSMenuItem *)displayStyleItem;

// The same items as a menu of their own, a new one each call.
- (NSMenu *)standaloneMenu;

@end

NS_ASSUME_NONNULL_END
