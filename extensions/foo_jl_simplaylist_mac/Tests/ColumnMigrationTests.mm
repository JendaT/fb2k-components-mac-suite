//
//  ColumnMigrationTests.mm
//  foo_simplaylist_mac
//
//  Stable column ids: the resolution table, the migration runner's failure handling,
//  and what a 1.6.x build makes of the new format. This is permanent user data, so
//  every row and every failure has its own case.
//
//  Fixtures use column names and patterns only: test files are public.
//

// TEST_DEPS: src/Core/ColumnDefinition.mm

#import <Foundation/Foundation.h>
#import "../src/Core/ColumnDefinition.h"
#import "../src/Core/ColumnMigration.h"
#import "TestHarness.h"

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

struct FakeStore {
    std::map<ColumnMigrationSlot, std::string> values;
    std::set<ColumnMigrationSlot> unreadable;  // the read fails
    std::set<ColumnMigrationSlot> refused;     // the write says no and stores nothing
    std::set<ColumnMigrationSlot> dropped;     // the write says yes and stores nothing
    std::set<ColumnMigrationSlot> garbled;     // the write says yes and stores something else
    int writesUntilDeath = -1;                 // after this many writes, nothing works: a restart
    int generated = 0;
    std::vector<ColumnMigrationSlot> writes;

    ColumnMigrationIO io() {
        ColumnMigrationIO result;
        result.read = [this](ColumnMigrationSlot slot, std::string &out) {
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
        for (NSUInteger i = 0; i < 11; i++) checkSameLook(r.columns[i], realProfileVisible()[i], "same look");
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
        for (NSUInteger i = 0; i < 11; i++) checkSameLook(visible[i], realProfileVisible()[i], "same look");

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

        NSArray<ColumnDefinition *> *original = realProfileVisible();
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

    }
    TEST_MAIN_END();
}
