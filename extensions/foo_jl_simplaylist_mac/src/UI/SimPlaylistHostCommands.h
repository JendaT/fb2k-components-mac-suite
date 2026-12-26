//
//  SimPlaylistHostCommands.h
//  foo_simplaylist_mac
//
//  The host's context commands for some tracks as menu items, made from the SDK and run through it. SDK. Main thread.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistHostCommands : NSObject

// In no menu yet, their target this object, which has to live until one is chosen. nil if the host makes no menu. Each call
// ends what the one before gave.
- (nullable NSArray<NSMenuItem *> *)itemsForTracks:(metadb_handle_list_cref)tracks;
// The menu they were in has gone; what was chosen in it still runs.
- (void)menuClosed;

@end

NS_ASSUME_NONNULL_END
