//
//  ColumnMigration.h
//  foo_simplaylist_mac
//
//  Stable ids for columns, and getting them into a stored layout without losing it.
//
//  This is permanent user data. Two rules run through all of it. An answer that can't be
//  relied on, such as a failed read, is never taken for an empty one. And nothing is
//  written on the strength of one.
//
//  Pure: reads, writes and the SDK's answers come in as parameters, so every failure has
//  a table test, in Tests/ColumnMigrationTests.mm.
//

#pragma once

#import "ColumnDefinition.h"
#include "ConfigRead.h"

#include <functional>
#include <string>

NS_ASSUME_NONNULL_BEGIN

@interface ColumnResolution : NSObject
@property (nonatomic, readonly) NSArray<ColumnDefinition *> *columns;
// Something changed that the stored document should have. Never set on incomplete input.
@property (nonatomic, readonly) BOOL needsPersist;
@end

// The three documents a migration touches. The Store maps them to config keys.
typedef NS_ENUM(NSInteger, ColumnMigrationSlot) {
    ColumnMigrationSlotCatalogue,
    ColumnMigrationSlotBackup,
    ColumnMigrationSlotVisible
};

typedef NS_ENUM(NSInteger, ColumnMigrationOutcome) {
    ColumnMigrationNothingToDo,
    ColumnMigrationMigrated,
    // Stopped before any write.
    ColumnMigrationStoppedUnreadable,
    ColumnMigrationStoppedMalformed,
    ColumnMigrationStoppedSDKIncomplete,
    // Stopped at this write, with the ones before it confirmed.
    ColumnMigrationStoppedCatalogueWrite,
    ColumnMigrationStoppedBackupWrite,
    ColumnMigrationStoppedVisibleWrite,
    // Every stored column has gone, and an empty layout isn't written: 1.6.x and the
    // loader both take one for nothing stored, and use the defaults.
    ColumnMigrationStoppedWouldEmpty
};

struct ColumnMigrationIO {
    // Value fills out. A store that can't answer says Unreadable, never Missing.
    std::function<simplaylist_config::ConfigRead(ColumnMigrationSlot, std::string &out)> read;
    // False if it knows the write failed. True isn't taken on trust: it's read back.
    std::function<bool(ColumnMigrationSlot, const std::string &value)> write;
    // A new unique string for a catalogue id.
    std::function<NSString *()> newUUID;
};

@interface ColumnMigration : NSObject

// A stored layout against what can claim its columns, entry by entry.
//
// sdk nil: the enumeration is incomplete. custom nil: the catalogue is unreadable. Neither
// is "empty". A catalogue with an entry lacking a custom id, or two sharing one, counts as
// unreadable too: an id can't link to it, and "not in the catalogue" means nothing yet.
// On any of these only what doesn't depend on the missing answer is settled, the rest
// stays as stored and shown, and needsPersist is NO.
//
// An entry with no id, or a legacy.* one, which may have found an owner since. First match
// wins, except that exact matches on the catalogue all claim their entries first, so a
// stale column can't take an entry that an exact one is about to:
//
//   Built-in name, same pattern (legacy Playing counts)  builtin.<key>  stored fields  shown
//   Name in catalogue, same pattern                      custom.<uuid>  catalogue      shown
//   Built-in name, different pattern                     legacy.<name>  stored fields  shown
//   Same name and pattern as an SDK column               sdk.<GUID>     stored fields  shown
//   Name in catalogue, different pattern                 custom.<uuid>  catalogue      shown
//   Name in catalogue, every such entry already claimed  legacy.<name>  stored fields  shown
//   Name matches an SDK column                           sdk.<GUID>     provider       shown
//   Unknown                                              legacy.<name>  stored fields  hidden
//
// "Catalogue" and "provider" mean their name and pattern, plus the catalogue's alignment.
// Width and stretch always stay with the layout, and so does a provider column's alignment.
//
// An entry with an id:
//   builtin.*                keeps its stored fields, so a template change can't move anyone's pixels
//   custom.* in catalogue    the catalogue's fields
//   custom.* not in it       dropped: the user deleted it
//   sdk.* found              the provider's name and pattern
//   sdk.* not found          kept, hidden, with its position and width for when the provider's back
//   anything else            a later version's, kept as it is
//
// Doesn't change its input.
+ (ColumnResolution *)resolveStored:(NSArray<ColumnDefinition *> *)stored
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                             custom:(nullable NSArray<ColumnDefinition *> *)custom;

// Moves a stored catalogue and layout to ids, in an order where stopping anywhere loses
// nothing, and where the next launch carries on from there.
//
//   Every read comes first. Anything unreadable or malformed, a document with an entry
//   that would be lost by rewriting it, or an incomplete SDK enumeration stops it with no
//   write at all.
//   1. The catalogue, if an entry needs an id. An id-less entry takes back an id the
//      layout already holds for its name: a 1.6.x catalogue edit drops ids from the
//      catalogue alone, and that column isn't a deleted one.
//   2. The backup: the layout's old document byte for byte. Only if it's about to change,
//      and only the first time.
//   3. The layout.
//
// Each write is read back before the next one starts. Limit: the store has a delay-write
// cache (SDK/configStore.h), so a read-back confirms the cache, and a later flush failure
// stays unseen. The backup is the way back from that.
+ (ColumnMigrationOutcome)runWithIO:(const ColumnMigrationIO &)io
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk;

+ (const char *)describeOutcome:(ColumnMigrationOutcome)outcome;

@end

NS_ASSUME_NONNULL_END
