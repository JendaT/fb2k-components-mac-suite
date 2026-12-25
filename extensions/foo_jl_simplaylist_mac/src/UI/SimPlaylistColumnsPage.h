//
//  SimPlaylistColumnsPage.h
//  foo_simplaylist_mac
//
//  The Preferences pages that edit columns (unified-search design S44, K3), one class for both: Custom Columns, and Columns,
//  which has List's columns and Rows' under that table. Laid out by UI/SimPlaylistPrefsPage. What the tables hold and what
//  every change does is core/simplaylist/ColumnsPage.h; here are the tables, their fields and the drag.
//
//  No SDK (Scripts/check_sdk_free.sh): the store is what has one. Tested by Tests/SimPlaylistColumnsPageTests.mm over
//  core's own rules (core/simplaylist/ColumnDocuments.h).
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/ColumnsPage.h"

@class SimPlaylistCustomColumnsControls;

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistColumnsPage : NSViewController

// showsLists: the Columns page. Otherwise Custom Columns. The executor outlives the page. showInfo is the page's info button.
- (instancetype)initWithStore:(jl::simplaylist::ColumnsPageStore)store
                     executor:(jl::Executor &)executor
                   showsLists:(BOOL)showsLists
                     showInfo:(void (^)(NSButton *sender))showInfo NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)name bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// As laid out, nil until the view loads.
@property (nonatomic, readonly, nullable) SimPlaylistCustomColumnsControls *controls;

@end

NS_ASSUME_NONNULL_END
