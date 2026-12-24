//
//  ColumnMigration.h
//  foo_simplaylist_mac
//
//  Stable ids for columns, getting them into a stored layout without losing it, and what
//  may be read and written of stored columns from then on.
//
//  This is permanent user data. Two rules run through all of it. An answer that can't be
//  relied on, such as a failed read, is never taken for an empty one. And nothing is
//  written on the strength of one.
//
//  Every write of a catalogue or a layout goes over the document it replaces, as read just
//  before (+[ColumnDefinition columnsToJSON:overJSON:]): fields a later version wrote, at the
//  root and per entry, stay, and so does a higher schema. The backup and the .corrupt copies
//  are the stored bytes as they were, never encoded here.
//
//  There are two layouts, List's and Rows' (ColumnSet), over one catalogue. Each has its own
//  document and .corrupt copy, and nothing done to one writes the other's. The rules are the
//  same for both but for what an empty layout means: see the loader's table.
//
//  Pure: reads, writes and the SDK's answers come in as parameters, so every failure has
//  a table test, in Tests/ColumnMigrationTests.mm.
//

#pragma once

#import "ColumnDefinition.h"
#include "simplaylist/ConfigRead.h"
#include "CoreNames.h"

#include <functional>
#include <string>

NS_ASSUME_NONNULL_BEGIN

@interface ColumnResolution : NSObject
@property (nonatomic, readonly) NSArray<ColumnDefinition *> *columns;
// Something changed that the stored document should have. Never set on incomplete input.
@property (nonatomic, readonly) BOOL needsPersist;
@end

// The documents all this touches. The Store maps them to config keys.
typedef NS_ENUM(NSInteger, ColumnMigrationSlot) {
    ColumnMigrationSlotCatalogue,
    // List's layout from before ids. Rows' has none: its document has had ids from the start.
    ColumnMigrationSlotBackup,
    // List's layout.
    ColumnMigrationSlotVisible,
    // Where a malformed document goes before anything may replace it.
    ColumnMigrationSlotCatalogueCorrupt,
    ColumnMigrationSlotVisibleCorrupt,
    // Rows' layout and its copy.
    ColumnMigrationSlotRows,
    ColumnMigrationSlotRowsCorrupt
};

// What a stored catalogue or layout turned out to be.
typedef NS_ENUM(NSInteger, ColumnDocumentState) {
    ColumnDocumentMissing,
    ColumnDocumentWhole,
    // Malformed, or with an entry the parser had to skip, and copied to its .corrupt slot
    // with the copy confirmed. What can be used is, and the next save may replace it. That
    // copy is all that's written, and it's only written once.
    ColumnDocumentCopiedAside,
    // The same with the copy not confirmed, or not made by a read-only load: it's the only one
    // there is, so nothing may replace it.
    ColumnDocumentCopyFailed,
    // The store didn't answer. That says nothing about what's stored, so nothing may replace it.
    ColumnDocumentUnreadable
};

typedef NS_ENUM(NSInteger, ColumnMigrationOutcome) {
    ColumnMigrationNothingToDo,
    ColumnMigrationMigrated,
    // +saveLayout: and +saveCatalogueEdit: only.
    ColumnMigrationSaved,
    // Stopped before any write.
    ColumnMigrationStoppedUnreadable,
    ColumnMigrationStoppedMalformed,
    ColumnMigrationStoppedSDKIncomplete,
    // Stopped at this write, with the ones before it confirmed.
    ColumnMigrationStoppedCatalogueWrite,
    ColumnMigrationStoppedBackupWrite,
    ColumnMigrationStoppedVisibleWrite,
    // Every stored column of List's has gone, and an empty layout isn't written there: 1.6.x and
    // the loader both take one for nothing stored, and use the defaults. +saveLayout: says the
    // same of one with only hidden columns, which the loader treats the same way. Never for Rows.
    ColumnMigrationStoppedWouldEmpty,
    // A malformed document stays where it is until it's safely elsewhere.
    ColumnMigrationStoppedCopyAside
};

struct ColumnMigrationIO {
    // Value fills out. A store that can't answer says Unreadable, never Missing.
    std::function<simplaylist_config::ConfigRead(ColumnMigrationSlot, std::string &out)> read;
    // False if it knows the write failed. True isn't taken on trust: it's read back.
    std::function<bool(ColumnMigrationSlot, const std::string &value)> write;
    // A new unique string for a catalogue id.
    std::function<NSString *()> newUUID;
};

// What a panel gets from the stored layout.
@interface ColumnLayoutLoad : NSObject
// The whole layout, hidden columns included. +[ColumnDefinition shownColumns:] for a panel.
@property (nonatomic, readonly) NSArray<ColumnDefinition *> *columns;
// A repair worth saving. The owner of the live layout does that. Never set on a document
// that isn't whole, nor by a read-only load.
@property (nonatomic, readonly) BOOL needsPersist;
// Whether anything may be saved over what's stored. A later load can change the answer.
@property (nonatomic, readonly) BOOL persistable;
// For a panel that already has a layout. NO if the layout couldn't be read: that says nothing
// about what's stored, so the panel keeps what it has, along with whether that may be saved.
// The defaults here are for a first load, which has nothing else to show.
@property (nonatomic, readonly) BOOL replacesLiveLayout;
// For the console.
@property (nonatomic, readonly) ColumnDocumentState visibleState;
@property (nonatomic, readonly) ColumnDocumentState catalogueState;
@end

// What an editor of the catalogue holds from its load through its saves.
@interface ColumnCatalogueEdit : NSObject
// What to show and change. A save puts the ids it gave into these, so a later edit of an
// entry is an edit of the same column.
@property (nonatomic, readonly) NSMutableArray<ColumnDefinition *> *columns;
// NO if a read failed on the way here. The data may be fine and just not answering, so this
// list may lack entries, and saving it would delete them for good. Only a new load, one whose
// reads work, can be saved. A malformed document is another thing: what can be read of it is
// all there is, it's copied aside first, and a save may replace it.
@property (nonatomic, readonly) BOOL saveable;
@end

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
//   Built-in name, same pattern (Playing's, Key's old)   builtin.<key>  stored fields  shown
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
// So do the entry's fields from a later version (storedFields), whatever row it took.
//
// An entry with an id:
//   builtin.*                keeps its stored fields, so a template change can't move anyone's pixels;
//                            but Key's old pattern becomes today's (+columnsByMigratingOldKeyPattern:)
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
//   1. The catalogue, if an entry needs an id. An id-less entry takes back an id a
//      layout already holds for its name: a 1.6.x catalogue edit drops ids from the
//      catalogue alone, and that column isn't a deleted one. List's layout is looked in
//      first, then Rows', as a column may be shown in Rows alone.
//   2. The backup: the layout's old document byte for byte. Only if it's about to change,
//      and only the first time.
//   3. List's layout. Rows' is never written here: it has had ids from the start.
//
// Rows' document is read only when an entry of the catalogue needs an id, so no other launch
// reads it. Unreadable, it stops the migration as List's does, before any write. Malformed, it
// doesn't: the entries that parse count, and List's migration goes on.
//
// Each write is read back before the next one starts. Limit: the store has a delay-write
// cache (SDK/configStore.h), so a read-back confirms the cache, and a later flush failure
// stays unseen. The backup is the way back from that.
+ (ColumnMigrationOutcome)runWithIO:(const ColumnMigrationIO &)io
                           builtins:(NSArray<ColumnDefinition *> *)builtins
                                sdk:(nullable NSArray<ColumnDefinition *> *)sdk;

// A set's stored layout, by id, for a panel. What it finds decides the rest:
//
//                                      List         Rows
//   Nothing stored                     defaults     defaults     persistable
//   Whole, an empty list               defaults     none         persistable
//   Whole                              resolved     resolved     persistable
//   Whole, every column deleted        defaults     none (*)     persistable
//   Whole, every column hidden         defaults     none (**)    persistable
//   Part of it malformed               what's left  what's left  persistable if the copy is confirmed
//   All of it malformed                defaults     defaults     persistable if the copy is confirmed
//   Unreadable                         defaults     defaults     not persistable
//
//   (*)  needsPersist: the repair saves the empty list.
//   (**) The entries stay in columns, hidden.
//
// A Rows row can do without columns, as it has its title and artist, so for Rows a document that
// parses is always the answer. A List panel can't, so there what's stored stays until a save
// replaces it, and a layout whose provider is away is back with the provider, if no edit has come
// first. In Rows' layout an entry of a text its rows draw anyway (+[ColumnDefinition
// rowsAlwaysShows:]) is hidden: kept and not shown.
//
// Only the .corrupt copies are written here, of the layout and of the catalogue, and with readOnly
// not even those: what's malformed then reads as not persistable until an ordinary load. A repair
// is the caller's to save, and replacesLiveLayout says what a reload does with the answer.
+ (ColumnLayoutLoad *)loadLayout:(ColumnSet)set
                          withIO:(const ColumnMigrationIO &)io
                        builtins:(NSArray<ColumnDefinition *> *)builtins
                             sdk:(nullable NSArray<ColumnDefinition *> *)sdk
                        defaults:(NSArray<ColumnDefinition *> *)defaults
                        readOnly:(BOOL)readOnly;

// A stored layout's one writer, for repairs and a user's edits alike. Whoever holds a load
// that says not persistable doesn't call this. List's with no shown column is refused: the
// column menu won't take off the last one, and this is for anything else that tries. Rows' is
// saved, an empty list included.
//
// The migration's order holds here too. If it stopped, this is the first write of ids into an
// old List document, so that document goes to the backup first, and the write stops if it can't.
+ (ColumnMigrationOutcome)saveLayout:(NSArray<ColumnDefinition *> *)columns
                               ofSet:(ColumnSet)set
                              withIO:(const ColumnMigrationIO &)io;

// The catalogue, to show and edit. Writes nothing.
//
// Whole, it's as stored. Otherwise it's what can be read of it, plus any custom column List's
// layout holds that isn't among that, then Rows'. The first save makes the catalogue whole again,
// and a custom id it lacks then reads as a deleted column, so what's on screen goes in with it.
//
// An entry with no id takes the id a layout holds for its name, List's first, here rather than at
// the save, because a rename may come first, and then nothing would link the two. None is made
// up here: this is also the column menu's list, and that one isn't saved.
//
//   Catalogue                   Layouts            Saveable
//   Whole, an id on every entry not read           yes
//   Anything else readable      both read          yes, of a malformed one what parses
//   Anything else readable      either unreadable  no: its custom columns belong in the list
//   Unreadable                  any                no
+ (ColumnCatalogueEdit *)catalogueForEditingWithIO:(const ColumnMigrationIO &)io;

// The catalogue's one writer. An edit that isn't saveable is refused with no read and no
// write, whatever the store says by now. Otherwise it's refused if the catalogue can't be read
// now. A malformed one is copied aside first, and refused if that fails. An entry with no id
// gets one, from a layout if it holds one for that name (Rows' is read for such an entry alone),
// and only a confirmed save puts it in the edit. *outPrior says what was replaced, or wasn't.
+ (ColumnMigrationOutcome)saveCatalogueEdit:(ColumnCatalogueEdit *)edit
                                     withIO:(const ColumnMigrationIO &)io
                                 priorState:(nullable ColumnDocumentState *)outPrior;

+ (const char *)describeOutcome:(ColumnMigrationOutcome)outcome;

@end

NS_ASSUME_NONNULL_END
