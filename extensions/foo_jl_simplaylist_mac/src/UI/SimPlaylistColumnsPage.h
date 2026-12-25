//
//  SimPlaylistColumnsPage.h
//  foo_simplaylist_mac
//
//  The Preferences pages that edit columns (unified-search design S44, K3), one class over one store. Custom Columns is the
//  table of the user's own columns. Columns has that table too, and under it List's columns and Rows': what a set shows
//  first, in its order, then what else its chooser offers. A check adds or takes off, a drag of a shown row reorders, and
//  Rows' have a width. Laid out by UI/SimPlaylistPrefsPage.
//
//  No change saves what the page has loaded. Each reads the stored document, finds the column it names there by id
//  (+[ColumnDefinition indexOfColumn:inColumns:]), makes the one change, saves, posts ColumnsChanged and reads again; a
//  column that has gone drops the change. So a header edit in a panel, or a column made on the other page, can't be undone
//  by a page that hadn't seen it. A post by anything else reads again too, once no field here is being edited.
//
//  A document that can't be read or kept leaves its table disabled, with a line in place of its hint that says so.
//
//  No SDK (Scripts/check_sdk_free.sh): the store is what has one. Tested by Tests/SimPlaylistColumnsPageTests.mm over
//  core's own rules (core/simplaylist/ColumnDocuments.h).
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../Core/ColumnDefinition.h"

@class ColumnCatalogueEdit;
@class ColumnLayoutLoad;
@class SimPlaylistCustomColumnsControls;

NS_ASSUME_NONNULL_BEGIN

// The stored documents, as ColumnDefinitionStore.h has them. Every load reads, and a save says whether it was confirmed.
@protocol SimPlaylistColumnsPageStore <NSObject>
- (ColumnLayoutLoad *)loadColumnsOfSet:(ColumnSet)set;
- (BOOL)saveColumns:(NSArray<ColumnDefinition *> *)columns ofSet:(ColumnSet)set;
- (ColumnCatalogueEdit *)customColumnEdit;
- (BOOL)saveCustomColumnEdit:(ColumnCatalogueEdit *)edit;
// The columns other components offer.
- (NSArray<ColumnDefinition *> *)componentColumns;
// The page's info button.
- (void)showComponentInfo:(NSButton *)sender;
@end

@interface SimPlaylistColumnsPage : NSViewController

// showsLists: the Columns page. Otherwise Custom Columns.
- (instancetype)initWithStore:(id<SimPlaylistColumnsPageStore>)store showsLists:(BOOL)showsLists NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)name bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// As laid out, nil until the view loads.
@property (nonatomic, readonly, nullable) SimPlaylistCustomColumnsControls *controls;

@end

NS_ASSUME_NONNULL_END
