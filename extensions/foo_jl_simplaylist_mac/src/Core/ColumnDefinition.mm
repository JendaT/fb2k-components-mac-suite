//
//  ColumnDefinition.mm
//  foo_simplaylist_mac
//

// Deliberately no ConfigHelper or fb2k_sdk import: this file is the pure model,
// JSON codec and layout transforms, and must stay compilable without the
// foobar2000 SDK so Tests/ColumnDefinitionTests.mm can link it standalone.
// Everything config-backed or SDK-backed lives in ColumnDefinitionStore.mm.
#import "ColumnDefinition.h"
#include "simplaylist/TagEditRules.h"
#include "CoreNames.h"

NSString *const ColumnIdPrefixBuiltin = @"builtin.";
NSString *const ColumnIdPrefixSDK = @"sdk.";
NSString *const ColumnIdPrefixCustom = @"custom.";
NSString *const ColumnIdPrefixLegacy = @"legacy.";

static NSString *const kQueuePositionPattern = @"__queue_position__";

// Duration's in Rows, wherever it's added from: nothing for a track with no length, where %length%
// would be "?".
static NSString *const kRowsDurationPattern = @"[%length%]";

// What this build writes at the root of a column document as "schema". 1.6.x wrote none, and
// ignores the field. The gate for any later migration of these documents (p8-design 2.2): a 1.6.x
// save drops it, along with the ids.
static const NSInteger kColumnDocumentSchema = 1;

// A stored object with the known fields put over it. Anything else stored starts as nothing.
static NSMutableDictionary *mergedOverStored(id _Nullable stored, NSDictionary *known) {
    NSMutableDictionary *merged = [stored isKindOfClass:[NSDictionary class]] ? [(NSDictionary *)stored mutableCopy]
                                                                              : [NSMutableDictionary dictionary];
    [merged addEntriesFromDictionary:known];
    return merged;
}

@implementation ColumnDefinition

- (instancetype)init {
    self = [super init];
    if (self) {
        _name = @"";
        _pattern = @"";
        _width = 100;
        _alignment = ColumnAlignmentLeft;
        _autoResize = NO;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    ColumnDefinition *copy = [[ColumnDefinition allocWithZone:zone] init];
    copy.identifier = self.identifier;
    copy.name = self.name;
    copy.pattern = self.pattern;
    copy.width = self.width;
    copy.alignment = self.alignment;
    copy.autoResize = self.autoResize;
    copy.hidden = self.hidden;
    copy.storedFields = self.storedFields;
    return copy;
}

// Resolve this once per column, outside the scrolling/drawing path. Custom
// columns can have the same names or patterns as built-ins and keep their text.
- (void)setIdentifier:(NSString *)identifier {
    _identifier = [identifier copy];
    _presentation = ColumnPresentationDefault;
    _shortHeading = nil;
    if (![identifier hasPrefix:ColumnIdPrefixBuiltin]) return;
    if ([identifier isEqualToString:@"builtin.title"] || [identifier isEqualToString:@"builtin.title_track_artist"]) {
        _presentation = ColumnPresentationTitle;
    } else if ([identifier isEqualToString:@"builtin.artist"] || [identifier isEqualToString:@"builtin.album"] ||
               [identifier isEqualToString:@"builtin.artist_album"] || [identifier isEqualToString:@"builtin.genre"]) {
        _presentation = ColumnPresentationCredit;
    } else if ([identifier isEqualToString:@"builtin.duration"]) {
        _presentation = ColumnPresentationDuration;
        _shortHeading = @"Time";
    } else if ([identifier isEqualToString:@"builtin.samplerate"]) {
        _presentation = ColumnPresentationSampleRate;
        _shortHeading = @"Rate";
    } else if ([identifier isEqualToString:@"builtin.key"]) {
        _presentation = ColumnPresentationMusicalKey;
    } else if ([identifier isEqualToString:@"builtin.codec"]) {
        _presentation = ColumnPresentationMetadata;
        _shortHeading = @"Fmt";
    } else if ([identifier isEqualToString:@"builtin.bitrate"]) {
        _presentation = ColumnPresentationNumber;
        _shortHeading = @"kbps";
    } else if ([identifier isEqualToString:@"builtin.list_index"]) {
        _presentation = ColumnPresentationNumber;
        _shortHeading = @"Index";
    } else if ([identifier isEqualToString:@"builtin.tracknumber"] || [identifier isEqualToString:@"builtin.date"] ||
               [identifier isEqualToString:@"builtin.bpm"] || [identifier isEqualToString:@"builtin.filesize"]) {
        _presentation = ColumnPresentationNumber;
    } else if ([identifier isEqualToString:@"builtin.queue_position"]) {
        _shortHeading = @"Q";
    }
}

- (NSString *)displayValue:(NSString *)value {
    switch (_presentation) {
        case ColumnPresentationNumber:
        case ColumnPresentationDuration:
        case ColumnPresentationMusicalKey:
            return [value isEqualToString:@"?"] ? @"–" : value;
        case ColumnPresentationSampleRate: {
            // Shift the decimal point without rounding. Leave unusual values
            // and any following bit depth intact.
            const NSRange unit = [value rangeOfString:@" Hz"];
            if (unit.location == NSNotFound || unit.location < 4 || unit.location > 7) return value;
            for (NSUInteger i = 0; i < unit.location; ++i) {
                const unichar c = [value characterAtIndex:i];
                if (c < '0' || c > '9') return value;
            }
            const NSUInteger split = unit.location - 3;
            NSUInteger end = unit.location;
            while (end > split && [value characterAtIndex:end - 1] == '0') --end;
            NSString *khz = [value substringToIndex:split];
            if (end > split) khz = [khz stringByAppendingFormat:@".%@", [value substringWithRange:NSMakeRange(split, end - split)]];
            return [khz stringByAppendingFormat:@" kHz%@", [value substringFromIndex:NSMaxRange(unit)]];
        }
        default: return value;
    }
}

- (NSString *)rowsDisplayValue:(NSString *)value {
    if ([_identifier hasPrefix:ColumnIdPrefixBuiltin] && [value isEqualToString:@"?"]) return @"";
    return [self displayValue:value];
}

- (void)setPattern:(NSString *)pattern {
    _pattern = [pattern copy];
    _kind = [_pattern isEqualToString:kQueuePositionPattern] ? ColumnKindQueuePosition : ColumnKindTitleFormat;
}

+ (instancetype)columnWithName:(NSString *)name
                       pattern:(NSString *)pattern
                         width:(CGFloat)width
                     alignment:(ColumnAlignment)alignment {
    return [self columnWithName:name pattern:pattern width:width alignment:alignment autoResize:NO];
}

+ (instancetype)columnWithName:(NSString *)name
                       pattern:(NSString *)pattern
                         width:(CGFloat)width
                     alignment:(ColumnAlignment)alignment
                    autoResize:(BOOL)autoResize {
    ColumnDefinition *col = [[ColumnDefinition alloc] init];
    col.name = name;
    col.pattern = pattern;
    col.width = width;
    col.alignment = alignment;
    col.autoResize = autoResize;
    return col;
}

+ (ColumnAlignment)alignmentFromString:(NSString *)str {
    NSString *lower = [str lowercaseString];
    if ([lower isEqualToString:@"center"]) {
        return ColumnAlignmentCenter;
    } else if ([lower isEqualToString:@"right"]) {
        return ColumnAlignmentRight;
    }
    return ColumnAlignmentLeft;
}

+ (NSString *)stringFromAlignment:(ColumnAlignment)alignment {
    switch (alignment) {
        case ColumnAlignmentCenter:
            return @"center";
        case ColumnAlignmentRight:
            return @"right";
        default:
            return @"left";
    }
}

static ColumnDefinition *builtInColumn(NSString *key, NSString *name, NSString *pattern, CGFloat width,
                                       ColumnAlignment alignment, BOOL autoResize = NO) {
    ColumnDefinition *col = [ColumnDefinition columnWithName:name
                                                     pattern:pattern
                                                       width:width
                                                   alignment:alignment
                                                  autoResize:autoResize];
    col.identifier = [ColumnIdPrefixBuiltin stringByAppendingString:key];
    return col;
}

+ (NSArray<ColumnDefinition *> *)availableColumnTemplates {
    // Return all available column types for the column chooser menu
    // Organized in same order as default playlist UI
    //
    // The keys are explicit, and stored in people's config: a display name can change,
    // and a key can't.
    return @[
        // Standard columns (first group)
        builtInColumn(@"tracknumber", @"#", @"%tracknumber%", 32, ColumnAlignmentRight),
        builtInColumn(@"list_index", @"Item index", @"%list_index%", 50, ColumnAlignmentRight),
        builtInColumn(@"artist", @"Artist", @"%artist%", 150, ColumnAlignmentLeft, YES),
        builtInColumn(@"album", @"Album", @"%album%", 150, ColumnAlignmentLeft, YES),
        builtInColumn(@"artist_album", @"Artist/album", @"$if2(%album artist%,%artist%)[ / %album%]", 200, ColumnAlignmentLeft, YES),
        builtInColumn(@"title", @"Title", @"%title%", 250, ColumnAlignmentLeft, YES),
        builtInColumn(@"title_track_artist", @"Title / track artist", @"%title%[ / %track artist%]", 250, ColumnAlignmentLeft, YES),
        builtInColumn(@"date", @"Date", @"%date%", 60, ColumnAlignmentLeft),
        builtInColumn(@"genre", @"Genre", @"%genre%", 120, ColumnAlignmentLeft, YES),
        builtInColumn(@"duration", @"Duration", @"%length%", 50, ColumnAlignmentRight),
        builtInColumn(@"codec", @"Codec", @"%codec%", 60, ColumnAlignmentLeft),
        builtInColumn(@"bitrate", @"Bitrate", @"%bitrate%", 60, ColumnAlignmentRight),
        builtInColumn(@"samplerate", @"Sample Rate", @"[%samplerate% Hz][, %__bitspersample%-bit]", 100, ColumnAlignmentLeft),
        builtInColumn(@"bpm", @"BPM", @"%BPM%", 50, ColumnAlignmentRight),
        builtInColumn(@"key", @"Key", @(TagEdit::kKeyPattern), 50, ColumnAlignmentLeft),
        builtInColumn(@"queue_position", @"Queue #", kQueuePositionPattern, 40, ColumnAlignmentCenter),
        builtInColumn(@"playing", @"Playing", @"", 24, ColumnAlignmentCenter),
        builtInColumn(@"filename", @"File name", @"%filename%", 200, ColumnAlignmentLeft, YES),
        builtInColumn(@"filename_ext", @"File extension", @"%filename_ext%", 50, ColumnAlignmentLeft),
        builtInColumn(@"path", @"File path", @"%path%", 300, ColumnAlignmentLeft, YES),
        builtInColumn(@"filesize", @"File size", @"%filesize%", 60, ColumnAlignmentRight),
        // Note: Play Count, First Played, Last Played, Date Added, Rating
        // are provided by SDK playlistColumnProvider, not hardcoded here
    ];
}

+ (NSArray<ColumnDefinition *> *)defaultRowsColumns {
    for (ColumnDefinition *column in [self availableColumnTemplates]) {
        if (column.presentation != ColumnPresentationDuration) continue;
        column.pattern = kRowsDurationPattern;
        return @[column];
    }
    return @[];
}

+ (BOOL)showsQueuePosition:(nullable NSArray<ColumnDefinition *> *)columns {
    for (ColumnDefinition *column in columns) {
        if (column.kind == ColumnKindQueuePosition) return YES;
    }
    return NO;
}

+ (BOOL)rowsSizesToText:(NSArray<ColumnDefinition *> *)columns {
    return columns.count == 1 && columns[0].presentation == ColumnPresentationDuration;
}

static NSArray<NSString *> *rowsAlwaysShownIds() {
    return @[@"builtin.playing", @"builtin.title", @"builtin.artist"];
}

+ (BOOL)rowsAlwaysShows:(ColumnDefinition *)column {
    return [rowsAlwaysShownIds() containsObject:column.identifier ?: @""];
}

+ (NSArray<ColumnDefinition *> *)rowsAlwaysShownColumns {
    NSMutableArray<ColumnDefinition *> *columns = [NSMutableArray array];
    for (NSString *identifier in rowsAlwaysShownIds()) {
        for (ColumnDefinition *column in [self availableColumnTemplates]) {
            if ([column.identifier isEqualToString:identifier]) [columns addObject:column];
        }
    }
    return columns;
}

#pragma mark - Pure transforms

+ (NSArray<ColumnDefinition *> *)shownColumns:(NSArray<ColumnDefinition *> *)layout {
    NSMutableArray<ColumnDefinition *> *shown = [NSMutableArray arrayWithCapacity:layout.count];
    for (ColumnDefinition *col in layout) {
        if (!col.hidden) [shown addObject:col];
    }
    return shown;
}

+ (NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)layout
                            movingColumn:(ColumnDefinition *)moved
                                  before:(nullable ColumnDefinition *)before {
    if (before == moved || [layout indexOfObjectIdenticalTo:moved] == NSNotFound) return layout;

    NSMutableArray<ColumnDefinition *> *result = [layout mutableCopy];
    [result removeObjectIdenticalTo:moved];
    const NSUInteger at = before ? [result indexOfObjectIdenticalTo:before] : NSNotFound;
    [result insertObject:moved atIndex:(at == NSNotFound ? result.count : at)];
    return result;
}

// An id that says which column this is. legacy.<name> only repeats the name.
static BOOL hasOwnId(ColumnDefinition *col) {
    return col.identifier.length > 0 && ![col.identifier hasPrefix:ColumnIdPrefixLegacy];
}

+ (NSUInteger)indexOfColumnForChooserItem:(ColumnDefinition *)item
                                inColumns:(NSArray<ColumnDefinition *> *)columns
                                 allItems:(NSArray<ColumnDefinition *> *)items {
    if (hasOwnId(item)) {
        for (NSUInteger i = 0; i < columns.count; i++) {
            if (!columns[i].hidden && [columns[i].identifier isEqualToString:item.identifier]) return i;
        }
    }

    for (ColumnDefinition *other in items) {
        if ([other.name isEqualToString:item.name]) {
            if (other != item) return NSNotFound;
            break;
        }
    }
    for (NSUInteger i = 0; i < columns.count; i++) {
        ColumnDefinition *col = columns[i];
        if (!col.hidden && (!hasOwnId(col) || !hasOwnId(item)) && [col.name isEqualToString:item.name]) return i;
    }
    return NSNotFound;
}

+ (NSArray<ColumnDefinition *> *)chooserItemsOfSet:(ColumnSet)set
                                        components:(NSArray<ColumnDefinition *> *)components
                                            custom:(NSArray<ColumnDefinition *> *)custom {
    NSMutableArray<ColumnDefinition *> *items = [NSMutableArray array];
    for (ColumnDefinition *item in [self availableColumnTemplates]) {
        if (set == ColumnSetRows) {
            if ([self rowsAlwaysShows:item]) continue;
            if (item.presentation == ColumnPresentationDuration) item.pattern = kRowsDurationPattern;
        }
        [items addObject:item];
    }
    [items addObjectsFromArray:components];
    [items addObjectsFromArray:custom];
    return items;
}

+ (nullable NSArray<ColumnDefinition *> *)layout:(NSArray<ColumnDefinition *> *)layout
                                    togglingItem:(ColumnDefinition *)item
                                        allItems:(NSArray<ColumnDefinition *> *)items
                                           ofSet:(ColumnSet)set {
    NSArray<ColumnDefinition *> *shown = [self shownColumns:layout];
    NSUInteger at = [shown indexOfObjectIdenticalTo:item];
    if (at == NSNotFound) at = [self indexOfColumnForChooserItem:item inColumns:shown allItems:items];

    NSMutableArray<ColumnDefinition *> *changed = [layout mutableCopy];
    if (at == NSNotFound) {
        ColumnDefinition *added = [item copy];
        added.storedFields = nil;
        [changed addObject:added];
        return changed;
    }
    if (set == ColumnSetList && shown.count == 1) return nil;
    [changed removeObjectIdenticalTo:shown[at]];
    return changed;
}

+ (NSUInteger)indexOfColumn:(ColumnDefinition *)column inColumns:(NSArray<ColumnDefinition *> *)columns {
    const BOOL byId = hasOwnId(column);
    NSUInteger givenAnId = NSNotFound;
    for (NSUInteger i = 0; i < columns.count; i++) {
        if (byId) {
            if ([columns[i].identifier isEqualToString:column.identifier]) return i;
            continue;
        }
        if (![columns[i].name isEqualToString:column.name] || ![columns[i].pattern isEqualToString:column.pattern]) continue;
        if (!hasOwnId(columns[i])) return i;
        if (givenAnId == NSNotFound) givenAnId = i;
    }
    return givenAnId;
}

+ (BOOL)canToggleChooserItem:(ColumnDefinition *)item
                   inColumns:(NSArray<ColumnDefinition *> *)columns
                    allItems:(NSArray<ColumnDefinition *> *)items {
    if ([self indexOfColumnForChooserItem:item inColumns:columns allItems:items] == NSNotFound) return YES;
    return [self shownColumns:columns].count > 1;
}

+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingLegacyPlayingPattern:
    (NSArray<ColumnDefinition *> *)columns {
    static NSString *const kLegacyPlayingPattern = @"$if(%isplaying%,>,)";

    BOOL migrated = NO;
    NSMutableArray<ColumnDefinition *> *updated = [NSMutableArray arrayWithCapacity:columns.count];
    for (ColumnDefinition *col in columns) {
        if ([col.name isEqualToString:@"Playing"] &&
            [col.pattern isEqualToString:kLegacyPlayingPattern]) {
            ColumnDefinition *fixed = [col copy];
            fixed.pattern = @"";
            [updated addObject:fixed];
            migrated = YES;
        } else {
            [updated addObject:col];
        }
    }
    return migrated ? updated : nil;
}

+ (nullable NSArray<ColumnDefinition *> *)columnsByMigratingOldKeyPattern:(NSArray<ColumnDefinition *> *)columns {
    BOOL migrated = NO;
    NSMutableArray<ColumnDefinition *> *updated = [NSMutableArray arrayWithCapacity:columns.count];
    for (ColumnDefinition *col in columns) {
        const BOOL isKey = hasOwnId(col) ? [col.identifier isEqualToString:@"builtin.key"] : [col.name isEqualToString:@"Key"];
        if (isKey && [col.pattern isEqualToString:@"%INITIALKEY%"]) {
            ColumnDefinition *fixed = [col copy];
            fixed.pattern = @(TagEdit::kKeyPattern);
            [updated addObject:fixed];
            migrated = YES;
        } else {
            [updated addObject:col];
        }
    }
    return migrated ? updated : nil;
}

+ (BOOL)fitStretchColumns:(NSArray<ColumnDefinition *> *)columns
                  toWidth:(CGFloat)available
                  undrawn:(CGFloat *)undrawn {
    // Calculate fixed width (non-auto-resize columns)
    CGFloat fixedWidth = 0;
    NSMutableArray<ColumnDefinition *> *autoResizeCols = [NSMutableArray array];

    for (ColumnDefinition *col in columns) {
        if (col.autoResize) {
            [autoResizeCols addObject:col];
        } else {
            fixedWidth += col.width;
        }
    }

    if (autoResizeCols.count == 0) return NO;

    // Distribute remaining space proportionally to preserve user-adjusted column ratios
    CGFloat remainingWidth = available - fixedWidth;
    if (remainingWidth <= 0) return NO;

    CGFloat totalAutoWidth = 0;
    for (ColumnDefinition *col in autoResizeCols) {
        totalAutoWidth += col.width;
    }

    for (ColumnDefinition *col in autoResizeCols) {
        CGFloat proportion = (totalAutoWidth > 0) ? col.width / totalAutoWidth : 1.0 / (CGFloat)autoResizeCols.count;
        CGFloat newWidth = remainingWidth * proportion;
        *undrawn += fabs(col.width - newWidth);
        col.width = newWidth;
    }

    if (*undrawn <= 1.0) return NO;
    *undrawn = 0;
    return YES;
}

#pragma mark - JSON codec

+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString {
    return [self parseColumnsJSON:jsonString skippedEntries:NULL];
}

+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString
                                            skippedEntries:(nullable NSUInteger *)outSkipped {
    if (outSkipped) *outSkipped = 0;
    if (!jsonString || jsonString.length == 0) {
        return nil;
    }

    NSError *error = nil;
    NSData *jsonData = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    if (!jsonData) {
        // Unencodable string (e.g. unpaired surrogates); JSONObjectWithData:
        // would throw on nil data.
        return nil;
    }
    // A top-level JSON array parses fine and is NOT a dictionary; subscripting
    // it would raise NSInvalidArgumentException on every panel construction.
    id root = [NSJSONSerialization JSONObjectWithData:jsonData
                                              options:0
                                                error:&error];
    if (error || ![root isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *json = root;

    NSArray *columnsArray = json[@"columns"];
    if (![columnsArray isKindOfClass:[NSArray class]]) {
        return nil;
    }

    NSMutableArray<ColumnDefinition *> *result = [NSMutableArray array];
    NSUInteger skipped = 0;

    for (NSDictionary *colDict in columnsArray) {
        if (![colDict isKindOfClass:[NSDictionary class]]) {
            skipped++;
            continue;
        }

        NSString *identifier = colDict[@"id"];
        NSString *name = colDict[@"name"];
        NSString *pattern = colDict[@"pattern"];
        NSNumber *widthNum = colDict[@"width"];
        NSString *alignmentStr = colDict[@"alignment"];
        NSNumber *autoResizeNum = colDict[@"auto_resize"];

        // Corrupted config can put non-strings/non-numbers here; wrong types
        // crash later on isEqualToString:/doubleValue sends.
        if (![name isKindOfClass:[NSString class]] ||
            ![pattern isKindOfClass:[NSString class]]) {
            skipped++;
            continue;
        }
        if (identifier && (![identifier isKindOfClass:[NSString class]] || identifier.length == 0)) identifier = nil;
        if (widthNum && ![widthNum isKindOfClass:[NSNumber class]]) widthNum = nil;
        if (alignmentStr && ![alignmentStr isKindOfClass:[NSString class]]) alignmentStr = nil;
        if (autoResizeNum && ![autoResizeNum isKindOfClass:[NSNumber class]]) autoResizeNum = nil;

        ColumnDefinition *col = [[ColumnDefinition alloc] init];
        col.identifier = identifier;
        col.name = name;
        col.pattern = pattern;
        // Persisted width may be NaN/Inf/non-positive; that would flow into
        // NSRect math and hit-testing. Fall back to the default and cap.
        // (No higher floor: stock columns legitimately persist widths of 24.)
        double width = widthNum ? [widthNum doubleValue] : 100;
        if (!isfinite(width) || width <= 0) width = 100;
        col.width = MIN(10000.0, width);
        col.alignment = alignmentStr ? [self alignmentFromString:alignmentStr] : ColumnAlignmentLeft;
        col.autoResize = autoResizeNum ? [autoResizeNum boolValue] : NO;
        col.storedFields = colDict;

        [result addObject:col];
    }

    if (outSkipped) *outSkipped = skipped;
    // Entries and none usable is corrupt, not empty.
    return (result.count == 0 && skipped > 0) ? nil : result;
}

+ (NSArray<ColumnDefinition *> *)columnsFromJSON:(NSString *)jsonString {
    return [self parseColumnsJSON:jsonString] ?: @[];
}

+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns {
    return [self columnsToJSON:columns overJSON:nil];
}

+ (nullable NSString *)columnsToJSON:(NSArray<ColumnDefinition *> *)columns
                            overJSON:(nullable NSString *)storedJSON {
    NSMutableArray *columnsArray = [NSMutableArray arrayWithCapacity:columns.count];

    for (ColumnDefinition *col in columns) {
        // A NaN or infinite width makes +dataWithJSONObject: *raise*
        // NSInvalidArgumentException rather than set `error`, so the guard
        // below would never see it. Clamp to the same fallback the read path
        // applies — which exists because such widths are known to occur.
        double width = col.width;
        if (!isfinite(width) || width <= 0) width = 100;
        // What 1.6.x reads, plus id, over whatever else the stored entry had. Array order is the
        // order, and hidden and kind are worked out at load: neither is stored.
        NSMutableDictionary *colDict = mergedOverStored(col.storedFields, @{
            // nil field would crash the dictionary literal
            @"name": col.name ?: @"",
            @"pattern": col.pattern ?: @"",
            @"width": @(width),
            @"alignment": [self stringFromAlignment:col.alignment],
        });
        // The optional two win as well: a stored value of either can't outlive the column's own.
        if (col.identifier.length > 0) {
            colDict[@"id"] = col.identifier;
        } else {
            [colDict removeObjectForKey:@"id"];
        }
        if (col.autoResize) {
            colDict[@"auto_resize"] = @YES;
        } else {
            [colDict removeObjectForKey:@"auto_resize"];
        }
        [columnsArray addObject:colDict];
    }

    NSDictionary *storedRoot = nil;
    NSData *storedData = [storedJSON dataUsingEncoding:NSUTF8StringEncoding];
    if (storedData) {
        id parsed = [NSJSONSerialization JSONObjectWithData:storedData options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) storedRoot = parsed;
    }
    NSNumber *storedSchema = storedRoot[@"schema"];
    const NSInteger schema = [storedSchema isKindOfClass:[NSNumber class]]
                                 ? MAX(storedSchema.integerValue, kColumnDocumentSchema)
                                 : kColumnDocumentSchema;

    NSDictionary *json = mergedOverStored(storedRoot, @{
        @"schema": @(schema),
        @"columns": columnsArray,
    });
    // Belt and braces after the width clamp above: anything else unserialisable
    // would raise out of dataWithJSONObject: instead of reporting an error.
    if (![NSJSONSerialization isValidJSONObject:json]) {
        return nil;
    }
    NSError *error = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:json
                                                       options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                         error:&error];
    if (error || !jsonData) {
        return nil;
    }

    // nil if the data is not valid UTF-8; callers must not persist that either.
    return [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<Column: %@ id=%@ pattern='%@' width=%.0f>",
            self.name, self.identifier, self.pattern, self.width];
}

@end
