//
//  DecorationCoordinator.h
//  foo_simplaylist_mac
//
//  core/simplaylist/fb2k/RowDecorators.h for the views: it asks the jl_row_decorator_provider services (shared suite API,
//  intake doc 04 Part A), and this keeps their answers as the DecorationStore the view reads and makes menu items of what
//  they offer.
//
//  Owned by SimPlaylistRowProvider, one per panel instance. Created ONLY when
//  at least one provider service is registered (zero-provider guard: the
//  factory returns nil and nothing else in the panel touches decorations).
//
//  All public methods are main-thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../fb2k_sdk.h"
#import "../Core/DecorationStore.h"

#include "simplaylist/PanelDecorations.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@interface DecorationCoordinator : NSObject

// Returns nil when no jl_row_decorator_provider service is registered.
// invalidationHandler is called on the main thread whenever cached
// decorations changed and visible rows should redraw.
+ (nullable instancetype)coordinatorWithInvalidationHandler:(void (^)(void))invalidationHandler;

@property (nonatomic, readonly) DecorationStore *store;

// What the panel's rows and groups are prepared through, and told of a change (PanelDecorations.h).
@property (nonatomic, readonly) simplaylist::DecorationAsks &asks;

// foobar2000 reported metadata changes for these handles.
- (void)handleMetadbChanged:(metadb_handle_list_cref)changed;

// Appends provider context actions for the selection to the menu (after a
// separator). Returns YES if anything was added. The selection is retained
// until an action is invoked or the next menu is built.
- (BOOL)appendContextActionsToMenu:(NSMenu *)menu
                        forHandles:(metadb_handle_list_cref)handles;

// Unregister provider callbacks. Called from the owner's -detach, the first call in its panel's dealloc.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
