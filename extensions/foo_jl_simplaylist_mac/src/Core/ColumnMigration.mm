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
        if (m_builtinsByName[column.name]) {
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
        column.hidden = YES;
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

// A catalogue with an id on every entry, or nil if it has them already. See the header on
// why an id-less entry looks in the layout first.
NSArray<ColumnDefinition *> *_Nullable catalogueWithIds(NSArray<ColumnDefinition *> *catalogue,
                                                        NSArray<ColumnDefinition *> *_Nullable visible,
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

    // What the layout holds an id for, and the catalogue no longer has.
    NSMutableArray<ColumnDefinition *> *lost = [NSMutableArray array];
    for (ColumnDefinition *column in visible) {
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
            } else {
                entry.identifier = [ColumnIdPrefixCustom stringByAppendingString:newUUID()];
            }
        }
        [result addObject:entry];
    }
    return result;
}

bool confirmedWrite(const ColumnMigrationIO &io, ColumnMigrationSlot slot, NSString *_Nullable json) {
    // An empty value is the config store's delete idiom.
    if (json.length == 0) return false;
    const std::string value = json.UTF8String;
    if (!io.write(slot, value)) return false;
    std::string back;
    return io.read(slot, back) == ConfigRead::Value && back == value;
}

// nil when rewriting it would lose something: corrupt, or with an entry the parser skipped.
NSArray<ColumnDefinition *> *_Nullable parseWhole(const std::string &json) {
    NSUInteger skipped = 0;
    NSString *string = [NSString stringWithUTF8String:json.c_str()];
    NSArray<ColumnDefinition *> *parsed = [ColumnDefinition parseColumnsJSON:string skippedEntries:&skipped];
    return skipped == 0 ? parsed : nil;
}

}  // namespace

@implementation ColumnMigration

+ (ColumnResolution *)resolveStored:(NSArray<ColumnDefinition *> *)stored
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                             custom:(nullable NSArray<ColumnDefinition *> *)custom {
    // Clears the legacy pattern, which then matches the Playing template.
    NSArray<ColumnDefinition *> *migrated = [ColumnDefinition columnsByMigratingLegacyPlayingPattern:stored];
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
    std::string catalogueJSON, visibleJSON, backupJSON;
    const ConfigRead catalogueRead = io.read(ColumnMigrationSlotCatalogue, catalogueJSON);
    const ConfigRead visibleRead = io.read(ColumnMigrationSlotVisible, visibleJSON);
    const ConfigRead backupRead = io.read(ColumnMigrationSlotBackup, backupJSON);
    if (catalogueRead == ConfigRead::Unreadable || visibleRead == ConfigRead::Unreadable ||
        backupRead == ConfigRead::Unreadable) {
        return ColumnMigrationStoppedUnreadable;
    }

    NSArray<ColumnDefinition *> *catalogue = @[];
    if (catalogueRead == ConfigRead::Value) {
        catalogue = parseWhole(catalogueJSON);
        if (!catalogue) return ColumnMigrationStoppedMalformed;
    }
    NSArray<ColumnDefinition *> *visible = nil;
    if (visibleRead == ConfigRead::Value) {
        visible = parseWhole(visibleJSON);
        if (!visible) return ColumnMigrationStoppedMalformed;
    }

    BOOL wrote = NO;
    NSArray<ColumnDefinition *> *withIds = catalogueWithIds(catalogue, visible, io.newUUID);
    if (withIds) {
        if (!confirmedWrite(io, ColumnMigrationSlotCatalogue, [ColumnDefinition columnsToJSON:withIds])) {
            return ColumnMigrationStoppedCatalogueWrite;
        }
        catalogue = withIds;
        wrote = YES;
    }

    if (visible.count == 0) {
        return wrote ? ColumnMigrationMigrated : ColumnMigrationNothingToDo;
    }

    // An emptied catalogue is stored as an empty list, and ids only come from a stored
    // catalogue. So custom ids with the key gone aren't the user deleting anything.
    BOOL customIdsWithNoCatalogue = NO;
    if (catalogueRead == ConfigRead::Missing) {
        for (ColumnDefinition *column in visible) {
            if (isCustomId(column.identifier)) customIdsWithNoCatalogue = YES;
        }
    }

    ColumnResolution *resolution = [self resolveStored:visible
                                              builtins:builtins
                                                   sdk:sdk
                                                custom:customIdsWithNoCatalogue ? nil : catalogue];
    if (!resolution.needsPersist) {
        return wrote ? ColumnMigrationMigrated : ColumnMigrationNothingToDo;
    }
    if (resolution.columns.count == 0) return ColumnMigrationStoppedWouldEmpty;

    NSString *resolvedJSON = [ColumnDefinition columnsToJSON:resolution.columns];
    if (!resolvedJSON) return ColumnMigrationStoppedVisibleWrite;

    if (backupRead == ConfigRead::Missing) {
        NSString *old = [NSString stringWithUTF8String:visibleJSON.c_str()];
        if (!confirmedWrite(io, ColumnMigrationSlotBackup, old)) {
            return ColumnMigrationStoppedBackupWrite;
        }
    }
    if (!confirmedWrite(io, ColumnMigrationSlotVisible, resolvedJSON)) {
        return ColumnMigrationStoppedVisibleWrite;
    }
    return ColumnMigrationMigrated;
}

+ (const char *)describeOutcome:(ColumnMigrationOutcome)outcome {
    switch (outcome) {
        case ColumnMigrationNothingToDo: return "nothing to do";
        case ColumnMigrationMigrated: return "migrated";
        case ColumnMigrationStoppedUnreadable: return "stopped: a stored document can't be read";
        case ColumnMigrationStoppedMalformed: return "stopped: a stored document is malformed";
        case ColumnMigrationStoppedSDKIncomplete: return "stopped: column provider enumeration was incomplete";
        case ColumnMigrationStoppedCatalogueWrite: return "stopped: the custom column catalogue wasn't saved";
        case ColumnMigrationStoppedBackupWrite: return "stopped: the layout backup wasn't saved";
        case ColumnMigrationStoppedVisibleWrite: return "stopped: the layout wasn't saved";
        case ColumnMigrationStoppedWouldEmpty: return "stopped: the layout would be empty";
    }
    return "unknown";
}

@end
