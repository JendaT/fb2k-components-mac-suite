//
//  ColumnDefinition.h
//  foo_simplaylist_mac
//
//  Column configuration model, for the Mac's header, view and pages. The rules and the JSON are core's
//  (core/simplaylist/Columns.h, which also says why each is as it is). No foobar2000 SDK, so tests link it alone: what reads
//  and writes the config is in ColumnDefinitionStore.h.
//

#pragma once

#import <Foundation/Foundation.h>

#ifdef __cplusplus
#include "simplaylist/Columns.h"
#include "CoreNames.h"
#endif

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ColumnAlignment) {
    ColumnAlignmentLeft,
    ColumnAlignmentCenter,
    ColumnAlignmentRight
};

typedef NS_ENUM(NSInteger, ColumnKind) {
    ColumnKindTitleFormat,
    ColumnKindQueuePosition
};

// Only built-in IDs get specialized typography or abbreviated values.
typedef NS_ENUM(NSInteger, ColumnPresentation) {
    ColumnPresentationDefault,
    ColumnPresentationTitle,
    ColumnPresentationCredit,
    ColumnPresentationDuration,
    ColumnPresentationNumber,
    ColumnPresentationMetadata,
    ColumnPresentationSampleRate,
    ColumnPresentationMusicalKey
};

// Whose columns: List's, which Grid's open group draws too, or Rows'. Each has its own stored layout.
typedef NS_ENUM(NSInteger, ColumnSet) {
    ColumnSetList,
    ColumnSetRows
};

// What a column's id starts with, and so what it is:
//   builtin.<key>   a template below, by its explicit key
//   sdk.<GUID>      a provider's column, by playlistColumnProvider::columnID
//   custom.<uuid>   a catalogue entry, whose id is stored in the catalogue
//   legacy.<name>   a stored entry nothing else claims
// Ids are permanent user data: never reuse or change one.
extern NSString *const ColumnIdPrefixBuiltin;
extern NSString *const ColumnIdPrefixSDK;
extern NSString *const ColumnIdPrefixCustom;
extern NSString *const ColumnIdPrefixLegacy;

@interface ColumnDefinition : NSObject <NSCopying>

// Stable id, stored as "id". Nil until something gives it one. See core's ColumnDocuments.h.
@property (nonatomic, copy, nullable) NSString *identifier;

@property (nonatomic, readonly) ColumnPresentation presentation;
@property (nonatomic, readonly, nullable) NSString *shortHeading;
// Display only. The provider and the sort still see their original values.
- (NSString *)displayValue:(NSString *)value;
// The same as Rows draws it: a built-in column's missing value ("?") is blank there, where List has
// "–" or "?". Another column's "?" is what its pattern gave, and stays.
- (NSString *)rowsDisplayValue:(NSString *)value;

// Column name (displayed in header)
@property (nonatomic, copy) NSString *name;

// Title formatting pattern
@property (nonatomic, copy) NSString *pattern;

// What the cells show, worked out from the pattern alone: a custom column using the
// queue position sentinel works like the built-in one. Set with the pattern, so reading
// it per cell per frame costs no string compare.
@property (nonatomic, readonly) ColumnKind kind;

// Current width in points
@property (nonatomic, assign) CGFloat width;

// Text alignment
@property (nonatomic, assign) ColumnAlignment alignment;

// Whether this column should expand to fill available space
@property (nonatomic, assign) BOOL autoResize;

// Kept in the layout but not shown, for one whose provider isn't there now. Worked out
// at load and never stored.
@property (nonatomic, assign) BOOL hidden;

// Factory methods
+ (instancetype)columnWithName:(NSString *)name
                       pattern:(NSString *)pattern
                         width:(CGFloat)width
                     alignment:(ColumnAlignment)alignment;

+ (instancetype)columnWithName:(NSString *)name
                       pattern:(NSString *)pattern
                         width:(CGFloat)width
                     alignment:(ColumnAlignment)alignment
                    autoResize:(BOOL)autoResize;

// Built-in column templates offered by the column chooser menu. Hardcoded and
// config-free; the SDK-provided columns are appended by the Store category.
+ (NSArray<ColumnDefinition *> *)availableColumnTemplates;

// What Rows shows before anyone has chosen: Duration alone, with the pattern that leaves a stream's
// length out. Worked out here and never written as such.
+ (NSArray<ColumnDefinition *> *)defaultRowsColumns;

// Whether any of these shows the queue position: a queue change then leaves what's been formatted stale.
+ (BOOL)showsQueuePosition:(nullable NSArray<ColumnDefinition *> *)columns;

// Whether Rows gives these the width of their text: Duration alone. Any other set has a slot of the stored width for each
// column (RowsBand.h).
+ (BOOL)rowsSizesToText:(NSArray<ColumnDefinition *> *)columns;

// Playing, Title and Artist, which Rows draws in every row's text block and so doesn't take as columns, in that order.
+ (NSArray<ColumnDefinition *> *)rowsAlwaysShownColumns;

#pragma mark - Pure transforms

// The columns a panel draws: a stored layout less its hidden ones. The same objects, so
// a width set through this list is the one that gets saved.
+ (NSArray<ColumnDefinition *> *)shownColumns:(NSArray<ColumnDefinition *> *)layout;

// Move a column to just before another, nil for the end. Everything else, hidden columns
// among it, keeps its place. Unchanged if moved isn't in the layout, or before is moved.
+ (NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)layout
                            movingColumn:(ColumnDefinition *)moved
                                  before:(nullable ColumnDefinition *)before;

// What a set's chooser offers, in order: the built-in columns, those of other components, the custom ones. Rows' has none
// that its rows always show, and its Duration has +defaultRowsColumns' pattern.
+ (NSArray<ColumnDefinition *> *)chooserItemsOfSet:(ColumnSet)set
                                        components:(NSArray<ColumnDefinition *> *)components
                                            custom:(NSArray<ColumnDefinition *> *)custom;

// A set's layout with one of its chooser's items, or one of its own shown columns, taken on or off: the header menu's
// choice and the Columns page's check alike. Off takes out the column it stands for; on adds a copy after the others, with
// none of a catalogue entry's fields from a later version (Column::stored). nil for the last column List shows, which stays.
+ (nullable NSArray<ColumnDefinition *> *)layout:(NSArray<ColumnDefinition *> *)layout
                                    togglingItem:(ColumnDefinition *)item
                                        allItems:(NSArray<ColumnDefinition *> *)items
                                           ofSet:(ColumnSet)set;

// Where a column read earlier is among these, read since: by its id, or, with none that says which column it is, by name
// and pattern, among those with no id either and then among the rest, as a save in between gives every entry one.
// NSNotFound if it has gone.
+ (NSUInteger)indexOfColumn:(ColumnDefinition *)column inColumns:(NSArray<ColumnDefinition *> *)columns;

// Which of the shown columns a column chooser item stands for, NSNotFound if none: one with
// its id, so two columns of one name are separate. Failing that, a column with no id to go
// by (legacy.*, or none at all) belongs to the first item of its name, so it can still be
// taken off from the menu. Hidden columns aren't anything's.
+ (NSUInteger)indexOfColumnForChooserItem:(ColumnDefinition *)item
                                inColumns:(NSArray<ColumnDefinition *> *)columns
                                 allItems:(NSArray<ColumnDefinition *> *)items;

// Whether the menu may toggle that item: anything but taking off the last column a panel
// shows. List's with nothing shown can't be saved (columns::saveLayout).
+ (BOOL)canToggleChooserItem:(ColumnDefinition *)item
                   inColumns:(NSArray<ColumnDefinition *> *)columns
                    allItems:(NSArray<ColumnDefinition *> *)items;

// Nil on corrupt or unusable input, including a document with entries and none of them usable. @[] for a real empty list.
+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString;
// And how many entries of the document it left out.
+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString
                                            skippedEntries:(nullable NSUInteger *)outSkipped;

@end

#ifdef __cplusplus
// The core object this one shows, which other lists may share. An id or a pattern set on it alone isn't seen here.
JL_HIDDEN const columns::ColumnPtr &coreColumn(ColumnDefinition *column);
JL_HIDDEN columns::Columns coreColumns(NSArray<ColumnDefinition *> *_Nullable columns);
// The objects that show these: the ones among known, and new ones for the rest.
JL_HIDDEN NSArray<ColumnDefinition *> *columnDefinitions(const columns::Columns &columns, NSArray<ColumnDefinition *> *_Nullable known = nil);
// Whether every text in them is Unicode. Others can't be stored.
JL_HIDDEN bool canBeStored(NSArray<ColumnDefinition *> *columns);
#endif

NS_ASSUME_NONNULL_END
