//
//  SimPlaylistColumnsController.h
//  foo_simplaylist_mac
//
//  A panel's column list: the header bar's delegate, the column menu, persistence,
//  fitting stretch columns to the panel, and formatting row values with the compiled
//  column scripts.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistHeaderBar.h"
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@class ColumnDefinition;
@class SimPlaylistColumnsController;
@class SimPlaylistView;

@protocol SimPlaylistColumnsHost <NSObject>
// Column set or order changed: cached row strings are stale.
- (void)columnsControllerDidChangeColumns:(SimPlaylistColumnsController *)controller;
// The playlist the panel shows, -1 for none. The queue map is built for it.
- (NSInteger)columnsControllerCurrentPlaylist:(SimPlaylistColumnsController *)controller;
@end

@interface SimPlaylistColumnsController : NSObject <SimPlaylistHeaderBarDelegate>

// The host is held weakly. Loads the column list from config.
- (instancetype)initWithHost:(id<SimPlaylistColumnsHost>)host NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Becomes the bar's delegate, gives both the column list, and starts listening for
// column changes from other panels and the custom-column editor.
- (void)attachHeaderBar:(SimPlaylistHeaderBar *)bar view:(SimPlaylistView *)view scrollView:(NSScrollView *)scrollView;

@property (nonatomic, readonly) NSArray<ColumnDefinition *> *columns;

// Fit stretch columns to the panel. Call when the scroll view's frame changes.
- (void)refit;

// One row's column values, nil if the index is out of range. May throw from the SDK:
// the caller guards.
- (nullable NSArray<NSString *> *)valuesForIndex:(NSInteger)index inPlaylist:(t_size)playlist queueStyle:(NSInteger)style;

// The queue changed: queue positions are stale.
- (void)invalidateQueueMap;

// The view changed the group column width itself (Ctrl+scroll).
- (void)viewDidChangeGroupColumnWidth:(CGFloat)newWidth;

@end

#if SIMPLAYLIST_PROBE
// What the panel's -probeDetachFromHost needs. Compiled out of normal builds.
@interface SimPlaylistColumnsController (OpenPathProbe)
// Stops hearing column changes, for good.
- (void)probeDetachFromHost;
@end
#endif

NS_ASSUME_NONNULL_END
