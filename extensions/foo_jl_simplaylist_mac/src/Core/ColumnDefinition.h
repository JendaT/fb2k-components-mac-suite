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

// Parse alignment from string
+ (ColumnAlignment)alignmentFromString:(NSString *)str;
+ (NSString *)stringFromAlignment:(ColumnAlignment)alignment;

// Built-in column templates offered by the column chooser menu. Hardcoded and
// config-free; the SDK-provided columns are appended by the Store category.
+ (NSArray<ColumnDefinition *> *)availableColumnTemplates;

// Config-backed and SDK-backed accessors (the layout loader, +customColumns,
// +columnsFromSDKProviders, +removeOrphanedColumns:, the rename sync and the
// custom-column mutators) live in ColumnDefinitionStore.h, so this file stays
// free of the foobar2000 SDK and can be unit-tested standalone.

#pragma mark - Pure transforms

// Keep only the columns whose name appears in knownNames. The Store category
// assembles that set from the built-in templates, the SDK providers and the
// user's custom-column catalogue; the filtering itself is here so it can be
// tested without any of them.
+ (NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)columns
                    filteredToKnownNames:(NSSet<NSString *> *)knownNames;

// Rename every column called oldName. Returns nil when nothing matched, so the
// caller can skip persisting entirely rather than rewriting an identical layout.
+ (nullable NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)columns
                                      renamedFrom:(NSString *)oldName
                                               to:(NSString *)newName;

// Give every column whose name is in the catalogue that entry's pattern and
// alignment; width and autoResize stay with the column, since they belong to
// the layout. The first catalogue entry of a name wins. Changed columns are
// copies, so the input is not mutated. Returns nil when nothing changed, so the
// caller can skip persisting.
+ (nullable NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)columns
                         resolvedAgainstCatalogue:(NSArray<ColumnDefinition *> *)catalogue;

// Strip the legacy "$if(%isplaying%,>,)" pattern from Playing columns, now that
// SimPlaylistView draws the indicator natively. Returns nil when no column
// needed migrating.
// TODO: This migration for Playing column can be removed in future. Let's keep it until end of 2026.
+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingLegacyPlayingPattern:
    (NSArray<ColumnDefinition *> *)columns;

// Give the stretch (autoResize) columns the room the others leave in `available`,
// keeping their proportions. Mutates their widths; YES if any changed by more than
// 1 pt. With no stretch column or no room left it changes nothing.
+ (BOOL)fitStretchColumns:(NSArray<ColumnDefinition *> *)columns toWidth:(CGFloat)available;

#pragma mark - JSON codec

// Parse columns from JSON string. Nil on corrupt or unusable input, including a document
// with entries and none of them usable. @[] for a real empty list. Individual entries
// with wrong types are skipped, and *outSkipped says how many: rewriting the document
// from the result loses them.
+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString
                                            skippedEntries:(nullable NSUInteger *)outSkipped;
+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString;

// The same with every failure as an empty array, for a caller that has a fallback and
// writes nothing as a result. Anything else needs to tell corrupt from empty.
+ (NSArray<ColumnDefinition *> *)columnsFromJSON:(NSString *)jsonString;

// Serialize columns to JSON string, or nil on failure.
//
// Nil rather than @"" deliberately: ConfigHelper documents that storing an
// empty string is the config store's DELETE idiom, so a caller that wrote the
// empty-string failure value straight through would erase the user's saved
// layout. This now matches +[GroupPreset presetsToJSON:activeIndex:], which
// the two functions previously disagreed about despite being mirror images.
+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns;

@end

NS_ASSUME_NONNULL_END
