//
//  ColumnDefinition.h
//  foo_simplaylist_mac
//
//  Column configuration model
//

#pragma once

#import <Foundation/Foundation.h>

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

// Stable id, stored as "id". Nil until something gives it one. See ColumnMigration.h.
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

// The stored entry as it was read, so fields this build doesn't know survive a save (1.6.x's
// clickable among them). Set by the parser, kept by a copy, and read only by the encoder, where
// the known fields win. A column made here has none, and so does one going into the other
// document: a catalogue entry's fields stay in the catalogue, a layout entry's in the layout.
@property (nonatomic, copy, nullable) NSDictionary *storedFields;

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

// Parse alignment from string
+ (ColumnAlignment)alignmentFromString:(NSString *)str;
+ (NSString *)stringFromAlignment:(ColumnAlignment)alignment;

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

// Playing, Title and Artist, which Rows draws in every row's text block and so doesn't take as columns.
+ (BOOL)rowsAlwaysShows:(ColumnDefinition *)column;
// The three, in that order.
+ (NSArray<ColumnDefinition *> *)rowsAlwaysShownColumns;

// Config-backed and SDK-backed accessors (the layout loader, +customColumns,
// +columnsFromSDKProviders and the catalogue's save) live in ColumnDefinitionStore.h,
// so this file stays free of the foobar2000 SDK and can be unit-tested standalone.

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
// none of a catalogue entry's fields from a later version (storedFields). nil for the last column List shows, which stays.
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
// shows. List's with nothing shown can't be saved (+[ColumnMigration saveLayout:ofSet:withIO:]).
+ (BOOL)canToggleChooserItem:(ColumnDefinition *)item
                   inColumns:(NSArray<ColumnDefinition *> *)columns
                    allItems:(NSArray<ColumnDefinition *> *)items;

// Strip the legacy "$if(%isplaying%,>,)" pattern from Playing columns, now that
// SimPlaylistView draws the indicator natively. Returns nil when no column
// needed migrating.
// TODO: This migration for Playing column can be removed in future. Let's keep it until end of 2026.
+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingLegacyPlayingPattern:
    (NSArray<ColumnDefinition *> *)columns;

// The built-in Key column stored with the pattern it had up to 2.0.1, which found no key in an MP3: given today's
// (TagEdit::kKeyPattern). By its id, or its name in a layout from before ids. Any other pattern, and a custom column, is the
// user's. Returns nil when no column needed migrating.
+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingOldKeyPattern:(NSArray<ColumnDefinition *> *)columns;

// Give the stretch (autoResize) columns the room the others leave in `available`,
// keeping their proportions. The widths are always written: a move left out for being small
// leaves the columns wider than the panel. With no stretch column or no room left it changes
// nothing.
//
// The 1 pt threshold is only for the redraw. *undrawn is how far the widths have moved in all
// since the last redraw, kept by the caller, because a slow drag moves them a little per call
// and what's on screen mustn't drift. YES, and it starts over, once that's more than 1 pt.
+ (BOOL)fitStretchColumns:(NSArray<ColumnDefinition *> *)columns
                  toWidth:(CGFloat)available
                  undrawn:(CGFloat *)undrawn;

#pragma mark - JSON codec

// Parse columns from JSON string. Nil on corrupt or unusable input, including a document
// with entries and none of them usable. @[] for a real empty list. Individual entries
// with wrong types are skipped, and *outSkipped says how many: rewriting the document
// from the result loses them. Each column's storedFields is its entry.
+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString
                                            skippedEntries:(nullable NSUInteger *)outSkipped;
+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString;

// The same with every failure as an empty array, for a caller that has a fallback and
// writes nothing as a result. Anything else needs to tell corrupt from empty.
+ (NSArray<ColumnDefinition *> *)columnsFromJSON:(NSString *)jsonString;

// Serialize columns to JSON string, or nil on failure. The same as over nothing stored: the
// root holds "columns" and this build's "schema".
//
// Nil rather than @"" deliberately: ConfigHelper documents that storing an
// empty string is the config store's DELETE idiom, so a caller that wrote the
// empty-string failure value straight through would erase the user's saved
// layout. This now matches +[GroupPreset presetsToJSON:activeIndex:], which
// the two functions previously disagreed about despite being mirror images.
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns;

// The same, over the stored document, so a later version's fields survive this build's save,
// as group_presets' do (+[GroupPreset presetsToJSON:activeIndex:overJSON:]):
//   - Each entry starts from its column's storedFields, and the known fields always win: name,
//     pattern, width and alignment are written; auto_resize only when YES and id only when not
//     empty, and either is taken out when not, even if the stored entry had it.
//   - The root starts from storedJSON's, and "columns" is this build's. "schema" is the higher
//     of the stored one and this build's, so a later version's number stays.
//   - A stored root that doesn't parse or isn't an object keeps nothing, and a "schema" that
//     isn't a number counts as absent.
// Keys are written sorted, so the same columns over the same document give the same bytes
// however either was put together. 1.6.x reads "columns" and each entry's named fields only
// (Tests/ColumnMigrationTests.mm's frozen copy), so it reads what this writes the same.
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns
                            overJSON:(nullable NSString *)storedJSON;

@end

NS_ASSUME_NONNULL_END
