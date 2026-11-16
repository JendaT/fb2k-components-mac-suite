//
//  SimPlaylistController+Styles.h
//  foo_simplaylist_mac
//
//  The controller's display style glue (p6-design 2.7), in SimPlaylistController+Styles.mm: the Display Style menu's host
//  (UI/SimPlaylistStyleMenu.h). The menu itself, and the host methods that hand its item to the track and column header
//  menus, are SimPlaylistController.mm's: the context menu's and the columns controller's host protocols are adopted
//  there, and clang requires a protocol's methods in the class that adopts it.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone, plain and as the probe build.
//

#pragma once

#import "SimPlaylistController.h"
#import "SimPlaylistStyleMenu.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistController (Styles) <SimPlaylistStyleMenuHost>
@end

NS_ASSUME_NONNULL_END
