//
//  ColumnMigration.mm
//  foo_simplaylist_mac
//

// Deliberately no ConfigHelper or fb2k_sdk import, like ColumnDefinition.mm.
#import "ColumnMigration.h"

using simplaylist_config::ConfigRead;

@interface ColumnResolution ()
- (instancetype)initWithColumns:(NSArray<ColumnDefinition *> *)columns needsPersist:(BOOL)needsPersist;
@end

@implementation ColumnResolution
- (instancetype)initWithColumns:(NSArray<ColumnDefinition *> *)columns needsPersist:(BOOL)needsPersist {
    self = [super init];
    if (self) {
        _columns = columns;
        _needsPersist = needsPersist;
    }
    return self;
}
@end

@interface ColumnLayoutLoad ()
- (instancetype)initWithColumns:(NSArray<ColumnDefinition *> *)columns
                   needsPersist:(BOOL)needsPersist
                   visibleState:(ColumnDocumentState)visibleState
                 catalogueState:(ColumnDocumentState)catalogueState;
@end

@interface ColumnCatalogueEdit ()
- (instancetype)initWithColumns:(NSArray<ColumnDefinition *> *)columns saveable:(BOOL)saveable;
@end

namespace {

bool isCustomId(NSString *identifier) {
    return [identifier hasPrefix:ColumnIdPrefixCustom] && identifier.length > ColumnIdPrefixCustom.length;
}

// Whether every entry has a custom id of its own. Anything else can't be linked to.
bool catalogueHasIds(NSArray<ColumnDefinition *> *catalogue) {
    NSMutableSet<NSString *> *seen = [NSMutableSet setWithCapacity:catalogue.count];
    for (ColumnDefinition *entry in catalogue) {
        if (!isCustomId(entry.identifier) || [seen containsObject:entry.identifier]) return false;
        [seen addObject:entry.identifier];
    }
    return true;
}

bool sameString(NSString *a, NSString *b) {
    return a == b || [a isEqualToString:b];
}

// What a stored document has to change for, unlike hidden, which isn't stored.
bool storedFieldsDiffer(ColumnDefinition *a, ColumnDefinition *b) {
    return !sameString(a.identifier, b.identifier) || !sameString(a.name, b.name) ||
           !sameString(a.pattern, b.pattern) || a.alignment != b.alignment;
}

// One resolution: what can claim a column, and which catalogue entries already have one.
class Resolver {
public:
    Resolver(NSArray<ColumnDefinition *> *builtins, NSArray<ColumnDefinition *> *_Nullable sdk,
             NSArray<ColumnDefinition *> *_Nullable custom)
        : m_sdk(sdk), m_custom(custom), m_customUsable(custom != nil && catalogueHasIds(custom)) {
        m_builtinsByName = [NSMutableDictionary dictionaryWithCapacity:builtins.count];
        for (ColumnDefinition *builtin in builtins) m_builtinsByName[builtin.name] = builtin;
        m_claimed = [NSMutableSet set];
    }

    bool complete() const { return m_sdk != nil && m_customUsable; }

    // nil means dropped. Mutates only its own copies.
    void resolve(NSArray<ColumnDefinition *> *stored, NSMutableArray *outResult) {
        // An id-holder keeps its catalogue entry from any entry without one.
        if (m_customUsable) {
            for (ColumnDefinition *entry in stored) {
                if (isCustomId(entry.identifier) && customById(entry.identifier)) {
                    [m_claimed addObject:entry.identifier];
                }
            }
        }

        // Entries that may still be claimed. Exact matches claim first, whole layout.
        NSMutableIndexSet *open = [NSMutableIndexSet indexSet];
        for (NSUInteger i = 0; i < stored.count; i++) {
            ColumnDefinition *entry = stored[i];
            ColumnDefinition *result = [entry copy];
            result.hidden = NO;
            NSString *identifier = entry.identifier;

            if (identifier == nil || [identifier hasPrefix:ColumnIdPrefixLegacy]) {
                if (!claimExact(result)) [open addIndex:i];
                [outResult addObject:result];
            } else if (isCustomId(identifier)) {
                [outResult addObject:resolveCustomId(result) ?: (id)[NSNull null]];
            } else if ([identifier hasPrefix:ColumnIdPrefixSDK]) {
                resolveSDKId(result);
                [outResult addObject:result];
            } else {
                // builtin.*, or something else that's not for this code to judge.
                [outResult addObject:result];
            }
        }

        // The rest needs every answer. Without them it stays as stored and shown.
        if (!complete()) return;
        [open enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
            claimRest(outResult[i]);
        }];
    }

private:
    ColumnDefinition *_Nullable customById(NSString *identifier) const {
        for (ColumnDefinition *entry in m_custom) {
            if ([entry.identifier isEqualToString:identifier]) return entry;
        }
        return nil;
    }

    ColumnDefinition *_Nullable sdkById(NSString *identifier) const {
        for (ColumnDefinition *column in m_sdk) {
            if ([column.identifier isEqualToString:identifier]) return column;
        }
        return nil;
    }

    ColumnDefinition *_Nullable sdkByName(NSString *name, NSString *_Nullable pattern) const {
        for (ColumnDefinition *column in m_sdk) {
            if ([column.name isEqualToString:name] && (!pattern || [column.pattern isEqualToString:pattern])) return column;
        }
        return nil;
    }

    // The first entry of that name with no column yet, of that pattern if one is given.
    ColumnDefinition *_Nullable unclaimedCustom(NSString *name, NSString *_Nullable pattern) const {
        for (ColumnDefinition *entry in m_custom) {
            if ([entry.name isEqualToString:name] && (!pattern || [entry.pattern isEqualToString:pattern]) &&
                ![m_claimed containsObject:entry.identifier]) {
                return entry;
            }
        }
        return nil;
    }

    bool customHasName(NSString *name) const {
        for (ColumnDefinition *entry in m_custom) {
            if ([entry.name isEqualToString:name]) return true;
        }
        return false;
    }

    void takeCustom(ColumnDefinition *column, ColumnDefinition *entry) {
        column.identifier = entry.identifier;
        column.name = entry.name;
        column.pattern = entry.pattern;
        column.alignment = entry.alignment;
        [m_claimed addObject:entry.identifier];
    }

    void becomeLegacy(ColumnDefinition *column) {
        column.identifier = [ColumnIdPrefixLegacy stringByAppendingString:column.name];
    }

    // The two rows that need nothing but an exact match. The built-in row doesn't need
    // the catalogue or the SDK at all, so it's settled even without them.
    bool claimExact(ColumnDefinition *column) {
        ColumnDefinition *builtin = m_builtinsByName[column.name];
        if (builtin && [builtin.pattern isEqualToString:column.pattern]) {
            column.identifier = builtin.identifier;
            return true;
        }
        if (m_customUsable) {
            ColumnDefinition *entry = unclaimedCustom(column.name, column.pattern);
            if (entry) {
                takeCustom(column, entry);
                return true;
            }
        }
        return false;
    }

    void claimRest(ColumnDefinition *column) {
        ColumnDefinition *builtin = m_builtinsByName[column.name];
        // Genre joined the built-ins last (S48), when people had a Genre of their own or a component's: it goes on
        // following that one, and only with none is it a built-in whose pattern was changed.
        if (builtin && ![builtin.identifier isEqualToString:@"builtin.genre"]) {
            becomeLegacy(column);
            return;
        }
        // Before the catalogue row: a custom column named like a provider's, with the
        // visible one on the provider's pattern, is the provider's. Date's collision again.
        ColumnDefinition *sdkExact = sdkByName(column.name, column.pattern);
        if (sdkExact) {
            if (sdkExact.identifier) {
                column.identifier = sdkExact.identifier;
            } else {
                becomeLegacy(column);
            }
            return;
        }
        ColumnDefinition *entry = unclaimedCustom(column.name, nil);
        if (entry) {
            takeCustom(column, entry);
            return;
        }
        if (customHasName(column.name)) {
            becomeLegacy(column);
            return;
        }
        ColumnDefinition *sdkNamed = sdkByName(column.name, nil);
        if (sdkNamed) {
            if (sdkNamed.identifier) {
                column.identifier = sdkNamed.identifier;
                column.name = sdkNamed.name;
                column.pattern = sdkNamed.pattern;
            } else {
                // A null GUID: nothing to link by, but it's there.
                becomeLegacy(column);
            }
            return;
        }
        becomeLegacy(column);
        column.hidden = builtin == nil;
    }

    ColumnDefinition *_Nullable resolveCustomId(ColumnDefinition *column) {
        if (!m_customUsable) return column;
        ColumnDefinition *entry = customById(column.identifier);
        if (!entry) return nil;
        column.name = entry.name;
        column.pattern = entry.pattern;
        column.alignment = entry.alignment;
        return column;
    }

    void resolveSDKId(ColumnDefinition *column) {
        if (!m_sdk) return;
        ColumnDefinition *provider = sdkById(column.identifier);
        if (provider) {
            column.name = provider.name;
            column.pattern = provider.pattern;
        } else {
            column.hidden = YES;
        }
    }

    NSArray<ColumnDefinition *> *_Nullable m_sdk;
    NSArray<ColumnDefinition *> *_Nullable m_custom;
    const bool m_customUsable;
    NSMutableDictionary<NSString *, ColumnDefinition *> *m_builtinsByName;
    NSMutableSet<NSString *> *m_claimed;
};

// Both layouts' columns, List's first: where an id the catalogue lost is looked for.
NSArray<ColumnDefinition *> *columnsOfLayouts(NSArray<ColumnDefinition *> *_Nullable list,
                                              NSArray<ColumnDefinition *> *_Nullable rows) {
    return [(list ?: @[]) arrayByAddingObjectsFromArray:rows ?: @[]];
}

// A catalogue with an id on every entry, or nil if it has them already. See the header on
// why an id-less entry looks in the layouts first. With no newUUID, an entry they have
// nothing for stays as it is.
NSArray<ColumnDefinition *> *_Nullable catalogueWithIds(NSArray<ColumnDefinition *> *catalogue,
                                                        NSArray<ColumnDefinition *> *laidOut,
                                                        const std::function<NSString *()> &newUUID) {
    if (catalogueHasIds(catalogue)) return nil;

    // Who keeps an id: the first entry holding it, if it's a custom one at all.
    NSMutableSet<NSString *> *taken = [NSMutableSet setWithCapacity:catalogue.count];
    NSMutableIndexSet *needIds = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < catalogue.count; i++) {
        NSString *identifier = catalogue[i].identifier;
        if (isCustomId(identifier) && ![taken containsObject:identifier]) {
            [taken addObject:identifier];
        } else {
            [needIds addIndex:i];
        }
    }

    // What a layout holds an id for, and the catalogue no longer has.
    NSMutableArray<ColumnDefinition *> *lost = [NSMutableArray array];
    for (ColumnDefinition *column in laidOut) {
        if (isCustomId(column.identifier) && ![taken containsObject:column.identifier]) {
            [lost addObject:column];
        }
    }

    NSMutableArray<ColumnDefinition *> *result = [NSMutableArray arrayWithCapacity:catalogue.count];
    for (NSUInteger i = 0; i < catalogue.count; i++) {
        ColumnDefinition *entry = [catalogue[i] copy];
        if ([needIds containsIndex:i]) {
            ColumnDefinition *match = nil;
            for (ColumnDefinition *column in lost) {
                if ([column.name isEqualToString:entry.name]) {
                    // Same pattern if there is one, otherwise the first of that name.
                    if ([column.pattern isEqualToString:entry.pattern]) {
                        match = column;
                        break;
                    }
                    if (!match) match = column;
                }
            }
            if (match) {
                entry.identifier = match.identifier;
                [taken addObject:match.identifier];
                [lost filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(ColumnDefinition *c, NSDictionary *) {
                    return ![c.identifier isEqualToString:match.identifier];
                }]];
            } else if (newUUID) {
                entry.identifier = [ColumnIdPrefixCustom stringByAppendingString:newUUID()];
            }
        }
        [result addObject:entry];
    }
    return result;
}

// The value as it is, which for a malformed document may not even be UTF-8.
bool confirmedWrite(const ColumnMigrationIO &io, ColumnMigrationSlot slot, const std::string &value) {
    // An empty value is the config store's delete idiom.
    if (value.empty()) return false;
    if (!io.write(slot, value)) return false;
    std::string back;
    return io.read(slot, back) == ConfigRead::Value && back == value;
}

bool confirmedWrite(const ColumnMigrationIO &io, ColumnMigrationSlot slot, NSString *_Nullable json) {
    return json.length > 0 && confirmedWrite(io, slot, std::string(json.UTF8String));
}

// A stored document and what can be made of it. Reading one writes nothing.
struct StoredDocument {
    ConfigRead read = ConfigRead::Missing;
    std::string json;
    // The same as text, for a save to go over, so its fields from a later version stay. Nil if
    // nothing was read, or it isn't UTF-8.
    NSString *_Nullable text = nil;
    // What can be used of it. Nil if there's nothing stored or nothing usable.
    NSArray<ColumnDefinition *> *_Nullable parsed = nil;
    // Rewriting it from parsed would lose nothing.
    bool whole = false;
};

StoredDocument readDocument(const ColumnMigrationIO &io, ColumnMigrationSlot slot) {
    StoredDocument document;
    document.read = io.read(slot, document.json);
    if (document.read == ConfigRead::Value) {
        NSUInteger skipped = 0;
        document.text = [NSString stringWithUTF8String:document.json.c_str()];
        document.parsed = [ColumnDefinition parseColumnsJSON:document.text skippedEntries:&skipped];
        document.whole = (document.parsed != nil && skipped == 0);
    }
    return document;
}

// What a document is, once a malformed one is safe in its .corrupt slot. The only write here, and
// readOnly leaves it to the next load that may.
ColumnDocumentState settleDocument(const ColumnMigrationIO &io, const StoredDocument &document, ColumnMigrationSlot aside,
                                   bool readOnly = false) {
    switch (document.read) {
        case ConfigRead::Missing: return ColumnDocumentMissing;
        case ConfigRead::Unreadable: return ColumnDocumentUnreadable;
        case ConfigRead::Value: break;
    }
    if (document.whole) return ColumnDocumentWhole;

    // Every panel and launch comes through here until something replaces it. A newer
    // malformed document takes the slot: there's been a save since the older one, or nothing
    // of ours wrote either.
    std::string held;
    if (io.read(aside, held) == ConfigRead::Value && held == document.json) return ColumnDocumentCopiedAside;
    if (readOnly) return ColumnDocumentCopyFailed;
    return confirmedWrite(io, aside, document.json) ? ColumnDocumentCopiedAside : ColumnDocumentCopyFailed;
}

bool mayReplace(ColumnDocumentState state) {
    return state != ColumnDocumentUnreadable && state != ColumnDocumentCopyFailed;
}

ColumnMigrationSlot layoutSlot(ColumnSet set) {
    return set == ColumnSetRows ? ColumnMigrationSlotRows : ColumnMigrationSlotVisible;
}

ColumnMigrationSlot layoutCorruptSlot(ColumnSet set) {
    return set == ColumnSetRows ? ColumnMigrationSlotRowsCorrupt : ColumnMigrationSlotVisibleCorrupt;
}

bool holdsCustomIds(NSArray<ColumnDefinition *> *_Nullable columns) {
    for (ColumnDefinition *column in columns) {
        if (isCustomId(column.identifier)) return true;
    }
    return false;
}

bool holdsEntryWithNoId(NSArray<ColumnDefinition *> *columns) {
    for (ColumnDefinition *column in columns) {
        if (column.identifier.length == 0) return true;
    }
    return false;
}

// The catalogue to resolve a layout against, nil if "not in it" wouldn't mean anything. An
// emptied catalogue is stored as an empty list, and ids only come from a stored catalogue. So
// custom ids with the key gone aren't the user deleting anything.
NSArray<ColumnDefinition *> *_Nullable catalogueToResolveAgainst(const StoredDocument &catalogue,
                                                                 NSArray<ColumnDefinition *> *visible) {
    switch (catalogue.read) {
        case ConfigRead::Unreadable: return nil;
        case ConfigRead::Value: return catalogue.whole ? catalogue.parsed : nil;
        case ConfigRead::Missing: return holdsCustomIds(visible) ? nil : @[];
    }
}

}  // namespace

@implementation ColumnLayoutLoad
- (instancetype)initWithColumns:(NSArray<ColumnDefinition *> *)columns
                   needsPersist:(BOOL)needsPersist
                   visibleState:(ColumnDocumentState)visibleState
                 catalogueState:(ColumnDocumentState)catalogueState {
    self = [super init];
    if (self) {
        _columns = columns;
        _needsPersist = needsPersist;
        _persistable = mayReplace(visibleState);
        _replacesLiveLayout = (visibleState != ColumnDocumentUnreadable);
        _visibleState = visibleState;
        _catalogueState = catalogueState;
    }
    return self;
}
@end

@implementation ColumnCatalogueEdit
- (instancetype)initWithColumns:(NSArray<ColumnDefinition *> *)columns saveable:(BOOL)saveable {
    self = [super init];
    if (self) {
        _columns = [columns mutableCopy];
        _saveable = saveable;
    }
    return self;
}
@end

@implementation ColumnMigration

+ (ColumnResolution *)resolveStored:(NSArray<ColumnDefinition *> *)stored
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                             custom:(nullable NSArray<ColumnDefinition *> *)custom {
    // Old patterns of two built-in columns, which then match their templates.
    NSArray<ColumnDefinition *> *playing = [ColumnDefinition columnsByMigratingLegacyPlayingPattern:stored];
    NSArray<ColumnDefinition *> *key = [ColumnDefinition columnsByMigratingOldKeyPattern:playing ?: stored];
    NSArray<ColumnDefinition *> *migrated = key ?: playing;
    NSArray<ColumnDefinition *> *input = migrated ?: stored;

    Resolver resolver(builtins, sdk, custom);
    NSMutableArray *resolved = [NSMutableArray arrayWithCapacity:input.count];
    resolver.resolve(input, resolved);

    BOOL changed = (migrated != nil);
    NSMutableArray<ColumnDefinition *> *columns = [NSMutableArray arrayWithCapacity:input.count];
    for (NSUInteger i = 0; i < input.count; i++) {
        id result = resolved[i];
        if (result == [NSNull null]) {
            changed = YES;
            continue;
        }
        if (storedFieldsDiffer(result, input[i])) changed = YES;
        [columns addObject:result];
    }
    return [[ColumnResolution alloc] initWithColumns:columns needsPersist:(changed && resolver.complete())];
}

+ (ColumnMigrationOutcome)runWithIO:(const ColumnMigrationIO &)io
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk {
    if (!sdk) return ColumnMigrationStoppedSDKIncomplete;

    // Every read first: a write only ever follows a full and good picture.
    const StoredDocument catalogueDocument = readDocument(io, ColumnMigrationSlotCatalogue);
    const StoredDocument visibleDocument = readDocument(io, ColumnMigrationSlotVisible);
    std::string backupJSON;
    const ConfigRead backupRead = io.read(ColumnMigrationSlotBackup, backupJSON);
    if (catalogueDocument.read == ConfigRead::Unreadable || visibleDocument.read == ConfigRead::Unreadable ||
        backupRead == ConfigRead::Unreadable) {
        return ColumnMigrationStoppedUnreadable;
    }
    if ((catalogueDocument.read == ConfigRead::Value && !catalogueDocument.whole) ||
        (visibleDocument.read == ConfigRead::Value && !visibleDocument.whole)) {
        return ColumnMigrationStoppedMalformed;
    }

    NSArray<ColumnDefinition *> *catalogue = catalogueDocument.parsed ?: @[];
    NSArray<ColumnDefinition *> *visible = visibleDocument.parsed;

    // The last read, and only for a catalogue that lost ids. An id this can't see would read as a
    // new column's, and Rows' own as a deleted one.
    NSArray<ColumnDefinition *> *rows = nil;
    if (!catalogueHasIds(catalogue)) {
        const StoredDocument rowsDocument = readDocument(io, ColumnMigrationSlotRows);
        if (rowsDocument.read == ConfigRead::Unreadable) return ColumnMigrationStoppedUnreadable;
        rows = rowsDocument.parsed;
    }

    BOOL wrote = NO;
    NSArray<ColumnDefinition *> *withIds = catalogueWithIds(catalogue, columnsOfLayouts(visible, rows), io.newUUID);
    if (withIds) {
        if (!confirmedWrite(io, ColumnMigrationSlotCatalogue,
                            [ColumnDefinition columnsToJSON:withIds overJSON:catalogueDocument.text])) {
            return ColumnMigrationStoppedCatalogueWrite;
        }
        catalogue = withIds;
        wrote = YES;
    }

    if (visible.count == 0) {
        return wrote ? ColumnMigrationMigrated : ColumnMigrationNothingToDo;
    }

    const bool catalogueKnown = catalogueToResolveAgainst(catalogueDocument, visible) != nil;
    ColumnResolution *resolution = [self resolveStored:visible
                                              builtins:builtins
                                                   sdk:sdk
                                                custom:catalogueKnown ? catalogue : nil];
    if (!resolution.needsPersist) {
        return wrote ? ColumnMigrationMigrated : ColumnMigrationNothingToDo;
    }
    if (resolution.columns.count == 0) return ColumnMigrationStoppedWouldEmpty;

    NSString *resolvedJSON = [ColumnDefinition columnsToJSON:resolution.columns overJSON:visibleDocument.text];
    if (!resolvedJSON) return ColumnMigrationStoppedVisibleWrite;

    if (backupRead == ConfigRead::Missing && !confirmedWrite(io, ColumnMigrationSlotBackup, visibleDocument.json)) {
        return ColumnMigrationStoppedBackupWrite;
    }
    if (!confirmedWrite(io, ColumnMigrationSlotVisible, resolvedJSON)) {
        return ColumnMigrationStoppedVisibleWrite;
    }
    return ColumnMigrationMigrated;
}

+ (ColumnLayoutLoad *)loadLayout:(ColumnSet)set
                          withIO:(const ColumnMigrationIO &)io
                        builtins:(NSArray<ColumnDefinition *> *)builtins
                             sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                        defaults:(NSArray<ColumnDefinition *> *)defaults
                        readOnly:(BOOL)readOnly {
    const StoredDocument catalogue = readDocument(io, ColumnMigrationSlotCatalogue);
    const ColumnDocumentState catalogueState =
        settleDocument(io, catalogue, ColumnMigrationSlotCatalogueCorrupt, readOnly);
    const StoredDocument visible = readDocument(io, layoutSlot(set));
    const ColumnDocumentState visibleState = settleDocument(io, visible, layoutCorruptSlot(set), readOnly);

    ColumnResolution *resolution = nil;
    if (visible.parsed.count > 0) {
        resolution = [self resolveStored:visible.parsed
                                builtins:builtins
                                     sdk:sdk
                                  custom:catalogueToResolveAgainst(catalogue, visible.parsed)];
    }
    NSArray<ColumnDefinition *> *columns = resolution.columns ?: @[];
    if (set == ColumnSetRows) {
        for (ColumnDefinition *column in columns) {
            if ([ColumnDefinition rowsAlwaysShows:column]) column.hidden = YES;
        }
    }
    // For Rows no column is an answer too, so long as a document gave it.
    const bool answered = set == ColumnSetRows ? visible.parsed != nil : [ColumnDefinition shownColumns:columns].count > 0;
    if (!answered) {
        return [[ColumnLayoutLoad alloc] initWithColumns:defaults
                                            needsPersist:NO
                                            visibleState:visibleState
                                          catalogueState:catalogueState];
    }
    return [[ColumnLayoutLoad alloc]
        initWithColumns:columns
           needsPersist:(!readOnly && resolution.needsPersist && visibleState == ColumnDocumentWhole)
           visibleState:visibleState
         catalogueState:catalogueState];
}

+ (ColumnMigrationOutcome)saveLayout:(NSArray<ColumnDefinition *> *)columns
                               ofSet:(ColumnSet)set
                              withIO:(const ColumnMigrationIO &)io {
    const bool list = set == ColumnSetList;
    if (list && [ColumnDefinition shownColumns:columns].count == 0) return ColumnMigrationStoppedWouldEmpty;

    std::string backup;
    const ConfigRead backupRead = list ? io.read(ColumnMigrationSlotBackup, backup) : ConfigRead::Value;
    if (backupRead == ConfigRead::Unreadable) return ColumnMigrationStoppedUnreadable;

    const StoredDocument stored = readDocument(io, layoutSlot(set));
    if (stored.read == ConfigRead::Unreadable) return ColumnMigrationStoppedUnreadable;

    // Over what's stored, and before any write.
    NSString *json = [ColumnDefinition columnsToJSON:columns overJSON:stored.text];
    // The store takes an empty value as a delete, and a failed serialisation isn't one.
    if (json.length == 0) return ColumnMigrationStoppedVisibleWrite;

    // Only a document that parses is what the backup is for. A malformed one has its own slot,
    // and the loader's "persistable" says it's in there. Rows' has no backup to owe.
    if (backupRead == ConfigRead::Missing && stored.whole && holdsEntryWithNoId(stored.parsed) &&
        !confirmedWrite(io, ColumnMigrationSlotBackup, stored.json)) {
        return ColumnMigrationStoppedBackupWrite;
    }
    return confirmedWrite(io, layoutSlot(set), json) ? ColumnMigrationSaved : ColumnMigrationStoppedVisibleWrite;
}

+ (ColumnCatalogueEdit *)catalogueForEditingWithIO:(const ColumnMigrationIO &)io {
    const StoredDocument stored = readDocument(io, ColumnMigrationSlotCatalogue);
    if (stored.whole && catalogueHasIds(stored.parsed)) {
        return [[ColumnCatalogueEdit alloc] initWithColumns:stored.parsed saveable:YES];
    }

    const StoredDocument visible = readDocument(io, ColumnMigrationSlotVisible);
    const StoredDocument rows = readDocument(io, ColumnMigrationSlotRows);
    NSArray<ColumnDefinition *> *laidOut = columnsOfLayouts(visible.parsed, rows.parsed);
    NSMutableArray<ColumnDefinition *> *result = [(stored.parsed ?: @[]) mutableCopy];
    if (!stored.whole) {
        for (ColumnDefinition *column in laidOut) {
            if (!isCustomId(column.identifier)) continue;

            bool listed = false;
            for (ColumnDefinition *entry in result) {
                // An entry with no id takes the layout's: see catalogueWithIds.
                if ([entry.identifier isEqualToString:column.identifier] ||
                    (!isCustomId(entry.identifier) && [entry.name isEqualToString:column.name])) {
                    listed = true;
                    break;
                }
            }
            if (!listed) {
                // The layout entry's fields from a later version are the layout's: the catalogue
                // entry made from it starts with none.
                ColumnDefinition *fromLayout = [column copy];
                fromLayout.storedFields = nil;
                [result addObject:fromLayout];
            }
        }
    }

    NSArray<ColumnDefinition *> *withIds = catalogueWithIds(result, laidOut, nullptr);
    return [[ColumnCatalogueEdit alloc]
        initWithColumns:withIds ?: result
               saveable:(stored.read != ConfigRead::Unreadable && visible.read != ConfigRead::Unreadable &&
                         rows.read != ConfigRead::Unreadable)];
}

+ (ColumnMigrationOutcome)saveCatalogueEdit:(ColumnCatalogueEdit *)edit
                                     withIO:(const ColumnMigrationIO &)io
                                 priorState:(nullable ColumnDocumentState *)outPrior {
    if (!edit.saveable) {
        if (outPrior) *outPrior = ColumnDocumentUnreadable;
        return ColumnMigrationStoppedUnreadable;
    }

    const StoredDocument stored = readDocument(io, ColumnMigrationSlotCatalogue);
    const ColumnDocumentState state = settleDocument(io, stored, ColumnMigrationSlotCatalogueCorrupt);
    if (outPrior) *outPrior = state;
    if (!mayReplace(state)) {
        return state == ColumnDocumentUnreadable ? ColumnMigrationStoppedUnreadable : ColumnMigrationStoppedCopyAside;
    }

    NSArray<ColumnDefinition *> *visible = readDocument(io, ColumnMigrationSlotVisible).parsed;
    NSArray<ColumnDefinition *> *rows =
        catalogueHasIds(edit.columns) ? nil : readDocument(io, ColumnMigrationSlotRows).parsed;
    NSArray<ColumnDefinition *> *withIds =
        catalogueWithIds(edit.columns, columnsOfLayouts(visible, rows), io.newUUID) ?: edit.columns;
    if (!confirmedWrite(io, ColumnMigrationSlotCatalogue, [ColumnDefinition columnsToJSON:withIds overJSON:stored.text])) {
        return ColumnMigrationStoppedCatalogueWrite;
    }
    // Same entries in the same order, and these are what the next edit changes.
    for (NSUInteger i = 0; i < withIds.count; i++) {
        edit.columns[i].identifier = withIds[i].identifier;
    }
    return ColumnMigrationSaved;
}

+ (const char *)describeOutcome:(ColumnMigrationOutcome)outcome {
    switch (outcome) {
        case ColumnMigrationNothingToDo: return "nothing to do";
        case ColumnMigrationMigrated: return "migrated";
        case ColumnMigrationSaved: return "saved";
        case ColumnMigrationStoppedUnreadable: return "stopped: a stored document can't be read";
        case ColumnMigrationStoppedMalformed: return "stopped: a stored document is malformed";
        case ColumnMigrationStoppedSDKIncomplete: return "stopped: column provider enumeration was incomplete";
        case ColumnMigrationStoppedCatalogueWrite: return "stopped: the custom column catalogue wasn't saved";
        case ColumnMigrationStoppedBackupWrite: return "stopped: the layout backup wasn't saved";
        case ColumnMigrationStoppedVisibleWrite: return "stopped: the layout wasn't saved";
        case ColumnMigrationStoppedWouldEmpty: return "stopped: the layout would be empty";
        case ColumnMigrationStoppedCopyAside: return "stopped: a malformed document couldn't be copied aside";
    }
    return "unknown";
}

@end
