//
//  ColumnDefinitionStore.h
//  foo_simplaylist_mac
//
//  The config-backed and SDK-backed half of ColumnDefinition.
//
//  ColumnDefinition itself has no dependency on the foobar2000 SDK, which is
//  what lets Tests/ColumnDefinitionTests.mm compile and run it standalone.
//  Everything that reads or writes the config store, or enumerates SDK column
//  providers, is here instead, over core's columns::Store and ColumnProviders.h.
//
//  The separation has to be at file scope — see the note in GroupPresetStore.h
//  for why a link-time stub or a fake SDK header on -I cannot substitute.
//
//  These config keys are involved and they are not the same thing:
//    kCustomColumns — the user's *catalogue* of custom column definitions.
//    kColumns       — the *visible layout*: which columns a panel shows, in
//                     what order, at what width.
//    kRowsColumns   — the same for the Rows style.
//    kColumnsPreIds — the layout as it was before it got ids. Written once.
//    kColumnsCorrupt, kCustomColumnsCorrupt, kRowsColumnsCorrupt — a malformed
//                     document, kept before anything replaces it.
//  What each stored column is, and what's done with a document that can't be relied
//  on, is decided in core/simplaylist/ColumnDocuments.h, under table tests.
//
//  The first read of any of this in a launch also moves what's stored to stable ids
//  (columns::migrate), before anything can act on the answer. So that happens before a
//  panel reads its columns, with every provider loaded (docs/DEVLOG.md, startup order).
//  It runs once per launch: if it stops it says why in the console, changes nothing further,
//  and the next launch carries on.
//

#pragma once

#import "ColumnDefinition.h"

#ifdef __cplusplus
#include "simplaylist/ColumnStore.h"

namespace simplaylist {
// The component's stored columns, which everything below goes through. Never destroyed: a panel let go of at exit still has it.
JL_HIDDEN columns::Store &columnStore();
}  // namespace simplaylist
#endif

NS_ASSUME_NONNULL_BEGIN

@class ColumnCatalogueEdit;
@class ColumnLayoutLoad;

@interface ColumnDefinition (Store)

// A set's column layout from config, resolved by id, or the defaults: see
// columns::loadLayout for which, and whether it
// may be saved. Writes nothing to either document. A repair it reports is for the owner of the
// live layout to save. With readOnly (a Display Style preview) no .corrupt copy is made, no repair
// is reported, and nothing goes to the console: the next ordinary load does all three.
+ (ColumnLayoutLoad *)loadColumnsOfSet:(ColumnSet)set readOnly:(BOOL)readOnly;

// The single entry point for writing kColumns and kRowsColumns. YES if it's saved, and it says in
// the console if not.
+ (BOOL)persistColumns:(NSArray<ColumnDefinition *> *)columns
                 ofSet:(ColumnSet)set
                reason:(const char *)reason;

// Read columns dynamically from SDK playlistColumnProvider services
// (playback statistics: Play Count, First/Last Played, Date Added, Rating).
//
// *outComplete reports whether the enumeration finished without an exception.
// It matters because a partial list makes columns belonging to a provider past
// the throw look like they've gone. Pass NULL if the answer is not needed.
+ (NSArray<ColumnDefinition *> *)columnsFromSDKProvidersComplete:(nullable BOOL *)outComplete;
+ (NSArray<ColumnDefinition *> *)columnsFromSDKProviders;

// What a provider column sorts by, for a column header's sort at click time (p9-design P9-7, P9-D13): the provider column
// whose id, as +columnsFromSDKProviders writes it (sdk. and its columnID), is identifier, over every
// playlistColumnProvider. *outScript is its columnSortScript (playlistColumnProvider.h:16), nil when the provider returns
// null; *outPositionDependent whether its columnFlags have flag_positionDependant (playlistColumnProvider.h:26). NO, with
// neither written, when no provider has it, for an id that isn't an sdk. one, and when the enumeration throws. Nothing in
// either column document changes.
+ (BOOL)providerSortInfoForColumnID:(NSString *)identifier
                         sortScript:(NSString *_Nullable *_Nonnull)outScript
                  positionDependent:(BOOL *)outPositionDependent;

// User-defined custom columns (the catalogue, stored under kCustomColumns), for an editor:
// see columns::catalogueForEditing. Empty if there are none, or none can be
// read, and then it can't be saved either.
+ (ColumnCatalogueEdit *)customColumnEdit;

// The same list, to show and not to save.
+ (NSArray<ColumnDefinition *> *)customColumns;

// The catalogue's one writer: see columns::saveCatalogueEdit. YES
// if it's saved, and the edit then has any ids that were given. Says in the console if not.
+ (BOOL)saveCustomColumnEdit:(ColumnCatalogueEdit *)edit;

@end

NS_ASSUME_NONNULL_END
