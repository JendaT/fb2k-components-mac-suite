//
//  ColumnMigrationTests.mm
//  foo_simplaylist_mac
//
//  Stable column ids: the resolution table, the migration runner's failure handling,
//  what the loader and the saves do with a document that can't be relied on, and what a
//  1.6.x build makes of the new format. This is permanent user data, so every row and
//  every failure has its own case.
//
//  Fixtures use column names and patterns only: test files are public.
//

// TEST_DEPS: src/Core/ColumnDefinition.mm src/Core/ColumnFitter.mm

#import <Foundation/Foundation.h>
#import "../src/Core/ColumnDefinition.h"
#import "ColumnsOverCore.h"
#import "TestHarness.h"

#include <functional>
#include <map>
#include <set>
#include <string>
#include <vector>

using simplaylist_config::ConfigRead;

#pragma mark - Frozen 1.6.2

// A frozen copy of what 1.6.2 reads and writes: commit fca88b0, src/Core/ColumnDefinition.mm,
// the class renamed and nothing else. Do not change it, whatever happens to the current
// code: it stands for builds that are already on people's machines.
@interface FrozenColumn162 : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *pattern;
@property (nonatomic, assign) CGFloat width;
@property (nonatomic, assign) CGFloat minWidth;
@property (nonatomic, assign) ColumnAlignment alignment;
@property (nonatomic, assign) BOOL autoResize;
@property (nonatomic, assign) BOOL clickable;
@end

@implementation FrozenColumn162

- (instancetype)init {
    self = [super init];
    if (self) {
        _name = @"";
        _pattern = @"";
        _width = 100;
        _minWidth = 30;
        _alignment = ColumnAlignmentLeft;
        _autoResize = NO;
        _clickable = NO;
    }
    return self;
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

+ (NSArray<FrozenColumn162 *> *)columnsFromJSON:(NSString *)jsonString {
    if (!jsonString || jsonString.length == 0) {
        return @[];
    }

    NSError *error = nil;
    NSData *jsonData = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    if (!jsonData) {
        // Unencodable string (e.g. unpaired surrogates); JSONObjectWithData:
        // would throw on nil data.
        return @[];
    }
    // A top-level JSON array parses fine and is NOT a dictionary; subscripting
    // it would raise NSInvalidArgumentException on every panel construction.
    id root = [NSJSONSerialization JSONObjectWithData:jsonData
                                              options:0
                                                error:&error];
    if (error || ![root isKindOfClass:[NSDictionary class]]) {
        return @[];
    }
    NSDictionary *json = root;

    NSArray *columnsArray = json[@"columns"];
    if (![columnsArray isKindOfClass:[NSArray class]]) {
        return @[];
    }

    NSMutableArray<FrozenColumn162 *> *result = [NSMutableArray array];

    for (NSDictionary *colDict in columnsArray) {
        if (![colDict isKindOfClass:[NSDictionary class]]) continue;

        NSString *name = colDict[@"name"];
        NSString *pattern = colDict[@"pattern"];
        NSNumber *widthNum = colDict[@"width"];
        NSString *alignmentStr = colDict[@"alignment"];
        NSNumber *autoResizeNum = colDict[@"auto_resize"];
        NSNumber *clickableNum = colDict[@"clickable"];

        // Corrupted config can put non-strings/non-numbers here; wrong types
        // crash later on isEqualToString:/doubleValue sends.
        if (![name isKindOfClass:[NSString class]] ||
            ![pattern isKindOfClass:[NSString class]]) continue;
        if (widthNum && ![widthNum isKindOfClass:[NSNumber class]]) widthNum = nil;
        if (alignmentStr && ![alignmentStr isKindOfClass:[NSString class]]) alignmentStr = nil;
        if (autoResizeNum && ![autoResizeNum isKindOfClass:[NSNumber class]]) autoResizeNum = nil;
        if (clickableNum && ![clickableNum isKindOfClass:[NSNumber class]]) clickableNum = nil;

        // Migration: "Track no" removed - use "#" instead (v1.1.7+)
        if ([name isEqualToString:@"Track no"]) {
            continue;  // Skip - duplicate of "#"
        }

        FrozenColumn162 *col = [[FrozenColumn162 alloc] init];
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
        col.clickable = clickableNum ? [clickableNum boolValue] : NO;

        [result addObject:col];
    }

    return result;
}

+ (nullable NSString *)columnsToJSON:(NSArray<FrozenColumn162 *> *)columns {
    NSMutableArray *columnsArray = [NSMutableArray array];

    for (FrozenColumn162 *col in columns) {
        NSMutableDictionary *colDict = [NSMutableDictionary dictionary];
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
        if (col.clickable) {
            colDict[@"clickable"] = @YES;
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

@end

// What 1.6.2's +loadVisibleColumnsNeedingPersist: decides for a stored document, from
// ColumnDefinitionStore.mm at fca88b0: no usable column means the defaults, a name known
// to nothing is an orphan, and removing one means a write.
struct Frozen162Load {
    NSArray<FrozenColumn162 *> *columns;
    bool fellBackToDefaults;
    bool wouldPersist;
};

static Frozen162Load frozen162Load(NSString *visibleJSON, NSString *catalogueJSON, NSArray<NSString *> *sdkNames) {
    NSArray<FrozenColumn162 *> *columns = [FrozenColumn162 columnsFromJSON:visibleJSON];
    if (columns.count == 0) return {columns, true, false};

    NSMutableSet<NSString *> *known = [NSMutableSet setWithArray:sdkNames];
    for (ColumnDefinition *t in [ColumnDefinition availableColumnTemplates]) [known addObject:t.name];
    for (FrozenColumn162 *c in [FrozenColumn162 columnsFromJSON:catalogueJSON]) [known addObject:c.name];

    NSMutableArray<FrozenColumn162 *> *kept = [NSMutableArray array];
    for (FrozenColumn162 *c in columns) {
        if ([known containsObject:c.name]) [kept addObject:c];
    }
    return {kept, false, kept.count != columns.count};
}

#pragma mark - Helpers

static ColumnDefinition *entry(NSString *name, NSString *pattern, CGFloat width = 100,
                               ColumnAlignment alignment = ColumnAlignmentLeft, BOOL stretch = NO) {
    return [ColumnDefinition columnWithName:name pattern:pattern width:width alignment:alignment autoResize:stretch];
}

static ColumnDefinition *withId(NSString *identifier, ColumnDefinition *column) {
    column.identifier = identifier;
    return column;
}

static NSArray<ColumnDefinition *> *builtins(void) {
    return [ColumnDefinition availableColumnTemplates];
}

static ColumnResolution *resolve(NSArray<ColumnDefinition *> *stored, NSArray<ColumnDefinition *> *_Nullable sdk,
                                 NSArray<ColumnDefinition *> *_Nullable custom) {
    return [ColumnMigration resolveStored:stored builtins:builtins() sdk:sdk custom:custom];
}

static NSArray<NSString *> *idsOf(NSArray<ColumnDefinition *> *columns) {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (ColumnDefinition *c in columns) [ids addObject:c.identifier ?: @"(none)"];
    return ids;
}

// The fields a user sees. The property that matters most: rows 1-3 change none of them.
static void checkSameLookImpl(ColumnDefinition *got, ColumnDefinition *want, const char *what,
                              const char *file, int line) {
    g_checks++;
    if (![got.name isEqualToString:want.name] || ![got.pattern isEqualToString:want.pattern] ||
        got.alignment != want.alignment || fabs(got.width - want.width) > 0.0001 ||
        got.autoResize != want.autoResize || got.hidden) {
        FAIL_AT(file, line, "%s: got %s, expected %s", what, got.description.UTF8String, want.description.UTF8String);
    }
}
#define checkSameLook(...) checkSameLookImpl(__VA_ARGS__, __FILE__, __LINE__)

static std::string toJSON(NSArray<ColumnDefinition *> *columns) {
    return [ColumnDefinition columnsToJSON:columns].UTF8String;
}

static NSArray<ColumnDefinition *> *fromJSON(const std::string &json) {
    return [ColumnDefinition parseColumnsJSON:@(json.c_str())];
}

// A stored document's root, nil if it isn't an object.
static NSDictionary *_Nullable rootOf(const std::string &json) {
    NSData *data = [NSData dataWithBytes:json.data() length:json.size()];
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [root isKindOfClass:[NSDictionary class]] ? root : nil;
}

static std::string jsonText(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    return std::string((const char *)data.bytes, data.length);
}

static NSDictionary *entryAt(const std::string &json, NSUInteger index) {
    return rootOf(json)[@"columns"][index];
}

// What 1.6.2 reads of a column, and so what "the same" means for it.
static void checkSame162Impl(FrozenColumn162 *got, FrozenColumn162 *want, const char *what, const char *file, int line) {
    g_checks++;
    if (![got.name isEqualToString:want.name] || ![got.pattern isEqualToString:want.pattern] ||
        fabs(got.width - want.width) > 0.0001 || got.alignment != want.alignment || got.autoResize != want.autoResize ||
        got.clickable != want.clickable) {
        FAIL_AT(file, line, "%s: got %s %s %.2f %d %d %d, expected %s %s %.2f %d %d %d", what, got.name.UTF8String,
                got.pattern.UTF8String, got.width, (int)got.alignment, got.autoResize, got.clickable, want.name.UTF8String,
                want.pattern.UTF8String, want.width, (int)want.alignment, want.autoResize, want.clickable);
    }
}
#define checkSame162(...) checkSame162Impl(__VA_ARGS__, __FILE__, __LINE__)

// A layout a later version wrote: its own schema, a field at the root, and fields per entry this build doesn't know,
// beside 1.6.x's clickable, which this build no longer reads. Mine has no id yet, so a launch migrates it.
static std::string laterLayout(void) {
    return jsonText(@{
        @"schema": @2,
        @"later_root": @{@"a": @[@1, @2]},
        @"columns": @[
            @{@"id": @"builtin.title", @"name": @"Title", @"pattern": @"%title%", @"width": @200, @"alignment": @"left",
              @"auto_resize": @YES, @"later_entry": @"kept", @"clickable": @YES},
            @{@"name": @"Mine", @"pattern": @"%mine%", @"width": @180, @"alignment": @"center", @"later_entry": @[@3]},
            @{@"id": @"builtin.duration", @"name": @"Duration", @"pattern": @"%length%", @"width": @50,
              @"alignment": @"right"},
        ],
    });
}

#pragma mark - The real profile

// The real profile's eleven visible columns, and a catalogue whose Date differs from the
// built-in Date in its pattern only. The visible Date is the built-in one.
static NSArray<ColumnDefinition *> *realProfileVisible(void) {
    return @[
        entry(@"#", @"%tracknumber%", 40, ColumnAlignmentRight),
        entry(@"Queue #", @"__queue_position__", 40, ColumnAlignmentCenter),
        entry(@"Artist", @"%artist%", 172.5),
        entry(@"Title", @"%title%", 388.25),
        entry(@"Date", @"%date%", 82.75),
        entry(@"Duration", @"%length%", 57.5, ColumnAlignmentRight),
        entry(@"Key", @"%INITIALKEY%", 50),
        entry(@"BPM", @"%BPM%", 41.5, ColumnAlignmentRight),
        entry(@"Sample Rate", @"[%samplerate% Hz][, %__bitspersample%-bit]", 74.25),
        entry(@"Codec", @"%codec%", 40),
        entry(@"Bitrate", @"%bitrate%", 42.75, ColumnAlignmentRight),
    ];
}

// As a panel gets it: the Key column with today's pattern.
static NSString *const kOldKey = @"%INITIALKEY%";
static NSString *const kNewKey = @"$if2(%INITIAL KEY%,%INITIALKEY%)";
static NSArray<ColumnDefinition *> *realProfileLoaded(void) {
    NSArray<ColumnDefinition *> *columns = realProfileVisible();
    columns[6].pattern = kNewKey;
    return columns;
}

static NSArray<ColumnDefinition *> *realProfileCatalogue(void) {
    return @[
        entry(@"kekel", @"22", 100, ColumnAlignmentRight),
        entry(@"Date", @"[%date%]", 100),
    ];
}

static NSArray<NSString *> *realProfileIds(void) {
    return @[@"builtin.tracknumber", @"builtin.queue_position", @"builtin.artist", @"builtin.title",
             @"builtin.date", @"builtin.duration", @"builtin.key", @"builtin.bpm", @"builtin.samplerate",
             @"builtin.codec", @"builtin.bitrate"];
}

#pragma mark - A store that fails on request

static NSArray<ColumnDefinition *> *defaultLayout(void) {
    return @[withId(@"builtin.playing", entry(@"Playing", @"", 24, ColumnAlignmentCenter)),
             withId(@"builtin.title", entry(@"Title", @"%title%", 250, ColumnAlignmentLeft, YES))];
}

struct FakeStore {
    std::map<ColumnMigrationSlot, std::string> values;
    std::set<ColumnMigrationSlot> unreadable;  // the read fails
    std::set<ColumnMigrationSlot> refused;     // the write says no and stores nothing
    std::set<ColumnMigrationSlot> dropped;     // the write says yes and stores nothing
    std::set<ColumnMigrationSlot> garbled;     // the write says yes and stores something else
    int writesUntilDeath = -1;                 // after this many writes, nothing works: a restart
    int generated = 0;
    std::vector<ColumnMigrationSlot> writes;
    std::set<ColumnMigrationSlot> reads;       // what was asked for, answered or not

    ColumnMigrationIO io() {
        ColumnMigrationIO result;
        result.read = [this](ColumnMigrationSlot slot, std::string &out) {
            reads.insert(slot);
            out.clear();
            if (writesUntilDeath == 0 || unreadable.count(slot)) return ConfigRead::Unreadable;
            auto found = values.find(slot);
            if (found == values.end() || found->second.empty()) return ConfigRead::Missing;
            out = found->second;
            return ConfigRead::Value;
        };
        result.write = [this](ColumnMigrationSlot slot, const std::string &value) {
            if (writesUntilDeath == 0) return false;
            writes.push_back(slot);
            if (refused.count(slot)) return false;
            if (garbled.count(slot)) {
                values[slot] = "{\"columns\":\"garbled\"}";
            } else if (!dropped.count(slot)) {
                values[slot] = value;
            }
            if (writesUntilDeath > 0) writesUntilDeath--;
            return true;
        };
        result.newUUID = [this]() {
            return [NSString stringWithFormat:@"uuid-%d", ++generated];
        };
        return result;
    }

    // A launch: what a new process finds is what the store holds.
    ColumnMigrationOutcome launch(NSArray<ColumnDefinition *> *_Nullable sdk = @[]) {
        writes.clear();
        return [ColumnMigration runWithIO:io() builtins:builtins() sdk:sdk];
    }

    ColumnLayoutLoad *load(NSArray<ColumnDefinition *> *_Nullable sdk = @[]) {
        return load(ColumnSetList, sdk);
    }

    ColumnLayoutLoad *load(ColumnSet set, NSArray<ColumnDefinition *> *_Nullable sdk = @[], BOOL readOnly = NO) {
        writes.clear();
        return [ColumnMigration loadLayout:set
                                    withIO:io()
                                  builtins:builtins()
                                       sdk:sdk
                                  defaults:(set == ColumnSetRows ? [ColumnDefinition defaultRowsColumns] : defaultLayout())
                                  readOnly:readOnly];
    }

    ColumnMigrationOutcome saveLayout(NSArray<ColumnDefinition *> *columns, ColumnSet set = ColumnSetList) {
        writes.clear();
        return [ColumnMigration saveLayout:columns ofSet:set withIO:io()];
    }

    ColumnCatalogueEdit *editing() {
        writes.clear();
        return [ColumnMigration catalogueForEditingWithIO:io()];
    }

    NSArray<ColumnDefinition *> *forEditing() {
        return editing().columns;
    }

    ColumnMigrationOutcome saveEdit(ColumnCatalogueEdit *edit, ColumnDocumentState *prior = nullptr) {
        writes.clear();
        return [ColumnMigration saveCatalogueEdit:edit withIO:io() priorState:prior];
    }

    // An editor that loads, ends up with this list and saves, with nothing in between.
    ColumnMigrationOutcome saveCatalogue(NSArray<ColumnDefinition *> *columns, ColumnDocumentState *prior = nullptr) {
        ColumnCatalogueEdit *edit = editing();
        [edit.columns setArray:columns];
        return saveEdit(edit, prior);
    }

    void fix() {
        unreadable.clear();
        refused.clear();
        dropped.clear();
        garbled.clear();
        writesUntilDeath = -1;
    }
};

static std::vector<ColumnMigrationSlot> slots(std::initializer_list<ColumnMigrationSlot> list) {
    return list;
}

static const ColumnMigrationSlot Cat = ColumnMigrationSlotCatalogue;
static const ColumnMigrationSlot Bak = ColumnMigrationSlotBackup;
static const ColumnMigrationSlot Vis = ColumnMigrationSlotVisible;
static const ColumnMigrationSlot CatAside = ColumnMigrationSlotCatalogueCorrupt;
static const ColumnMigrationSlot VisAside = ColumnMigrationSlotVisibleCorrupt;
static const ColumnMigrationSlot Rows = ColumnMigrationSlotRows;
static const ColumnMigrationSlot RowsAside = ColumnMigrationSlotRowsCorrupt;

// Every way a document can be malformed, and what the parser makes of it: nil, so nothing
// of it can be used.
static const char *const kCorruptDocuments[] = {
    "not json at all", "{", "[1,2,3]", "{}", "{\"columns\":\"nope\"}", "{\"columns\":[1,2,3]}",
    "{\"columns\":[{\"name\":3,\"pattern\":\"%a%\"}]}",
    "{\"columns\":[\xff\xfe]}",  // not UTF-8 either
};
// One usable entry and one the parser has to skip. Rewriting it from the parse loses one.
static const char *const kPartDocument =
    "{\"columns\":[{\"id\":\"builtin.title\",\"name\":\"Title\",\"pattern\":\"%title%\",\"width\":321},"
    "{\"name\":3,\"pattern\":\"%lost%\"}]}";

static FakeStore realProfileStore(void) {
    FakeStore store;
    store.values[Cat] = toJSON(realProfileCatalogue());
    store.values[Vis] = toJSON(realProfileVisible());
    return store;
}

int main(void) {
    @autoreleasepool {

    // ----------------------------------------------------- entries with no id
    {
        g_context = "row1-builtin-same-pattern";
        ColumnDefinition *stored = entry(@"Title", @"%title%", 388.25, ColumnAlignmentLeft, YES);
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        CHECK(r.needsPersist, "a new id needs saving");
        checkArray(idsOf(r.columns), @[@"builtin.title"], "built-in id");
        checkSameLook(r.columns[0], stored, "stored fields, not the template's width of 250");
        CHECK(stored.identifier == nil, "the input isn't changed");
        CHECK(r.columns[0] != stored, "the result is a copy");
    }
    {
        g_context = "row1-explicit-keys";
        // The keys are explicit: # is not builtin.#, and Queue # is not builtin.queue__.
        ColumnResolution *r = resolve(@[entry(@"#", @"%tracknumber%"), entry(@"Queue #", @"__queue_position__"),
                                        entry(@"Playing", @"")], @[], @[]);
        checkArray(idsOf(r.columns), (@[@"builtin.tracknumber", @"builtin.queue_position", @"builtin.playing"]), "keys");
    }
    {
        g_context = "row1-legacy-playing";
        ColumnDefinition *stored = entry(@"Playing", @"$if(%isplaying%,>,)", 24, ColumnAlignmentCenter);
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkArray(idsOf(r.columns), @[@"builtin.playing"], "the legacy pattern still counts as Playing");
        CHECK([r.columns[0].pattern isEqualToString:@""], "and the Playing migration still applies");
        CHECK_FLOAT_EQ(r.columns[0].width, 24, "width kept");
        CHECK([stored.pattern isEqualToString:@"$if(%isplaying%,>,)"], "the input isn't changed");
    }
    {
        g_context = "row1-old-key";
        ColumnDefinition *stored = entry(@"Key", kOldKey, 61);
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkArray(idsOf(r.columns), @[@"builtin.key"], "the pattern up to 2.0.1 still counts as Key");
        CHECK([r.columns[0].pattern isEqualToString:kNewKey], "and becomes today's");
        CHECK_FLOAT_EQ(r.columns[0].width, 61, "width kept");
        CHECK([stored.pattern isEqualToString:kOldKey], "the input isn't changed");
    }
    {
        g_context = "old-key-by-id";
        ColumnDefinition *renamed = withId(@"builtin.key", entry(@"Tone", kOldKey, 61));
        ColumnResolution *r = resolve(@[renamed], @[], @[]);
        CHECK([r.columns[0].pattern isEqualToString:kNewKey] && [r.columns[0].name isEqualToString:@"Tone"], "the pattern alone");
        CHECK(r.needsPersist, "and it's saved");
        CHECK(!resolve(r.columns, @[], @[]).needsPersist, "once");
        CHECK(!resolve(@[renamed], nil, @[]).needsPersist, "not on an incomplete answer");
        ColumnDefinition *own = withId(@"builtin.key", entry(@"Key", @"[%INITIALKEY%]"));
        r = resolve(@[own], @[], @[]);
        CHECK([r.columns[0].pattern isEqualToString:@"[%INITIALKEY%]"] && !r.needsPersist, "a changed pattern stays");
        ColumnDefinition *custom = withId(@"custom.a", entry(@"Key", kOldKey));
        r = resolve(@[custom], @[], @[custom]);
        CHECK([r.columns[0].pattern isEqualToString:kOldKey] && !r.needsPersist, "a custom column's too, whatever its name");
    }
    {
        g_context = "old-key-in-a-stored-layout";
        for (const ColumnSet set : {ColumnSetList, ColumnSetRows}) {
            FakeStore store;
            const ColumnMigrationSlot slot = set == ColumnSetRows ? ColumnMigrationSlotRows : Vis;
            store.values[slot] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%")),
                                          withId(@"builtin.key", entry(@"Key", kOldKey))]);
            ColumnLayoutLoad *load = [ColumnMigration loadLayout:set withIO:store.io()
                                                        builtins:[ColumnDefinition availableColumnTemplates] sdk:@[]
                                                        defaults:@[] readOnly:NO];
            CHECK([load.columns[1].pattern isEqualToString:kNewKey], "loads with today's");
            CHECK(load.needsPersist && load.persistable, "for the panel to save");
        }
    }
    {
        g_context = "a-genre-of-ones-own";  // S48: a built-in Genre beside it
        ColumnDefinition *custom = withId(@"custom.g", entry(@"Genre", @"%genre%", 90));
        ColumnResolution *r = resolve(@[custom], @[], @[custom]);
        checkArray(idsOf(r.columns), @[@"custom.g"], "a custom Genre column stays the custom one");
        CHECK(!r.needsPersist, "with nothing to save");
        r = resolve(@[entry(@"Genre", @"%genre%", 90)], @[], @[]);
        checkArray(idsOf(r.columns), @[@"builtin.genre"], "an old one with no id becomes the built-in");
        CHECK_FLOAT_EQ(r.columns[0].width, 90, "width kept");
        ColumnDefinition *other = entry(@"Genre", @"[%genre%]", 90);
        r = resolve(@[other], @[], @[withId(@"custom.g", entry(@"Genre", @"[%genre%]", 90))]);
        checkArray(idsOf(r.columns), @[@"custom.g"], "but not one with a pattern of its own");
        ColumnDefinition *edited = withId(@"custom.g", entry(@"Genre", @"$meta(genre,0)", 60));
        r = resolve(@[other], @[], @[edited]);
        checkArray(idsOf(r.columns), @[@"custom.g"], "nor one whose custom column has a newer pattern");
        CHECK([r.columns[0].pattern isEqualToString:@"$meta(genre,0)"], "which it follows");
        CHECK_FLOAT_EQ(r.columns[0].width, 90, "at its own width");
        r = resolve(@[other], @[withId(@"sdk.G", entry(@"Genre", @"%provided genre%", 60))], @[]);
        checkArray(idsOf(r.columns), @[@"sdk.G"], "nor a component's");
        CHECK([r.columns[0].pattern isEqualToString:@"%provided genre%"], "with the component's pattern");
        r = resolve(@[other], @[], @[]);
        checkArray(idsOf(r.columns), @[@"legacy.Genre"], "with neither it keeps its pattern");
        CHECK(!r.columns[0].hidden, "and is shown");
    }
    {
        g_context = "row2-catalogue-same-pattern";
        ColumnDefinition *stored = entry(@"Mine", @"%mine%", 180, ColumnAlignmentRight, YES);
        ColumnDefinition *catalogued = withId(@"custom.a", entry(@"Mine", @"%mine%", 100, ColumnAlignmentRight));
        ColumnResolution *r = resolve(@[stored], @[], @[catalogued]);
        checkArray(idsOf(r.columns), @[@"custom.a"], "custom id");
        checkSameLook(r.columns[0], stored, "the layout keeps width and stretch");
        CHECK(r.needsPersist, "a new id needs saving");
    }
    {
        g_context = "row2-catalogue-alignment-wins";
        ColumnDefinition *stored = entry(@"Mine", @"%mine%", 180, ColumnAlignmentLeft);
        ColumnResolution *r = resolve(@[stored], @[], @[withId(@"custom.a", entry(@"Mine", @"%mine%", 100, ColumnAlignmentRight))]);
        CHECK_EQ(r.columns[0].alignment, ColumnAlignmentRight, "fields from the catalogue");
    }
    {
        g_context = "row2-beats-row3";
        // The custom Date visible, with the built-in Date's name.
        ColumnDefinition *stored = entry(@"Date", @"[%date%]", 90);
        ColumnResolution *r = resolve(@[stored], @[], @[withId(@"custom.d", entry(@"Date", @"[%date%]"))]);
        checkArray(idsOf(r.columns), @[@"custom.d"], "same pattern as the catalogue's Date");
    }
    {
        g_context = "row3-builtin-name-different-pattern";
        ColumnDefinition *stored = entry(@"Date", @"%date% edited", 90, ColumnAlignmentRight);
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkArray(idsOf(r.columns), @[@"legacy.Date"], "legacy id");
        checkSameLook(r.columns[0], stored, "stored fields, shown");
    }
    {
        g_context = "row3-beats-row4";
        // Its pattern matches neither Date. It isn't the catalogue's: it stays as it is.
        ColumnDefinition *stored = entry(@"Date", @"%date% edited", 90);
        ColumnResolution *r = resolve(@[stored], @[], @[withId(@"custom.d", entry(@"Date", @"[%date%]"))]);
        checkArray(idsOf(r.columns), @[@"legacy.Date"], "legacy id");
        checkSameLook(r.columns[0], stored, "stored fields, shown");
    }
    {
        g_context = "row4-catalogue-different-pattern";
        ColumnDefinition *stored = entry(@"Mine", @"%stale%", 180, ColumnAlignmentLeft, YES);
        ColumnResolution *r = resolve(@[stored], @[], @[withId(@"custom.a", entry(@"Mine", @"%new%", 100, ColumnAlignmentRight))]);
        checkArray(idsOf(r.columns), @[@"custom.a"], "custom id");
        CHECK([r.columns[0].pattern isEqualToString:@"%new%"], "pattern from the catalogue");
        CHECK_EQ(r.columns[0].alignment, ColumnAlignmentRight, "alignment from the catalogue");
        CHECK_FLOAT_EQ(r.columns[0].width, 180, "width stays with the layout");
        CHECK(r.columns[0].autoResize, "stretch stays with the layout");
    }
    {
        g_context = "row5-sdk-name";
        ColumnDefinition *stored = entry(@"Rating", @"%old rating%", 70, ColumnAlignmentCenter);
        ColumnDefinition *provider = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 100, ColumnAlignmentLeft));
        ColumnResolution *r = resolve(@[stored], @[provider], @[]);
        checkArray(idsOf(r.columns), @[@"sdk.AAAA"], "sdk id");
        CHECK([r.columns[0].pattern isEqualToString:@"%rating%"], "pattern from the provider");
        CHECK_EQ(r.columns[0].alignment, ColumnAlignmentCenter, "stored alignment");
        CHECK_FLOAT_EQ(r.columns[0].width, 70, "stored width");
        CHECK(!r.columns[0].hidden, "shown");
    }
    {
        g_context = "row5-sdk-beats-catalogue-on-exact-match";
        // A custom column named like a provider's. The visible one has the provider's
        // pattern, so it's the provider's column: the same collision as Date.
        ColumnDefinition *stored = entry(@"Rating", @"%rating%", 70);
        ColumnDefinition *provider = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"));
        ColumnResolution *r = resolve(@[stored], @[provider], @[withId(@"custom.a", entry(@"Rating", @"%mine%"))]);
        checkArray(idsOf(r.columns), @[@"sdk.AAAA"], "the provider's");
        checkSameLook(r.columns[0], stored, "nothing moves");
    }
    {
        g_context = "row5-sdk-with-no-guid";
        // A provider may answer with a null GUID, and the name is all there is to go on.
        ColumnDefinition *stored = entry(@"Rating", @"%rating%", 70);
        ColumnResolution *r = resolve(@[stored], @[entry(@"Rating", @"%rating%")], @[]);
        checkArray(idsOf(r.columns), @[@"legacy.Rating"], "legacy id");
        checkSameLook(r.columns[0], stored, "shown");
    }
    {
        g_context = "row6-unknown";
        ColumnDefinition *stored = entry(@"Ghost", @"%ghost%", 70, ColumnAlignmentRight);
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkArray(idsOf(r.columns), @[@"legacy.Ghost"], "legacy id");
        CHECK(r.columns[0].hidden, "hidden");
        CHECK([r.columns[0].pattern isEqualToString:@"%ghost%"], "stored pattern kept");
        CHECK_FLOAT_EQ(r.columns[0].width, 70, "stored width kept");
        CHECK(r.needsPersist, "a new id needs saving");
    }
    {
        g_context = "track-no";
        // The built-in of this name went in 1.1.7. It's only kept if the catalogue has it.
        ColumnDefinition *stored = entry(@"Track no", @"%tracknumber%", 40);
        ColumnResolution *gone = resolve(@[stored], @[], @[]);
        checkArray(idsOf(gone.columns), @[@"legacy.Track no"], "unknown");
        CHECK(gone.columns[0].hidden, "not shown");
        ColumnResolution *kept = resolve(@[stored], @[], @[withId(@"custom.t", entry(@"Track no", @"%tracknumber%"))]);
        checkArray(idsOf(kept.columns), @[@"custom.t"], "the user's");
        CHECK(!kept.columns[0].hidden, "shown");
    }
    {
        g_context = "custom-both-named-new-column";
        NSArray<ColumnDefinition *> *catalogue = @[withId(@"custom.a", entry(@"New Column", @"%a%")),
                                                   withId(@"custom.b", entry(@"New Column", @"%b%"))];
        checkArray(idsOf(resolve(@[entry(@"New Column", @"%b%")], @[], catalogue).columns), @[@"custom.b"], "by pattern");
        checkArray(idsOf(resolve(@[entry(@"New Column", @"%b%"), entry(@"New Column", @"%a%")], @[], catalogue).columns),
                   (@[@"custom.b", @"custom.a"]), "each to its own, in layout order");
        // The stale one mustn't take the entry an exact match is about to claim.
        ColumnResolution *r = resolve(@[entry(@"New Column", @"%stale%"), entry(@"New Column", @"%a%")], @[], catalogue);
        checkArray(idsOf(r.columns), (@[@"custom.b", @"custom.a"]), "exact matches claim first");
        CHECK([r.columns[0].pattern isEqualToString:@"%b%"], "the stale one takes what's left");
        CHECK([r.columns[1].pattern isEqualToString:@"%a%"], "the exact one keeps its pattern");
    }
    {
        g_context = "custom-more-visible-than-catalogued";
        // Only by hand. Nothing moves or goes, and a catalogue entry has one column.
        ColumnDefinition *second = entry(@"Mine", @"%mine%", 50);
        ColumnResolution *r = resolve(@[entry(@"Mine", @"%mine%"), second], @[], @[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        checkArray(idsOf(r.columns), (@[@"custom.a", @"legacy.Mine"]), "second has no entry left");
        checkSameLook(r.columns[1], second, "shown as stored");
    }
    {
        g_context = "custom-id-already-claimed";
        // An entry with an id keeps its catalogue entry from one without.
        ColumnResolution *r = resolve(@[entry(@"Mine", @"%stale%"), withId(@"custom.a", entry(@"Mine", @"%mine%"))], @[],
                                      @[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        checkArray(idsOf(r.columns), (@[@"legacy.Mine", @"custom.a"]), "the id holder keeps it");
    }

    // -------------------------------------------------------- entries with an id
    {
        g_context = "id-builtin-stored-fields";
        // Built-ins stay on stored fields, so a template change can't move anyone's pixels.
        ColumnDefinition *stored = withId(@"builtin.title", entry(@"Title", @"%title% (old template)", 77));
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkSameLook(r.columns[0], stored, "stored fields");
        CHECK(!r.needsPersist, "nothing to save");
    }
    {
        g_context = "id-custom-found";
        ColumnDefinition *stored = withId(@"custom.a", entry(@"Old name", @"%old%", 180, ColumnAlignmentLeft, YES));
        ColumnResolution *r = resolve(@[stored], @[], @[withId(@"custom.a", entry(@"New name", @"%new%", 100, ColumnAlignmentRight))]);
        CHECK([r.columns[0].name isEqualToString:@"New name"], "name from the catalogue");
        CHECK([r.columns[0].pattern isEqualToString:@"%new%"], "pattern from the catalogue");
        CHECK_EQ(r.columns[0].alignment, ColumnAlignmentRight, "alignment from the catalogue");
        CHECK_FLOAT_EQ(r.columns[0].width, 180, "width stays with the layout");
        CHECK(r.columns[0].autoResize, "stretch stays with the layout");
        CHECK(r.needsPersist, "changed");
        CHECK(!resolve(r.columns, @[], @[withId(@"custom.a", entry(@"New name", @"%new%", 100, ColumnAlignmentRight))]).needsPersist,
              "and then it's settled");
    }
    {
        g_context = "id-custom-deleted";
        ColumnResolution *r = resolve(@[withId(@"custom.gone", entry(@"Mine", @"%mine%")), entry(@"Title", @"%title%")], @[], @[]);
        checkArray(idsOf(r.columns), @[@"builtin.title"], "dropped");
        CHECK(r.needsPersist, "and saved");
    }
    {
        g_context = "id-custom-catalogue-unreadable";
        ColumnDefinition *stored = withId(@"custom.a", entry(@"Mine", @"%mine%", 180));
        ColumnResolution *r = resolve(@[stored], @[], nil);
        checkArray(idsOf(r.columns), @[@"custom.a"], "kept");
        checkSameLook(r.columns[0], stored, "from stored");
        CHECK(!r.needsPersist, "no persist");
    }
    {
        g_context = "id-sdk-found";
        ColumnDefinition *stored = withId(@"sdk.AAAA", entry(@"Old name", @"%old%", 70, ColumnAlignmentRight));
        ColumnResolution *r = resolve(@[stored], @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 100, ColumnAlignmentLeft))], @[]);
        CHECK([r.columns[0].name isEqualToString:@"Rating"], "name from the provider");
        CHECK([r.columns[0].pattern isEqualToString:@"%rating%"], "pattern from the provider");
        CHECK_EQ(r.columns[0].alignment, ColumnAlignmentRight, "stored alignment");
        CHECK(r.needsPersist, "changed");
    }
    {
        g_context = "id-sdk-provider-gone";
        ColumnDefinition *stored = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 70));
        ColumnResolution *r = resolve(@[entry(@"Title", @"%title%"), stored], @[], @[]);
        checkArray(idsOf(r.columns), (@[@"builtin.title", @"sdk.AAAA"]), "kept, at its position");
        CHECK(r.columns[1].hidden, "hidden");
        CHECK_FLOAT_EQ(r.columns[1].width, 70, "with its width");

        ColumnResolution *back = resolve(@[stored], @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))], @[]);
        CHECK(!back.columns[0].hidden, "comes back when the provider does");
        CHECK(!back.needsPersist, "with nothing to save");
    }
    {
        g_context = "id-sdk-enumeration-incomplete";
        ColumnDefinition *stored = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 70));
        ColumnResolution *r = resolve(@[stored], nil, @[]);
        checkSameLook(r.columns[0], stored, "kept and shown");
        CHECK(!r.needsPersist, "no persist");
    }
    {
        g_context = "id-of-a-later-version";
        ColumnDefinition *stored = withId(@"theme.accent", entry(@"Accent", @"%accent%", 70));
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkArray(idsOf(r.columns), @[@"theme.accent"], "not ours to judge");
        checkSameLook(r.columns[0], stored, "kept and shown");
        CHECK(!r.needsPersist, "no persist");

        // Nor can a bad id cost a column: this one names no catalogue entry at all.
        ColumnResolution *bare = resolve(@[withId(@"custom.", entry(@"Mine", @"%mine%", 70))], @[], @[]);
        CHECK_EQ(bare.columns.count, 1, "kept");
        CHECK(!bare.needsPersist, "no persist");
    }
    {
        g_context = "id-legacy-relinks";
        ColumnDefinition *stored = withId(@"legacy.Ghost", entry(@"Ghost", @"%ghost%", 70));
        ColumnResolution *still = resolve(@[stored], @[], @[]);
        checkArray(idsOf(still.columns), @[@"legacy.Ghost"], "nothing claims it yet");
        CHECK(still.columns[0].hidden, "hidden");
        CHECK(!still.needsPersist, "nothing to save");

        ColumnResolution *provider = resolve(@[stored], @[withId(@"sdk.AAAA", entry(@"Ghost", @"%ghost%"))], @[]);
        checkArray(idsOf(provider.columns), @[@"sdk.AAAA"], "a provider appeared");
        CHECK(!provider.columns[0].hidden, "shown again");
        CHECK(provider.needsPersist, "relinked");

        ColumnResolution *custom = resolve(@[stored], @[], @[withId(@"custom.a", entry(@"Ghost", @"%ghost%"))]);
        checkArray(idsOf(custom.columns), @[@"custom.a"], "a catalogue entry appeared");
        CHECK(custom.needsPersist, "relinked");
    }
    {
        g_context = "id-legacy-builtin-name-stays-shown";
        ColumnDefinition *stored = withId(@"legacy.Date", entry(@"Date", @"%date% edited", 90));
        ColumnResolution *r = resolve(@[stored], @[], @[]);
        checkArray(idsOf(r.columns), @[@"legacy.Date"], "same answer as the first time");
        checkSameLook(r.columns[0], stored, "shown");
        CHECK(!r.needsPersist, "nothing to save");
    }

    // ------------------------------------------------------------ never a guess
    {
        g_context = "undecided-with-catalogue-unreadable";
        // Without the catalogue, only row 1 can be told. The rest wait, as stored and shown.
        NSArray<ColumnDefinition *> *stored = @[entry(@"Title", @"%title%"), entry(@"Date", @"%date% edited"),
                                                entry(@"Mine", @"%mine%", 180), entry(@"Ghost", @"%ghost%")];
        ColumnResolution *r = resolve(stored, @[], nil);
        CHECK(!r.needsPersist, "nothing persists");
        checkArray(idsOf(r.columns), (@[@"builtin.title", @"(none)", @"(none)", @"(none)"]), "only row 1 is sure");
        for (NSUInteger i = 0; i < stored.count; i++) checkSameLook(r.columns[i], stored[i], "as stored and shown");
    }
    {
        g_context = "undecided-with-enumeration-incomplete";
        NSArray<ColumnDefinition *> *stored = @[entry(@"Title", @"%title%"), entry(@"Rating", @"%rating%", 70),
                                                entry(@"Ghost", @"%ghost%")];
        ColumnResolution *r = resolve(stored, nil, @[]);
        CHECK(!r.needsPersist, "nothing persists");
        for (NSUInteger i = 0; i < stored.count; i++) checkSameLook(r.columns[i], stored[i], "as stored and shown");
    }
    {
        g_context = "undecided-with-deletion-pending";
        // Neither a drop nor a repair is saved on incomplete input.
        ColumnResolution *r = resolve(@[withId(@"custom.gone", entry(@"Mine", @"%mine%")),
                                        entry(@"Playing", @"$if(%isplaying%,>,)")], nil, @[]);
        CHECK(!r.needsPersist, "incomplete enumeration: no persist");
    }
    {
        // D19: resolving against a catalogue with no ids never persists, whatever the layout.
        g_context = "d19-catalogue-with-no-ids";
        NSArray<ColumnDefinition *> *noIds = @[entry(@"Mine", @"%mine%"), entry(@"Date", @"[%date%]")];
        NSArray<ColumnDefinition *> *someIds = @[withId(@"custom.a", entry(@"Mine", @"%mine%")), entry(@"Date", @"[%date%]")];
        NSArray<NSArray<ColumnDefinition *> *> *layouts = @[
            @[entry(@"Title", @"%title%")],
            @[entry(@"Mine", @"%mine%")],
            @[entry(@"Mine", @"%stale%")],
            @[entry(@"Date", @"%date%")],
            @[entry(@"Date", @"[%date%]")],
            @[entry(@"Ghost", @"%ghost%")],
            @[entry(@"Playing", @"$if(%isplaying%,>,)")],
            @[withId(@"custom.a", entry(@"Mine", @"%mine%"))],
            @[withId(@"custom.gone", entry(@"Mine", @"%mine%"))],
            @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))],
            realProfileVisible(),
        ];
        for (NSArray<ColumnDefinition *> *layout in layouts) {
            CHECK(!resolve(layout, @[], noIds).needsPersist, "no ids: no persist");
            CHECK(!resolve(layout, @[], someIds).needsPersist, "one entry with no id: no persist");
            NSArray<ColumnDefinition *> *resolved = resolve(layout, @[], noIds).columns;
            for (NSUInteger i = 0; i < resolved.count; i++) {
                if (!layout[i].identifier) CHECK(![resolved[i].identifier hasPrefix:@"custom."], "nothing links to an entry with no id");
            }
        }
        // And the same catalogue with a duplicated id can't be told apart either.
        NSArray<ColumnDefinition *> *twice = @[withId(@"custom.a", entry(@"Mine", @"%mine%")),
                                               withId(@"custom.a", entry(@"Yours", @"%yours%"))];
        CHECK(!resolve(@[entry(@"Mine", @"%mine%")], @[], twice).needsPersist, "duplicate id: no persist");
    }

    // -------------------------------------------------------- whole-layout rules
    {
        g_context = "no-visible-change-rows-1-to-3";
        NSArray<ColumnDefinition *> *stored = @[
            entry(@"Playing", @"", 24, ColumnAlignmentCenter),
            entry(@"Title", @"%title%", 388.25, ColumnAlignmentLeft, YES),
            entry(@"Mine", @"%mine%", 123.5, ColumnAlignmentRight, YES),
            entry(@"Date", @"[%date%]", 90.75, ColumnAlignmentCenter),
            entry(@"Bitrate", @"%bitrate% kbps", 61.125, ColumnAlignmentRight),
            entry(@"Codec", @"%codec% edited", 44, ColumnAlignmentLeft, YES),
        ];
        NSArray<ColumnDefinition *> *catalogue = @[withId(@"custom.a", entry(@"Mine", @"%mine%", 100, ColumnAlignmentRight)),
                                                   withId(@"custom.d", entry(@"Date", @"[%date%]", 100, ColumnAlignmentCenter))];
        ColumnResolution *r = resolve(stored, @[], catalogue);
        checkArray(idsOf(r.columns), (@[@"builtin.playing", @"builtin.title", @"custom.a", @"custom.d",
                                        @"legacy.Bitrate", @"legacy.Codec"]), "ids");
        CHECK_EQ(r.columns.count, stored.count, "nothing added or lost");
        for (NSUInteger i = 0; i < stored.count; i++) checkSameLook(r.columns[i], stored[i], "same look");
    }
    {
        g_context = "idempotent";
        NSArray<ColumnDefinition *> *stored = @[
            entry(@"Playing", @"$if(%isplaying%,>,)", 24, ColumnAlignmentCenter),
            entry(@"Title", @"%title%", 388.25, ColumnAlignmentLeft, YES),
            entry(@"Mine", @"%stale%", 123.5),
            entry(@"Date", @"%date% edited", 90),
            entry(@"Rating", @"%old%", 70),
            entry(@"Ghost", @"%ghost%", 44),
            withId(@"sdk.GONE", entry(@"Lost", @"%lost%", 33)),
            withId(@"custom.gone", entry(@"Deleted", @"%deleted%", 22)),
        ];
        NSArray<ColumnDefinition *> *sdk = @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))];
        NSArray<ColumnDefinition *> *catalogue = @[withId(@"custom.a", entry(@"Mine", @"%mine%", 100, ColumnAlignmentRight))];
        ColumnResolution *once = resolve(stored, sdk, catalogue);
        CHECK(once.needsPersist, "first pass has work");
        ColumnResolution *twice = resolve(once.columns, sdk, catalogue);
        CHECK(!twice.needsPersist, "second pass doesn't");
        checkArray(idsOf(twice.columns), idsOf(once.columns), "same ids");
        ColumnResolution *reloaded = resolve(fromJSON(toJSON(once.columns)), sdk, catalogue);
        CHECK(!reloaded.needsPersist, "nor after saving and loading");
        checkArray(idsOf(reloaded.columns), idsOf(once.columns), "same ids after saving and loading");
        for (NSUInteger i = 0; i < once.columns.count; i++) {
            CHECK_EQ(reloaded.columns[i].hidden, once.columns[i].hidden, "hidden is worked out again the same");
        }
    }
    {
        g_context = "input-untouched";
        ColumnDefinition *stored = entry(@"Mine", @"%stale%", 180);
        NSArray<ColumnDefinition *> *catalogue = @[withId(@"custom.a", entry(@"Mine", @"%new%"))];
        resolve(@[stored], @[], catalogue);
        CHECK([stored.pattern isEqualToString:@"%stale%"], "stored pattern");
        CHECK(stored.identifier == nil, "stored id");
        CHECK_FLOAT_EQ(catalogue[0].width, 100, "catalogue width");
    }
    {
        g_context = "real-profile";
        ColumnResolution *r = resolve(realProfileVisible(),
                                      @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))],
                                      @[withId(@"custom.k", entry(@"kekel", @"22", 100, ColumnAlignmentRight)),
                                        withId(@"custom.d", entry(@"Date", @"[%date%]"))]);
        CHECK(r.needsPersist, "first time");
        checkArray(idsOf(r.columns), realProfileIds(), "eleven built-ins, the visible Date among them");
        NSSet *unique = [NSSet setWithArray:idsOf(r.columns)];
        CHECK_EQ(unique.count, 11, "no two share an id");
        CHECK(![unique containsObject:@"custom.d"], "the catalogue's Date isn't the visible one");
        for (NSUInteger i = 0; i < 11; i++) checkSameLook(r.columns[i], realProfileLoaded()[i], "same look");
    }

    // ------------------------------------------------------------ the codec, here
    {
        g_context = "ids-in-json";
        NSString *json = @"{\"columns\":["
                          "{\"id\":\"builtin.title\",\"name\":\"Title\",\"pattern\":\"%title%\",\"width\":1e9},"
                          "{\"id\":\"sdk.AAAA\",\"name\":\"Rating\",\"pattern\":\"%rating%\",\"width\":-1},"
                          "{\"id\":42,\"name\":\"Wrong\",\"pattern\":\"%a%\",\"width\":50},"
                          "{\"id\":[1],\"name\":\"Wronger\",\"pattern\":\"%b%\",\"width\":50},"
                          "{\"id\":\"\",\"name\":\"Empty\",\"pattern\":\"%c%\",\"width\":50}"
                          "]}";
        NSArray<ColumnDefinition *> *cols = [ColumnDefinition parseColumnsJSON:json];
        CHECK_EQ(cols.count, 5, "all parse");
        CHECK_FLOAT_EQ(cols[0].width, 10000, "huge width with an id is capped");
        CHECK_FLOAT_EQ(cols[1].width, 100, "bad width with an id falls back");
        checkArray(idsOf(cols), (@[@"builtin.title", @"sdk.AAAA", @"(none)", @"(none)", @"(none)"]),
                   "an id of the wrong type or empty is no id");

        ColumnResolution *r = resolve(cols, @[], @[]);
        checkArray(idsOf(r.columns), (@[@"builtin.title", @"sdk.AAAA", @"legacy.Wrong", @"legacy.Wronger", @"legacy.Empty"]),
                   "and goes through the table like any entry with none");
    }
    {
        g_context = "non-finite-width-with-an-id";
        ColumnDefinition *nan = withId(@"builtin.title", entry(@"Title", @"%title%", NAN));
        ColumnDefinition *inf = withId(@"builtin.artist", entry(@"Artist", @"%artist%", INFINITY));
        NSArray<ColumnDefinition *> *cols = fromJSON(toJSON(@[nan, inf]));
        CHECK_FLOAT_EQ(cols[0].width, 100, "NaN written as the default");
        CHECK_FLOAT_EQ(cols[1].width, 100, "Inf written as the default");
        checkArray(idsOf(cols), (@[@"builtin.title", @"builtin.artist"]), "ids survive");
    }
    {
        g_context = "only-id-added";
        ColumnDefinition *c = withId(@"custom.a", entry(@"Mine", @"%mine%", 180, ColumnAlignmentRight, YES));
        c.hidden = YES;
        NSData *data = [[ColumnDefinition columnsToJSON:@[c]] dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *written = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"columns"][0];
        NSSet *keys = [NSSet setWithArray:written.allKeys];
        CHECK([keys isEqualToSet:([NSSet setWithArray:@[@"id", @"name", @"pattern", @"width", @"alignment", @"auto_resize"]])],
              "hidden and kind are runtime only, order is the array's");
    }

    // --------------------------------------------------------------- the runner
    {
        g_context = "run-order";
        FakeStore store = realProfileStore();
        const std::string before = store.values[Vis];
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        CHECK(store.writes == slots({Cat, Bak, Vis}), "catalogue, backup, visible list");
        CHECK(store.values[Bak] == before, "the backup is the old document, byte for byte");

        NSArray<ColumnDefinition *> *catalogue = fromJSON(store.values[Cat]);
        checkArray(idsOf(catalogue), (@[@"custom.uuid-1", @"custom.uuid-2"]), "catalogue ids");
        CHECK([catalogue[0].pattern isEqualToString:@"22"], "catalogue fields kept");
        CHECK_EQ(catalogue[0].alignment, ColumnAlignmentRight, "catalogue alignment kept");
        CHECK([catalogue[1].name isEqualToString:@"Date"], "the custom Date stays in the catalogue");

        NSArray<ColumnDefinition *> *visible = fromJSON(store.values[Vis]);
        checkArray(idsOf(visible), realProfileIds(), "visible ids");
        for (NSUInteger i = 0; i < 11; i++) checkSameLook(visible[i], realProfileLoaded()[i], "same look");

        // The next launch, and the one after: no write at all.
        const std::string settled = store.values[Vis];
        CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "second launch");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK_EQ(store.generated, 2, "generates nothing");
        CHECK(store.values[Vis] == settled, "changes nothing");
    }
    {
        g_context = "run-no-catalogue";
        FakeStore store;
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200)]);
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        CHECK(store.writes == slots({Bak, Vis}), "a missing catalogue is an empty one, with nothing to write");
    }
    {
        g_context = "run-no-layout";
        FakeStore store;
        store.values[Cat] = toJSON(realProfileCatalogue());
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "the catalogue still gets its ids");
        CHECK(store.writes == slots({Cat}), "no layout: nothing to back up");
        CHECK(!store.values.count(Bak), "no backup");
        CHECK(!store.values.count(Vis), "no layout appears");
    }
    {
        g_context = "run-nothing-stored";
        FakeStore store;
        CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "a fresh profile");
        CHECK(store.writes.empty(), "writes nothing");
    }
    {
        g_context = "run-empty-layout";
        FakeStore store;
        store.values[Vis] = "{\"columns\":[]}";
        CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "a real empty list");
        CHECK(store.writes.empty(), "writes nothing");
    }
    {
        g_context = "run-unreadable";
        for (ColumnMigrationSlot slot : {Cat, Bak, Vis}) {
            FakeStore store = realProfileStore();
            const auto before = store.values;
            store.unreadable.insert(slot);
            CHECK_EQ(store.launch(), ColumnMigrationStoppedUnreadable, "stops");
            CHECK(store.writes.empty(), "before any write");
            CHECK(store.values == before, "nothing changed");
            CHECK_EQ(store.generated, 0, "no id made");

            store.fix();
            CHECK_EQ(store.launch(), ColumnMigrationMigrated, "and the next launch does it");
            checkArray(idsOf(fromJSON(store.values[Vis])), realProfileIds(), "all of it");
        }
    }
    {
        g_context = "run-malformed";
        struct Case {
            ColumnMigrationSlot slot;
            const char *json;
            const char *what;
        };
        const Case cases[] = {
            {Cat, "not json", "catalogue not JSON"},
            {Cat, "{", "catalogue truncated"},
            {Cat, "[1,2]", "catalogue not an object"},
            {Cat, "{}", "catalogue with no columns key"},
            {Cat, "{\"columns\":\"nope\"}", "catalogue columns not an array"},
            {Cat, "{\"columns\":[{\"name\":\"NoPattern\"}]}", "catalogue with nothing usable"},
            {Cat, "{\"columns\":[{\"name\":\"Ok\",\"pattern\":\"%a%\"},\"bad\"]}", "catalogue with one bad entry"},
            {Vis, "not json", "layout not JSON"},
            {Vis, "{\"columns\":{}}", "layout columns a dictionary"},
            {Vis, "{\"columns\":[42]}", "layout with nothing usable"},
            {Vis, "{\"columns\":[{\"name\":\"Title\",\"pattern\":\"%title%\"},{\"name\":7}]}", "layout with one bad entry"},
        };
        for (const Case &c : cases) {
            FakeStore store = realProfileStore();
            store.values[c.slot] = c.json;
            const auto before = store.values;
            CHECK_EQ(store.launch(), ColumnMigrationStoppedMalformed, c.what);
            CHECK(store.writes.empty(), c.what);
            CHECK(store.values == before, c.what);
            CHECK_EQ(store.generated, 0, c.what);
        }
    }
    {
        g_context = "run-enumeration-incomplete";
        FakeStore store = realProfileStore();
        const auto before = store.values;
        CHECK_EQ(store.launch(nil), ColumnMigrationStoppedSDKIncomplete, "stops");
        CHECK(store.writes.empty(), "before any write");
        CHECK(store.values == before, "nothing changed");
    }
    {
        g_context = "run-catalogue-write-fails";
        // Said no, or said yes and didn't store it, or stored something else.
        for (int how = 0; how < 3; how++) {
            FakeStore store = realProfileStore();
            const std::string visible = store.values[Vis];
            (how == 0 ? store.refused : how == 1 ? store.dropped : store.garbled).insert(Cat);
            CHECK_EQ(store.launch(), ColumnMigrationStoppedCatalogueWrite, "stops");
            CHECK(store.writes == slots({Cat}), "at the catalogue");
            CHECK(!store.values.count(Bak), "no backup");
            CHECK(store.values[Vis] == visible, "the layout isn't touched");

            if (how == 2) store.values[Cat] = toJSON(realProfileCatalogue());  // the bad write, by hand
            store.fix();
            CHECK_EQ(store.launch(), ColumnMigrationMigrated, "and the next launch does it");
            CHECK(store.writes == slots({Cat, Bak, Vis}), "all of it");
        }
    }
    {
        g_context = "run-backup-write-fails";
        for (int how = 0; how < 3; how++) {
            FakeStore store = realProfileStore();
            const std::string visible = store.values[Vis];
            (how == 0 ? store.refused : how == 1 ? store.dropped : store.garbled).insert(Bak);
            CHECK_EQ(store.launch(), ColumnMigrationStoppedBackupWrite, "stops");
            CHECK(store.writes == slots({Cat, Bak}), "at the backup");
            CHECK(store.values[Vis] == visible, "the layout isn't touched");
            const std::string catalogue = store.values[Cat];

            if (how == 2) store.values.erase(Bak);  // the bad write, by hand
            store.fix();
            CHECK_EQ(store.launch(), ColumnMigrationMigrated, "and the next launch does it");
            CHECK(store.writes == slots({Bak, Vis}), "from where it stopped");
            CHECK(store.values[Cat] == catalogue, "the same catalogue ids");
            CHECK(store.values[Bak] == visible, "and the backup is right");
        }
    }
    {
        g_context = "run-visible-write-fails";
        for (int how = 0; how < 2; how++) {
            FakeStore store = realProfileStore();
            const std::string visible = store.values[Vis];
            (how == 0 ? store.refused : store.dropped).insert(Vis);
            CHECK_EQ(store.launch(), ColumnMigrationStoppedVisibleWrite, "stops");
            CHECK(store.writes == slots({Cat, Bak, Vis}), "at the layout");
            CHECK(store.values[Vis] == visible, "the old layout is still there");
            CHECK(store.values[Bak] == visible, "and the backup holds it");

            store.fix();
            CHECK_EQ(store.launch(), ColumnMigrationMigrated, "and the next launch does it");
            CHECK(store.writes == slots({Vis}), "from where it stopped");
            CHECK(store.values[Bak] == visible, "the backup isn't written twice");
            checkArray(idsOf(fromJSON(store.values[Vis])), realProfileIds(), "all of it");
        }
    }
    {
        g_context = "run-visible-write-garbled";
        // The one case that can't be undone here, because a write is what went wrong. It
        // stops, and the backup is the way back.
        FakeStore store = realProfileStore();
        const std::string visible = store.values[Vis];
        store.garbled.insert(Vis);
        CHECK_EQ(store.launch(), ColumnMigrationStoppedVisibleWrite, "stops");
        CHECK(store.values[Bak] == visible, "the backup holds the layout");
        store.fix();
        CHECK_EQ(store.launch(), ColumnMigrationStoppedMalformed, "the next launch writes nothing over it");
        CHECK(store.writes.empty(), "nothing");
    }
    {
        g_context = "run-restart-after-each-write";
        FakeStore uninterrupted = realProfileStore();
        uninterrupted.launch();
        for (int writes = 1; writes <= 3; writes++) {
            FakeStore store = realProfileStore();
            store.writesUntilDeath = writes;
            store.launch();
            CHECK_EQ(store.generated, 2, "ids made once");
            store.fix();
            ColumnMigrationOutcome second = store.launch();
            CHECK_EQ(second, writes == 3 ? ColumnMigrationNothingToDo : ColumnMigrationMigrated, "the rest");
            CHECK_EQ(store.generated, 2, "and no new ids");
            CHECK(store.values == uninterrupted.values, "the same end state as with no restart");
            CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "and then settled");
        }
    }
    {
        g_context = "run-backup-only-once";
        FakeStore store = realProfileStore();
        store.values[Bak] = "the first backup";
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        CHECK(store.writes == slots({Cat, Vis}), "no second backup");
        CHECK(store.values[Bak] == "the first backup", "the first one stays");
    }
    {
        g_context = "run-missing-catalogue-with-custom-ids";
        // Ids are only ever handed out by a stored catalogue, and an emptied one is stored
        // as an empty list. So its key being gone isn't the user deleting anything.
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%")), withId(@"builtin.title", entry(@"Title", @"%title%"))]);
        const std::string visible = store.values[Vis];
        CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "nothing to do");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Vis] == visible, "the column stays");
    }
    {
        g_context = "run-catalogue-entry-really-deleted";
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%")), withId(@"builtin.title", entry(@"Title", @"%title%"))]);
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "saves the drop");
        checkArray(idsOf(fromJSON(store.values[Vis])), @[@"builtin.title"], "dropped");
    }
    {
        g_context = "run-never-writes-an-empty-layout";
        // 1.6.x treats an empty list as nothing stored, and takes the defaults.
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        const std::string visible = store.values[Vis];
        CHECK_EQ(store.launch(), ColumnMigrationStoppedWouldEmpty, "stops");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Vis] == visible, "the layout stays");
    }
    {
        g_context = "run-mixed-layout";
        // Added from the menu before the ids existed, or by an older build.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%")), entry(@"New Column", @"%field%")]);
        store.values[Vis] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%")),
                                     withId(@"custom.a", entry(@"Mine", @"%mine%")),
                                     entry(@"New Column", @"%field%")]);
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.a", @"custom.uuid-1"]), "existing id kept, new one given");
        checkArray(idsOf(fromJSON(store.values[Vis])), (@[@"builtin.title", @"custom.a", @"custom.uuid-1"]), "linked");
    }
    {
        g_context = "run-sdk-columns";
        FakeStore store;
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%"), entry(@"Rating", @"%rating%", 70)]);
        NSArray<ColumnDefinition *> *sdk = @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))];
        CHECK_EQ(store.launch(sdk), ColumnMigrationMigrated, "migrates");
        checkArray(idsOf(fromJSON(store.values[Vis])), (@[@"builtin.title", @"sdk.AAAA"]), "ids");
        CHECK_EQ(store.launch(sdk), ColumnMigrationNothingToDo, "settled");
        // A provider that isn't there next time doesn't cost the column.
        CHECK_EQ(store.launch(@[]), ColumnMigrationNothingToDo, "provider gone: nothing to save");
        checkArray(idsOf(fromJSON(store.values[Vis])), (@[@"builtin.title", @"sdk.AAAA"]), "the column stays");
    }
    {
        g_context = "run-catalogue-unique-ids";
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"New Column", @"%a%"), entry(@"New Column", @"%b%"), entry(@"New Column", @"%a%")]);
        store.launch();
        NSSet *unique = [NSSet setWithArray:idsOf(fromJSON(store.values[Cat]))];
        CHECK_EQ(unique.count, 3, "same name, same pattern, different ids");
    }
    {
        g_context = "run-catalogue-bad-ids";
        // A duplicate id, or one that's no custom id, can't link anything.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"One", @"%a%")), withId(@"custom.a", entry(@"Two", @"%b%")),
                                     withId(@"builtin.title", entry(@"Three", @"%c%"))]);
        store.launch();
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.a", @"custom.uuid-1", @"custom.uuid-2"]), "the first keeps it");
    }

    // ------------------------------------------------- the loader: what's stored
    {
        g_context = "load-missing";
        FakeStore store;
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults");
        CHECK(load.persistable, "persistable: there's nothing to lose");
        CHECK(!load.needsPersist, "no write of its own");
        CHECK_EQ(load.visibleState, ColumnDocumentMissing, "state");
        CHECK_EQ(load.catalogueState, ColumnDocumentMissing, "state");
        CHECK(store.writes.empty(), "writes nothing");
    }
    {
        g_context = "load-empty-list";
        // 1.6.x takes one for nothing stored too. Not corrupt: no copy.
        FakeStore store;
        store.values[Vis] = "{\"columns\":[]}";
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults");
        CHECK(load.persistable, "persistable");
        CHECK(!load.needsPersist, "no write of its own");
        CHECK_EQ(load.visibleState, ColumnDocumentWhole, "not corrupt");
        CHECK(store.writes.empty(), "writes nothing");
    }
    {
        g_context = "load-corrupt";
        for (const char *blob : kCorruptDocuments) {
            FakeStore store;
            store.values[Vis] = blob;
            ColumnLayoutLoad *load = store.load();
            checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults");
            CHECK(load.persistable, "persistable: the old one is safe now");
            CHECK(!load.needsPersist, "no write of its own");
            CHECK_EQ(load.visibleState, ColumnDocumentCopiedAside, "state");
            CHECK(store.writes == slots({VisAside}), "the copy is the only write");
            CHECK(store.values[VisAside] == blob, "byte for byte");
            CHECK(store.values[Vis] == blob, "the document itself isn't touched");

            // Every panel and every launch comes through here until something's saved.
            store.load();
            CHECK(store.writes.empty(), "no second write of the same copy");
        }
    }
    {
        g_context = "load-corrupt-newer-blob";
        FakeStore store;
        store.values[Vis] = "first";
        store.load();
        store.values[Vis] = "second";
        ColumnLayoutLoad *load = store.load();
        CHECK(load.persistable, "persistable");
        CHECK(store.values[VisAside] == "second", "the newest");
    }
    {
        g_context = "load-corrupt-copy-fails";
        // If it can't be kept, it can't be replaced.
        std::vector<std::function<void(FakeStore &)>> failures = {
            [](FakeStore &s) { s.refused.insert(VisAside); },
            [](FakeStore &s) { s.dropped.insert(VisAside); },
            [](FakeStore &s) { s.garbled.insert(VisAside); },
            [](FakeStore &s) { s.unreadable.insert(VisAside); },
        };
        for (const auto &failure : failures) {
            FakeStore store;
            store.values[Vis] = "not json at all";
            failure(store);
            ColumnLayoutLoad *load = store.load();
            checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults");
            CHECK(!load.persistable, "not persistable");
            CHECK(!load.needsPersist, "no write of its own");
            CHECK_EQ(load.visibleState, ColumnDocumentCopyFailed, "state");
            CHECK(store.values[Vis] == "not json at all", "the document stays");

            // It's retried, and a later save goes through.
            store.fix();
            ColumnLayoutLoad *again = store.load();
            CHECK(again.persistable, "persistable once the copy works");
            CHECK(store.values[VisAside] == "not json at all", "copied");
        }
    }
    {
        g_context = "load-unreadable";
        FakeStore store = realProfileStore();
        store.launch();
        const std::string visible = store.values[Vis];
        store.unreadable.insert(Vis);
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults, for now");
        CHECK(!load.persistable, "not persistable: a next drag mustn't overwrite the real layout");
        CHECK(!load.needsPersist, "no write of its own");
        CHECK_EQ(load.visibleState, ColumnDocumentUnreadable, "state");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Vis] == visible, "the layout stays");

        store.fix();
        ColumnLayoutLoad *again = store.load();
        checkArray(idsOf(again.columns), realProfileIds(), "the real one once it can be read");
        CHECK(again.persistable, "persistable again");
    }
    {
        g_context = "load-part-of-a-document";
        // Keep what can be shown, and the rest of it aside. Nothing's written over it unasked.
        FakeStore store;
        store.values[Vis] = kPartDocument;
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), @[@"builtin.title"], "what can be used");
        CHECK_FLOAT_EQ(load.columns[0].width, 321, "not the defaults");
        CHECK(load.persistable, "persistable");
        CHECK(!load.needsPersist, "no write of its own");
        CHECK_EQ(load.visibleState, ColumnDocumentCopiedAside, "state");
        CHECK(store.writes == slots({VisAside}), "the copy is the only write");
        CHECK(store.values[VisAside] == kPartDocument, "all of it");
        CHECK(store.values[Vis] == kPartDocument, "the document itself isn't touched");

        FakeStore refused;
        refused.values[Vis] = kPartDocument;
        refused.refused.insert(VisAside);
        ColumnLayoutLoad *kept = refused.load();
        checkArray(idsOf(kept.columns), @[@"builtin.title"], "still shown");
        CHECK(!kept.persistable, "a save would lose the entry");
    }

    // ------------------------------------------------- the loader: by id, not by name
    {
        g_context = "load-settled-writes-nothing";
        FakeStore store = realProfileStore();
        store.launch();
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), realProfileIds(), "the same ids");
        CHECK(!load.needsPersist, "nothing to repair");
        CHECK(load.persistable, "persistable");
        CHECK_EQ(load.visibleState, ColumnDocumentWhole, "state");
        CHECK(store.writes.empty(), "writes nothing");
    }
    {
        g_context = "load-no-visible-change";
        // What's on screen after the first launch is what was there before it.
        FakeStore store = realProfileStore();
        store.launch();
        NSArray<ColumnDefinition *> *before = realProfileLoaded();
        ColumnLayoutLoad *load = store.load();
        CHECK_EQ(load.columns.count, before.count, "as many");
        for (NSUInteger i = 0; i < before.count; i++) checkSameLook(load.columns[i], before[i], "looks the same");
    }
    {
        g_context = "load-two-same-named-second-visible";
        // The by-name loader took the first entry's pattern, and the migration put the
        // second's back: a rewrite each way per launch.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Dup", @"%first%"), entry(@"Dup", @"%second%")]);
        store.values[Vis] = toJSON(@[entry(@"Dup", @"%second%", 180)]);
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        NSString *secondId = fromJSON(store.values[Cat])[1].identifier;
        const std::string visible = store.values[Vis];

        for (int launch = 0; launch < 3; launch++) {
            CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "the migration has nothing to do");
            ColumnLayoutLoad *load = store.load();
            checkArray(idsOf(load.columns), @[secondId], "the second stays the second");
            CHECK([load.columns[0].pattern isEqualToString:@"%second%"], "with its pattern");
            CHECK(!load.needsPersist, "the loader has nothing to do");
            CHECK(store.writes.empty(), "nobody writes");
            CHECK(store.values[Vis] == visible, "no rewrite");
        }
    }
    {
        g_context = "load-date-collision";
        // Both Dates toggled on, then an edit of the custom one reaches that one only.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.d", entry(@"Date", @"[%date%]"))]);
        store.values[Vis] = toJSON(@[withId(@"builtin.date", entry(@"Date", @"%date%", 80)),
                                     withId(@"custom.d", entry(@"Date", @"[%date%]", 90))]);
        CHECK(!store.load().needsPersist, "settled");

        store.values[Cat] = toJSON(@[withId(@"custom.d", entry(@"Date", @"[%date% edited]", 100, ColumnAlignmentRight))]);
        ColumnLayoutLoad *load = store.load();
        CHECK([load.columns[0].pattern isEqualToString:@"%date%"], "the built-in stays");
        CHECK_EQ(load.columns[0].alignment, ColumnAlignmentLeft, "the built-in stays");
        CHECK([load.columns[1].pattern isEqualToString:@"[%date% edited]"], "the custom one follows");
        CHECK_EQ(load.columns[1].alignment, ColumnAlignmentRight, "the custom one follows");
        CHECK_FLOAT_EQ(load.columns[1].width, 90, "its width stays with the layout");
        CHECK(load.needsPersist, "worth saving");
    }
    {
        g_context = "load-catalogue-edits";
        NSArray<ColumnDefinition *> *stored = @[withId(@"builtin.title", entry(@"Title", @"%title%")),
                                                withId(@"custom.a", entry(@"Mine", @"%mine%", 180, ColumnAlignmentLeft, YES))];
        struct Edit {
            ColumnDefinition *entry;
            const char *what;
        } edits[] = {
            {withId(@"custom.a", entry(@"Renamed", @"%mine%")), "rename"},
            {withId(@"custom.a", entry(@"Mine", @"%new%")), "pattern"},
            {withId(@"custom.a", entry(@"Mine", @"%mine%", 100, ColumnAlignmentCenter)), "alignment"},
        };
        for (const Edit &edit : edits) {
            FakeStore store;
            store.values[Cat] = toJSON(@[edit.entry]);
            store.values[Vis] = toJSON(stored);
            ColumnLayoutLoad *load = store.load();
            CHECK([load.columns[1].name isEqualToString:edit.entry.name], edit.what);
            CHECK([load.columns[1].pattern isEqualToString:edit.entry.pattern], edit.what);
            CHECK_EQ(load.columns[1].alignment, edit.entry.alignment, edit.what);
            CHECK_FLOAT_EQ(load.columns[1].width, 180, "width stays with the layout");
            CHECK(load.columns[1].autoResize, "stretch stays with the layout");
            CHECK(load.needsPersist, "worth saving");
            CHECK(store.writes.empty(), "the owner of the layout saves, not the loader");

            CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "saved");
            CHECK(!store.load().needsPersist, "and then it's settled");
        }
    }
    {
        g_context = "load-catalogue-entry-deleted";
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Vis] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%")), withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), @[@"builtin.title"], "gone at once");
        CHECK(load.needsPersist, "worth saving");
    }
    {
        g_context = "load-everything-deleted";
        // An empty layout isn't written: 1.6.x and this loader both take one for nothing stored.
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults");
        CHECK(!load.needsPersist, "no empty layout written");
        CHECK(load.persistable, "persistable");
    }
    {
        g_context = "load-nothing-left-to-show";
        // Every column there is, is hidden. A panel with nothing in it isn't what the table says.
        NSArray<ColumnDefinition *> *provider = @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))];
        struct Row {
            const char *what;
            std::string catalogue;
            NSArray<ColumnDefinition *> *stored;
        };
        const Row rows[] = {
            {"its provider's away", "", @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77))]},
            {"nothing claims it", "", @[entry(@"Ghost", @"%ghost%", 60)]},
            {"one deleted, one away", "{\"columns\":[]}",
             @[withId(@"custom.a", entry(@"Mine", @"%mine%")), withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77))]},
        };
        for (const Row &row : rows) {
            g_context = std::string("load-nothing-left-to-show: ") + row.what;
            FakeStore store;
            if (!row.catalogue.empty()) store.values[Cat] = row.catalogue;
            store.values[Vis] = toJSON(row.stored);
            const std::string before = store.values[Vis];

            ColumnLayoutLoad *load = store.load();
            checkArray(idsOf(load.columns), idsOf(defaultLayout()), "the defaults");
            CHECK(!load.needsPersist, "no repair to save");
            CHECK(load.persistable, "a user's edit can still be saved");
            CHECK(store.writes.empty(), "writes nothing");
            CHECK(store.values[Vis] == before, "what's stored stays");
        }

        // So what's away is still there when it's back, as long as nobody has saved over it.
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77))]);
        store.load(@[]);
        ColumnLayoutLoad *back = store.load(provider);
        checkArray(idsOf(back.columns), @[@"sdk.AAAA"], "the provider's back");
        CHECK(!back.columns[0].hidden, "shown");
        CHECK_FLOAT_EQ(back.columns[0].width, 77, "at its width");
    }
    {
        g_context = "load-provider-gone-and-back";
        NSArray<ColumnDefinition *> *provider = @[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"))];
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%", 300)),
                                     withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77, ColumnAlignmentRight)),
                                     withId(@"builtin.duration", entry(@"Duration", @"%length%", 50))]);

        ColumnLayoutLoad *gone = store.load(@[]);
        checkArray(idsOf(gone.columns), (@[@"builtin.title", @"sdk.AAAA", @"builtin.duration"]), "still in the layout");
        CHECK(gone.columns[1].hidden, "not shown");
        checkArray(idsOf([ColumnDefinition shownColumns:gone.columns]), (@[@"builtin.title", @"builtin.duration"]), "the other two are");
        CHECK(!gone.needsPersist, "nothing to save");

        // A user's save while it's away keeps it in the document.
        gone.columns[0].width = 333;
        CHECK_EQ(store.saveLayout(gone.columns), ColumnMigrationSaved, "saved");

        ColumnLayoutLoad *back = store.load(provider);
        checkArray(idsOf(back.columns), (@[@"builtin.title", @"sdk.AAAA", @"builtin.duration"]), "same position");
        CHECK(!back.columns[1].hidden, "shown again");
        CHECK_FLOAT_EQ(back.columns[1].width, 77, "same width");
        CHECK_EQ(back.columns[1].alignment, ColumnAlignmentRight, "same alignment");
        CHECK_FLOAT_EQ(back.columns[0].width, 333, "and what was saved meanwhile");
        CHECK(!back.needsPersist, "nothing to save");
    }
    {
        g_context = "load-enumeration-incomplete";
        // sdk nil: nothing can be called gone, and nothing's saved.
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77)), entry(@"Ghost", @"%ghost%", 60)]);
        ColumnLayoutLoad *load = store.load(nil);
        CHECK(!load.columns[0].hidden, "not hidden");
        CHECK(!load.columns[1].hidden, "not hidden");
        CHECK(!load.needsPersist, "nothing saved on it");
        CHECK(load.persistable, "a user's edit is still fine: every entry stays");
    }
    {
        g_context = "load-catalogue-unreadable";
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%new%"))]);
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);
        const std::string visible = store.values[Vis];
        store.unreadable.insert(Cat);
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), @[@"custom.a"], "not taken for deleted");
        CHECK([load.columns[0].pattern isEqualToString:@"%mine%"], "as stored");
        CHECK(!load.needsPersist, "nothing saved on it");
        CHECK(load.persistable, "the layout itself was read");
        CHECK_EQ(load.catalogueState, ColumnDocumentUnreadable, "state");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Vis] == visible, "the layout stays");
    }
    {
        g_context = "load-catalogue-malformed";
        for (const char *blob : kCorruptDocuments) {
            FakeStore store;
            store.values[Cat] = blob;
            store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);
            const std::string visible = store.values[Vis];
            ColumnLayoutLoad *load = store.load();
            checkArray(idsOf(load.columns), @[@"custom.a"], "not taken for deleted");
            CHECK(!load.needsPersist, "nothing saved on it");
            CHECK_EQ(load.catalogueState, ColumnDocumentCopiedAside, "state");
            CHECK(store.writes == slots({CatAside}), "the copy is the only write");
            CHECK(store.values[CatAside] == blob, "byte for byte");
            CHECK(store.values[Cat] == blob, "the catalogue itself isn't touched");
            CHECK(store.values[Vis] == visible, "nor the layout");
        }
    }
    {
        g_context = "load-catalogue-copy-fails";
        FakeStore store;
        store.values[Cat] = "not json at all";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);
        store.refused.insert(CatAside);
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), @[@"custom.a"], "the layout still loads");
        CHECK(load.persistable, "and is the layout's own business");
        CHECK_EQ(load.catalogueState, ColumnDocumentCopyFailed, "state");
    }
    {
        g_context = "load-catalogue-missing-with-custom-ids";
        // As in the runner: an emptied catalogue is stored as an empty list.
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), @[@"custom.a"], "not taken for deleted");
        CHECK(!load.needsPersist, "nothing saved on it");
    }
    {
        g_context = "load-catalogue-with-no-ids";
        // The migration hasn't got that far. D19: resolving against this never persists.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%new%")]);
        store.values[Vis] = toJSON(@[entry(@"Mine", @"%mine%", 180)]);
        ColumnLayoutLoad *load = store.load();
        CHECK([load.columns[0].pattern isEqualToString:@"%mine%"], "as stored");
        CHECK(!load.needsPersist, "nothing saved on it");
    }

    {
        g_context = "reload-what-a-live-layout-takes";
        const std::string layout = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%", 321))]);
        struct Row {
            const char *what;
            const char *visible;
            bool visibleFails;
            bool catalogueFails;
            bool copyFails;
            bool replaces;
            bool persistable;
        };
        const Row rows[] = {
            {"whole", layout.c_str(), false, false, false, true, true},
            {"nothing stored", nullptr, false, false, false, true, true},
            {"malformed, copied aside", "not json at all", false, false, false, true, true},
            {"malformed, copy failed", "not json at all", false, false, true, true, false},
            {"catalogue unreadable: the layout itself was read", layout.c_str(), false, true, false, true, true},
            {"unreadable", layout.c_str(), true, false, false, false, false},
        };
        for (const Row &row : rows) {
            g_context = std::string("reload-what-a-live-layout-takes: ") + row.what;
            FakeStore store;
            if (row.visible) store.values[Vis] = row.visible;
            if (row.visibleFails) store.unreadable.insert(Vis);
            if (row.catalogueFails) store.unreadable.insert(Cat);
            if (row.copyFails) store.refused.insert(VisAside);
            ColumnLayoutLoad *load = store.load();
            CHECK_EQ(load.replacesLiveLayout, row.replaces, "replaces");
            CHECK_EQ(load.persistable, row.persistable, "persistable");
        }
    }
    {
        g_context = "reload-after-a-failed-read";
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%", 321))]);
        store.unreadable.insert(Vis);
        ColumnLayoutLoad *failed = store.load();
        CHECK(!failed.replacesLiveLayout, "a panel with a layout keeps it");
        checkArray(idsOf(failed.columns), idsOf(defaultLayout()), "the defaults are for one with none");

        store.fix();
        ColumnLayoutLoad *next = store.load();
        CHECK(next.replacesLiveLayout, "the next read that works");
        checkArray(idsOf(next.columns), @[@"builtin.title"], "brings what's stored");
    }

    // ------------------------------------------------------ saving the layout
    {
        g_context = "save-layout";
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%", 200))]);
        NSArray<ColumnDefinition *> *columns = @[withId(@"builtin.title", entry(@"Title", @"%title%", 222))];
        CHECK_EQ(store.saveLayout(columns), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Vis}), "the layout only: it has ids, so no backup is owed");
        CHECK(store.values[Vis] == toJSON(columns), "written");
        CHECK(!store.values.count(Bak), "no backup");
    }
    {
        g_context = "save-layout-nothing-stored";
        FakeStore store;
        CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Vis}), "nothing to back up");
    }
    {
        g_context = "save-layout-backup-owed";
        // The migration stopped, so this is the first write of ids into an old document.
        // Its order still holds: backup, confirmed, then layout.
        FakeStore store;
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200)]);
        const std::string old = store.values[Vis];
        NSArray<ColumnDefinition *> *columns = @[withId(@"builtin.title", entry(@"Title", @"%title%", 222))];
        CHECK_EQ(store.saveLayout(columns), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Bak, Vis}), "in order");
        CHECK(store.values[Bak] == old, "the old document");

        CHECK_EQ(store.saveLayout(columns), ColumnMigrationSaved, "saved again");
        CHECK(store.writes == slots({Vis}), "only once");
        CHECK(store.values[Bak] == old, "the first one stays");
    }
    {
        g_context = "save-layout-backup-already-there";
        FakeStore store;
        store.values[Bak] = "the first backup";
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200)]);
        CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Vis}), "no second backup");
        CHECK(store.values[Bak] == "the first backup", "the first one stays");
    }
    {
        g_context = "save-layout-backup-fails";
        std::vector<std::function<void(FakeStore &)>> failures = {
            [](FakeStore &s) { s.refused.insert(Bak); },
            [](FakeStore &s) { s.dropped.insert(Bak); },
            [](FakeStore &s) { s.garbled.insert(Bak); },
        };
        for (const auto &failure : failures) {
            FakeStore store;
            store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200)]);
            const std::string old = store.values[Vis];
            failure(store);
            CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationStoppedBackupWrite, "stops");
            CHECK(store.values[Vis] == old, "the layout stays");
        }
    }
    {
        g_context = "save-layout-after-a-stopped-migration";
        // The loader's repair goes the same way as a user's save, so a migration stopped
        // at its backup can't be got round by the next load.
        FakeStore store = realProfileStore();
        store.refused.insert(Bak);
        CHECK_EQ(store.launch(), ColumnMigrationStoppedBackupWrite, "stops");
        const std::string old = store.values[Vis];
        ColumnLayoutLoad *load = store.load();
        CHECK(load.needsPersist, "the loader would give it ids");
        CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationStoppedBackupWrite, "stopped again");
        CHECK(store.values[Vis] == old, "the layout stays");
    }
    {
        g_context = "save-layout-unreadable";
        FakeStore store;
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200)]);
        const std::string old = store.values[Vis];
        store.unreadable.insert(Vis);
        CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationStoppedUnreadable, "layout unreadable");
        CHECK(store.writes.empty(), "writes nothing");
        store.fix();
        store.unreadable.insert(Bak);
        CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationStoppedUnreadable, "backup unreadable");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Vis] == old, "the layout stays");
    }
    {
        g_context = "save-layout-write-fails";
        FakeStore store;
        store.values[Vis] = toJSON(defaultLayout());
        store.refused.insert(Vis);
        CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationStoppedVisibleWrite, "refused");
        store.fix();
        store.garbled.insert(Vis);
        CHECK_EQ(store.saveLayout(defaultLayout()), ColumnMigrationStoppedVisibleWrite, "read back differs");
    }
    {
        g_context = "save-layout-over-a-copied-corrupt-document";
        for (const char *blob : kCorruptDocuments) {
            FakeStore store;
            store.values[Vis] = blob;
            ColumnLayoutLoad *load = store.load();
            CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "saved");
            CHECK(store.writes == slots({Vis}), "corrupt isn't what the backup is for");
            CHECK(store.values[VisAside] == blob, "the old one's still there");
            checkArray(idsOf(store.load().columns), idsOf(defaultLayout()), "and the new one reads");
        }
    }
    {
        g_context = "save-layout-with-nothing-shown";
        // An empty list reads back as nothing stored and only hidden columns as a blank panel,
        // so neither is written, and neither is the backup that would come with it.
        auto away = [](NSString *identifier) {
            ColumnDefinition *column = withId(identifier, entry(@"Away", @"%away%", 77));
            column.hidden = YES;
            return column;
        };
        ColumnDefinition *shown = withId(@"builtin.title", entry(@"Title", @"%title%", 222));
        struct Row {
            const char *what;
            NSArray<ColumnDefinition *> *columns;
            ColumnMigrationOutcome outcome;
        };
        const Row rows[] = {
            {"empty", @[], ColumnMigrationStoppedWouldEmpty},
            {"one hidden", @[away(@"sdk.AAAA")], ColumnMigrationStoppedWouldEmpty},
            {"only hidden", @[away(@"sdk.AAAA"), away(@"sdk.BBBB")], ColumnMigrationStoppedWouldEmpty},
            {"one shown", @[shown], ColumnMigrationSaved},
            {"one shown, one hidden", @[away(@"sdk.AAAA"), shown], ColumnMigrationSaved},
        };
        for (const Row &row : rows) {
            g_context = std::string("save-layout-with-nothing-shown: ") + row.what;
            FakeStore store;
            store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200)]);
            const std::string before = store.values[Vis];
            CHECK_EQ(store.saveLayout(row.columns), row.outcome, "outcome");
            if (row.outcome == ColumnMigrationSaved) {
                CHECK(store.values[Vis] == toJSON(row.columns), "written");
            } else {
                CHECK(store.writes.empty(), "writes nothing");
                CHECK(store.values[Vis] == before, "the layout stays");
            }
        }
    }
    {
        g_context = "save-layout-keeps-hidden";
        FakeStore store;
        NSArray<ColumnDefinition *> *columns = @[withId(@"builtin.title", entry(@"Title", @"%title%")),
                                                 withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77))];
        columns[1].hidden = YES;
        store.saveLayout(columns);
        checkArray(idsOf(fromJSON(store.values[Vis])), (@[@"builtin.title", @"sdk.AAAA"]), "both in the document");
        CHECK(store.values[Vis].find("hidden") == std::string::npos, "and hidden isn't");
    }

    // ------------------------------------------------------- saving the catalogue
    {
        g_context = "save-catalogue";
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        NSArray<ColumnDefinition *> *columns = @[withId(@"custom.a", entry(@"Mine", @"%new%"))];
        ColumnDocumentState prior = ColumnDocumentMissing;
        CHECK_EQ(store.saveCatalogue(columns, &prior), ColumnMigrationSaved, "saved");
        CHECK_EQ(prior, ColumnDocumentWhole, "what it replaced");
        CHECK(store.writes == slots({Cat}), "the catalogue only");
        CHECK(store.values[Cat] == toJSON(columns), "written");
    }
    {
        g_context = "save-catalogue-empty-list";
        // A real empty list is a document, unlike an empty string, which is the delete idiom.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        CHECK_EQ(store.saveCatalogue(@[]), ColumnMigrationSaved, "saved");
        checkArray(idsOf(fromJSON(store.values[Cat])), @[], "empty");
    }
    {
        g_context = "save-catalogue-gives-ids";
        // Only reachable with the migration stopped, but one entry with no id leaves the
        // whole catalogue unlinkable.
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Vis] = toJSON(@[withId(@"custom.held", entry(@"Held", @"%held%"))]);
        CHECK_EQ(store.saveCatalogue(@[entry(@"Held", @"%held%"), entry(@"Other", @"%other%")]), ColumnMigrationSaved, "saved");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.held", @"custom.uuid-1"]), "the layout's first, then a new one");
    }
    {
        g_context = "save-catalogue-unreadable";
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        const std::string catalogue = store.values[Cat];
        store.unreadable.insert(Cat);
        ColumnDocumentState prior = ColumnDocumentMissing;
        CHECK_EQ(store.saveCatalogue(@[], &prior), ColumnMigrationStoppedUnreadable, "refused");
        CHECK_EQ(prior, ColumnDocumentUnreadable, "says why");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Cat] == catalogue, "the catalogue stays");
    }
    {
        g_context = "save-catalogue-over-malformed";
        // No dead end: it's copied aside, then saved.
        for (const char *blob : kCorruptDocuments) {
            FakeStore store;
            store.values[Cat] = blob;
            ColumnDocumentState prior = ColumnDocumentMissing;
            NSArray<ColumnDefinition *> *columns = @[withId(@"custom.new", entry(@"New Column", @"%field%"))];
            CHECK_EQ(store.saveCatalogue(columns, &prior), ColumnMigrationSaved, "saved");
            CHECK_EQ(prior, ColumnDocumentCopiedAside, "what it replaced");
            CHECK(store.writes == slots({CatAside, Cat}), "the copy first");
            CHECK(store.values[CatAside] == blob, "byte for byte");
            checkArray(idsOf(fromJSON(store.values[Cat])), @[@"custom.new"], "and the new one reads");
        }
    }
    {
        g_context = "save-catalogue-over-malformed-copy-fails";
        std::vector<std::function<void(FakeStore &)>> failures = {
            [](FakeStore &s) { s.refused.insert(CatAside); },
            [](FakeStore &s) { s.dropped.insert(CatAside); },
            [](FakeStore &s) { s.garbled.insert(CatAside); },
        };
        for (const auto &failure : failures) {
            FakeStore store;
            store.values[Cat] = "not json at all";
            failure(store);
            ColumnDocumentState prior = ColumnDocumentMissing;
            CHECK_EQ(store.saveCatalogue(@[], &prior), ColumnMigrationStoppedCopyAside, "refused");
            CHECK_EQ(prior, ColumnDocumentCopyFailed, "says why");
            CHECK(store.values[Cat] == "not json at all", "the catalogue stays");
        }
    }
    {
        g_context = "save-catalogue-part-of-a-document";
        FakeStore store;
        store.values[Cat] = kPartDocument;
        CHECK_EQ(store.saveCatalogue(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]), ColumnMigrationSaved, "saved");
        CHECK(store.values[CatAside] == kPartDocument, "all of it, the skipped entry too");
    }
    {
        g_context = "save-catalogue-write-fails";
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.refused.insert(Cat);
        CHECK_EQ(store.saveCatalogue(@[]), ColumnMigrationStoppedCatalogueWrite, "refused");
        store.fix();
        store.garbled.insert(Cat);
        CHECK_EQ(store.saveCatalogue(@[]), ColumnMigrationStoppedCatalogueWrite, "read back differs");
    }

    // ---------------------------------------------------- the catalogue to edit
    {
        g_context = "editing-whole";
        // A custom id the catalogue lacks is a deleted column, not one to bring back.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.values[Vis] = toJSON(@[withId(@"custom.gone", entry(@"Gone", @"%gone%"))]);
        checkArray(idsOf(store.forEditing()), @[@"custom.a"], "as stored");
        CHECK(store.writes.empty(), "a getter doesn't write");
    }
    {
        g_context = "editing-empty-list";
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Vis] = toJSON(@[withId(@"custom.gone", entry(@"Gone", @"%gone%"))]);
        checkArray(idsOf(store.forEditing()), @[], "the user emptied it");
    }
    {
        g_context = "editing-malformed-keeps-the-layouts-columns";
        // The trap: the first save makes the catalogue readable again, and any custom id it
        // lacks then reads as a deleted column. So what the layout holds goes in with it.
        FakeStore store;
        store.values[Cat] = "not json at all";
        ColumnDefinition *mine = withId(@"custom.a", entry(@"Mine", @"%mine%", 180, ColumnAlignmentRight));
        store.values[Vis] = toJSON(@[withId(@"builtin.title", entry(@"Title", @"%title%")), mine]);

        NSMutableArray<ColumnDefinition *> *editing = [store.forEditing() mutableCopy];
        checkArray(idsOf(editing), @[@"custom.a"], "the layout's custom column");
        CHECK(store.writes.empty(), "a getter doesn't write");
        CHECK([editing[0].pattern isEqualToString:@"%mine%"], "with its pattern");
        CHECK_EQ(editing[0].alignment, ColumnAlignmentRight, "and alignment");

        [editing addObject:withId(@"custom.new", entry(@"New Column", @"%field%"))];
        CHECK_EQ(store.saveCatalogue(editing), ColumnMigrationSaved, "saved");

        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), (@[@"builtin.title", @"custom.a"]), "the column is still there");
        CHECK_FLOAT_EQ(load.columns[1].width, 180, "at its width");
        CHECK(!load.needsPersist, "and nothing to repair");
        checkArray(idsOf(store.forEditing()), (@[@"custom.a", @"custom.new"]), "the editor has both");
        CHECK(store.values[CatAside] == "not json at all", "the old one's aside");
    }
    {
        g_context = "editing-part-of-a-document";
        FakeStore store;
        store.values[Cat] = "{\"columns\":[{\"id\":\"custom.a\",\"name\":\"Mine\",\"pattern\":\"%mine%\"},{\"name\":3}]}";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%other%")), withId(@"custom.b", entry(@"Second", @"%second%"))]);
        NSArray<ColumnDefinition *> *editing = store.forEditing();
        checkArray(idsOf(editing), (@[@"custom.a", @"custom.b"]), "what could be read, then what the layout adds");
        CHECK([editing[0].pattern isEqualToString:@"%mine%"], "the catalogue's own wins");
    }
    {
        g_context = "editing-no-id-not-doubled";
        // A usable entry with no id takes the layout's id when it's saved. Listing the
        // layout's copy as well would make two of it.
        FakeStore store;
        store.values[Cat] = "{\"columns\":[{\"name\":\"Mine\",\"pattern\":\"%mine%\"},{\"name\":3}]}";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        NSArray<ColumnDefinition *> *editing = store.forEditing();
        CHECK_EQ(editing.count, 1, "one of it");
        CHECK_EQ(store.saveCatalogue(editing), ColumnMigrationSaved, "saved");
        checkArray(idsOf(fromJSON(store.values[Cat])), @[@"custom.a"], "with the layout's id");
    }
    {
        g_context = "editing-missing-with-custom-ids";
        // The same trap: saving a first entry would make the column read as deleted.
        FakeStore store;
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        checkArray(idsOf(store.forEditing()), @[@"custom.a"], "kept");
        FakeStore empty;
        checkArray(idsOf(empty.forEditing()), @[], "and nothing at all is nothing");
    }
    {
        g_context = "editing-unreadable";
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.unreadable.insert(Cat);
        checkArray(idsOf(store.forEditing()), @[@"custom.a"], "from the layout");
        store.unreadable.insert(Vis);
        checkArray(idsOf(store.forEditing()), @[], "nothing can be read");
        CHECK(store.writes.empty(), "a getter doesn't write");
    }

    // ------------------------------------------- an editor's load, edits and saves
    {
        g_context = "edit-rename-after-a-save-keeps-the-id";
        // The skipped entry stops the migration, so the editor loads an entry with no id.
        FakeStore store;
        store.values[Cat] = "{\"columns\":[{\"name\":\"Mine\",\"pattern\":\"%mine%\"},{\"name\":3}]}";
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%"), entry(@"Mine", @"%mine%", 180)]);
        CHECK_EQ(store.launch(), ColumnMigrationStoppedMalformed, "the migration stops");

        ColumnCatalogueEdit *edit = store.editing();
        checkArray(idsOf(edit.columns), @[@"(none)"], "no id yet");
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "first save");
        NSString *assigned = fromJSON(store.values[Cat])[0].identifier;
        checkArray(idsOf(edit.columns), @[assigned], "the editor has the id that was stored");

        // The panels hear of it, and repair the layout to that id.
        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), (@[@"builtin.title", assigned]), "linked");
        CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "repaired");

        edit.columns[0].name = @"Renamed";
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "the rename");
        checkArray(idsOf(fromJSON(store.values[Cat])), @[assigned], "the same id");
        CHECK_EQ(store.generated, 1, "no second id");

        ColumnLayoutLoad *after = store.load();
        checkArray(idsOf(after.columns), (@[@"builtin.title", assigned]), "the column is still there");
        CHECK([after.columns.lastObject.name isEqualToString:@"Renamed"], "renamed");
        CHECK_FLOAT_EQ(after.columns.lastObject.width, 180, "at its width");
    }
    {
        g_context = "edit-rename-before-the-first-save";
        // A 1.6.x edit dropped the catalogue's id, and the layout still holds it. With the name
        // changed before any save, the name can't link them at the save.
        FakeStore store;
        store.values[Cat] = "{\"columns\":[{\"name\":\"Mine\",\"pattern\":\"%mine%\"},{\"name\":3}]}";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);

        ColumnCatalogueEdit *edit = store.editing();
        checkArray(idsOf(edit.columns), @[@"custom.a"], "it has the layout's id from the load");
        CHECK(store.writes.empty(), "a load doesn't write");
        CHECK_EQ(store.generated, 0, "and makes nothing up");

        edit.columns[0].name = @"Renamed";
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
        checkArray(idsOf(fromJSON(store.values[Cat])), @[@"custom.a"], "the layout's id");
        CHECK_EQ(store.generated, 0, "no new one");

        ColumnLayoutLoad *load = store.load();
        checkArray(idsOf(load.columns), @[@"custom.a"], "the column is still there");
        CHECK([load.columns.lastObject.name isEqualToString:@"Renamed"], "renamed");
        CHECK_FLOAT_EQ(load.columns.lastObject.width, 180, "at its width");
    }
    {
        g_context = "edit-whole-catalogue-with-no-ids";
        // Whole, but the migration stopped on the layout's account. The same applies.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%"), entry(@"Other", @"%other%")]);
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);
        ColumnCatalogueEdit *edit = store.editing();
        checkArray(idsOf(edit.columns), (@[@"custom.a", @"(none)"]), "the layout's, and none made up for the other");
        CHECK_EQ(store.generated, 0, "nothing made up");
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
        checkArray(idsOf(edit.columns), (@[@"custom.a", @"custom.uuid-1"]), "the other gets its id at the save");
        checkArray(idsOf(fromJSON(store.values[Cat])), idsOf(edit.columns), "the same as stored");
    }
    {
        g_context = "edit-refused-save-hands-back-nothing";
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%")]);
        ColumnCatalogueEdit *edit = store.editing();
        std::vector<std::function<void(FakeStore &)>> failures = {
            [](FakeStore &s) { s.refused.insert(Cat); },
            [](FakeStore &s) { s.dropped.insert(Cat); },
            [](FakeStore &s) { s.garbled.insert(Cat); },
        };
        for (const auto &failure : failures) {
            failure(store);
            CHECK_EQ(store.saveEdit(edit), ColumnMigrationStoppedCatalogueWrite, "stopped");
            checkArray(idsOf(edit.columns), @[@"(none)"], "an id that wasn't stored isn't handed back");
            store.fix();
            store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%")]);
        }
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
        checkArray(idsOf(edit.columns), idsOf(fromJSON(store.values[Cat])), "the one that was");
    }
    {
        g_context = "edit-what-a-load-may-save";
        const std::string withIds = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        const std::string noIds = toJSON(@[entry(@"Mine", @"%mine%")]);
        const std::string layout = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        const char *const missing = nullptr;
        struct Row {
            const char *what;
            const char *catalogue;
            bool catalogueFails;
            const char *visible;
            bool visibleFails;
            bool saveable;
        };
        const Row rows[] = {
            {"whole", withIds.c_str(), false, layout.c_str(), false, true},
            {"whole, layout unreadable: it isn't needed", withIds.c_str(), false, layout.c_str(), true, true},
            {"whole with no ids", noIds.c_str(), false, layout.c_str(), false, true},
            {"whole with no ids, layout unreadable", noIds.c_str(), false, layout.c_str(), true, false},
            {"empty list", "{\"columns\":[]}", false, layout.c_str(), true, true},
            {"missing", missing, false, layout.c_str(), false, true},
            {"missing, no layout", missing, false, missing, false, true},
            {"missing, layout unreadable", missing, false, layout.c_str(), true, false},
            {"malformed: copied aside, then saved", "not json at all", false, layout.c_str(), false, true},
            {"malformed, layout malformed too", "not json at all", false, "not json at all", false, true},
            {"malformed, layout unreadable", "not json at all", false, layout.c_str(), true, false},
            {"part of a document", kPartDocument, false, layout.c_str(), false, true},
            {"part of a document, layout unreadable", kPartDocument, false, layout.c_str(), true, false},
            {"unreadable", withIds.c_str(), true, layout.c_str(), false, false},
            {"unreadable, no layout", withIds.c_str(), true, missing, false, false},
            {"unreadable, layout unreadable", withIds.c_str(), true, layout.c_str(), true, false},
        };
        for (const Row &row : rows) {
            g_context = std::string("edit-what-a-load-may-save: ") + row.what;
            FakeStore store;
            if (row.catalogue) store.values[Cat] = row.catalogue;
            if (row.visible) store.values[Vis] = row.visible;
            if (row.catalogueFails) store.unreadable.insert(Cat);
            if (row.visibleFails) store.unreadable.insert(Vis);
            const auto before = store.values;

            ColumnCatalogueEdit *edit = store.editing();
            CHECK_EQ(edit.saveable, row.saveable, "saveable");
            CHECK(store.writes.empty(), "a load doesn't write");

            // By the save the store answers again, and the catalogue reads as whole or missing.
            store.fix();
            ColumnDocumentState prior = ColumnDocumentMissing;
            const ColumnMigrationOutcome outcome = store.saveEdit(edit, &prior);
            if (row.saveable) {
                CHECK_EQ(outcome, ColumnMigrationSaved, "saved");
            } else {
                CHECK_EQ(outcome, ColumnMigrationStoppedUnreadable, "refused");
                CHECK_EQ(prior, ColumnDocumentUnreadable, "says why");
                CHECK(store.writes.empty(), "writes nothing");
                CHECK(store.values == before, "and everything stays");
            }
        }
    }
    {
        g_context = "edit-unreadable-load-then-the-store-recovers";
        // The trap: the read at the save works, and the list from the layout is taken for
        // the whole catalogue. Other was never on screen, and would be gone for good.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%")),
                                     withId(@"custom.b", entry(@"Other", @"%other%"))]);
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        const std::string catalogue = store.values[Cat];
        store.unreadable.insert(Cat);

        ColumnCatalogueEdit *edit = store.editing();
        CHECK(!edit.saveable, "not saveable");
        checkArray(idsOf(edit.columns), @[@"custom.a"], "what the layout has");

        store.fix();
        [edit.columns addObject:withId(@"custom.new", entry(@"New Column", @"%field%"))];
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationStoppedUnreadable, "refused though the read works now");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Cat] == catalogue, "the catalogue stays, byte for byte");
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationStoppedUnreadable, "and again: only a new load ends it");

        ColumnCatalogueEdit *next = store.editing();
        CHECK(next.saveable, "a load whose reads work");
        checkArray(idsOf(next.columns), (@[@"custom.a", @"custom.b"]), "has all of it");
        [next.columns addObject:withId(@"custom.new", entry(@"New Column", @"%field%"))];
        CHECK_EQ(store.saveEdit(next), ColumnMigrationSaved, "and can be saved");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.a", @"custom.b", @"custom.new"]), "nothing lost");
        CHECK(!store.values.count(CatAside), "nothing was malformed: no copy");
    }
    {
        g_context = "edit-still-unreadable-on-the-next-load";
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.unreadable.insert(Cat);
        CHECK(!store.editing().saveable, "first load");
        CHECK(!store.editing().saveable, "and the next, while it lasts");
    }
    {
        g_context = "edit-good-load-then-unreadable-at-the-save";
        // This list came from a good read. It's only held up, not lost.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        const std::string catalogue = store.values[Cat];
        ColumnCatalogueEdit *edit = store.editing();
        CHECK(edit.saveable, "saveable");
        [edit.columns addObject:withId(@"custom.new", entry(@"New Column", @"%field%"))];

        store.unreadable.insert(Cat);
        ColumnDocumentState prior = ColumnDocumentMissing;
        CHECK_EQ(store.saveEdit(edit, &prior), ColumnMigrationStoppedUnreadable, "refused for now");
        CHECK_EQ(prior, ColumnDocumentUnreadable, "says why");
        CHECK(store.writes.empty(), "writes nothing");
        CHECK(store.values[Cat] == catalogue, "the catalogue stays");

        store.fix();
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "the next save does it");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.a", @"custom.new"]), "with the edit");
    }
    {
        g_context = "edit-malformed-load-then-unreadable-at-the-save";
        // A10's rule stands: malformed is copied aside and may be replaced, once it can be read.
        FakeStore store;
        store.values[Cat] = "not json at all";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%", 180))]);
        ColumnCatalogueEdit *edit = store.editing();
        CHECK(edit.saveable, "saveable");
        checkArray(idsOf(edit.columns), @[@"custom.a"], "what the layout has");

        store.unreadable.insert(Cat);
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationStoppedUnreadable, "not while it can't be read");
        CHECK(!store.values.count(CatAside), "no copy of what wasn't read");

        store.fix();
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "then it's saved");
        CHECK(store.writes == slots({CatAside, Cat}), "the copy first");
        CHECK(store.values[CatAside] == "not json at all", "byte for byte");
    }

    // ------------------------------------------- fields from a later version (Z2)
    {
        g_context = "z2-resolve-keeps-each-entry's-fields";
        // Every row: the resolved column keeps the layout entry's stored fields, never the catalogue's or a provider's.
        auto stored = [](NSDictionary *fields, ColumnDefinition *column) {
            column.storedFields = fields;
            return column;
        };
        ColumnDefinition *mineEntry = withId(@"custom.a", entry(@"Mine", @"%mine%"));
        mineEntry.storedFields = @{@"catalogue_field": @9};
        ColumnDefinition *otherEntry = withId(@"custom.b", entry(@"Other", @"%other%", 100, ColumnAlignmentRight));
        otherEntry.storedFields = @{@"catalogue_field": @8};
        ColumnDefinition *provider = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%"));
        provider.storedFields = @{@"provider_field": @7};
        NSArray<ColumnDefinition *> *input = @[
            stored(@{@"later": @1}, entry(@"Title", @"%title%")),                          // built-in, exact
            stored(@{@"later": @2}, entry(@"Mine", @"%mine%")),                            // catalogue, exact
            stored(@{@"later": @3}, withId(@"custom.b", entry(@"Old name", @"%old%"))),   // catalogue, by id
            stored(@{@"later": @4}, entry(@"Rating", @"%rating%")),                        // provider, exact
            stored(@{@"later": @5}, withId(@"sdk.GONE", entry(@"Lost", @"%lost%"))),       // provider away
            stored(@{@"later": @6}, entry(@"Nobody", @"%nobody%")),                        // unknown
            stored(@{@"later": @7}, entry(@"Playing", @"$if(%isplaying%,>,)")),            // legacy Playing
            stored(@{@"later": @8}, withId(@"later.kind", entry(@"Later", @"%later%"))),   // a later version's id
            stored(@{@"later": @9}, entry(@"Date", @"%date% edited")),                     // built-in name, other pattern
        ];
        ColumnResolution *r = resolve(input, @[provider], @[mineEntry, otherEntry]);
        CHECK_EQ(r.columns.count, input.count, "every entry stays");
        checkArray(idsOf(r.columns), (@[@"builtin.title", @"custom.a", @"custom.b", @"sdk.AAAA", @"sdk.GONE",
                                        @"legacy.Nobody", @"builtin.playing", @"later.kind", @"legacy.Date"]),
                   "the rows as before");
        for (NSUInteger i = 0; i < r.columns.count; i++) {
            CHECK([r.columns[i].storedFields isEqualToDictionary:input[i].storedFields], r.columns[i].identifier.UTF8String);
        }
        CHECK([r.columns[2].name isEqualToString:@"Other"], "the catalogue's name, with the layout's fields");
    }
    {
        g_context = "z2-a-launch-with-nothing-to-change-writes-nothing";
        // What 2.0 before Z2 wrote: ids and no schema. Nothing to migrate, so nothing is written to add one.
        FakeStore store;
        store.values[Cat] = jsonText(@{@"columns": @[@{@"id": @"custom.a", @"name": @"Mine", @"pattern": @"%mine%",
                                                       @"width": @100, @"alignment": @"left"}]});
        store.values[Vis] = jsonText(@{@"columns": @[@{@"id": @"builtin.title", @"name": @"Title", @"pattern": @"%title%",
                                                       @"width": @200, @"alignment": @"left"},
                                                     @{@"id": @"custom.a", @"name": @"Mine", @"pattern": @"%mine%",
                                                       @"width": @90, @"alignment": @"left"}]});
        const std::string catalogue = store.values[Cat], visible = store.values[Vis];
        CHECK_EQ(store.launch(), ColumnMigrationNothingToDo, "nothing to do");
        CHECK(store.writes.empty(), "no write");
        ColumnLayoutLoad *load = store.load();
        CHECK(!load.needsPersist, "no repair owed");
        CHECK(store.writes.empty(), "the load writes nothing");
        CHECK(store.values[Cat] == catalogue && store.values[Vis] == visible, "both documents as they were");
    }
    {
        g_context = "z2-migration-keeps-later-fields";
        FakeStore store;
        store.values[Cat] = jsonText(@{@"later_root": @"catalogue",
                                       @"columns": @[@{@"name": @"Mine", @"pattern": @"%mine%", @"width": @100,
                                                       @"alignment": @"center", @"later_entry": @{@"x": @1}}]});
        store.values[Vis] = laterLayout();
        const std::string catalogue = store.values[Cat], visible = store.values[Vis];
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrated");
        CHECK(store.writes == slots({Cat, Bak, Vis}), "the order as before");

        CHECK([entryAt(store.values[Cat], 0)[@"id"] isEqualToString:@"custom.uuid-1"], "the catalogue entry has its id");
        CHECK([entryAt(store.values[Cat], 0)[@"later_entry"] isEqual:entryAt(catalogue, 0)[@"later_entry"]],
              "and its later field");
        CHECK([rootOf(store.values[Cat])[@"later_root"] isEqualToString:@"catalogue"], "the catalogue's root field");
        CHECK([rootOf(store.values[Cat])[@"schema"] isEqual:@1], "this build's schema where none was");

        checkArray(idsOf(fromJSON(store.values[Vis])), (@[@"builtin.title", @"custom.uuid-1", @"builtin.duration"]),
                   "the layout's ids");
        CHECK([rootOf(store.values[Vis])[@"later_root"] isEqual:rootOf(visible)[@"later_root"]], "the layout's root field");
        CHECK([rootOf(store.values[Vis])[@"schema"] isEqual:@2], "its higher schema");
        CHECK([entryAt(store.values[Vis], 0)[@"later_entry"] isEqualToString:@"kept"], "an entry's later field");
        CHECK([entryAt(store.values[Vis], 0)[@"clickable"] isEqual:@YES], "1.6.x's clickable, kept as one");
        CHECK([entryAt(store.values[Vis], 1)[@"later_entry"] isEqual:@[@3]], "on the migrated entry too");
        CHECK(store.values[Bak] == visible, "pre_ids is the old document, byte for byte");
    }
    {
        g_context = "z2-save-layout-keeps-later-fields";
        FakeStore store;
        store.values[Cat] = toJSON(@[]);
        store.values[Vis] = jsonText(@{@"schema": @5, @"later_root": @1,
                                       @"columns": @[@{@"id": @"builtin.title", @"name": @"Title", @"pattern": @"%title%",
                                                       @"width": @200, @"alignment": @"left", @"later_entry": @2}]});
        ColumnLayoutLoad *load = store.load();
        load.columns[0].width = 321;
        CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Vis}), "the layout only");
        CHECK([rootOf(store.values[Vis])[@"later_root"] isEqual:@1], "the root field");
        CHECK([rootOf(store.values[Vis])[@"schema"] isEqual:@5], "the higher schema");
        CHECK([entryAt(store.values[Vis], 0)[@"later_entry"] isEqual:@2], "the entry's field");
        CHECK([entryAt(store.values[Vis], 0)[@"width"] isEqual:@321], "and the new width");

        // A column added from the menu, or made here, brings nothing of its own.
        NSMutableArray<ColumnDefinition *> *more = [load.columns mutableCopy];
        [more addObject:withId(@"builtin.duration", entry(@"Duration", @"%length%", 50, ColumnAlignmentRight))];
        store.saveLayout(more);
        CHECK([entryAt(store.values[Vis], 1) isEqualToDictionary:(@{@"id": @"builtin.duration", @"name": @"Duration",
                                                                    @"pattern": @"%length%", @"width": @50,
                                                                    @"alignment": @"right"})],
              "known fields only");
    }
    {
        g_context = "z2-save-layout-backup-of-a-later-document";
        // The first write of ids into a document with an id-less entry backs it up first, byte for byte as before.
        FakeStore store;
        store.values[Vis] = laterLayout();
        const std::string old = store.values[Vis];
        ColumnLayoutLoad *load = store.load(nil);  // an incomplete enumeration: nothing resolved, nothing migrated
        CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Bak, Vis}), "the backup first");
        CHECK(store.values[Bak] == old, "pre_ids byte for byte");
        CHECK([rootOf(store.values[Vis])[@"later_root"] isEqual:rootOf(old)[@"later_root"]], "the layout keeps its fields");
    }
    {
        g_context = "z2-catalogue-edit-keeps-later-fields";
        FakeStore store;
        store.values[Cat] = jsonText(@{@"schema": @4, @"later_root": @[@"r"],
                                       @"columns": @[@{@"id": @"custom.a", @"name": @"Mine", @"pattern": @"%mine%",
                                                       @"width": @100, @"alignment": @"left", @"later_entry": @"e"}]});
        ColumnCatalogueEdit *edit = store.editing();
        CHECK(edit.saveable, "saveable");
        edit.columns[0].pattern = @"%edited%";
        [edit.columns addObject:withId(@"custom.new", entry(@"New Column", @"%field%"))];
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Cat}), "the catalogue only");
        CHECK([entryAt(store.values[Cat], 0)[@"pattern"] isEqualToString:@"%edited%"], "the edit");
        CHECK([entryAt(store.values[Cat], 0)[@"later_entry"] isEqualToString:@"e"], "the entry's later field");
        CHECK(entryAt(store.values[Cat], 1)[@"later_entry"] == nil, "none on the new entry");
        CHECK([rootOf(store.values[Cat])[@"later_root"] isEqual:@[@"r"]], "the root field");
        CHECK([rootOf(store.values[Cat])[@"schema"] isEqual:@4], "the higher schema");
    }
    {
        g_context = "z2-a-catalogue-made-from-the-layout-takes-none-of-its-fields";
        FakeStore store;
        store.values[Vis] = jsonText(@{@"columns": @[@{@"id": @"custom.a", @"name": @"Mine", @"pattern": @"%mine%",
                                                       @"width": @180, @"alignment": @"left", @"later_entry": @1}]});
        const std::string visible = store.values[Vis];
        ColumnCatalogueEdit *edit = store.editing();
        checkArray(idsOf(edit.columns), @[@"custom.a"], "the layout's custom column");
        CHECK(edit.columns[0].storedFields == nil, "with none of the layout entry's fields");
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
        CHECK(entryAt(store.values[Cat], 0)[@"later_entry"] == nil, "so the catalogue has none");
        CHECK(store.values[Vis] == visible, "and the layout keeps its own");
    }
    {
        g_context = "z2-corrupt-copies-unchanged";
        // A document with an entry the parser skips: copied aside byte for byte, then the save keeps the root's later
        // field and the copy stays as it was.
        const std::string blob =
            "{\"later_root\":1,\"columns\":[{\"id\":\"builtin.title\",\"name\":\"Title\",\"pattern\":\"%title%\","
            "\"width\":321,\"later_entry\":2},{\"name\":3,\"pattern\":\"%lost%\"}]}";
        FakeStore store;
        store.values[Vis] = blob;
        store.values[Cat] = blob;
        ColumnLayoutLoad *load = store.load();
        CHECK_EQ(load.visibleState, ColumnDocumentCopiedAside, "copied aside");
        CHECK(store.values[VisAside] == blob && store.values[CatAside] == blob, "byte for byte");
        CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "saved");
        CHECK(store.writes == slots({Vis}), "no backup of a malformed document, and no second copy");
        CHECK(store.values[VisAside] == blob, "the copy as it was");
        CHECK([rootOf(store.values[Vis])[@"later_root"] isEqual:@1], "the root's field kept");
        CHECK([entryAt(store.values[Vis], 0)[@"later_entry"] isEqual:@2], "the usable entry's too");

        CHECK_EQ(store.saveCatalogue(@[withId(@"custom.new", entry(@"New Column", @"%field%"))]), ColumnMigrationSaved,
                 "the catalogue saved");
        CHECK(store.values[CatAside] == blob, "its copy as it was");
    }

    // ---------------------------------------------------- rollback to 1.6.x
    {
        g_context = "rollback-1.6.2-reads-the-new-format";
        FakeStore store = realProfileStore();
        store.launch();
        NSString *visible = @(store.values[Vis].c_str());
        NSString *catalogue = @(store.values[Cat].c_str());

        Frozen162Load load = frozen162Load(visible, catalogue, @[]);
        CHECK(!load.fellBackToDefaults, "no fall back to defaults");
        CHECK(!load.wouldPersist, "no write on load");
        CHECK_EQ(load.columns.count, 11, "all eleven columns");

        NSArray<ColumnDefinition *> *original = realProfileLoaded();
        for (NSUInteger i = 0; i < 11; i++) {
            CHECK([load.columns[i].name isEqualToString:original[i].name], "same name");
            CHECK([load.columns[i].pattern isEqualToString:original[i].pattern], "same pattern");
            CHECK_FLOAT_EQ(load.columns[i].width, original[i].width, "same width");
            CHECK_EQ(load.columns[i].alignment, original[i].alignment, "same alignment");
            CHECK_EQ(load.columns[i].autoResize, original[i].autoResize, "same stretch");
        }

        NSArray<FrozenColumn162 *> *customs = [FrozenColumn162 columnsFromJSON:catalogue];
        CHECK_EQ(customs.count, 2, "the catalogue too");
        CHECK([customs[1].name isEqualToString:@"Date"], "custom Date");
        CHECK([customs[1].pattern isEqualToString:@"[%date%]"], "with its pattern");
    }
    {
        g_context = "rollback-1.6.2-reads-every-id-kind";
        // Each kind of id, and a column 1.6.x would call an orphan, as it always has.
        NSArray<ColumnDefinition *> *columns = @[
            withId(@"builtin.title", entry(@"Title", @"%title%", 200, ColumnAlignmentLeft, YES)),
            withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 70, ColumnAlignmentRight)),
            withId(@"custom.a", entry(@"Mine", @"%mine%", 50, ColumnAlignmentCenter)),
            withId(@"legacy.Date", entry(@"Date", @"%date% edited", 60)),
        ];
        NSString *catalogue = @(toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]).c_str());
        Frozen162Load load = frozen162Load(@(toJSON(columns).c_str()), catalogue, @[@"Rating"]);
        CHECK(!load.fellBackToDefaults, "no fall back");
        CHECK(!load.wouldPersist, "no write");
        CHECK_EQ(load.columns.count, 4, "all four");
        CHECK(load.columns[0].autoResize, "stretch read");
        CHECK_EQ(load.columns[1].alignment, ColumnAlignmentRight, "alignment read");

        // Nothing here marks a column as anything 1.6.x wouldn't understand.
        NSArray<ColumnDefinition *> *withHidden = @[withId(@"sdk.GONE", entry(@"Lost", @"%lost%", 33))];
        withHidden[0].hidden = YES;
        NSArray<FrozenColumn162 *> *parsed = [FrozenColumn162 columnsFromJSON:@(toJSON(withHidden).c_str())];
        CHECK_EQ(parsed.count, 1, "a hidden column is still a column in the document");
    }
    {
        g_context = "rollback-round-trip";
        FakeStore store = realProfileStore();
        store.launch();
        const std::string catalogueIds = store.values[Cat];
        const std::string backup = store.values[Bak];

        // 1.6.2 loads and saves after a column drag: every id is gone from the layout.
        NSArray<FrozenColumn162 *> *loaded = [FrozenColumn162 columnsFromJSON:@(store.values[Vis].c_str())];
        loaded[3].width = 444.5;
        store.values[Vis] = [FrozenColumn162 columnsToJSON:loaded].UTF8String;
        CHECK(store.values[Vis].find("\"id\"") == std::string::npos, "1.6.2 writes no ids");

        // Back on this build.
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates again");
        CHECK(store.writes == slots({Vis}), "only the layout");
        NSArray<ColumnDefinition *> *visible = fromJSON(store.values[Vis]);
        checkArray(idsOf(visible), realProfileIds(), "the same ids");
        CHECK_FLOAT_EQ(visible[3].width, 444.5, "and what 1.6.2 saved");
        CHECK(store.values[Cat] == catalogueIds, "the catalogue is as it was");
        CHECK(store.values[Bak] == backup, "the first backup stays");
    }
    {
        g_context = "rollback-1.6.2-edits-the-catalogue";
        // 1.6.2 rewrites the catalogue with no ids and leaves the layout alone. The layout's
        // id still names the column: it must not read as a deleted one.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%")]);
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%"), entry(@"Mine", @"%mine%", 180)]);
        store.launch();
        checkArray(idsOf(fromJSON(store.values[Vis])), (@[@"builtin.title", @"custom.uuid-1"]), "first migration");

        NSArray<FrozenColumn162 *> *edited = [FrozenColumn162 columnsFromJSON:@(store.values[Cat].c_str())];
        edited[0].pattern = @"%edited%";
        store.values[Cat] = [FrozenColumn162 columnsToJSON:edited].UTF8String;

        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates again");
        checkArray(idsOf(fromJSON(store.values[Cat])), @[@"custom.uuid-1"], "the catalogue gets the same id back");
        NSArray<ColumnDefinition *> *visible = fromJSON(store.values[Vis]);
        checkArray(idsOf(visible), (@[@"builtin.title", @"custom.uuid-1"]), "the column is still there");
        CHECK([visible[1].pattern isEqualToString:@"%edited%"], "with the edit");
        CHECK_FLOAT_EQ(visible[1].width, 180, "and its width");
        CHECK_EQ(store.generated, 1, "no new id");
    }
    {
        g_context = "rollback-1.6.2-rewrites-both";
        // Nothing holds the old custom ids any more, so they're new, and nothing notices.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%")]);
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%"), entry(@"Mine", @"%mine%", 180)]);
        store.launch();
        store.values[Cat] = [FrozenColumn162 columnsToJSON:[FrozenColumn162 columnsFromJSON:@(store.values[Cat].c_str())]].UTF8String;
        store.values[Vis] = [FrozenColumn162 columnsToJSON:[FrozenColumn162 columnsFromJSON:@(store.values[Vis].c_str())]].UTF8String;
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates again");
        NSArray<ColumnDefinition *> *visible = fromJSON(store.values[Vis]);
        CHECK([visible[0].identifier isEqualToString:@"builtin.title"], "built-in ids are the same");
        CHECK([visible[1].identifier isEqualToString:fromJSON(store.values[Cat])[0].identifier], "the custom one links");
        CHECK_FLOAT_EQ(visible[1].width, 180, "and keeps its width");
    }

    {
        g_context = "rollback-1.6.2-reads-what-this-loader-saves";
        // A provider that's away, a catalogue edit and a drag, then 1.6.2.
        FakeStore store = realProfileStore();
        store.launch();
        NSString *dateId = fromJSON(store.values[Cat])[1].identifier;

        ColumnLayoutLoad *load = store.load();
        NSMutableArray<ColumnDefinition *> *columns = [load.columns mutableCopy];
        ColumnDefinition *custom = withId(dateId, entry(@"Date", @"[%date%]", 90));
        [columns addObject:custom];
        ColumnDefinition *away = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77));
        away.hidden = YES;
        [columns addObject:away];
        columns[3].width = 444.5;
        CHECK_EQ(store.saveLayout(columns), ColumnMigrationSaved, "saved");

        Frozen162Load old = frozen162Load(@(store.values[Vis].c_str()), @(store.values[Cat].c_str()), @[@"Rating"]);
        CHECK(!old.fellBackToDefaults, "no fall back");
        CHECK_EQ(old.columns.count, 13, "every column, the away one too");
        CHECK(!old.wouldPersist, "no write on load");
        CHECK_FLOAT_EQ(old.columns[3].width, 444.5, "the drag");
        CHECK([old.columns[11].pattern isEqualToString:@"[%date%]"], "the custom Date, with its own pattern");
    }
    {
        g_context = "rollback-1.6.2-ignores-the-corrupt-keys";
        // Different keys: they can't reach it. What it reads is the replaced document.
        FakeStore store;
        store.values[Vis] = "not json at all";
        store.values[Cat] = "not json at all";
        ColumnLayoutLoad *load = store.load();
        store.saveLayout(load.columns);
        store.saveCatalogue(@[withId(@"custom.new", entry(@"New Column", @"%field%"))]);
        Frozen162Load old = frozen162Load(@(store.values[Vis].c_str()), @(store.values[Cat].c_str()), @[]);
        CHECK(!old.fellBackToDefaults, "no fall back");
        CHECK_EQ(old.columns.count, defaultLayout().count, "the saved layout");
    }

    {
        g_context = "rollback-1.6.2-reads-a-z2-document-the-same";
        // The frozen parser reads what this build writes over a later document as it read that document.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%", 100, ColumnAlignmentCenter)]);
        store.values[Vis] = laterLayout();
        NSArray<FrozenColumn162 *> *before = [FrozenColumn162 columnsFromJSON:@(store.values[Vis].c_str())];
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "this build writes it");
        CHECK(rootOf(store.values[Vis])[@"schema"] != nil && entryAt(store.values[Vis], 1)[@"id"] != nil,
              "a Z2 document: schema and ids");

        NSArray<FrozenColumn162 *> *after = [FrozenColumn162 columnsFromJSON:@(store.values[Vis].c_str())];
        CHECK_EQ(after.count, before.count, "every column");
        for (NSUInteger i = 0; i < MIN(after.count, before.count); i++) checkSame162(after[i], before[i], "the same column");
        CHECK(after[0].clickable, "clickable read as before");

        Frozen162Load load = frozen162Load(@(store.values[Vis].c_str()), @(store.values[Cat].c_str()), @[]);
        CHECK(!load.fellBackToDefaults, "no fall back to defaults");
        CHECK(!load.wouldPersist, "no write on load");
        CHECK_EQ(load.columns.count, 3, "all three");
        NSArray<FrozenColumn162 *> *customs = [FrozenColumn162 columnsFromJSON:@(store.values[Cat].c_str())];
        CHECK_EQ(customs.count, 1, "the catalogue too");
        CHECK([customs[0].pattern isEqualToString:@"%mine%"] && customs[0].alignment == ColumnAlignmentCenter, "the same");
    }
    {
        g_context = "rollback-1.6.2-writer-output-migrated-again";
        // 1.6.2 saves a Z2 document: schema, ids and the later fields go, clickable stays (it knows it). Back here, the
        // same ids, the schema at that write, and clickable kept again as a field this build doesn't know.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%", 100, ColumnAlignmentCenter)]);
        store.values[Vis] = laterLayout();
        store.launch();
        NSArray<NSString *> *ids = idsOf(fromJSON(store.values[Vis]));
        const std::string catalogue = store.values[Cat];

        NSArray<FrozenColumn162 *> *loaded = [FrozenColumn162 columnsFromJSON:@(store.values[Vis].c_str())];
        loaded[2].width = 77;
        store.values[Vis] = [FrozenColumn162 columnsToJSON:loaded].UTF8String;
        CHECK(rootOf(store.values[Vis])[@"schema"] == nil && entryAt(store.values[Vis], 0)[@"id"] == nil &&
                  entryAt(store.values[Vis], 0)[@"later_entry"] == nil,
              "1.6.2 writes no schema, ids or later fields");
        CHECK([entryAt(store.values[Vis], 0)[@"clickable"] isEqual:@YES], "but its own clickable");

        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates again");
        CHECK(store.writes == slots({Vis}), "only the layout");
        checkArray(idsOf(fromJSON(store.values[Vis])), ids, "the same ids");
        CHECK([rootOf(store.values[Vis])[@"schema"] isEqual:@1], "the schema is back");
        CHECK([entryAt(store.values[Vis], 0)[@"clickable"] isEqual:@YES], "clickable kept");
        CHECK([entryAt(store.values[Vis], 2)[@"width"] isEqual:@77], "and what 1.6.2 saved");
        CHECK(store.values[Cat] == catalogue, "the catalogue as it was");
        CHECK([FrozenColumn162 columnsFromJSON:@(store.values[Vis].c_str())][0].clickable, "1.6.2 reads clickable again");
    }
    {
        g_context = "rollback-1.6.2-catalogue-ids-reissued";
        // A 1.6.2 catalogue save drops every id. An entry the layout holds gets its id back; one it doesn't gets a new
        // one, which nothing stored refers to, so nothing notices.
        FakeStore store;
        store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%"), entry(@"Spare", @"%spare%")]);
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%"), entry(@"Mine", @"%mine%", 180)]);
        store.launch();
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.uuid-1", @"custom.uuid-2"]), "first ids");
        const std::string visible = store.values[Vis];

        store.values[Cat] = [FrozenColumn162 columnsToJSON:[FrozenColumn162 columnsFromJSON:@(store.values[Cat].c_str())]].UTF8String;
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates again");
        CHECK(store.writes == slots({Cat}), "the catalogue only");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.uuid-1", @"custom.uuid-3"]),
                   "the layout's column keeps its id, the spare one is re-issued");
        CHECK(store.values[Vis] == visible, "the layout isn't touched");
    }

    // ------------------------------------------------------- Rows' own set (K3, S44)
    {
        // The header's table, a row each, for both sets over the same documents.
        auto away = [] { return withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77)); };
        auto deleted = [] { return withId(@"custom.gone", entry(@"Gone", @"%gone%")); };
        const std::string whole = toJSON(@[withId(@"builtin.album", entry(@"Album", @"%album%", 90)), away()]);
        const std::string allDeleted = toJSON(@[deleted()]);
        const std::string allAway = toJSON(@[away()]);
        const std::string emptied = "{\"columns\":[]}";
        NSArray<NSString *> *listDefaults = idsOf(defaultLayout());
        NSArray<NSString *> *rowsDefaults = @[@"builtin.duration"];
        struct Row {
            const char *what;
            const char *stored;
            bool unreadable;
            NSArray<NSString *> *list;
            NSArray<NSString *> *rows;
            NSArray<NSString *> *rowsShown;
            bool rowsRepair;
            bool persistable;
            bool copied;
        };
        const Row rows[] = {
            {"nothing", nullptr, false, listDefaults, rowsDefaults, rowsDefaults, false, true, false},
            {"an empty list", emptied.c_str(), false, listDefaults, @[], @[], false, true, false},
            {"whole", whole.c_str(), false, @[@"builtin.album", @"sdk.AAAA"], @[@"builtin.album", @"sdk.AAAA"],
             @[@"builtin.album"], false, true, false},
            {"every column deleted", allDeleted.c_str(), false, listDefaults, @[], @[], true, true, false},
            {"every column away", allAway.c_str(), false, listDefaults, @[@"sdk.AAAA"], @[], false, true, false},
            {"malformed", "not json at all", false, listDefaults, rowsDefaults, rowsDefaults, false, true, true},
            {"malformed, nothing usable", "{\"columns\":[{\"name\":3}]}", false, listDefaults, rowsDefaults, rowsDefaults, false,
             true, true},
            {"unreadable", whole.c_str(), true, listDefaults, rowsDefaults, rowsDefaults, false, false, false},
        };
        for (const Row &row : rows) {
            g_context = std::string("rows-load: ") + row.what;
            FakeStore store;
            store.values[Cat] = emptied;
            if (row.stored) store.values[Vis] = store.values[Rows] = row.stored;
            if (row.unreadable) store.unreadable = {Vis, Rows};
            const auto before = store.values;

            checkArray(idsOf(store.load(ColumnSetList).columns), row.list, "List");
            CHECK(!store.reads.count(Rows), "List's load doesn't read Rows'");

            store.reads.clear();
            ColumnLayoutLoad *load = store.load(ColumnSetRows);
            checkArray(idsOf(load.columns), row.rows, "Rows");
            checkArray(idsOf([ColumnDefinition shownColumns:load.columns]), row.rowsShown, "Rows shown");
            CHECK_EQ(load.needsPersist, row.rowsRepair, "a repair to save");
            CHECK_EQ(load.persistable, row.persistable, "persistable");
            CHECK_EQ(load.replacesLiveLayout, !row.unreadable, "replaces a live one");
            CHECK(!store.reads.count(Vis), "and Rows' doesn't read List's");
            CHECK(store.writes == (row.copied ? slots({RowsAside}) : slots({})), "writes only a copy");
            CHECK(!row.copied || store.values[RowsAside] == row.stored, "byte for byte");
            CHECK(!row.stored || store.values[Rows] == before.at(Rows), "the document stays");

            if (!load.needsPersist) continue;
            CHECK_EQ(store.saveLayout(load.columns, ColumnSetRows), ColumnMigrationSaved, "the repair");
            CHECK(store.writes == slots({Rows}), "one write");
            CHECK(fromJSON(store.values[Rows]) != nil && fromJSON(store.values[Rows]).count == 0, "an empty list");
            CHECK(!store.load(ColumnSetRows).needsPersist, "and then none is due");
        }
    }
    {
        g_context = "rows-default";
        NSArray<ColumnDefinition *> *columns = FakeStore().load(ColumnSetRows).columns;
        CHECK_EQ(columns.count, 1, "Duration alone");
        CHECK([columns[0].pattern isEqualToString:@"[%length%]"], "with Rows' pattern");
        CHECK_EQ(columns[0].alignment, ColumnAlignmentRight, "right");
        CHECK([builtins()[9].pattern isEqualToString:@"%length%"], "List's keeps its own");

        // And that pattern stays as stored: no repair makes List's of it.
        FakeStore store;
        CHECK_EQ(store.saveLayout(columns, ColumnSetRows), ColumnMigrationSaved, "saved");
        ColumnLayoutLoad *load = store.load(ColumnSetRows);
        CHECK([load.columns[0].pattern isEqualToString:@"[%length%]"], "read back");
        CHECK(!load.needsPersist, "nothing to repair");
    }
    {
        g_context = "rows-save-with-nothing-shown";
        ColumnDefinition *away = withId(@"sdk.AAAA", entry(@"Rating", @"%rating%", 77));
        away.hidden = YES;
        for (NSArray<ColumnDefinition *> *columns in @[@[], @[away]]) {
            FakeStore store;
            store.values[Rows] = toJSON(@[withId(@"builtin.album", entry(@"Album", @"%album%"))]);
            CHECK_EQ(store.saveLayout(columns, ColumnSetRows), ColumnMigrationSaved, "saved");
            checkArray(idsOf(fromJSON(store.values[Rows])), idsOf(columns), "as given");
            CHECK_EQ(store.saveLayout(columns, ColumnSetList), ColumnMigrationStoppedWouldEmpty, "List's refuses the same");
        }
    }
    {
        g_context = "rows-always-shown";
        // A hand-edited document. Its rows show these already, so they're kept and not shown.
        FakeStore store;
        store.values[Rows] = toJSON(@[withId(@"builtin.playing", entry(@"Playing", @"")),
                                      withId(@"builtin.album", entry(@"Album", @"%album%")),
                                      withId(@"builtin.title", entry(@"Title", @"%title%")),
                                      withId(@"builtin.artist", entry(@"Artist", @"%artist%"))]);
        ColumnLayoutLoad *load = store.load(ColumnSetRows);
        checkArray(idsOf([ColumnDefinition shownColumns:load.columns]), @[@"builtin.album"], "the others aren't shown");
        CHECK_EQ(load.columns.count, 4, "and stay");
        CHECK(!load.needsPersist, "nothing to repair");
        store.values[Vis] = store.values[Rows];
        CHECK_EQ([ColumnDefinition shownColumns:store.load().columns].count, 4, "List shows all of them");
    }
    {
        g_context = "rows-saves-touch-rows-alone";
        // Either set's load, repair and edit leaves the other's keys, the catalogue's and every copy as they were.
        NSArray<ColumnDefinition *> *columns = @[withId(@"builtin.codec", entry(@"Codec", @"%codec%", 44))];
        struct Side {
            ColumnSet set;
            ColumnMigrationSlot own;
        };
        for (const Side &side : {Side{ColumnSetRows, Rows}, Side{ColumnSetList, Vis}}) {
            FakeStore store;
            store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
            store.values[Bak] = "{\"columns\":[{\"name\":\"Title\",\"pattern\":\"%title%\"}]}";
            store.values[Vis] = laterLayout();
            store.values[Rows] = laterLayout();
            store.values[CatAside] = "old catalogue";
            store.values[VisAside] = "old list";
            store.values[RowsAside] = "old rows";
            auto want = store.values;
            store.load(side.set);
            CHECK(store.values == want, "a load of a whole document writes nothing");
            CHECK_EQ(store.saveLayout(columns, side.set), ColumnMigrationSaved, "saved");
            CHECK(store.values[side.own] != want[side.own], "its own document");
            CHECK([rootOf(store.values[side.own])[@"schema"] isEqual:@2], "a later version's schema stays");
            CHECK(rootOf(store.values[side.own])[@"later_root"] != nil, "and its fields");
            want[side.own] = store.values[side.own];
            CHECK(store.values == want, "and nothing else, byte for byte");
        }
    }
    {
        g_context = "rows-save-unreadable";
        FakeStore store;
        store.values[Rows] = toJSON(@[withId(@"builtin.album", entry(@"Album", @"%album%"))]);
        const auto before = store.values;
        store.unreadable.insert(Rows);
        CHECK_EQ(store.saveLayout(@[], ColumnSetRows), ColumnMigrationStoppedUnreadable, "refused");
        CHECK(store.writes.empty() && store.values == before, "never replaced");
        store.fix();
        store.unreadable.insert(Bak);
        CHECK_EQ(store.saveLayout(@[], ColumnSetRows), ColumnMigrationSaved, "List's backup isn't Rows' concern");
        store.fix();
        store.garbled.insert(Rows);
        CHECK_EQ(store.saveLayout(@[], ColumnSetRows), ColumnMigrationStoppedVisibleWrite, "read back differs");
    }
    {
        g_context = "rows-copy-aside-fails";
        FakeStore store;
        store.values[Rows] = kPartDocument;
        store.refused.insert(RowsAside);
        ColumnLayoutLoad *load = store.load(ColumnSetRows);
        CHECK(load.columns.count > 0, "what can be read is shown");
        CHECK(!load.persistable, "and nothing may replace it");
    }
    {
        g_context = "rows-read-only-load";
        // A Display Style preview's. The same columns, and no write: no copy, no repair.
        for (const char *stored : {"not json at all", kPartDocument}) {
            FakeStore store;
            store.values[Cat] = "not json at all";
            store.values[Rows] = stored;
            const auto before = store.values;
            ColumnLayoutLoad *preview = store.load(ColumnSetRows, @[], YES);
            CHECK(store.writes.empty(), "asks for no write");
            CHECK(store.values == before, "nothing changed");
            CHECK(!preview.persistable, "not replaceable: no copy was made");

            ColumnLayoutLoad *ordinary = store.load(ColumnSetRows);
            checkArray(idsOf(preview.columns), idsOf(ordinary.columns), "the same columns");
            CHECK(store.writes == slots({CatAside, RowsAside}), "the next ordinary load makes the copies");
            CHECK(store.load(ColumnSetRows, @[], YES).persistable, "and with those there a preview says so");
            CHECK(store.writes.empty(), "still writing nothing");
        }
        FakeStore store;
        store.values[Cat] = "{\"columns\":[]}";
        store.values[Rows] = toJSON(@[withId(@"custom.gone", entry(@"Gone", @"%gone%"))]);
        CHECK(!store.load(ColumnSetRows, @[], YES).needsPersist, "a repair waits too");
        CHECK(store.load(ColumnSetRows).needsPersist, "for the ordinary load");
    }

    // ------------------------------------------------- an id only Rows' layout holds
    {
        g_context = "rows-ids-migration";
        // 1.6.x dropped the catalogue's ids. Both is in both layouts under different ids, as no save makes
        // them: List's is the one that counts.
        auto stripped = [] {
            FakeStore store;
            store.values[Cat] = toJSON(@[entry(@"Both", @"%both%"), entry(@"Mine", @"%mine%"), entry(@"Spare", @"%spare%")]);
            store.values[Vis] = toJSON(@[withId(@"custom.list", entry(@"Both", @"%both%"))]);
            return store;
        };
        NSArray<ColumnDefinition *> *held = @[withId(@"custom.rows", entry(@"Both", @"%both%")),
                                              withId(@"custom.mine", entry(@"Mine", @"%mine%", 80))];

        FakeStore store = stripped();
        store.values[Rows] = toJSON(held);
        const std::string visible = store.values[Vis], rows = store.values[Rows];
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        CHECK(store.writes == slots({Cat}), "the catalogue only");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.list", @"custom.mine", @"custom.uuid-1"]), "List's, Rows', new");
        CHECK(store.values[Vis] == visible && store.values[Rows] == rows, "neither layout is written");
        checkArray(idsOf([ColumnDefinition shownColumns:store.load(ColumnSetRows).columns]), @[@"custom.mine"],
                   "and Rows still has its column");

        g_context = "rows-ids-migration: missing";
        store = stripped();
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "migrates");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.list", @"custom.uuid-1", @"custom.uuid-2"]), "new ones");

        g_context = "rows-ids-migration: malformed";
        store = stripped();
        store.values[Rows] = "{\"columns\":[{\"id\":\"custom.mine\",\"name\":\"Mine\",\"pattern\":\"%mine%\"},{\"name\":3}]}";
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "List's migration goes on");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.list", @"custom.mine", @"custom.uuid-1"]), "what parses counts");
        CHECK(!store.values.count(RowsAside), "the copy is the load's to make");
        store = stripped();
        store.values[Rows] = "not json at all";
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "nor does one that gives nothing hold it up");

        g_context = "rows-ids-migration: unreadable";
        store = stripped();
        store.values[Rows] = toJSON(held);
        store.unreadable.insert(Rows);
        const auto before = store.values;
        CHECK_EQ(store.launch(), ColumnMigrationStoppedUnreadable, "stops");
        CHECK(store.writes.empty() && store.values == before, "with no write");
        CHECK_EQ(store.generated, 0, "and no id made");
        store.fix();
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "the next launch does it");
        checkArray(idsOf(fromJSON(store.values[Cat])), (@[@"custom.list", @"custom.mine", @"custom.uuid-1"]), "with Rows' id");
    }
    {
        g_context = "rows-ids-editing";
        NSArray<ColumnDefinition *> *held = @[withId(@"custom.mine", entry(@"Mine", @"%mine%", 80))];
        struct Row {
            const char *what;
            const char *rows;
            bool unreadable;
            NSString *id;
            bool saveable;
        };
        const std::string whole = toJSON(held);
        const char *const part = "{\"columns\":[{\"id\":\"custom.mine\",\"name\":\"Mine\",\"pattern\":\"%mine%\"},{\"name\":3}]}";
        const Row rows[] = {
            {"whole", whole.c_str(), false, @"custom.mine", true},
            {"missing", nullptr, false, @"(none)", true},
            {"malformed", part, false, @"custom.mine", true},
            {"unreadable", whole.c_str(), true, @"(none)", false},
        };
        for (const Row &row : rows) {
            g_context = std::string("rows-ids-editing: ") + row.what;
            FakeStore store;
            store.values[Cat] = toJSON(@[entry(@"Mine", @"%mine%")]);
            if (row.rows) store.values[Rows] = row.rows;
            if (row.unreadable) store.unreadable.insert(Rows);
            ColumnCatalogueEdit *edit = store.editing();
            checkArray(idsOf(edit.columns), @[row.id], "the id from the load, so a rename keeps it");
            CHECK_EQ(edit.saveable, row.saveable, "saveable");
            CHECK(store.writes.empty(), "a load doesn't write");
            CHECK_EQ(store.saveEdit(edit), row.saveable ? ColumnMigrationSaved : ColumnMigrationStoppedUnreadable, "the save");
        }

        g_context = "rows-ids-editing: a malformed catalogue";
        // The recovery: what either layout shows goes into the list, or the first save reads as a deletion.
        FakeStore store;
        store.values[Cat] = "not json at all";
        store.values[Vis] = toJSON(@[withId(@"custom.a", entry(@"First", @"%first%"))]);
        store.values[Rows] = toJSON(@[withId(@"custom.a", entry(@"First", @"%first%")), held[0],
                                      withId(@"builtin.album", entry(@"Album", @"%album%"))]);
        ColumnCatalogueEdit *edit = store.editing();
        checkArray(idsOf(edit.columns), (@[@"custom.a", @"custom.mine"]), "List's, then Rows', each once");
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
        checkArray(idsOf(store.load(ColumnSetRows).columns), (@[@"custom.a", @"custom.mine", @"builtin.album"]),
                   "and Rows keeps both");
    }
    {
        g_context = "rows-ids-save";
        // The load gave the id already, so this is an entry that came to the list without one.
        auto save = [](const char *stored, bool unreadable) {
            FakeStore store;
            store.values[Cat] = "{\"columns\":[]}";
            if (stored) store.values[Rows] = stored;
            ColumnCatalogueEdit *edit = store.editing();
            [edit.columns addObject:entry(@"Mine", @"%mine%")];
            if (unreadable) store.unreadable.insert(Rows);
            CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "saved");
            return fromJSON(store.values[Cat])[0].identifier;
        };
        const std::string whole = toJSON(@[withId(@"custom.mine", entry(@"Mine", @"%mine%"))]);
        CHECK([save(whole.c_str(), false) isEqualToString:@"custom.mine"], "Rows' id");
        CHECK([save("{\"columns\":[{\"id\":\"custom.mine\",\"name\":\"Mine\",\"pattern\":\"%mine%\"},7]}", false)
                  isEqualToString:@"custom.mine"], "from a malformed one too");
        CHECK([save(nullptr, false) isEqualToString:@"custom.uuid-1"], "a new one with none stored");
        CHECK([save(whole.c_str(), true) isEqualToString:@"custom.uuid-1"], "as with List's, unreadable gives none");
    }
    {
        g_context = "rows-not-read";
        // With a whole catalogue and its ids, only Rows' own load and save read its document.
        FakeStore store;
        store.values[Cat] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.values[Vis] = toJSON(@[entry(@"Title", @"%title%", 200), withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.values[Rows] = toJSON(@[withId(@"custom.a", entry(@"Mine", @"%mine%"))]);
        store.unreadable.insert(Rows);
        CHECK_EQ(store.launch(), ColumnMigrationMigrated, "the migration, unreadable or not");
        ColumnLayoutLoad *load = store.load();
        CHECK_EQ(store.saveLayout(load.columns), ColumnMigrationSaved, "List's load and save");
        ColumnCatalogueEdit *edit = store.editing();
        CHECK(edit.saveable, "the editor's load");
        CHECK_EQ(store.saveEdit(edit), ColumnMigrationSaved, "and its save");
        CHECK(!store.reads.count(Rows) && !store.reads.count(RowsAside), "none of them read it");
    }

    }
    TEST_MAIN_END();
}
