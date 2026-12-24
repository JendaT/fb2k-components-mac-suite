//
//  ColumnDefinitionStore.mm
//  foo_simplaylist_mac
//

#import "ColumnDefinitionStore.h"
#import "ColumnMigration.h"
#import "ConfigHelper.h"
#import "../fb2k_sdk.h"
#include "../Integration/SDKGuard.h"
#import <foobar2000/SDK/playlistColumnProvider.h>

static const char *keyForMigrationSlot(ColumnMigrationSlot slot) {
    switch (slot) {
        case ColumnMigrationSlotCatalogue: return simplaylist_config::kCustomColumns;
        case ColumnMigrationSlotBackup: return simplaylist_config::kColumnsPreIds;
        case ColumnMigrationSlotVisible: return simplaylist_config::kColumns;
        case ColumnMigrationSlotCatalogueCorrupt: return simplaylist_config::kCustomColumnsCorrupt;
        case ColumnMigrationSlotVisibleCorrupt: return simplaylist_config::kColumnsCorrupt;
        case ColumnMigrationSlotRows: return simplaylist_config::kRowsColumns;
        case ColumnMigrationSlotRowsCorrupt: return simplaylist_config::kRowsColumnsCorrupt;
    }
}

static ColumnMigrationIO columnStoreIO() {
    ColumnMigrationIO io;
    io.read = [](ColumnMigrationSlot slot, std::string &out) {
        return simplaylist_config::readConfigString(keyForMigrationSlot(slot), out);
    };
    io.write = [](ColumnMigrationSlot slot, const std::string &value) {
        return simplaylist_config::setConfigStringChecked(keyForMigrationSlot(slot), value.c_str());
    };
    io.newUUID = [] { return [NSUUID UUID].UUIDString; };
    return io;
}

// Once per launch, before the first read of a column document acts on what it finds.
// However it ends, the rest of the launch goes on with whatever is stored then.
static void ensureColumnIdsMigrated() {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        simplaylist::runGuarded("Column id migration", ^{
            BOOL sdkComplete = YES;
            NSArray<ColumnDefinition *> *sdk = [ColumnDefinition columnsFromSDKProvidersComplete:&sdkComplete];
            const ColumnMigrationOutcome outcome =
                [ColumnMigration runWithIO:columnStoreIO()
                                  builtins:[ColumnDefinition availableColumnTemplates]
                                       sdk:(sdkComplete ? sdk : nil)];
            if (outcome != ColumnMigrationNothingToDo) {
                FB2K_console_formatter() << "[SimPlaylist] Column ids: " << [ColumnMigration describeOutcome:outcome];
            }
        });
    });
}

// A line for anything but a good document. The state lasts until something replaces the
// document, and comes through here once per load or save.
static void logDocumentState(ColumnDocumentState state, const char *what, const char *corruptKey) {
    switch (state) {
        case ColumnDocumentMissing:
        case ColumnDocumentWhole:
            break;
        case ColumnDocumentCopiedAside:
            FB2K_console_formatter() << "[SimPlaylist] The stored " << what << " is malformed. It's kept in "
                                     << corruptKey << ", and the next save replaces it";
            break;
        case ColumnDocumentCopyFailed:
            FB2K_console_formatter() << "[SimPlaylist] The stored " << what << " is malformed, and couldn't be copied to "
                                     << corruptKey << ". Nothing will replace it";
            break;
        case ColumnDocumentUnreadable:
            FB2K_console_formatter() << "[SimPlaylist] The stored " << what << " can't be read. Nothing will replace it";
            break;
    }
}

// The compiled-in default JSON, then a hardcoded five-column set.
static NSArray<ColumnDefinition *> *defaultVisibleColumns() {
    NSString *jsonString = [NSString stringWithUTF8String:simplaylist_config::getDefaultColumnsJSON()];
    NSArray<ColumnDefinition *> *columns = [ColumnDefinition columnsFromJSON:jsonString];
    if (columns.count > 0) {
        return columns;
    }

    auto withIdentifier = [](NSString *identifier, ColumnDefinition *column) {
        column.identifier = identifier;
        return column;
    };
    return @[
        withIdentifier(@"builtin.playing",
                       [ColumnDefinition columnWithName:@"Playing"
                                                pattern:@""
                                                  width:24
                                              alignment:ColumnAlignmentCenter]),

        withIdentifier(@"builtin.tracknumber",
                       [ColumnDefinition columnWithName:@"#"
                                                pattern:@"%tracknumber%"
                                                  width:32
                                              alignment:ColumnAlignmentRight]),

        withIdentifier(@"builtin.title",
                       [ColumnDefinition columnWithName:@"Title"
                                                pattern:@"%title%"
                                                  width:250
                                              alignment:ColumnAlignmentLeft
                                             autoResize:YES]),

        withIdentifier(@"builtin.artist",
                       [ColumnDefinition columnWithName:@"Artist"
                                                pattern:@"%artist%"
                                                  width:150
                                              alignment:ColumnAlignmentLeft
                                             autoResize:YES]),

        withIdentifier(@"builtin.duration",
                       [ColumnDefinition columnWithName:@"Duration"
                                                pattern:@"%length%"
                                                  width:50
                                              alignment:ColumnAlignmentRight])
    ];
}

@implementation ColumnDefinition (Store)

#pragma mark - Visible layout

+ (BOOL)persistColumns:(NSArray<ColumnDefinition *> *)columns
                 ofSet:(ColumnSet)set
                reason:(const char *)reason {
    const ColumnMigrationOutcome outcome = [ColumnMigration saveLayout:columns ofSet:set withIO:columnStoreIO()];
    if (outcome != ColumnMigrationSaved) {
        FB2K_console_formatter() << "[SimPlaylist] " << (set == ColumnSetRows ? "Rows column" : "Column")
                                 << " layout not saved (" << reason << "): " << [ColumnMigration describeOutcome:outcome];
        return NO;
    }
    return YES;
}

+ (ColumnLayoutLoad *)loadColumnsOfSet:(ColumnSet)set readOnly:(BOOL)readOnly {
    ensureColumnIdsMigrated();

    BOOL sdkComplete = YES;
    NSArray<ColumnDefinition *> *sdk = [self columnsFromSDKProvidersComplete:&sdkComplete];
    const BOOL rows = set == ColumnSetRows;
    ColumnLayoutLoad *load = [ColumnMigration loadLayout:set
                                                  withIO:columnStoreIO()
                                                builtins:[self availableColumnTemplates]
                                                     sdk:(sdkComplete ? sdk : nil)
                                                defaults:(rows ? [self defaultRowsColumns] : defaultVisibleColumns())
                                                readOnly:readOnly];
    if (readOnly) return load;
    logDocumentState(load.visibleState, rows ? "Rows column layout" : "column layout",
                     rows ? simplaylist_config::kRowsColumnsCorrupt : simplaylist_config::kColumnsCorrupt);
    logDocumentState(load.catalogueState, "custom column list", simplaylist_config::kCustomColumnsCorrupt);
    return load;
}

#pragma mark - SDK providers

+ (NSArray<ColumnDefinition *> *)columnsFromSDKProviders {
    return [self columnsFromSDKProvidersComplete:NULL];
}

+ (NSArray<ColumnDefinition *> *)columnsFromSDKProvidersComplete:(nullable BOOL *)outComplete {
    // Returns columns from SDK playlistColumnProvider services
    // (e.g., playback statistics: Play Count, First/Last Played, Date Added, Rating)
    // Note: foobar's Custom Playlist Columns are stored in binary cfg_var blob - not accessible

    NSMutableArray<ColumnDefinition *> *columns = [NSMutableArray array];
    NSMutableSet<NSString *> *seenNames = [NSMutableSet set];

    bool complete = simplaylist::runGuarded("Column provider enumeration", ^{
        // Enumerate all playlistColumnProvider services
        for (auto provider : fb2k::playlistColumnProvider::enumerate()) {
            size_t numCols = provider->numColumns();

            for (size_t i = 0; i < numCols; i++) {
                fb2k::stringRef nameRef = provider->columnName(i);
                fb2k::stringRef patternRef = provider->columnFormatSpec(i);
                unsigned flags = provider->columnFlags(i);

                if (!nameRef.is_valid() || !patternRef.is_valid()) continue;

                NSString *name = [NSString stringWithUTF8String:nameRef->c_str()];
                NSString *pattern = [NSString stringWithUTF8String:patternRef->c_str()];

                // Skip if empty or already seen
                if (!name || name.length == 0 || !pattern || pattern.length == 0) continue;
                if ([seenNames containsObject:name]) continue;
                [seenNames addObject:name];

                // Determine alignment from flags
                ColumnAlignment alignment = ColumnAlignmentLeft;
                if (flags & fb2k::playlistColumnProvider::flag_alignRight) {
                    alignment = ColumnAlignmentRight;
                } else if (flags & fb2k::playlistColumnProvider::flag_alignCenter) {
                    alignment = ColumnAlignmentCenter;
                }

                ColumnDefinition *col = [ColumnDefinition columnWithName:name
                                                                  pattern:pattern
                                                                    width:100
                                                                alignment:alignment];
                // A provider may answer with a null GUID, which would name every such
                // column the same. It stays id-less, and goes by name.
                const GUID columnID = provider->columnID(i);
                if (columnID != pfc::guid_null) {
                    col.identifier = [ColumnIdPrefixSDK stringByAppendingString:@(pfc::print_guid(columnID).c_str())];
                }
                [columns addObject:col];
            }
        }
    });
    if (outComplete) *outComplete = complete;

    return columns;
}

+ (BOOL)providerSortInfoForColumnID:(NSString *)identifier
                         sortScript:(NSString **)outScript
                  positionDependent:(BOOL *)outPositionDependent {
    if (![identifier hasPrefix:ColumnIdPrefixSDK]) return NO;
    __block BOOL found = NO;
    __block NSString *script = nil;
    __block BOOL positionDependent = NO;
    const bool complete = simplaylist::runGuarded("Column provider sort info", ^{
        for (auto provider : fb2k::playlistColumnProvider::enumerate()) {
            const size_t numCols = provider->numColumns();
            for (size_t i = 0; i < numCols && !found; i++) {
                const GUID columnID = provider->columnID(i);
                if (columnID == pfc::guid_null) continue;
                NSString *columnIdentifier =
                    [ColumnIdPrefixSDK stringByAppendingString:@(pfc::print_guid(columnID).c_str())];
                if (![columnIdentifier isEqualToString:identifier]) continue;
                found = YES;
                fb2k::stringRef sortRef = provider->columnSortScript(i);
                if (sortRef.is_valid()) script = [NSString stringWithUTF8String:sortRef->c_str()];
                positionDependent = (provider->columnFlags(i) & fb2k::playlistColumnProvider::flag_positionDependant) != 0;
            }
            if (found) break;
        }
    });
    if (!complete || !found) return NO;
    *outScript = script;
    *outPositionDependent = positionDependent;
    return YES;
}

#pragma mark - Custom Columns

+ (ColumnCatalogueEdit *)customColumnEdit {
    ensureColumnIdsMigrated();
    return [ColumnMigration catalogueForEditingWithIO:columnStoreIO()];
}

+ (NSArray<ColumnDefinition *> *)customColumns {
    return [self customColumnEdit].columns;
}

+ (BOOL)saveCustomColumnEdit:(ColumnCatalogueEdit *)edit {
    ensureColumnIdsMigrated();

    ColumnDocumentState prior = ColumnDocumentWhole;
    const ColumnMigrationOutcome outcome = [ColumnMigration saveCatalogueEdit:edit withIO:columnStoreIO() priorState:&prior];
    logDocumentState(prior, "custom column list", simplaylist_config::kCustomColumnsCorrupt);
    if (outcome != ColumnMigrationSaved) {
        FB2K_console_formatter() << "[SimPlaylist] Custom columns not saved: " << [ColumnMigration describeOutcome:outcome];
        return NO;
    }
    return YES;
}

@end
