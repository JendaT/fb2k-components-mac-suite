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

// Guarded funnel for every persisted column write, for both keys.
//
// columnsToJSON: returns nil when serialisation fails, and ConfigHelper
// documents that storing "" is the config store's DELETE idiom — so an
// unguarded write of a failure value would silently wipe the user's columns and
// let the compiled-in defaults quietly take over. A nil string would additionally hand
// UTF8String == NULL to the SDK. An empty custom-column list legitimately
// serialises to a non-empty document ({"columns": []}), so an empty or nil
// string here always means failure, never "nothing to save".
static void persistColumnsJSON(const char *key, NSString *json, const char *what) {
    if (json.length == 0) {
        FB2K_console_formatter() << "[SimPlaylist] Refusing to persist empty column JSON ("
                                 << what << "); keeping the stored layout";
        return;
    }
    simplaylist_config::setConfigString(key, json.UTF8String);
}

static const char *keyForMigrationSlot(ColumnMigrationSlot slot) {
    switch (slot) {
        case ColumnMigrationSlotCatalogue: return simplaylist_config::kCustomColumns;
        case ColumnMigrationSlotBackup: return simplaylist_config::kColumnsPreIds;
        case ColumnMigrationSlotVisible: return simplaylist_config::kColumns;
    }
}

// Once per launch, before the first read of a column document acts on what it finds.
// However it ends, the rest of the launch goes on with whatever is stored then.
static void ensureColumnIdsMigrated() {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        simplaylist::runGuarded("Column id migration", ^{
            ColumnMigrationIO io;
            io.read = [](ColumnMigrationSlot slot, std::string &out) {
                return simplaylist_config::readConfigString(keyForMigrationSlot(slot), out);
            };
            io.write = [](ColumnMigrationSlot slot, const std::string &value) {
                return simplaylist_config::setConfigStringChecked(keyForMigrationSlot(slot), value.c_str());
            };
            io.newUUID = [] { return [NSUUID UUID].UUIDString; };

            BOOL sdkComplete = YES;
            NSArray<ColumnDefinition *> *sdk = [ColumnDefinition columnsFromSDKProvidersComplete:&sdkComplete];
            const ColumnMigrationOutcome outcome =
                [ColumnMigration runWithIO:io
                                  builtins:[ColumnDefinition availableColumnTemplates]
                                       sdk:(sdkComplete ? sdk : nil)];
            if (outcome != ColumnMigrationNothingToDo) {
                FB2K_console_formatter() << "[SimPlaylist] Column ids: " << [ColumnMigration describeOutcome:outcome];
            }
        });
    });
}

// The catalogue as far as it can be read. *outTrusted says whether that's all of it.
static NSArray<ColumnDefinition *> *readCatalogue(BOOL *outTrusted) {
    std::string json;
    switch (simplaylist_config::readConfigString(simplaylist_config::kCustomColumns, json)) {
        case simplaylist_config::ConfigRead::Missing:
            *outTrusted = YES;
            return @[];
        case simplaylist_config::ConfigRead::Unreadable:
            *outTrusted = NO;
            return @[];
        case simplaylist_config::ConfigRead::Value:
            break;
    }
    NSUInteger skipped = 0;
    NSArray<ColumnDefinition *> *parsed =
        [ColumnDefinition parseColumnsJSON:[NSString stringWithUTF8String:json.c_str()] skippedEntries:&skipped];
    *outTrusted = (parsed != nil && skipped == 0);
    return parsed ?: @[];
}

static ColumnDefinition *withIdentifier(NSString *identifier, ColumnDefinition *column) {
    column.identifier = identifier;
    return column;
}

@implementation ColumnDefinition (Store)

#pragma mark - Visible layout

+ (void)persistVisibleColumns:(NSArray<ColumnDefinition *> *)columns
                       reason:(const char *)reason {
    persistColumnsJSON(simplaylist_config::kColumns,
                       [self columnsToJSON:columns],
                       reason);
}

+ (NSArray<ColumnDefinition *> *)loadVisibleColumnsNeedingPersist:(nullable BOOL *)outNeedsPersist {
    if (outNeedsPersist) *outNeedsPersist = NO;

    ensureColumnIdsMigrated();

    // First try to load from saved config
    std::string savedJSON = simplaylist_config::getConfigString(
        simplaylist_config::kColumns, "");

    if (!savedJSON.empty()) {
        NSString *jsonString = [NSString stringWithUTF8String:savedJSON.c_str()];
        NSArray<ColumnDefinition *> *columns = [self columnsFromJSON:jsonString];
        if (columns.count > 0) {
            // Clean up any orphaned custom columns. Cleanup must fall through to
            // the migration below: returning early left a config that needed both
            // migrating only on the next launch.
            NSArray<ColumnDefinition *> *repaired = [self removeOrphanedColumns:columns];
            NSUInteger orphansRemoved = columns.count - repaired.count;

            // Migration: remove legacy ">" pattern from Playing columns now that
            // the native indicator drawing in SimPlaylistView handles it.
            NSArray<ColumnDefinition *> *migrated =
                [self columnsByMigratingLegacyPlayingPattern:repaired];
            if (migrated) repaired = migrated;

            // The custom-column editor writes only the catalogue, while the
            // layout holds its own copy of pattern and alignment. Resolving here
            // applies an edit at once (the editor's notification reloads through
            // this method) and heals columns that diverged before this existed.
            NSArray<ColumnDefinition *> *resolved =
                [self columns:repaired resolvedAgainstCatalogue:[self catalogueNotNamedLikeBuiltIns]];
            if (resolved) repaired = resolved;

            if (orphansRemoved > 0) {
                FB2K_console_formatter() << "[SimPlaylist] Removed "
                    << orphansRemoved << " orphaned custom column(s)";
            }
            if (migrated) {
                FB2K_console_formatter() << "[SimPlaylist] Migrated Playing column: removed legacy > pattern";
            }
            if (outNeedsPersist) {
                *outNeedsPersist = (orphansRemoved > 0 || migrated != nil || resolved != nil);
            }

            return repaired;
        }
    }

    // Fall back to hardcoded default JSON
    const char* jsonCStr = simplaylist_config::getDefaultColumnsJSON();
    NSString *jsonString = [NSString stringWithUTF8String:jsonCStr];

    NSArray<ColumnDefinition *> *columns = [self columnsFromJSON:jsonString];
    if (columns.count > 0) {
        return columns;
    }

    // Final fallback to hardcoded defaults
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

#pragma mark - Custom Columns

+ (NSArray<ColumnDefinition *> *)customColumns {
    ensureColumnIdsMigrated();
    BOOL trusted = NO;
    return readCatalogue(&trusted);
}

+ (nullable NSArray<ColumnDefinition *> *)trustedCustomColumns {
    ensureColumnIdsMigrated();
    BOOL trusted = NO;
    NSArray<ColumnDefinition *> *catalogue = readCatalogue(&trusted);
    return trusted ? catalogue : nil;
}

+ (void)saveCustomColumns:(NSArray<ColumnDefinition *> *)columns {
    if (![self trustedCustomColumns]) {
        FB2K_console_formatter() << "[SimPlaylist] Not saving custom columns: the stored catalogue can't be read in full";
        return;
    }
    persistColumnsJSON(simplaylist_config::kCustomColumns,
                       [self columnsToJSON:columns],
                       "custom columns");
}

+ (void)addCustomColumn:(ColumnDefinition *)column {
    NSMutableArray *columns = [[self customColumns] mutableCopy];
    [columns addObject:column];
    [self saveCustomColumns:columns];
}

+ (void)removeCustomColumnAtIndex:(NSUInteger)index {
    NSMutableArray *columns = [[self customColumns] mutableCopy];
    if (index < columns.count) {
        [columns removeObjectAtIndex:index];
        [self saveCustomColumns:columns];
    }
}

// Custom-column entries the layout may resolve against. A column named like a
// built-in template or SDK column stays as it is in the layout: the name alone
// can't say which of the two it was added from. Empty when the SDK enumeration
// is incomplete, because a provider's column past the throw would look custom,
// and the resolved pattern would be saved over it. Empty too when the catalogue
// can't be relied on.
+ (NSArray<ColumnDefinition *> *)catalogueNotNamedLikeBuiltIns {
    BOOL sdkComplete = YES;
    NSArray<ColumnDefinition *> *sdkColumns = [self columnsFromSDKProvidersComplete:&sdkComplete];
    if (!sdkComplete) return @[];

    NSMutableSet<NSString *> *builtInNames = [NSMutableSet set];
    for (ColumnDefinition *col in [self availableColumnTemplates]) {
        [builtInNames addObject:col.name];
    }
    for (ColumnDefinition *col in sdkColumns) {
        [builtInNames addObject:col.name];
    }

    NSMutableArray<ColumnDefinition *> *catalogue = [NSMutableArray array];
    for (ColumnDefinition *col in [self trustedCustomColumns]) {
        if (![builtInNames containsObject:col.name]) {
            [catalogue addObject:col];
        }
    }
    return catalogue;
}

#pragma mark - Layout repair

+ (NSArray<ColumnDefinition *> *)removeOrphanedColumns:(NSArray<ColumnDefinition *> *)columns {
    // Build set of all known column names (templates + SDK providers + custom definitions)
    BOOL sdkComplete = YES;
    NSArray<ColumnDefinition *> *sdkColumns = [self columnsFromSDKProvidersComplete:&sdkComplete];

    // A throw partway through provider enumeration yields a partial list, and
    // every column belonging to a provider past the throw would then look like
    // an orphan. Orphan removal is permanent, so bail out entirely rather than
    // delete a user's columns on the strength of an incomplete answer.
    if (!sdkComplete) {
        FB2K_console_formatter()
            << "[SimPlaylist] Skipping orphaned-column cleanup: provider enumeration was incomplete";
        return columns;
    }

    // Likewise: a failed read isn't an empty catalogue, and it would look like one here.
    NSArray<ColumnDefinition *> *catalogue = [self trustedCustomColumns];
    if (!catalogue) {
        FB2K_console_formatter()
            << "[SimPlaylist] Skipping orphaned-column cleanup: the custom column catalogue can't be read in full";
        return columns;
    }

    NSMutableSet<NSString *> *knownNames = [NSMutableSet set];
    for (ColumnDefinition *col in [self availableColumnTemplates]) {
        [knownNames addObject:col.name];
    }
    for (ColumnDefinition *col in sdkColumns) {
        [knownNames addObject:col.name];
    }
    for (ColumnDefinition *col in catalogue) {
        [knownNames addObject:col.name];
    }

    return [self columns:columns filteredToKnownNames:knownNames];
}

+ (void)syncCustomColumnRenameFrom:(NSString *)oldName to:(NSString *)newName {
    ensureColumnIdsMigrated();

    // Load current visible columns
    std::string savedJSON = simplaylist_config::getConfigString(
        simplaylist_config::kColumns, "");
    if (savedJSON.empty()) {
        return;
    }

    NSString *jsonString = [NSString stringWithUTF8String:savedJSON.c_str()];
    NSArray<ColumnDefinition *> *columns = [self columnsFromJSON:jsonString];
    if (columns.count == 0) {
        return;
    }

    // nil when no visible column carried the old name — nothing to write.
    NSArray<ColumnDefinition *> *updated = [self columns:columns
                                            renamedFrom:oldName
                                                     to:newName];
    if (!updated) {
        return;
    }

    [self persistVisibleColumns:updated reason:"custom column rename"];
}

@end
