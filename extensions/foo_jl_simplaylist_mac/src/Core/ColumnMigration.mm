//
//  ColumnMigration.mm
//  foo_simplaylist_mac
//

#import "ColumnMigration.h"

#include "Bridge.h"

@implementation ColumnLayoutLoad

- (instancetype)initWithLoad:(const columns::LayoutLoad &)load {
    self = [super init];
    if (self) {
        _columns = columnDefinitions(load.columns);
        _needsPersist = load.needsPersist;
        _persistable = load.persistable();
        _replacesLiveLayout = load.replacesLiveLayout();
        _visibleState = load.layoutState;
        _catalogueState = load.catalogueState;
    }
    return self;
}

@end

@implementation ColumnCatalogueEdit

- (instancetype)initWithEdit:(const columns::CatalogueEdit &)edit {
    self = [super init];
    if (self) {
        _columns = [columnDefinitions(edit.columns) mutableCopy];
        _saveable = edit.saveable;
    }
    return self;
}

- (bool)saveWith:(bool (NS_NOESCAPE ^)(columns::CatalogueEdit &))save {
    columns::CatalogueEdit edit{coreColumns(_columns), (bool)_saveable};
    const bool saved = save(edit);
    for (ColumnDefinition *column in _columns) {
        const std::string &identifier = coreColumn(column)->id();
        if (jl::str(column.identifier) != identifier) column.identifier = jl::ns(identifier);
    }
    return saved;
}

@end
