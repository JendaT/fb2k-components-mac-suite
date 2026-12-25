//
//  ColumnDefinitionTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for the ColumnDefinition model, its JSON codec and the pure
//  layout transforms behind the config-backed Store category.
//
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//  Nothing here touches the config store — ColumnDefinition.mm is deliberately
//  free of the foobar2000 SDK, and everything that is not lives in
//  ColumnDefinitionStore.mm, which these tests never link.
//
//  What this covers that nothing did before: the corrupt-config hardening in
//  columnsFromJSON:, the NaN/Inf width clamps on both the read and write paths,
//  and both silent data migrations — including the Playing-column one that
//  someone has to delete at the end of 2026 and until now had no test to
//  confirm removing it is safe.
//

// TEST_DEPS: src/Core/ColumnFitter.mm src/Core/ColumnMigration.mm

#import <Foundation/Foundation.h>
#import "ColumnsOverCore.h"
#import "TestHarness.h"

// -Wnonnull fires on a *literal* nil passed to a parameter inside an
// NS_ASSUME_NONNULL region. Several tests below pass nil on purpose: the
// annotations state the contract callers ought to honour, and neither a corrupt
// config nor a buggy caller honours anything. Routing nil through an opaque
// function keeps the diagnostic enabled for real code while letting the
// hostile-input tests say exactly what they mean.
static NSString *nilString(void) { return nil; }

static ColumnDefinition *col(NSString *name, NSString *pattern, CGFloat width) {
    return [ColumnDefinition columnWithName:name
                                    pattern:pattern
                                      width:width
                                  alignment:ColumnAlignmentLeft];
}

static ColumnDefinition *stretch(CGFloat width) {
    return [ColumnDefinition columnWithName:@"Stretch"
                                    pattern:@"%title%"
                                      width:width
                                  alignment:ColumnAlignmentLeft
                                 autoResize:YES];
}

// A function call, so CHECK's macro arguments survive the commas in an array literal.
static BOOL fit(NSArray<ColumnDefinition *> *columns, CGFloat available) {
    CGFloat undrawn = 0;
    return [ColumnDefinition fitStretchColumns:columns toWidth:available undrawn:&undrawn];
}

static BOOL fitAddingUp(NSArray<ColumnDefinition *> *columns, CGFloat available, CGFloat *undrawn) {
    return [ColumnDefinition fitStretchColumns:columns toWidth:available undrawn:undrawn];
}

static NSArray<NSString *> *namesOf(NSArray<ColumnDefinition *> *columns) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (ColumnDefinition *c in columns) [names addObject:c.name];
    return names;
}

static ColumnDefinition *withId(NSString *identifier, ColumnDefinition *column) {
    column.identifier = identifier;
    return column;
}

static NSArray<ColumnDefinition *> *move(NSArray<ColumnDefinition *> *layout, ColumnDefinition *moved,
                                         ColumnDefinition *_Nullable before) {
    return [ColumnDefinition columns:layout movingColumn:moved before:before];
}

static BOOL canToggle(ColumnDefinition *item, NSArray<ColumnDefinition *> *columns, NSArray<ColumnDefinition *> *items) {
    return [ColumnDefinition canToggleChooserItem:item inColumns:columns allItems:items];
}

static NSUInteger chooser(ColumnDefinition *item, NSArray<ColumnDefinition *> *columns, NSArray<ColumnDefinition *> *items) {
    return [ColumnDefinition indexOfColumnForChooserItem:item inColumns:columns allItems:items];
}

// Round-trip a column array through the codec and hand back what comes out.
static NSArray<ColumnDefinition *> *roundTrip(NSArray<ColumnDefinition *> *columns) {
    NSString *json = [ColumnDefinition columnsToJSON:columns];
    return [ColumnDefinition columnsFromJSON:json];
}

// A JSON document's root, or nil if it isn't an object.
static NSDictionary *_Nullable rootOf(NSString *_Nullable json) {
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [root isKindOfClass:[NSDictionary class]] ? root : nil;
}

static NSString *jsonText(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

// What a later version might have written: a schema, a field at the root, and per entry a field
// this build doesn't know beside 1.6.x's clickable, which this build no longer reads either.
static NSString *laterDocument(void) {
    return jsonText(@{
        @"schema": @3,
        @"later_root": @{@"a": @[@1, @2], @"b": @"text"},
        @"columns": @[
            @{@"id": @"builtin.title", @"name": @"Title", @"pattern": @"%title%", @"width": @200,
              @"alignment": @"left", @"auto_resize": @YES, @"later_entry": @[@"x", [NSNull null]], @"clickable": @YES},
            @{@"name": @"Mine", @"pattern": @"%mine%", @"width": @80, @"alignment": @"right"},
        ],
    });
}

int main(void) {
    @autoreleasepool {

    // ---------------------------------------------------------------- model
    {
        g_context = "model-defaults";
        ColumnDefinition *c = [[ColumnDefinition alloc] init];
        CHECK([c.name isEqualToString:@""], "name defaults to empty");
        CHECK([c.pattern isEqualToString:@""], "pattern defaults to empty");
        CHECK_FLOAT_EQ(c.width, 100, "width default");
        CHECK_EQ(c.alignment, ColumnAlignmentLeft, "alignment default");
        CHECK(!c.autoResize, "autoResize default off");
        CHECK(c.identifier == nil, "no id by default");
        CHECK_EQ(c.kind, ColumnKindTitleFormat, "title format by default");
        CHECK(!c.hidden, "shown by default");
    }

    {
        g_context = "model-copy";
        ColumnDefinition *c = col(@"Title", @"%title%", 250);
        c.autoResize = YES;
        c.alignment = ColumnAlignmentRight;
        c.identifier = @"custom.a";
        c.hidden = YES;

        ColumnDefinition *copy = [c copy];
        CHECK(copy != c, "copy is a distinct object");
        CHECK([copy.name isEqualToString:@"Title"], "copy carries name");
        CHECK([copy.pattern isEqualToString:@"%title%"], "copy carries pattern");
        CHECK_FLOAT_EQ(copy.width, 250, "copy carries width");
        CHECK_EQ(copy.alignment, ColumnAlignmentRight, "copy carries alignment");
        CHECK(copy.autoResize, "copy carries autoResize");
        CHECK([copy.identifier isEqualToString:@"custom.a"], "copy carries id");
        CHECK(copy.hidden, "copy carries hidden");
        CHECK(copy.storedFields == nil, "nothing stored, nothing carried");

        c.storedFields = @{@"later_entry": @7, @"name": @"Old"};
        ColumnDefinition *withStored = [c copy];
        CHECK([withStored.storedFields isEqualToDictionary:(@{@"later_entry": @7, @"name": @"Old"})],
              "copy carries the stored entry");

        // Mutating the copy must not reach back into the original — the rename
        // transform relies on this to avoid editing a layout a panel is using.
        copy.name = @"Other";
        CHECK([c.name isEqualToString:@"Title"], "original unaffected by copy mutation");
    }

    {
        g_context = "kind";
        // Derived from the pattern alone, so a custom column using the sentinel keeps
        // working, and read per cell per frame, so it's no string compare.
        ColumnDefinition *c = col(@"Mine", @"__queue_position__", 40);
        CHECK_EQ(c.kind, ColumnKindQueuePosition, "the sentinel");
        CHECK_EQ(((ColumnDefinition *)[c copy]).kind, ColumnKindQueuePosition, "a copy keeps it");
        c.pattern = @"%title%";
        CHECK_EQ(c.kind, ColumnKindTitleFormat, "follows the pattern");
        c.pattern = @"__queue_position__";
        CHECK_EQ(c.kind, ColumnKindQueuePosition, "both ways");
        c.pattern = nilString();
        CHECK_EQ(c.kind, ColumnKindTitleFormat, "nil pattern");
        CHECK_EQ(col(@"Queue #", @"__queue_position__ ", 40).kind, ColumnKindTitleFormat, "the exact string only");
    }

    {
        g_context = "alignment-strings";
        CHECK_EQ([ColumnDefinition alignmentFromString:@"center"], ColumnAlignmentCenter, "center");
        CHECK_EQ([ColumnDefinition alignmentFromString:@"right"], ColumnAlignmentRight, "right");
        CHECK_EQ([ColumnDefinition alignmentFromString:@"left"], ColumnAlignmentLeft, "left");
        // Case-insensitive, and anything unrecognised falls back to left.
        CHECK_EQ([ColumnDefinition alignmentFromString:@"RIGHT"], ColumnAlignmentRight, "uppercase right");
        CHECK_EQ([ColumnDefinition alignmentFromString:@"sideways"], ColumnAlignmentLeft, "unknown -> left");
        CHECK_EQ([ColumnDefinition alignmentFromString:@""], ColumnAlignmentLeft, "empty -> left");

        CHECK([[ColumnDefinition stringFromAlignment:ColumnAlignmentCenter] isEqualToString:@"center"], "to center");
        CHECK([[ColumnDefinition stringFromAlignment:ColumnAlignmentRight] isEqualToString:@"right"], "to right");
        CHECK([[ColumnDefinition stringFromAlignment:ColumnAlignmentLeft] isEqualToString:@"left"], "to left");

        // Every alignment must survive a string round trip, or a persisted
        // layout silently left-aligns on reload.
        ColumnAlignment all[] = {ColumnAlignmentLeft, ColumnAlignmentCenter, ColumnAlignmentRight};
        for (ColumnAlignment a : all) {
            NSString *s = [ColumnDefinition stringFromAlignment:a];
            CHECK_EQ([ColumnDefinition alignmentFromString:s], a, "alignment round trip");
        }
    }

    // ------------------------------------------------------------ JSON: read
    {
        g_context = "fromJSON-garbage";
        checkArray([ColumnDefinition columnsFromJSON:nilString()], @[], "nil -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@""], @[], "empty string -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@"not json at all"], @[], "non-JSON -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@"{"], @[], "truncated -> empty");

        // A top-level array parses as valid JSON but is not a dictionary;
        // subscripting it would raise on every panel construction.
        checkArray([ColumnDefinition columnsFromJSON:@"[1,2,3]"], @[], "top-level array -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@"\"a string\""], @[], "top-level string -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@"{}"], @[], "no columns key -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@"{\"columns\":\"nope\"}"], @[], "columns not an array -> empty");
        checkArray([ColumnDefinition columnsFromJSON:@"{\"columns\":{}}"], @[], "columns is a dict -> empty");
    }

    {
        g_context = "fromJSON-entry-types";
        // Corrupted entries are skipped individually; the good ones survive.
        NSString *json = @"{\"columns\":["
                          "{\"name\":\"Good\",\"pattern\":\"%title%\",\"width\":120},"
                          "\"just a string\","
                          "{\"name\":42,\"pattern\":\"%x%\"},"
                          "{\"name\":\"NoPattern\"},"
                          "{\"name\":\"BadPattern\",\"pattern\":[1,2]},"
                          "{\"name\":\"AlsoGood\",\"pattern\":\"%artist%\"}"
                          "]}";
        NSArray<ColumnDefinition *> *cols = [ColumnDefinition columnsFromJSON:json];
        checkArray(namesOf(cols), (@[@"Good", @"AlsoGood"]), "only well-typed entries kept");
        CHECK_FLOAT_EQ(cols[0].width, 120, "width parsed");
        CHECK_FLOAT_EQ(cols[1].width, 100, "missing width -> default");
    }

    {
        g_context = "fromJSON-field-types";
        // Wrong types on optional fields fall back to defaults rather than
        // being sent messages they do not respond to.
        NSString *json = @"{\"columns\":[{"
                          "\"name\":\"C\",\"pattern\":\"%p%\","
                          "\"width\":\"wide\",\"alignment\":7,"
                          "\"auto_resize\":\"yes\""
                          "}]}";
        NSArray<ColumnDefinition *> *cols = [ColumnDefinition columnsFromJSON:json];
        CHECK_EQ(cols.count, 1, "entry survives bad optional fields");
        CHECK_FLOAT_EQ(cols[0].width, 100, "non-number width -> default");
        CHECK_EQ(cols[0].alignment, ColumnAlignmentLeft, "non-string alignment -> left");
        CHECK(!cols[0].autoResize, "non-number auto_resize -> NO");
    }

    {
        g_context = "parse-status";
        // Corrupt is not empty: the difference decides whether anything may be written.
        struct Case {
            NSString *json;
            NSInteger count;  // -1: nil
            NSUInteger skipped;
            const char *what;
        };
        const Case cases[] = {
            {nilString(), -1, 0, "nil"},
            {@"", -1, 0, "empty string"},
            {@"not json at all", -1, 0, "non-JSON"},
            {@"{", -1, 0, "truncated"},
            {@"[1,2,3]", -1, 0, "top-level array"},
            {@"\"a string\"", -1, 0, "top-level string"},
            {@"{}", -1, 0, "no columns key"},
            {@"{\"columns\":\"nope\"}", -1, 0, "columns not an array"},
            {@"{\"columns\":{}}", -1, 0, "columns is a dict"},
            {@"{\"columns\":[]}", 0, 0, "a real empty list"},
            {@"{\"columns\":[1,\"two\",{\"name\":\"NoPattern\"}]}", -1, 3, "nothing usable"},
            {@"{\"columns\":[{\"name\":\"A\",\"pattern\":\"%a%\"}]}", 1, 0, "one good entry"},
            {@"{\"columns\":[{\"name\":\"A\",\"pattern\":\"%a%\"},7,{\"name\":3,\"pattern\":\"\"}]}", 1, 2, "good and bad"},
        };
        for (const Case &c : cases) {
            NSUInteger skipped = 99;
            NSArray<ColumnDefinition *> *parsed = [ColumnDefinition parseColumnsJSON:c.json skippedEntries:&skipped];
            CHECK_EQ(parsed ? (NSInteger)parsed.count : -1, c.count, c.what);
            CHECK_EQ(skipped, c.skipped, c.what);
            NSArray<ColumnDefinition *> *plain = [ColumnDefinition parseColumnsJSON:c.json];
            CHECK_EQ(plain ? (NSInteger)plain.count : -1, c.count, c.what);
            // The wrapper turns every failure into the empty list it always returned.
            CHECK_EQ([ColumnDefinition columnsFromJSON:c.json].count, parsed.count, c.what);
        }
    }

    {
        g_context = "parse-ids";
        NSString *json = @"{\"columns\":["
                          "{\"id\":\"builtin.title\",\"name\":\"A\",\"pattern\":\"\"},"
                          "{\"id\":7,\"name\":\"B\",\"pattern\":\"\"},"
                          "{\"id\":\"\",\"name\":\"C\",\"pattern\":\"\"},"
                          "{\"id\":null,\"name\":\"D\",\"pattern\":\"\"},"
                          "{\"name\":\"E\",\"pattern\":\"\"}"
                          "]}";
        NSArray<ColumnDefinition *> *cols = [ColumnDefinition columnsFromJSON:json];
        CHECK_EQ(cols.count, 5, "an id can't cost an entry");
        CHECK([cols[0].identifier isEqualToString:@"builtin.title"], "read");
        for (NSUInteger i = 1; i < 5; i++) CHECK(cols[i].identifier == nil, "wrong type, empty, null or none: no id");
    }

    {
        g_context = "fromJSON-width-clamp";
        // Persisted widths are known to go bad; they flow into NSRect math and
        // hit-testing, so the read path clamps them.
        NSString *json = @"{\"columns\":["
                          "{\"name\":\"Zero\",\"pattern\":\"\",\"width\":0},"
                          "{\"name\":\"Negative\",\"pattern\":\"\",\"width\":-500},"
                          "{\"name\":\"Huge\",\"pattern\":\"\",\"width\":1e9},"
                          "{\"name\":\"Small\",\"pattern\":\"\",\"width\":24}"
                          "]}";
        NSArray<ColumnDefinition *> *cols = [ColumnDefinition columnsFromJSON:json];
        CHECK_EQ(cols.count, 4, "all four entries kept");
        CHECK_FLOAT_EQ(cols[0].width, 100, "zero width -> default");
        CHECK_FLOAT_EQ(cols[1].width, 100, "negative width -> default");
        CHECK_FLOAT_EQ(cols[2].width, 10000, "huge width capped");
        // No higher floor: stock columns legitimately persist widths of 24.
        CHECK_FLOAT_EQ(cols[3].width, 24, "small but legitimate width preserved");
    }

    {
        g_context = "fromJSON-keeps-track-no";
        // The decoder also reads the custom-column catalogue, so a user's column
        // named "Track no" has to survive it. What happens to the legacy built-in
        // of that name is ColumnMigrationTests' "track-no".
        NSString *json = @"{\"columns\":["
                          "{\"name\":\"Track no\",\"pattern\":\"%tracknumber%\"},"
                          "{\"name\":\"#\",\"pattern\":\"%tracknumber%\"},"
                          "{\"name\":\"Title\",\"pattern\":\"%title%\"}"
                          "]}";
        NSArray<ColumnDefinition *> *decoded = [ColumnDefinition columnsFromJSON:json];
        checkArray(namesOf(decoded), (@[@"Track no", @"#", @"Title"]),
                   "decoder keeps Track no");
        CHECK(![namesOf([ColumnDefinition availableColumnTemplates]) containsObject:@"Track no"],
              "no template named Track no");
    }

    // ----------------------------------------------------------- JSON: write
    {
        g_context = "toJSON-round-trip";
        ColumnDefinition *a = col(@"Title", @"%title%", 250);
        a.autoResize = YES;
        a.alignment = ColumnAlignmentLeft;
        ColumnDefinition *b = col(@"Duration", @"%length%", 50);
        b.alignment = ColumnAlignmentRight;
        ColumnDefinition *c = col(@"Rating", @"%rating%", 70);
        c.alignment = ColumnAlignmentCenter;
        c.identifier = @"sdk.AAAA";

        NSArray<ColumnDefinition *> *out = roundTrip(@[a, b, c]);
        CHECK_EQ(out.count, 3, "all columns survive the round trip");
        checkArray(namesOf(out), (@[@"Title", @"Duration", @"Rating"]), "order preserved");
        CHECK([out[0].pattern isEqualToString:@"%title%"], "pattern preserved");
        CHECK_FLOAT_EQ(out[0].width, 250, "width preserved");
        CHECK(out[0].autoResize, "autoResize preserved");
        CHECK_EQ(out[1].alignment, ColumnAlignmentRight, "right alignment preserved");
        CHECK_EQ(out[2].alignment, ColumnAlignmentCenter, "center alignment preserved");
        CHECK([out[2].identifier isEqualToString:@"sdk.AAAA"], "id preserved");
        CHECK(out[0].identifier == nil, "no id stays no id");
    }

    {
        g_context = "toJSON-fields";
        // One more field per entry, and nothing else: what 1.6.x reads stays.
        ColumnDefinition *c = col(@"Mine", @"%mine%", 80);
        c.identifier = @"custom.a";
        c.hidden = YES;
        NSData *data = [[ColumnDefinition columnsToJSON:@[c, col(@"Other", @"%o%", 90)]] dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSSet *first = [NSSet setWithArray:[root[@"columns"][0] allKeys]];
        CHECK([first isEqualToSet:([NSSet setWithArray:@[@"id", @"name", @"pattern", @"width", @"alignment"]])],
              "id added; hidden and kind are runtime only");
        NSSet *second = [NSSet setWithArray:[root[@"columns"][1] allKeys]];
        CHECK([second isEqualToSet:([NSSet setWithArray:@[@"name", @"pattern", @"width", @"alignment"]])],
              "no id: no key");
    }

    {
        g_context = "toJSON-empty";
        // An empty column list is a legitimate value and must serialise to a
        // non-empty document — the persist funnel treats empty output as
        // failure, because storing "" is the config store's DELETE idiom.
        NSString *json = [ColumnDefinition columnsToJSON:@[]];
        CHECK(json != nil, "empty list serialises to non-nil");
        CHECK(json.length > 0, "empty list serialises to non-empty string");
        checkArray([ColumnDefinition columnsFromJSON:json], @[], "and reads back as empty");
    }

    {
        g_context = "toJSON-nan-width";
        // +dataWithJSONObject: RAISES for a NaN or infinite value rather than
        // setting `error`, so an unclamped width would take down the caller.
        // The write path applies the same fallback as the read path.
        ColumnDefinition *nan = col(@"NaN", @"%x%", NAN);
        ColumnDefinition *inf = col(@"Inf", @"%y%", INFINITY);
        ColumnDefinition *neg = col(@"Neg", @"%z%", -1);

        NSString *json = [ColumnDefinition columnsToJSON:@[nan, inf, neg]];
        CHECK(json != nil, "non-finite widths do not fail serialisation");

        NSArray<ColumnDefinition *> *out = [ColumnDefinition columnsFromJSON:json];
        CHECK_EQ(out.count, 3, "all three survive");
        CHECK_FLOAT_EQ(out[0].width, 100, "NaN width written as default");
        CHECK_FLOAT_EQ(out[1].width, 100, "Inf width written as default");
        CHECK_FLOAT_EQ(out[2].width, 100, "negative width written as default");
    }

    {
        g_context = "toJSON-nil-fields";
        // name/pattern are `copy` properties that can still be set to nil;
        // a nil value in the dictionary literal would crash.
        ColumnDefinition *c = [[ColumnDefinition alloc] init];
        c.name = nilString();
        c.pattern = nilString();
        NSString *json = [ColumnDefinition columnsToJSON:@[c]];
        CHECK(json != nil, "nil name/pattern serialise");
        NSArray<ColumnDefinition *> *out = [ColumnDefinition columnsFromJSON:json];
        CHECK_EQ(out.count, 1, "entry round trips");
        CHECK([out[0].name isEqualToString:@""], "nil name becomes empty");
        CHECK([out[0].pattern isEqualToString:@""], "nil pattern becomes empty");
    }

    // ----------------------------------- JSON: a schema, and fields from a later version
    {
        g_context = "toJSON-schema";
        NSDictionary *root = rootOf([ColumnDefinition columnsToJSON:@[col(@"Title", @"%title%", 250)]]);
        CHECK([[NSSet setWithArray:root.allKeys] isEqualToSet:([NSSet setWithArray:@[@"columns", @"schema"]])],
              "columns and a schema at the root, nothing else");
        CHECK([root[@"schema"] isEqual:@1], "this build's schema");
        CHECK([rootOf([ColumnDefinition columnsToJSON:@[] overJSON:nil])[@"schema"] isEqual:@1], "over nothing: the same");
    }
    {
        g_context = "parse-keeps-each-entry";
        NSString *stored = laterDocument();
        NSArray<ColumnDefinition *> *parsed = [ColumnDefinition parseColumnsJSON:stored];
        CHECK_EQ(parsed.count, 2, "both entries");
        CHECK([parsed[0].storedFields isEqualToDictionary:rootOf(stored)[@"columns"][0]], "the first entry as stored");
        CHECK([parsed[1].storedFields isEqualToDictionary:rootOf(stored)[@"columns"][1]], "the second, with no extra field");
        CHECK(parsed[0].autoResize && [parsed[0].identifier isEqualToString:@"builtin.title"], "known fields read as before");
        CHECK(col(@"New", @"%new%", 10).storedFields == nil, "a column made here has none");
    }
    {
        g_context = "toJSON-over-keeps-unknown-fields";
        NSString *stored = laterDocument();
        NSArray<ColumnDefinition *> *parsed = [ColumnDefinition parseColumnsJSON:stored];
        NSDictionary *root = rootOf([ColumnDefinition columnsToJSON:parsed overJSON:stored]);
        CHECK([root[@"later_root"] isEqual:rootOf(stored)[@"later_root"]], "the root's unknown field");
        CHECK([root[@"schema"] isEqual:@3], "a higher schema stays");
        NSDictionary *first = root[@"columns"][0];
        CHECK([first isEqualToDictionary:rootOf(stored)[@"columns"][0]], "the first entry, every field as it was");
        CHECK([first[@"clickable"] isEqual:@YES], "1.6.x's clickable among them");
        CHECK([root[@"columns"][1] isEqualToDictionary:rootOf(stored)[@"columns"][1]], "the second entry as it was");

        NSArray<ColumnDefinition *> *again = [ColumnDefinition parseColumnsJSON:[ColumnDefinition columnsToJSON:parsed overJSON:stored]];
        CHECK_EQ(again.count, 2, "reads back");
        CHECK([again[0].name isEqualToString:@"Title"] && again[0].autoResize && fabs(again[0].width - 200) < 0.001 &&
                  again[1].alignment == ColumnAlignmentRight,
              "with the same known fields");
    }
    {
        g_context = "toJSON-over-known-fields-win";
        // The stored entry says one thing, the column another: the column's is written.
        NSString *stored = jsonText(@{@"columns": @[@{@"id": @"builtin.title", @"name": @"Old", @"pattern": @"%old%",
                                                      @"width": @50, @"alignment": @"right", @"auto_resize": @YES,
                                                      @"later_entry": @1},
                                                    @{@"name": @"Gone", @"pattern": @"%gone%"}]});
        ColumnDefinition *c = [ColumnDefinition parseColumnsJSON:stored][0];
        c.identifier = nil;
        c.name = @"New";
        c.pattern = @"%new%";
        c.width = 70;
        c.alignment = ColumnAlignmentCenter;
        c.autoResize = NO;
        NSDictionary *root = rootOf([ColumnDefinition columnsToJSON:@[c] overJSON:stored]);
        NSArray *entries = root[@"columns"];
        CHECK_EQ(entries.count, 1, "the columns are this build's, not the stored list");
        CHECK([entries[0] isEqualToDictionary:(@{@"name": @"New", @"pattern": @"%new%", @"width": @70,
                                                 @"alignment": @"center", @"later_entry": @1})],
              "known fields win; no id when empty and no auto_resize when NO, though both were stored");
        CHECK([root[@"schema"] isEqual:@1], "no stored schema: this build's");
    }
    {
        g_context = "toJSON-over-wrong-typed-known-fields";
        // A known field the parser couldn't use is the parser's value at the save, never the stored junk.
        NSString *stored = jsonText(@{@"columns": @[@{@"id": @5, @"name": @"Mine", @"pattern": @"%mine%",
                                                      @"width": @"wide", @"alignment": @7, @"auto_resize": @"yes"}]});
        NSArray<ColumnDefinition *> *parsed = [ColumnDefinition parseColumnsJSON:stored];
        NSDictionary *entry = rootOf([ColumnDefinition columnsToJSON:parsed overJSON:stored])[@"columns"][0];
        CHECK([entry isEqualToDictionary:(@{@"name": @"Mine", @"pattern": @"%mine%", @"width": @100, @"alignment": @"left"})],
              "the parser's values, and the junk id and auto_resize gone");
    }
    {
        g_context = "toJSON-auto-resize-true-then-false";
        ColumnDefinition *c = col(@"Title", @"%title%", 250);
        c.autoResize = YES;
        NSString *first = [ColumnDefinition columnsToJSON:@[c]];
        CHECK([rootOf(first)[@"columns"][0][@"auto_resize"] isEqual:@YES], "written when YES");
        ColumnDefinition *read = [ColumnDefinition parseColumnsJSON:first][0];
        read.autoResize = NO;
        NSDictionary *entry = rootOf([ColumnDefinition columnsToJSON:@[read] overJSON:first])[@"columns"][0];
        CHECK(entry[@"auto_resize"] == nil, "taken out when NO, though the stored entry had it");
        read.autoResize = YES;
        entry = rootOf([ColumnDefinition columnsToJSON:@[read] overJSON:first])[@"columns"][0];
        CHECK([entry[@"auto_resize"] isEqual:@YES], "and back");
    }
    {
        g_context = "toJSON-over-schema";
        struct Case {
            const char *what;
            NSString *stored;
            NSInteger schema;
        };
        const Case cases[] = {
            {"higher kept", @"{\"schema\":7,\"columns\":[]}", 7},
            {"equal", @"{\"schema\":1,\"columns\":[]}", 1},
            {"lower raised", @"{\"schema\":0,\"columns\":[]}", 1},
            {"negative raised", @"{\"schema\":-4,\"columns\":[]}", 1},
            {"a string counts as absent", @"{\"schema\":\"9\",\"columns\":[]}", 1},
            {"null counts as absent", @"{\"schema\":null,\"columns\":[]}", 1},
            {"an object counts as absent", @"{\"schema\":{\"v\":9},\"columns\":[]}", 1},
            {"absent", @"{\"columns\":[]}", 1},
        };
        for (const Case &c : cases) {
            NSDictionary *root = rootOf([ColumnDefinition columnsToJSON:@[col(@"A", @"%a%", 10)] overJSON:c.stored]);
            CHECK([root[@"schema"] isEqual:@(c.schema)], c.what);
        }
    }
    {
        g_context = "toJSON-over-a-root-that-isn't-an-object";
        // Nothing to keep: the root is columns and this build's schema, as over nothing.
        unichar lone = 0xD800;
        NSString *const roots[] = {
            @"[1,2,3]", @"\"text\"", @"7", @"null", @"not json at all", @"{", @"",
            [NSString stringWithCharacters:&lone length:1],  // no UTF-8 for it
        };
        NSString *plain = [ColumnDefinition columnsToJSON:@[col(@"A", @"%a%", 10)]];
        for (NSString *stored : roots) {
            CHECK([[ColumnDefinition columnsToJSON:@[col(@"A", @"%a%", 10)] overJSON:stored] isEqualToString:plain],
                  stored.UTF8String ?: "lone surrogate");
        }
    }
    {
        g_context = "toJSON-over-stored-fields-that-aren't-an-object";
        // The property says NSDictionary; nothing stops a caller. The encoder starts that entry from nothing.
        ColumnDefinition *c = col(@"A", @"%a%", 10);
        c.storedFields = (NSDictionary *)(id)@"junk";
        NSDictionary *entry = rootOf([ColumnDefinition columnsToJSON:@[c]])[@"columns"][0];
        CHECK([entry isEqualToDictionary:(@{@"name": @"A", @"pattern": @"%a%", @"width": @10, @"alignment": @"left"})],
              "known fields only");
    }
    {
        g_context = "toJSON-same-bytes";
        // Sorted keys: the same columns over the same document give the same bytes, whatever order the stored keys
        // came in or however the dictionaries were put together.
        NSString *a = @"{\"later\":1,\"schema\":1,\"columns\":[{\"z\":1,\"name\":\"A\",\"pattern\":\"%a%\",\"width\":10,\"alignment\":\"left\"}]}";
        NSString *b = @"{\"columns\":[{\"alignment\":\"left\",\"width\":10,\"pattern\":\"%a%\",\"name\":\"A\",\"z\":1}],\"schema\":1,\"later\":1}";
        NSString *fromA = [ColumnDefinition columnsToJSON:[ColumnDefinition parseColumnsJSON:a] overJSON:a];
        NSString *fromB = [ColumnDefinition columnsToJSON:[ColumnDefinition parseColumnsJSON:b] overJSON:b];
        CHECK([fromA isEqualToString:fromB], "the same bytes");
        CHECK([[ColumnDefinition columnsToJSON:[ColumnDefinition parseColumnsJSON:fromA] overJSON:fromA] isEqualToString:fromA],
              "and a save over its own output changes nothing");
    }

    // ------------------------------------------------------- hidden columns
    {
        g_context = "shown-columns";
        ColumnDefinition *a = col(@"A", @"%a%", 10);
        ColumnDefinition *gone = col(@"Gone", @"%gone%", 20);
        gone.hidden = YES;
        ColumnDefinition *b = col(@"B", @"%b%", 30);
        NSArray<ColumnDefinition *> *shown = [ColumnDefinition shownColumns:@[a, gone, b]];
        checkArray(namesOf(shown), (@[@"A", @"B"]), "hidden left out, order kept");
        // A width set through the shown list has to reach what gets saved.
        CHECK(shown[0] == a && shown[1] == b, "the same objects");
        checkArray(namesOf([ColumnDefinition shownColumns:@[]]), @[], "empty stays empty");
    }

    {
        g_context = "move-without-hidden-is-the-old-reorder";
        // Every from and to the header can send, against the array arithmetic this replaces.
        NSArray<ColumnDefinition *> *layout = @[col(@"A", @"", 1), col(@"B", @"", 1), col(@"C", @"", 1), col(@"D", @"", 1)];
        for (NSInteger from = 0; from < 4; from++) {
            for (NSInteger to = 0; to <= 4; to++) {
                NSMutableArray<ColumnDefinition *> *old = [layout mutableCopy];
                ColumnDefinition *moved = old[from];
                [old removeObjectAtIndex:from];
                NSInteger insert = to > from ? to - 1 : to;
                [old insertObject:moved atIndex:MAX(0, MIN((NSInteger)old.count, insert))];

                ColumnDefinition *before = to < 4 ? layout[to] : nil;
                checkArray(namesOf(move(layout, layout[from], before)), namesOf(old), "same order");
            }
        }
    }

    {
        g_context = "move-with-hidden";
        ColumnDefinition *a = col(@"A", @"", 1);
        ColumnDefinition *gone = col(@"Gone", @"", 1);
        gone.hidden = YES;
        ColumnDefinition *b = col(@"B", @"", 1);
        ColumnDefinition *c = col(@"C", @"", 1);
        NSArray<ColumnDefinition *> *layout = @[a, gone, b, c];
        checkArray(namesOf(move(layout, c, b)), (@[@"A", @"Gone", @"C", @"B"]), "hidden keeps its place");
        checkArray(namesOf(move(layout, b, a)), (@[@"B", @"A", @"Gone", @"C"]), "the others keep their order");
        checkArray(namesOf(move(layout, a, nil)), (@[@"Gone", @"B", @"C", @"A"]), "nil is the end");
        checkArray(namesOf(move(layout, a, a)), (@[@"A", @"Gone", @"B", @"C"]), "before itself changes nothing");
        checkArray(namesOf(move(layout, col(@"Other", @"", 1), a)), (@[@"A", @"Gone", @"B", @"C"]), "not in the layout: unchanged");
        checkArray(namesOf(layout), (@[@"A", @"Gone", @"B", @"C"]), "input unchanged");
        CHECK(move(layout, c, b)[3] == b, "the same objects");
    }

    // ---------------------------------------------------------- column chooser
    {
        g_context = "chooser-two-same-named";
        // The profile with a custom Date beside the built-in Date. Each has its own item.
        ColumnDefinition *builtinDate = withId(@"builtin.date", col(@"Date", @"%date%", 60));
        ColumnDefinition *customDate = withId(@"custom.d", col(@"Date", @"[%date%]", 60));
        NSArray<ColumnDefinition *> *items = @[builtinDate, customDate];

        NSArray<ColumnDefinition *> *builtinShown = @[withId(@"builtin.title", col(@"Title", @"", 1)), withId(@"builtin.date", col(@"Date", @"%date%", 80))];
        CHECK_EQ(chooser(builtinDate, builtinShown, items), 1, "the built-in item finds its column");
        CHECK_EQ(chooser(customDate, builtinShown, items), NSNotFound, "and the custom one doesn't");

        NSArray<ColumnDefinition *> *customShown = @[withId(@"custom.d", col(@"Date", @"[%date%]", 80))];
        CHECK_EQ(chooser(builtinDate, customShown, items), NSNotFound, "the other way round");
        CHECK_EQ(chooser(customDate, customShown, items), 0, "the other way round");

        NSArray<ColumnDefinition *> *bothShown = @[withId(@"custom.d", col(@"Date", @"[%date%]", 80)), withId(@"builtin.date", col(@"Date", @"%date%", 80))];
        CHECK_EQ(chooser(builtinDate, bothShown, items), 1, "both shown: its own");
        CHECK_EQ(chooser(customDate, bothShown, items), 0, "both shown: its own");
    }

    {
        g_context = "chooser-no-id-to-go-by";
        // A legacy column, or one with no id at all, belongs to the first item of its name,
        // so it can still be taken off from the menu.
        ColumnDefinition *builtinDate = withId(@"builtin.date", col(@"Date", @"%date%", 60));
        ColumnDefinition *customDate = withId(@"custom.d", col(@"Date", @"[%date%]", 60));
        NSArray<ColumnDefinition *> *items = @[builtinDate, customDate];
        NSArray<ColumnDefinition *> *edited = @[withId(@"legacy.Date", col(@"Date", @"%date% edited", 80))];
        CHECK_EQ(chooser(builtinDate, edited, items), 0, "the first of the name");
        CHECK_EQ(chooser(customDate, edited, items), NSNotFound, "not the second");

        // A provider's column with a null GUID has no id either.
        ColumnDefinition *noGuid = col(@"Rating", @"%rating%", 60);
        CHECK_EQ(chooser(noGuid, @[withId(@"legacy.Rating", col(@"Rating", @"%rating%", 60))], @[noGuid]), 0, "legacy id");
        CHECK_EQ(chooser(noGuid, @[col(@"Rating", @"%rating%", 60)], @[noGuid]), 0, "no id");
        CHECK_EQ(chooser(noGuid, @[withId(@"custom.r", col(@"Rating", @"%rating%", 60))], @[noGuid]), 0, "an item with no id goes by name");

        // Its own column comes first, then the one it can only claim by name.
        ColumnDefinition *mine = withId(@"custom.a", col(@"Mine", @"%mine%", 60));
        NSArray<ColumnDefinition *> *both = @[withId(@"legacy.Mine", col(@"Mine", @"%old%", 60)), withId(@"custom.a", col(@"Mine", @"%mine%", 60))];
        CHECK_EQ(chooser(mine, both, @[mine]), 1, "its own first");
        CHECK_EQ(chooser(mine, @[both[0]], @[mine]), 0, "then by name");

        CHECK_EQ(chooser(builtinDate, @[withId(@"custom.d", col(@"Date", @"[%date%]", 80))], @[builtinDate]), NSNotFound,
                 "a column with an id of its own is never claimed by name");
        CHECK_EQ(chooser(builtinDate, @[], items), NSNotFound, "nothing shown");
    }

    {
        g_context = "chooser-last-shown-column";
        ColumnDefinition *title = withId(@"builtin.title", col(@"Title", @"%title%", 100));
        ColumnDefinition *artist = withId(@"builtin.artist", col(@"Artist", @"%artist%", 100));
        NSArray<ColumnDefinition *> *items = @[title, artist];
        ColumnDefinition *away = withId(@"sdk.AAAA", col(@"Away", @"%away%", 100));
        away.hidden = YES;
        ColumnDefinition *noId = col(@"Title", @"%title%", 100);
        struct Row {
            const char *what;
            ColumnDefinition *item;
            NSArray<ColumnDefinition *> *columns;
            BOOL can;
        };
        const Row rows[] = {
            {"the only one shown", title, @[title], NO},
            {"the only one shown, by name", title, @[noId], NO},
            {"the only one shown, with one away", title, @[away, title], NO},
            {"another to add", artist, @[title], YES},
            {"one of two", title, @[title, artist], YES},
            {"the other of two", artist, @[title, artist], YES},
            {"nothing shown: only adds", title, @[], YES},
            {"nothing shown but one away: only adds", title, @[away], YES},
        };
        for (const Row &row : rows) {
            g_context = std::string("chooser-last-shown-column: ") + row.what;
            CHECK_EQ(canToggle(row.item, row.columns, items), row.can, "can toggle");
        }
    }
    {
        g_context = "chooser-items-of-a-set";
        NSArray<ColumnDefinition *> *components = @[withId(@"sdk.A", col(@"Rating", @"%rating%", 60))];
        NSArray<ColumnDefinition *> *custom = @[withId(@"custom.m", col(@"Mine", @"%mine%", 60))];
        NSArray<ColumnDefinition *> *list = [ColumnDefinition chooserItemsOfSet:ColumnSetList components:components custom:custom];
        NSArray<ColumnDefinition *> *rows = [ColumnDefinition chooserItemsOfSet:ColumnSetRows components:components custom:custom];
        NSArray<NSString *> *builtins = [[ColumnDefinition availableColumnTemplates] valueForKey:@"identifier"];
        checkArray([list valueForKey:@"identifier"], [builtins arrayByAddingObjectsFromArray:@[@"sdk.A", @"custom.m"]],
                   "List: built in, components', custom");
        NSArray<NSString *> *always = [[ColumnDefinition rowsAlwaysShownColumns] valueForKey:@"identifier"];
        checkArray(always, (@[@"builtin.playing", @"builtin.title", @"builtin.artist"]), "what Rows always shows");
        NSMutableArray<NSString *> *rest = [[list valueForKey:@"identifier"] mutableCopy];
        [rest removeObjectsInArray:always];
        checkArray([rows valueForKey:@"identifier"], rest, "Rows: the same without those");
        const auto lengthIn = [](NSArray<ColumnDefinition *> *items) -> NSString * {
            for (ColumnDefinition *item in items) {
                if ([item.identifier isEqualToString:@"builtin.duration"]) return item.pattern;
            }
            return nil;
        };
        CHECK([lengthIn(list) isEqualToString:@"%length%"], "List's Duration");
        CHECK([lengthIn(rows) isEqualToString:[ColumnDefinition defaultRowsColumns][0].pattern], "Rows' is its default's");
    }
    {
        g_context = "a chooser's choice";
        ColumnDefinition *title = withId(@"builtin.title", col(@"Title", @"%title%", 100));
        ColumnDefinition *away = withId(@"sdk.AAAA", col(@"Away", @"%away%", 100));
        away.hidden = YES;
        ColumnDefinition *codec = withId(@"builtin.codec", col(@"Codec", @"%codec%", 60));
        codec.storedFields = @{@"later": @1};
        ColumnDefinition *shownCodec = withId(@"builtin.codec", col(@"Codec", @"%codec%", 99));
        NSArray<ColumnDefinition *> *items = @[withId(@"builtin.title", col(@"Title", @"%title%", 250)), codec];
        NSArray<ColumnDefinition *> *layout = @[title, away];
        NSArray<ColumnDefinition *> *added = [ColumnDefinition layout:layout togglingItem:codec allItems:items ofSet:ColumnSetList];
        checkArray(namesOf(added), (@[@"Title", @"Away", @"Codec"]), "on: after the others, the hidden too");
        CHECK(added[0] == title && added[2] != codec && added[2].storedFields == nil && codec.storedFields != nil,
              "a copy without the catalogue's later fields, the rest as they are");
        NSArray<ColumnDefinition *> *both = @[title, away, shownCodec];
        for (ColumnDefinition *item in @[codec, shownCodec]) {
            checkArray(([ColumnDefinition layout:both togglingItem:item allItems:items ofSet:ColumnSetList]), (@[title, away]),
                       "off: by the chooser's item or by the shown column itself");
        }
        CHECK([ColumnDefinition layout:layout togglingItem:items[0] allItems:items ofSet:ColumnSetList] == nil,
              "List's last shown column stays, whatever is hidden beside it");
        checkArray(([ColumnDefinition layout:@[codec, away] togglingItem:codec allItems:items ofSet:ColumnSetRows]), @[away],
                   "Rows' last goes");
    }
    {
        g_context = "a column read again";
        ColumnDefinition *noId = col(@"Date", @"%date%", 80), *sameName = col(@"Date", @"[%date%]", 80);
        ColumnDefinition *dated = withId(@"custom.d", col(@"Date", @"%date%", 80));
        NSArray<ColumnDefinition *> *now = @[sameName, dated, col(@"Date", @"%date%", 30)];
        CHECK_EQ([ColumnDefinition indexOfColumn:noId inColumns:now], 2, "no id: its name and pattern, in one with none either");
        CHECK_EQ([ColumnDefinition indexOfColumn:noId inColumns:(@[sameName, dated])], 1, "or, with none left, one given an id since");
        CHECK_EQ([ColumnDefinition indexOfColumn:withId(@"custom.d", col(@"Renamed", @"x", 1)) inColumns:now], 1, "by its id");
        CHECK_EQ([ColumnDefinition indexOfColumn:withId(@"custom.e", col(@"Date", @"%date%", 80)) inColumns:now], NSNotFound,
                 "an id that's gone isn't found by name");
    }
    {
        g_context = "Rows sized to its text";
        ColumnDefinition *length = [ColumnDefinition defaultRowsColumns][0];
        CHECK([ColumnDefinition rowsSizesToText:@[length]], "Duration alone");
        CHECK(![ColumnDefinition rowsSizesToText:@[]], "not with none");
        CHECK(!([ColumnDefinition rowsSizesToText:@[length, length]]), "nor two");
        CHECK(![ColumnDefinition rowsSizesToText:@[withId(@"builtin.codec", col(@"Codec", @"%codec%", 60))]], "nor another");
    }
    {
        g_context = "chooser-hidden";
        ColumnDefinition *gone = withId(@"sdk.AAAA", col(@"Rating", @"%rating%", 60));
        gone.hidden = YES;
        ColumnDefinition *item = withId(@"sdk.AAAA", col(@"Rating", @"%rating%", 100));
        CHECK_EQ(chooser(item, @[gone], @[item]), NSNotFound, "by id: a hidden column isn't a shown one");
        ColumnDefinition *ghost = withId(@"legacy.Ghost", col(@"Ghost", @"%ghost%", 60));
        ghost.hidden = YES;
        ColumnDefinition *named = col(@"Ghost", @"%ghost%", 100);
        CHECK_EQ(chooser(named, @[ghost], @[named]), NSNotFound, "by name too");
    }

    // --------------------------------------------- Playing-column migration
    // TODO(2026): this whole block goes when the migration is deleted. Its
    // purpose is to make that deletion safe to do.
    {
        g_context = "playing-migration";
        NSString *const legacy = @"$if(%isplaying%,>,)";
        NSArray<ColumnDefinition *> *layout = @[
            col(@"Playing", legacy, 24),
            col(@"Title", @"%title%", 250),
        ];

        NSArray<ColumnDefinition *> *migrated =
            [ColumnDefinition columnsByMigratingLegacyPlayingPattern:layout];
        CHECK(migrated != nil, "legacy pattern triggers migration");
        CHECK([migrated[0].pattern isEqualToString:@""], "legacy pattern cleared");
        CHECK([migrated[0].name isEqualToString:@"Playing"], "name untouched");
        CHECK_FLOAT_EQ(migrated[0].width, 24, "width untouched");
        CHECK([migrated[1].pattern isEqualToString:@"%title%"], "other columns untouched");

        // Source untouched, as with the rename.
        CHECK([layout[0].pattern isEqualToString:legacy], "source array unchanged");
    }

    {
        g_context = "playing-migration-no-op";
        NSString *const legacy = @"$if(%isplaying%,>,)";
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:@[]] == nil,
              "empty layout -> nil");
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:
                   @[col(@"Playing", @"", 24)]] == nil,
              "already-migrated Playing -> nil");
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:
                   @[col(@"Title", @"%title%", 250)]] == nil,
              "unrelated columns -> nil");

        // The pattern only migrates on a column actually named Playing: a user
        // could have put the same title-format string in a column of their own.
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:
                   @[col(@"MyIndicator", legacy, 24)]] == nil,
              "legacy pattern under another name is left alone");
        // ...and a Playing column with a different pattern is the user's, too.
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:
                   @[col(@"Playing", @"%isplaying%", 24)]] == nil,
              "Playing with a different pattern is left alone");
    }

    {
        g_context = "migration-is-idempotent";
        // The loader runs this migration on every load, so a second pass over
        // already-repaired output must report nothing to do. Otherwise every
        // launch rewrites the config.
        NSArray<ColumnDefinition *> *layout = @[col(@"Playing", @"$if(%isplaying%,>,)", 24)];
        NSArray<ColumnDefinition *> *once =
            [ColumnDefinition columnsByMigratingLegacyPlayingPattern:layout];
        CHECK(once != nil, "first pass migrates");
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:once] == nil,
              "second pass is a no-op");
    }

    {
        g_context = "repair-survives-round-trip";
        // Migrate, write back, read again. What comes out must equal what went in
        // after repair.
        NSArray<ColumnDefinition *> *stored = @[
            col(@"Playing", @"$if(%isplaying%,>,)", 24),
            col(@"Title", @"%title%", 250),
        ];
        NSArray<ColumnDefinition *> *repaired =
            [ColumnDefinition columnsByMigratingLegacyPlayingPattern:stored];

        CHECK([repaired[0].pattern isEqualToString:@""], "migration applied");

        NSArray<ColumnDefinition *> *reread = roundTrip(repaired);
        checkArray(namesOf(reread), (@[@"Playing", @"Title"]), "names survive persistence");
        CHECK([reread[0].pattern isEqualToString:@""], "cleared pattern survives persistence");
        CHECK_FLOAT_EQ(reread[0].width, 24, "width survives persistence");
        // And the next launch finds nothing left to repair.
        CHECK([ColumnDefinition columnsByMigratingLegacyPlayingPattern:reread] == nil,
              "no further migration after a save/load cycle");
    }

    // ------------------------------------------------------------- templates
    {
        g_context = "available-templates";
        NSArray<ColumnDefinition *> *templates = [ColumnDefinition availableColumnTemplates];
        CHECK(templates.count > 0, "templates are non-empty");

        // The chooser menu keys on name, and orphan cleanup matches on it too:
        // a duplicate would make one template unreachable and mask an orphan.
        NSSet<NSString *> *names = [NSSet setWithArray:namesOf(templates)];
        CHECK_EQ(names.count, templates.count, "template names are unique");

        for (ColumnDefinition *t in templates) {
            CHECK(t.name.length > 0, "template has a name");
            CHECK(t.width > 0, "template has a positive width");
        }

        // These ids are in people's config from the first launch on. A failure here
        // means a change that breaks them: add a new key, don't edit one.
        NSDictionary<NSString *, NSString *> *ids = @{
            @"#": @"builtin.tracknumber",
            @"Item index": @"builtin.list_index",
            @"Artist": @"builtin.artist",
            @"Album": @"builtin.album",
            @"Artist/album": @"builtin.artist_album",
            @"Title": @"builtin.title",
            @"Title / track artist": @"builtin.title_track_artist",
            @"Date": @"builtin.date",
            @"Genre": @"builtin.genre",
            @"Duration": @"builtin.duration",
            @"Codec": @"builtin.codec",
            @"Bitrate": @"builtin.bitrate",
            @"Sample Rate": @"builtin.samplerate",
            @"BPM": @"builtin.bpm",
            @"Key": @"builtin.key",
            @"Queue #": @"builtin.queue_position",
            @"Playing": @"builtin.playing",
            @"File name": @"builtin.filename",
            @"File extension": @"builtin.filename_ext",
            @"File path": @"builtin.path",
            @"File size": @"builtin.filesize",
        };
        CHECK_EQ(ids.count, templates.count, "every template is pinned");
        for (ColumnDefinition *t in templates) {
            CHECK([t.identifier isEqualToString:ids[t.name]], t.name.UTF8String);
        }
        CHECK_EQ([NSSet setWithArray:ids.allValues].count, ids.count, "ids are unique");

        for (ColumnDefinition *t in templates) {
            if (![t.name isEqualToString:@"Genre"]) continue;
            CHECK([t.pattern isEqualToString:@"%genre%"] && t.presentation == ColumnPresentationCredit, "Genre, as Album is drawn");
        }
        for (ColumnDefinition *t in templates) {
            if ([t.name isEqualToString:@"Key"]) {
                CHECK([t.pattern isEqualToString:@"$if2(%INITIAL KEY%,%INITIALKEY%)"], "a key under either name, ID3's first");
            }
        }

        for (ColumnDefinition *t in templates) {
            CHECK_EQ(t.kind, [t.name isEqualToString:@"Queue #"] ? ColumnKindQueuePosition : ColumnKindTitleFormat,
                     t.name.UTF8String);
        }

        // Templates must round-trip: they are what a freshly added column
        // persists as.
        NSArray<ColumnDefinition *> *out = roundTrip(templates);
        checkArray(namesOf(out), namesOf(templates), "templates survive the codec");
    }

    // ---------------------------------------------------- fitting stretch columns
    {
        g_context = "fit-empty";
        CHECK(!fit(@[], 500), "no columns: nothing to do");
    }
    {
        g_context = "fit-no-stretch-column";
        ColumnDefinition *fixed = col(@"Fixed", @"%title%", 100);
        CHECK(!fit(@[fixed], 500), "reports no change");
        CHECK_FLOAT_EQ(fixed.width, 100, "fixed width kept");
    }
    {
        g_context = "fit-no-room";
        ColumnDefinition *fixed = col(@"Fixed", @"%title%", 300);
        ColumnDefinition *s = stretch(50);
        CGFloat undrawn = 0.75;
        CHECK(!fitAddingUp(@[fixed, s], 300, &undrawn), "fixed columns fill it exactly");
        CHECK_FLOAT_EQ(undrawn, 0.75, "what's not drawn yet isn't touched");
        CHECK_FLOAT_EQ(s.width, 50, "stretch width kept when exactly full");
        CHECK(!fit(@[fixed, s], 200), "fixed columns overflow it");
        CHECK_FLOAT_EQ(s.width, 50, "stretch width kept when overflowing");
        CHECK_FLOAT_EQ(fixed.width, 300, "fixed width kept");
    }
    {
        g_context = "fit-one-stretch";
        ColumnDefinition *fixed = col(@"Fixed", @"%title%", 100);
        ColumnDefinition *s = stretch(50);
        CHECK(fit(@[fixed, s], 400), "reports the change");
        CHECK_FLOAT_EQ(s.width, 300, "takes all the remaining room");
        CHECK_FLOAT_EQ(fixed.width, 100, "fixed width kept");
    }
    {
        g_context = "fit-shrinks";
        ColumnDefinition *s = stretch(800);
        CHECK(fit(@[s], 400), "reports the change");
        CHECK_FLOAT_EQ(s.width, 400, "shrinks to the room there is");
    }
    {
        g_context = "fit-proportional";
        ColumnDefinition *a = stretch(100);
        ColumnDefinition *b = stretch(300);
        CHECK(fit(@[a, b], 800), "reports the change");
        CHECK_FLOAT_EQ(a.width, 200, "first keeps its share");
        CHECK_FLOAT_EQ(b.width, 600, "second keeps its share");
        CHECK(!fit(@[a, b], 800), "fitting again changes nothing");
    }
    {
        g_context = "fit-panel-narrows-2-pt";
        // Each column moves by exactly 1 pt. They must still end up inside the panel, or the
        // document stays 2 pt wider than the clip view, and that's a scrollbar with 2 pt of travel.
        ColumnDefinition *a = stretch(100);
        ColumnDefinition *b = stretch(100);
        CHECK(fit(@[a, b], 198), "2 pt in all is worth a redraw");
        CHECK_FLOAT_EQ(a.width, 99, "first");
        CHECK_FLOAT_EQ(b.width, 99, "second");
        CHECK_FLOAT_EQ(a.width + b.width, 198, "and they fill the room exactly");
    }
    {
        g_context = "fit-widths-always-written";
        // Rows: start width, room, whether it's worth a redraw on its own.
        struct Row {
            CGFloat from;
            CGFloat to;
            bool redraw;
        };
        const Row rows[] = {
            {500, 500, false},   {500, 500.5, false}, {500, 499.5, false}, {500, 501, false},
            {500, 499, false},   {500, 501.5, true},  {500, 498.5, true},
        };
        for (const Row &row : rows) {
            ColumnDefinition *s = stretch(row.from);
            CHECK_EQ(fit(@[s], row.to), row.redraw, "the threshold is the redraw's alone");
            CHECK_FLOAT_EQ(s.width, row.to, "the width follows whatever it says");
        }

        // Many small columns, each far under 1 pt: all follow, and the room is filled.
        NSMutableArray<ColumnDefinition *> *many = [NSMutableArray array];
        for (int i = 0; i < 100; i++) [many addObject:stretch(10)];
        CHECK(fit(many, 995), "5 pt in all");
        CGFloat total = 0;
        for (ColumnDefinition *c in many) total += c.width;
        CHECK_FLOAT_EQ(total, 995, "the room is filled");

        // Proportions hold however small the move: the small column follows the large one.
        ColumnDefinition *small = stretch(100);
        ColumnDefinition *large = stretch(1000);
        CHECK(fit(@[small, large], 1102), "2 pt in all");
        CHECK_FLOAT_EQ(small.width, 1102.0 * 100.0 / 1100.0, "small column");
        CHECK_FLOAT_EQ(large.width, 1102.0 * 1000.0 / 1100.0, "large column");
    }
    {
        g_context = "fit-small-moves-add-up";
        // A slow drag moves a little per call. None of them alone is worth a redraw, and what's
        // on screen mustn't drift for that.
        ColumnDefinition *a = stretch(500);
        ColumnDefinition *b = stretch(500);
        CGFloat undrawn = 0;
        CHECK(!fitAddingUp(@[a, b], 999.5, &undrawn), "0.5 pt");
        CHECK(!fitAddingUp(@[a, b], 999, &undrawn), "1 pt in all");
        CHECK(fitAddingUp(@[a, b], 998.5, &undrawn), "1.5 pt in all");
        CHECK_FLOAT_EQ(undrawn, 0, "counted from the redraw on");
        CHECK(!fitAddingUp(@[a, b], 998.5, &undrawn), "and no move is none");
        CHECK_FLOAT_EQ(a.width, 499.25, "first");
        CHECK_FLOAT_EQ(b.width, 499.25, "second");
    }
    {
        g_context = "fit-zero-total-width";
        ColumnDefinition *a = stretch(0);
        ColumnDefinition *b = stretch(0);
        CHECK(fit(@[a, b], 300), "reports the change");
        CHECK_FLOAT_EQ(a.width, 150, "shared equally");
        CHECK_FLOAT_EQ(b.width, 150, "shared equally");
    }
    // What the column menu's Stretch item does to widths: it flips autoResize and fits. The fit shares the room by the
    // stretch columns' current widths, so where they already fill the panel a tick or an untick moves nothing, and the
    // changelog line says "sharing", not "take".
    {
        g_context = "fit-tick-on-a-filled-panel";
        ColumnDefinition *fixed = col(@"Fixed", @"%tracknumber%", 100);
        ColumnDefinition *duration = col(@"Duration", @"%length%", 50);
        ColumnDefinition *title = stretch(300);
        ColumnDefinition *artist = stretch(100);
        NSArray<ColumnDefinition *> *columns = @[fixed, title, artist, duration];
        CHECK(fit(columns, 1000), "the stretch columns fill the panel");
        CHECK_FLOAT_EQ(title.width, 637.5, "title");
        CHECK_FLOAT_EQ(artist.width, 212.5, "artist");

        duration.autoResize = YES;
        CGFloat undrawn = 0;
        CHECK(!fitAddingUp(columns, 1000, &undrawn), "a tick asks for no redraw");
        CHECK_FLOAT_EQ(undrawn, 0, "nothing moved");
        CHECK_FLOAT_EQ(duration.width, 50, "the ticked column keeps its width");
        CHECK_FLOAT_EQ(title.width, 637.5, "title keeps its width");
        CHECK_FLOAT_EQ(artist.width, 212.5, "artist keeps its width");

        CHECK(fit(columns, 1090), "the panel widens by 90 pt");
        CHECK_FLOAT_EQ(duration.width, 55, "the ticked column takes 50 of 900 of it");
        CHECK_FLOAT_EQ(title.width, 701.25, "title takes 637.5 of 900");
        CHECK_FLOAT_EQ(artist.width, 233.75, "artist takes 212.5 of 900");
    }
    {
        g_context = "fit-untick-on-a-filled-panel";
        ColumnDefinition *fixed = col(@"Fixed", @"%tracknumber%", 100);
        ColumnDefinition *title = stretch(300);
        ColumnDefinition *artist = stretch(100);
        NSArray<ColumnDefinition *> *columns = @[fixed, title, artist];
        CHECK(fit(columns, 1000), "the stretch columns fill the panel");

        title.autoResize = NO;
        CGFloat undrawn = 0;
        CHECK(!fitAddingUp(columns, 1000, &undrawn), "an untick asks for no redraw");
        CHECK_FLOAT_EQ(title.width, 675, "the unticked column keeps its width");
        CHECK_FLOAT_EQ(artist.width, 225, "the other stretch column keeps its width");
    }
    {
        // A band: room no stretch column holds, as a drag leaves it (D148). A tick fills it at once.
        g_context = "fit-tick-with-a-band";
        ColumnDefinition *fixed = col(@"Fixed", @"%tracknumber%", 300);
        ColumnDefinition *ticked = col(@"Ticked", @"%title%", 200);
        NSArray<ColumnDefinition *> *alone = @[fixed, ticked];
        ticked.autoResize = YES;
        CHECK(fit(alone, 1000), "the tick fills the band");
        CHECK_FLOAT_EQ(ticked.width, 700, "with no other stretch column it takes the whole band");

        ColumnDefinition *other = stretch(400);
        ColumnDefinition *second = col(@"Ticked", @"%title%", 100);
        NSArray<ColumnDefinition *> *shared = @[col(@"Fixed", @"%tracknumber%", 100), other, second];
        second.autoResize = YES;
        CHECK(fit(shared, 700), "the tick fills the band");
        CHECK_FLOAT_EQ(second.width, 120, "it takes 100 of 500 of the 600 pt");
        CHECK_FLOAT_EQ(other.width, 480, "the other stretch column takes 400 of 500");
    }

    {
        g_context = "rows-display-values";
        // Blank where List has "–" or "?", and only for a built-in column's whole text.
        for (ColumnDefinition *column in [ColumnDefinition availableColumnTemplates]) {
            CHECK([[column rowsDisplayValue:@"?"] isEqual:@""], column.name.UTF8String);
            CHECK(![[column displayValue:@"?"] isEqual:@""], "List draws something");
            CHECK([[column rowsDisplayValue:@"??"] isEqual:@"??"] && [[column rowsDisplayValue:@""] isEqual:@""], "exactly that");
        }
        ColumnDefinition *custom = col(@"Mine", @"%mine%", 100);
        for (NSString *identifier in @[@"custom.a", @"sdk.AAAA", @"legacy.Mine"]) {
            custom.identifier = identifier;
            CHECK([[custom rowsDisplayValue:@"?"] isEqual:@"?"], "another column shows what its pattern gives");
        }
        custom.identifier = nil;
        CHECK([[custom rowsDisplayValue:@"?"] isEqual:@"?"], "and so does one with no id");
        custom.identifier = @"builtin.samplerate";
        CHECK([[custom rowsDisplayValue:@"44100 Hz"] isEqual:@"44.1 kHz"], "anything else is List's value");
    }
    {
        g_context = "rows-default-columns";
        NSArray<ColumnDefinition *> *columns = [ColumnDefinition defaultRowsColumns];
        CHECK_EQ(columns.count, 1, "one");
        CHECK([columns[0].identifier isEqualToString:@"builtin.duration"], "Duration");
        CHECK([columns[0].pattern isEqualToString:@"[%length%]"], "which a stream with no length leaves empty");
        for (ColumnDefinition *column in [ColumnDefinition availableColumnTemplates]) {
            const BOOL always = [@[@"Playing", @"Title", @"Artist"] containsObject:column.name];
            CHECK_EQ([ColumnDefinition rowsAlwaysShows:column], always, column.name.UTF8String);
        }
        CHECK(![ColumnDefinition rowsAlwaysShows:col(@"Title", @"%title%", 100)], "by id, not by name");
    }
    {
        g_context = "built-in display values";
        ColumnDefinition *rate = col(@"Sample Rate", @"%samplerate%", 60);
        rate.identifier = @"builtin.samplerate";
        CHECK([rate.shortHeading isEqual:@"Rate"], "compact header");
        CHECK([[rate displayValue:@"44100 Hz, 16-bit"] isEqual:@"44.1 kHz, 16-bit"], "bit depth preserved");
        CHECK([[rate displayValue:@"96000 Hz"] isEqual:@"96 kHz"], "whole kHz");
        CHECK([[rate displayValue:@"11025 Hz"] isEqual:@"11.025 kHz"], "no rounding");
        CHECK([[rate displayValue:@"music Hz"] isEqual:@"music Hz"], "unexpected input preserved");
        ColumnDefinition *copy = [rate copy];
        CHECK(copy.presentation == ColumnPresentationSampleRate, "fitted columns keep their presentation");
        rate.identifier = @"custom.rate";
        CHECK(!rate.shortHeading && [[rate displayValue:@"44100 Hz"] isEqual:@"44100 Hz"], "custom values verbatim");
        for (NSString *identifier in @[@"builtin.key", @"builtin.bpm", @"builtin.tracknumber"]) {
            copy.identifier = identifier;
            CHECK([[copy displayValue:@"?"] isEqual:@"–"], "missing metadata");
        }
        copy.identifier = @"builtin.title";
        CHECK([[copy displayValue:@"?"] isEqual:@"?"], "a literal question mark title");
    }
    }
    TEST_MAIN_END();
}
