//
//  ColumnDefinition.mm
//  foo_simplaylist_mac
//

// Deliberately no ConfigHelper or fb2k_sdk import: this file is the pure model,
// JSON codec and layout transforms, and must stay compilable without the
// foobar2000 SDK so Tests/ColumnDefinitionTests.mm can link it standalone.
// Everything config-backed or SDK-backed lives in ColumnDefinitionStore.mm.
#import "ColumnDefinition.h"

NSString *const ColumnIdPrefixBuiltin = @"builtin.";
NSString *const ColumnIdPrefixSDK = @"sdk.";
NSString *const ColumnIdPrefixCustom = @"custom.";
NSString *const ColumnIdPrefixLegacy = @"legacy.";

static NSString *const kQueuePositionPattern = @"__queue_position__";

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
    return copy;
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
        builtInColumn(@"duration", @"Duration", @"%length%", 50, ColumnAlignmentRight),
        builtInColumn(@"codec", @"Codec", @"%codec%", 60, ColumnAlignmentLeft),
        builtInColumn(@"bitrate", @"Bitrate", @"%bitrate%", 60, ColumnAlignmentRight),
        builtInColumn(@"samplerate", @"Sample Rate", @"[%samplerate% Hz][, %__bitspersample%-bit]", 100, ColumnAlignmentLeft),
        builtInColumn(@"bpm", @"BPM", @"%BPM%", 50, ColumnAlignmentRight),
        builtInColumn(@"key", @"Key", @"%INITIALKEY%", 50, ColumnAlignmentLeft),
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

#pragma mark - Pure transforms

+ (NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)columns
                    filteredToKnownNames:(NSSet<NSString *> *)knownNames {
    NSMutableArray<ColumnDefinition *> *result = [NSMutableArray arrayWithCapacity:columns.count];
    for (ColumnDefinition *col in columns) {
        if (col.name && [knownNames containsObject:col.name]) {
            [result addObject:col];
        }
    }
    return result;
}

+ (nullable NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)columns
                                      renamedFrom:(NSString *)oldName
                                               to:(NSString *)newName {
    if (!oldName || !newName || [oldName isEqualToString:newName]) return nil;

    BOOL changed = NO;
    NSMutableArray<ColumnDefinition *> *updated = [NSMutableArray arrayWithCapacity:columns.count];
    for (ColumnDefinition *col in columns) {
        if ([col.name isEqualToString:oldName]) {
            // Copy rather than mutate: the caller's array may be a live layout
            // still held by a panel, and renaming in place would change what it
            // is showing without it knowing.
            ColumnDefinition *renamed = [col copy];
            renamed.name = newName;
            [updated addObject:renamed];
            changed = YES;
        } else {
            [updated addObject:col];
        }
    }
    return changed ? updated : nil;
}

+ (nullable NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)columns
                         resolvedAgainstCatalogue:(NSArray<ColumnDefinition *> *)catalogue {
    NSMutableDictionary<NSString *, ColumnDefinition *> *entriesByName =
        [NSMutableDictionary dictionaryWithCapacity:catalogue.count];
    for (ColumnDefinition *entry in catalogue) {
        if (entry.name && !entriesByName[entry.name]) {
            entriesByName[entry.name] = entry;
        }
    }

    BOOL changed = NO;
    NSMutableArray<ColumnDefinition *> *updated = [NSMutableArray arrayWithCapacity:columns.count];
    for (ColumnDefinition *col in columns) {
        ColumnDefinition *entry = col.name ? entriesByName[col.name] : nil;
        if (entry && (![col.pattern isEqualToString:entry.pattern] || col.alignment != entry.alignment)) {
            ColumnDefinition *resolved = [col copy];
            resolved.pattern = entry.pattern;
            resolved.alignment = entry.alignment;
            [updated addObject:resolved];
            changed = YES;
        } else {
            [updated addObject:col];
        }
    }
    return changed ? updated : nil;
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

+ (BOOL)fitStretchColumns:(NSArray<ColumnDefinition *> *)columns toWidth:(CGFloat)available {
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

    BOOL changed = NO;
    for (ColumnDefinition *col in autoResizeCols) {
        CGFloat proportion = (totalAutoWidth > 0) ? col.width / totalAutoWidth : 1.0 / (CGFloat)autoResizeCols.count;
        CGFloat newWidth = remainingWidth * proportion;
        if (fabs(col.width - newWidth) > 1.0) {
            col.width = newWidth;
            changed = YES;
        }
    }
    return changed;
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
    NSMutableArray *columnsArray = [NSMutableArray array];

    for (ColumnDefinition *col in columns) {
        NSMutableDictionary *colDict = [NSMutableDictionary dictionary];
        // One more field beside what 1.6.x reads, and that build ignores it. Array order
        // is the order, and hidden and kind are worked out at load: neither is stored.
        if (col.identifier.length > 0) {
            colDict[@"id"] = col.identifier;
        }
        // nil field would crash the dictionary literal-style assignment
        colDict[@"name"] = col.name ?: @"";
        colDict[@"pattern"] = col.pattern ?: @"";
        // A NaN or infinite width makes +dataWithJSONObject: *raise*
        // NSInvalidArgumentException rather than set `error`, so the guard
        // below would never see it. Clamp to the same fallback the read path
        // applies — which exists because such widths are known to occur.
        double width = col.width;
        if (!isfinite(width) || width <= 0) width = 100;
        colDict[@"width"] = @(width);
        colDict[@"alignment"] = [self stringFromAlignment:col.alignment];
        if (col.autoResize) {
            colDict[@"auto_resize"] = @YES;
        }
        [columnsArray addObject:colDict];
    }

    NSDictionary *json = @{@"columns": columnsArray};
    // Belt and braces after the width clamp above: anything else unserialisable
    // would raise out of dataWithJSONObject: instead of reporting an error.
    if (![NSJSONSerialization isValidJSONObject:json]) {
        return nil;
    }
    NSError *error = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:json
                                                       options:NSJSONWritingPrettyPrinted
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
