//
//  ColumnDefinitionStore.mm
//  foo_simplaylist_mac
//

#import "ColumnDefinitionStore.h"
#import "ColumnMigration.h"
#import "ConfigHelper.h"
#include "Bridge.h"
#include "common/Codec.h"
#include "simplaylist/ColumnStore.h"
#include "simplaylist/fb2k/ColumnProviders.h"
#include "simplaylist/fb2k/SDKGuard.h"

columns::Store &simplaylist::columnStore() {
    static auto *const store = new columns::Store({simplaylist_config::configIO(), [] { return columns::providedColumns(simplaylist::runGuarded); },
                                                   simplaylist::runGuarded, [] { return jl::Uuid::random().text(true); }});
    return *store;
}

using simplaylist::columnStore;

@implementation ColumnDefinition (Store)

#pragma mark - Visible layout

+ (BOOL)persistColumns:(NSArray<ColumnDefinition *> *)columns
                 ofSet:(ColumnSet)set
                reason:(const char *)reason {
    if (!canBeStored(columns)) {
        FB2K_console_formatter() << "[SimPlaylist] " << (set == ColumnSetRows ? "Rows column" : "Column") << " layout not saved ("
                                 << reason << "): " << columns::describe(columns::Outcome::StoppedLayoutWrite);
        return NO;
    }
    return columnStore().save(coreColumns(columns), (columns::Set)set, reason);
}

+ (ColumnLayoutLoad *)loadColumnsOfSet:(ColumnSet)set readOnly:(BOOL)readOnly {
    return [[ColumnLayoutLoad alloc] initWithLoad:columnStore().load((columns::Set)set, readOnly)];
}

#pragma mark - SDK providers

+ (NSArray<ColumnDefinition *> *)columnsFromSDKProviders {
    return [self columnsFromSDKProvidersComplete:NULL];
}

+ (NSArray<ColumnDefinition *> *)columnsFromSDKProvidersComplete:(nullable BOOL *)outComplete {
    const columns::Provided provided = columns::providedColumns(simplaylist::runGuarded);
    if (outComplete) *outComplete = provided.complete;
    return columnDefinitions(provided.columns);
}

+ (BOOL)providerSortInfoForColumnID:(NSString *)identifier
                         sortScript:(NSString **)outScript
                  positionDependent:(BOOL *)outPositionDependent {
    const std::optional<columns::ProvidedSort> sort = columns::providedSort(jl::str(identifier), simplaylist::runGuarded);
    if (!sort) return NO;
    *outScript = sort->script ? jl::ns(*sort->script) : nil;
    *outPositionDependent = sort->positionDependent;
    return YES;
}

#pragma mark - Custom Columns

+ (ColumnCatalogueEdit *)customColumnEdit {
    return [[ColumnCatalogueEdit alloc] initWithEdit:columnStore().customColumns()];
}

+ (NSArray<ColumnDefinition *> *)customColumns {
    return [self customColumnEdit].columns;
}

+ (BOOL)saveCustomColumnEdit:(ColumnCatalogueEdit *)edit {
    if (!canBeStored(edit.columns)) {
        FB2K_console_formatter() << "[SimPlaylist] Custom columns not saved: "
                                 << columns::describe(columns::Outcome::StoppedCatalogueWrite);
        return NO;
    }
    return [edit saveWith:^(columns::CatalogueEdit &core) {
        return columnStore().saveCustomColumns(core);
    }];
}

@end
