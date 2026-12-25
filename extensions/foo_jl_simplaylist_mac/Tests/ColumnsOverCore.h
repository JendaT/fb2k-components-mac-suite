//
//  ColumnsOverCore.h
//  foo_simplaylist_mac
//
//  core's rules for columns and their stored documents (core/simplaylist/Columns.h, ColumnDocuments.h, ColumnWidths.h) by the
//  Objective-C names that the suites were written with, over the component's own objects. Only what nothing in the
//  component calls is here. One file of a suite includes this.
//

#pragma once

#import "../src/Core/ColumnDefinition.h"
#import "../src/Core/ColumnFitter.h"
#import "../src/Core/ColumnMigration.h"

#include "Bridge.h"
#include "simplaylist/ColumnWidths.h"

NS_ASSUME_NONNULL_BEGIN

using ColumnDocumentState = columns::DocumentState;
constexpr ColumnDocumentState ColumnDocumentMissing = ColumnDocumentState::Missing, ColumnDocumentWhole = ColumnDocumentState::Whole,
                              ColumnDocumentCopiedAside = ColumnDocumentState::CopiedAside,
                              ColumnDocumentCopyFailed = ColumnDocumentState::CopyFailed,
                              ColumnDocumentUnreadable = ColumnDocumentState::Unreadable;

using ColumnMigrationSlot = columns::Slot;
constexpr ColumnMigrationSlot ColumnMigrationSlotCatalogue = ColumnMigrationSlot::Catalogue, ColumnMigrationSlotBackup = ColumnMigrationSlot::Backup,
                              ColumnMigrationSlotVisible = ColumnMigrationSlot::List,
                              ColumnMigrationSlotCatalogueCorrupt = ColumnMigrationSlot::CatalogueCorrupt,
                              ColumnMigrationSlotVisibleCorrupt = ColumnMigrationSlot::ListCorrupt, ColumnMigrationSlotRows = ColumnMigrationSlot::Rows,
                              ColumnMigrationSlotRowsCorrupt = ColumnMigrationSlot::RowsCorrupt;

using ColumnMigrationOutcome = columns::Outcome;
constexpr ColumnMigrationOutcome ColumnMigrationNothingToDo = ColumnMigrationOutcome::NothingToDo,
                                 ColumnMigrationMigrated = ColumnMigrationOutcome::Migrated, ColumnMigrationSaved = ColumnMigrationOutcome::Saved,
                                 ColumnMigrationStoppedUnreadable = ColumnMigrationOutcome::StoppedUnreadable,
                                 ColumnMigrationStoppedMalformed = ColumnMigrationOutcome::StoppedMalformed,
                                 ColumnMigrationStoppedSDKIncomplete = ColumnMigrationOutcome::StoppedSdkIncomplete,
                                 ColumnMigrationStoppedCatalogueWrite = ColumnMigrationOutcome::StoppedCatalogueWrite,
                                 ColumnMigrationStoppedBackupWrite = ColumnMigrationOutcome::StoppedBackupWrite,
                                 ColumnMigrationStoppedVisibleWrite = ColumnMigrationOutcome::StoppedLayoutWrite,
                                 ColumnMigrationStoppedWouldEmpty = ColumnMigrationOutcome::StoppedWouldEmpty,
                                 ColumnMigrationStoppedCopyAside = ColumnMigrationOutcome::StoppedCopyAside;

struct ColumnMigrationIO {
    std::function<simplaylist_config::ConfigRead(ColumnMigrationSlot, std::string &out)> read;
    std::function<bool(ColumnMigrationSlot, const std::string &value)> write;
    std::function<NSString *()> newUUID;

    columns::DocumentIO core() const {
        return {read, write, newUUID ? [make = newUUID] { return jl::str(make()); } : std::function<std::string()>()};
    }
};

@interface ColumnDefinition (OverCore)
@property (nonatomic, copy, nullable) NSDictionary *storedFields;
+ (ColumnAlignment)alignmentFromString:(NSString *)str;
+ (NSString *)stringFromAlignment:(ColumnAlignment)alignment;
+ (BOOL)rowsAlwaysShows:(ColumnDefinition *)column;
+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingLegacyPlayingPattern:(NSArray<ColumnDefinition *> *)columns;
+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingOldKeyPattern:(NSArray<ColumnDefinition *> *)columns;
+ (BOOL)fitStretchColumns:(NSArray<ColumnDefinition *> *)columns toWidth:(CGFloat)available undrawn:(CGFloat *)undrawn;
+ (NSArray<ColumnDefinition *> *)columnsFromJSON:(NSString *)json;
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns;
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns overJSON:(nullable NSString *)storedJSON;
@end

@implementation ColumnDefinition (OverCore)

- (nullable NSDictionary *)storedFields {
    const jl::Json &stored = coreColumn(self)->stored;
    if (!stored.asObject()) return nil;
    const std::string json = jl::writeJson(stored);
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json.data() length:json.size()] options:0 error:nil];
}

- (void)setStoredFields:(nullable NSDictionary *)fields {
    jl::Json stored;
    if ([fields isKindOfClass:[NSDictionary class]]) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:fields options:0 error:nil];
        stored = jl::parseJson(std::string_view((const char *)data.bytes, data.length)).value();
    } else if (fields) {
        stored = jl::Json::string("junk");
    }
    coreColumn(self)->stored = stored;
}

+ (ColumnAlignment)alignmentFromString:(NSString *)str { return (ColumnAlignment)columns::alignmentFromText(jl::str(str)); }
+ (NSString *)stringFromAlignment:(ColumnAlignment)alignment { return @(columns::alignmentText((columns::Alignment)alignment)); }
+ (BOOL)rowsAlwaysShows:(ColumnDefinition *)column { return columns::rowsAlwaysShows(*coreColumn(column)); }

+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingLegacyPlayingPattern:(NSArray<ColumnDefinition *> *)columns {
    const auto changed = columns::withoutLegacyPlayingPattern(coreColumns(columns));
    return changed ? columnDefinitions(*changed, columns) : nil;
}

+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingOldKeyPattern:(NSArray<ColumnDefinition *> *)columns {
    const auto changed = columns::withTodaysKeyPattern(coreColumns(columns));
    return changed ? columnDefinitions(*changed, columns) : nil;
}

+ (BOOL)fitStretchColumns:(NSArray<ColumnDefinition *> *)columns toWidth:(CGFloat)available undrawn:(CGFloat *)undrawn {
    return columns::fitStretch(coreColumns(columns), available, *undrawn);
}

+ (NSArray<ColumnDefinition *> *)columnsFromJSON:(NSString *)json { return [self parseColumnsJSON:json] ?: @[]; }
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns { return [self columnsToJSON:columns overJSON:nil]; }
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns overJSON:(nullable NSString *)storedJSON {
    return canBeStored(columns) ? jl::ns(columns::write(coreColumns(columns), jl::str(storedJSON))) : nil;
}

@end

@interface ColumnFitter (OverCore)
+ (NSInteger)fillColumnIndexIn:(NSArray<ColumnDefinition *> *)columns;
@end

@implementation ColumnFitter (OverCore)
+ (NSInteger)fillColumnIndexIn:(NSArray<ColumnDefinition *> *)columns {
    const auto fill = columns::fillIndexOf(coreColumns(columns));
    return fill ? (NSInteger)*fill : -1;
}
@end

@interface ColumnResolution : NSObject
@property (nonatomic) NSArray<ColumnDefinition *> *columns;
@property (nonatomic) BOOL needsPersist;
@end

@implementation ColumnResolution
@end

inline std::optional<columns::Columns> coreColumnsOrNone(NSArray<ColumnDefinition *> *_Nullable columns) {
    return columns ? std::optional<columns::Columns>(coreColumns(columns)) : std::nullopt;
}

@interface ColumnMigration : NSObject
@end

@implementation ColumnMigration

+ (ColumnResolution *)resolveStored:(NSArray<ColumnDefinition *> *)stored
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                             custom:(nullable NSArray<ColumnDefinition *> *)custom {
    const columns::Resolution resolution =
        columns::resolve(coreColumns(stored), coreColumns(builtins), coreColumnsOrNone(sdk), coreColumnsOrNone(custom));
    ColumnResolution *out = [[ColumnResolution alloc] init];
    out.columns = columnDefinitions(resolution.columns);
    out.needsPersist = resolution.needsPersist;
    return out;
}

+ (ColumnMigrationOutcome)runWithIO:(const ColumnMigrationIO &)io
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk {
    return columns::migrate(io.core(), coreColumns(builtins), coreColumnsOrNone(sdk));
}

+ (ColumnLayoutLoad *)loadLayout:(ColumnSet)set
                          withIO:(const ColumnMigrationIO &)io
                        builtins:(NSArray<ColumnDefinition *> *)builtins
                             sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                        defaults:(NSArray<ColumnDefinition *> *)defaults
                        readOnly:(BOOL)readOnly {
    return [[ColumnLayoutLoad alloc] initWithLoad:columns::loadLayout((columns::Set)set, io.core(), coreColumns(builtins),
                                                                      coreColumnsOrNone(sdk), coreColumns(defaults), readOnly)];
}

+ (ColumnMigrationOutcome)saveLayout:(NSArray<ColumnDefinition *> *)columns ofSet:(ColumnSet)set withIO:(const ColumnMigrationIO &)io {
    return columns::saveLayout(coreColumns(columns), (columns::Set)set, io.core());
}

+ (ColumnCatalogueEdit *)catalogueForEditingWithIO:(const ColumnMigrationIO &)io {
    return [[ColumnCatalogueEdit alloc] initWithEdit:columns::catalogueForEditing(io.core())];
}

+ (ColumnMigrationOutcome)saveCatalogueEdit:(ColumnCatalogueEdit *)edit
                                     withIO:(const ColumnMigrationIO &)io
                                 priorState:(nullable ColumnDocumentState *)outPrior {
    __block ColumnMigrationOutcome outcome = ColumnMigrationNothingToDo;
    __block ColumnDocumentState prior = ColumnDocumentWhole;
    const columns::DocumentIO documents = io.core();
    [edit saveWith:^(columns::CatalogueEdit &core) {
        outcome = columns::saveCatalogueEdit(core, documents, prior);
        return outcome == ColumnMigrationSaved;
    }];
    if (outPrior) *outPrior = prior;
    return outcome;
}

+ (const char *)describeOutcome:(ColumnMigrationOutcome)outcome { return columns::describe(outcome); }

@end

NS_ASSUME_NONNULL_END
