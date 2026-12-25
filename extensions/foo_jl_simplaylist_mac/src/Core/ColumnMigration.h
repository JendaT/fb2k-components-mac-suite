//
//  ColumnMigration.h
//  foo_simplaylist_mac
//
//  What a load of the stored columns gives the Mac's panels and pages. How stored columns are read, moved to ids and written
//  is core's (core/simplaylist/ColumnDocuments.h).
//

#pragma once

#import "ColumnDefinition.h"

#include "simplaylist/ColumnDocuments.h"

NS_ASSUME_NONNULL_BEGIN

// What a panel gets from the stored layout: columns::LayoutLoad, which says what each means.
@interface ColumnLayoutLoad : NSObject

- (instancetype)initWithLoad:(const columns::LayoutLoad &)load;

@property (nonatomic, readonly) NSArray<ColumnDefinition *> *columns;
@property (nonatomic, readonly) BOOL needsPersist;
@property (nonatomic, readonly) BOOL persistable;
@property (nonatomic, readonly) BOOL replacesLiveLayout;
@property (nonatomic, readonly) columns::DocumentState visibleState;
@property (nonatomic, readonly) columns::DocumentState catalogueState;

@end

// What an editor of the catalogue holds from its load through its saves: columns::CatalogueEdit.
@interface ColumnCatalogueEdit : NSObject

- (instancetype)initWithEdit:(const columns::CatalogueEdit &)edit;

// What to show and change. A save puts the ids it gave into these.
@property (nonatomic, readonly) NSMutableArray<ColumnDefinition *> *columns;
@property (nonatomic, readonly) BOOL saveable;

// Runs a save over this as it is now, and takes the ids it gave. What the save answers comes back.
- (bool)saveWith:(bool (NS_NOESCAPE ^)(columns::CatalogueEdit &edit))save;

@end

NS_ASSUME_NONNULL_END
