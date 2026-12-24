//
//  GroupPresetTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for the GroupPreset model and its JSON codec, and the default presets: P8's two unchanged, then the album
//  artist preset (D356, P11-2; Tests/AlbumArtistPresetTests.mm tests what it groups and adding it once).
//
//  Compiled standalone (Foundation only); gating phase of Scripts/build.sh.
//  Nothing here touches the config store — GroupPreset.mm is deliberately free
//  of the foobar2000 SDK, and the two config-backed accessors live in
//  GroupPresetStore.mm, which these tests never link.
//

#import <Foundation/Foundation.h>
#import "../src/Core/GroupPreset.h"
#include "simplaylist/PrefsText.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

// See the note in ColumnDefinitionTests.mm: an opaque nil keeps -Wnonnull
// enabled for real code while the hostile-input tests still pass nil.
static NSString *nilString(void) { return nil; }

static NSDictionary *rootOf(NSString *json) {
    id root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    return [root isKindOfClass:[NSDictionary class]] ? root : nil;
}

// getDefaultGroupPresetsJSON's text, read from ConfigHelper.h beside this file: that header includes the
// SDK, so it can't be compiled here. Nil if it can't be found.
static NSString *defaultPresetsJSONText(void) {
    NSString *here = [NSString stringWithUTF8String:__FILE__];
    NSString *path = [[[here stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"../src/Core/ConfigHelper.h"]
        stringByStandardizingPath];
    NSString *header = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSRange function = [header rangeOfString:@"getDefaultGroupPresetsJSON()"];
    if (function.location == NSNotFound) return nil;
    NSRange open = [header rangeOfString:@"R\"JSON(" options:0 range:NSMakeRange(NSMaxRange(function), header.length - NSMaxRange(function))];
    if (open.location == NSNotFound) return nil;
    NSRange close = [header rangeOfString:@")JSON\"" options:0 range:NSMakeRange(NSMaxRange(open), header.length - NSMaxRange(open))];
    if (close.location == NSNotFound) return nil;
    return [header substringWithRange:NSMakeRange(NSMaxRange(open), close.location - NSMaxRange(open))];
}

static uint64_t fnv1a(NSString *text) {
    uint64_t hash = 0xcbf29ce484222325ULL;
    for (const char *c = text.UTF8String; c && *c; c++) {
        hash ^= (uint8_t)*c;
        hash *= 0x100000001b3ULL;
    }
    return hash;
}

static NSArray<NSString *> *namesOf(NSArray<GroupPreset *> *presets) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (GroupPreset *p in presets) [names addObject:p.name];
    return names;
}

int main(void) {
    @autoreleasepool {

    // ---------------------------------------------------------------- model
    {
        g_context = "preset-defaults";
        GroupPreset *p = [GroupPreset presetWithName:@"Album"];
        CHECK([p.name isEqualToString:@"Album"], "name set");
        CHECK([p.sortingPattern isEqualToString:@"%path_sort%"], "sorting default");
        CHECK([p.headerPattern isEqualToString:@""], "header default empty");
        CHECK_EQ(p.headerDisplayType, GroupDisplayTypeText, "header display default");
        CHECK([p.groupColumnPattern isEqualToString:@""], "group column default empty");
        CHECK_EQ(p.groupColumnDisplayType, GroupDisplayTypeFront, "group column display default");
        CHECK_EQ(p.subgroups.count, 0, "no subgroups by default");
    }

    {
        g_context = "display-type-strings";
        CHECK_EQ([GroupPreset displayTypeFromString:@"front"], GroupDisplayTypeFront, "front");
        CHECK_EQ([GroupPreset displayTypeFromString:@"back"], GroupDisplayTypeBack, "back");
        CHECK_EQ([GroupPreset displayTypeFromString:@"disc"], GroupDisplayTypeDisc, "disc");
        CHECK_EQ([GroupPreset displayTypeFromString:@"artist"], GroupDisplayTypeArtist, "artist");
        CHECK_EQ([GroupPreset displayTypeFromString:@"text"], GroupDisplayTypeText, "text");
        CHECK_EQ([GroupPreset displayTypeFromString:@"FRONT"], GroupDisplayTypeFront, "case-insensitive");
        CHECK_EQ([GroupPreset displayTypeFromString:@"nonsense"], GroupDisplayTypeText, "unknown -> text");

        GroupDisplayType all[] = {GroupDisplayTypeText, GroupDisplayTypeFront,
                                  GroupDisplayTypeBack, GroupDisplayTypeDisc,
                                  GroupDisplayTypeArtist};
        for (GroupDisplayType t : all) {
            NSString *s = [GroupPreset stringFromDisplayType:t];
            CHECK_EQ([GroupPreset displayTypeFromString:s], t, "display type round trip");
        }
    }

    // ------------------------------------------------------- subgroupPattern
    //
    // The getter and setter are the single-valued face the preferences page
    // puts on the subgroups array, and they must be mirror images. A non-empty
    // value used to edit subgroups[0] while an empty value assigned @[] — so a
    // preset defining two or more subgroups lost all of them the first time the
    // field was cleared, invisibly, because the UI only ever shows subgroup 0.
    {
        g_context = "subgroup-pattern-empty-preset";
        GroupPreset *p = [GroupPreset presetWithName:@"P"];
        CHECK([[p subgroupPattern] isEqualToString:@""], "empty array reads as empty");

        [p setSubgroupPattern:@"[Disc %discnumber%]"];
        CHECK_EQ(p.subgroups.count, 1, "setting on an empty preset creates one subgroup");
        CHECK([[p subgroupPattern] isEqualToString:@"[Disc %discnumber%]"], "reads back");
        CHECK_EQ(p.subgroups[0].displayType, GroupDisplayTypeText, "created as text");

        // Clearing an empty preset must not fabricate an entry.
        GroupPreset *q = [GroupPreset presetWithName:@"Q"];
        [q setSubgroupPattern:@""];
        CHECK_EQ(q.subgroups.count, 0, "clearing an empty preset creates nothing");
    }

    {
        g_context = "subgroup-pattern-single";
        GroupPreset *p = [GroupPreset presetWithName:@"P"];
        p.subgroups = @[[SubgroupDefinition subgroupWithPattern:@"[Disc %discnumber%]"
                                                    displayType:GroupDisplayTypeDisc]];

        [p setSubgroupPattern:@"%genre%"];
        CHECK_EQ(p.subgroups.count, 1, "still one subgroup");
        CHECK([[p subgroupPattern] isEqualToString:@"%genre%"], "pattern replaced");
        CHECK_EQ(p.subgroups[0].displayType, GroupDisplayTypeDisc,
                 "display type preserved across a pattern edit");

        [p setSubgroupPattern:@""];
        CHECK([[p subgroupPattern] isEqualToString:@""], "reads back as empty");
        // Consumers gate on subgroupPattern.length, so an empty element 0
        // disables subgrouping exactly as an empty array did.
        CHECK_EQ([p subgroupPattern].length, 0, "subgrouping disabled");
    }

    {
        g_context = "subgroup-pattern-multi-no-data-loss";
        GroupPreset *p = [GroupPreset presetWithName:@"P"];
        p.subgroups = @[
            [SubgroupDefinition subgroupWithPattern:@"[Disc %discnumber%]" displayType:GroupDisplayTypeDisc],
            [SubgroupDefinition subgroupWithPattern:@"%genre%" displayType:GroupDisplayTypeText],
            [SubgroupDefinition subgroupWithPattern:@"%year%" displayType:GroupDisplayTypeText],
        ];

        // This is the regression: clearing the single-line preferences field
        // must not take the other two subgroups with it.
        [p setSubgroupPattern:@""];
        CHECK_EQ(p.subgroups.count, 3, "siblings survive a clear");
        CHECK([p.subgroups[1].pattern isEqualToString:@"%genre%"], "sibling 1 intact");
        CHECK([p.subgroups[2].pattern isEqualToString:@"%year%"], "sibling 2 intact");
        CHECK([[p subgroupPattern] isEqualToString:@""], "and the field still reads empty");

        // Setting a value again edits element 0 only, as the getter implies.
        [p setSubgroupPattern:@"%album%"];
        CHECK_EQ(p.subgroups.count, 3, "still three");
        CHECK([[p subgroupPattern] isEqualToString:@"%album%"], "element 0 updated");
        CHECK([p.subgroups[1].pattern isEqualToString:@"%genre%"], "sibling 1 still intact");
    }

    {
        g_context = "subgroup-pattern-nil";
        GroupPreset *p = [GroupPreset presetWithName:@"P"];
        p.subgroups = @[[SubgroupDefinition subgroupWithPattern:@"%x%"
                                                    displayType:GroupDisplayTypeText]];
        [p setSubgroupPattern:nilString()];
        CHECK([[p subgroupPattern] isEqualToString:@""], "nil is treated as clear, not stored");
        CHECK_EQ(p.subgroups.count, 1, "subgroup kept");
    }

    // ----------------------------------------------------- activeIndexFromJSON
    {
        g_context = "active-index";
        CHECK_EQ([GroupPreset activeIndexFromJSON:nilString()], 0, "nil -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@""], 0, "empty -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"not json"], 0, "garbage -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"[1,2]"], 0, "top-level array -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"{}"], 0, "missing key -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"{\"active_index\":\"2\"}"], 0, "string value -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"{\"active_index\":null}"], 0, "null value -> 0");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"{\"active_index\":2}"], 2, "integer read");

        // Out-of-range values are NOT clamped here — callers clamp against
        // their own preset count, which this function does not know.
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"{\"active_index\":99}"], 99, "large value passed through");
        CHECK_EQ([GroupPreset activeIndexFromJSON:@"{\"active_index\":-3}"], -3, "negative passed through");
    }

    // ------------------------------------------------------------ JSON: read
    {
        g_context = "fromJSON-garbage";
        checkArray([GroupPreset presetsFromJSON:nilString()], @[], "nil -> empty");
        checkArray([GroupPreset presetsFromJSON:@""], @[], "empty -> empty");
        checkArray([GroupPreset presetsFromJSON:@"nope"], @[], "garbage -> empty");
        checkArray([GroupPreset presetsFromJSON:@"[{\"name\":\"A\"}]"], @[], "top-level array -> empty");
        checkArray([GroupPreset presetsFromJSON:@"{}"], @[], "no presets key -> empty");
        checkArray([GroupPreset presetsFromJSON:@"{\"presets\":\"x\"}"], @[], "presets not an array -> empty");
    }

    {
        g_context = "fromJSON-shape";
        NSString *json = @"{\"active_index\":1,\"presets\":["
                          "{\"name\":\"Album\",\"sorting_pattern\":\"%path_sort%\","
                           "\"header\":{\"pattern\":\"%album%\",\"display\":\"front\"},"
                           "\"group_column\":{\"pattern\":\"[%album%]\",\"display\":\"back\"},"
                           "\"subgroups\":[{\"pattern\":\"[Disc %discnumber%]\",\"display\":\"disc\"}]},"
                          "{\"name\":\"Artist\"}"
                          "]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:json];
        CHECK_EQ(presets.count, 2, "both presets parsed");
        checkArray(namesOf(presets), (@[@"Album", @"Artist"]), "names and order");

        GroupPreset *a = presets[0];
        CHECK([a.headerPattern isEqualToString:@"%album%"], "header pattern");
        CHECK_EQ(a.headerDisplayType, GroupDisplayTypeFront, "header display");
        CHECK([a.groupColumnPattern isEqualToString:@"[%album%]"], "group column pattern");
        CHECK_EQ(a.groupColumnDisplayType, GroupDisplayTypeBack, "group column display");
        CHECK_EQ(a.subgroups.count, 1, "subgroup parsed");
        CHECK([a.subgroups[0].pattern isEqualToString:@"[Disc %discnumber%]"], "subgroup pattern");
        CHECK_EQ(a.subgroups[0].displayType, GroupDisplayTypeDisc, "subgroup display");

        CHECK_EQ([GroupPreset activeIndexFromJSON:json], 1, "active index alongside presets");
    }

    {
        g_context = "fromJSON-hostile-entries";
        // Wrong types anywhere must not send messages to objects that cannot
        // take them; bad entries are skipped or fall back to defaults.
        NSString *json = @"{\"presets\":["
                          "\"a bare string\","
                          "{\"name\":7},"
                          "{\"name\":\"OK\",\"header\":\"not a dict\","
                           "\"group_column\":42,\"subgroups\":\"not an array\"},"
                          "{\"name\":\"Subs\",\"subgroups\":[\"x\",{\"pattern\":5},"
                           "{\"pattern\":\"%good%\"}]}"
                          "]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:json];
        CHECK(presets.count >= 2, "well-formed entries survive");

        GroupPreset *ok = nil, *subs = nil;
        for (GroupPreset *p in presets) {
            if ([p.name isEqualToString:@"OK"]) ok = p;
            if ([p.name isEqualToString:@"Subs"]) subs = p;
        }
        CHECK(ok != nil, "entry with bad sub-dictionaries still parsed");
        if (ok) {
            CHECK([ok.headerPattern isEqualToString:@""], "bad header dict -> default");
            CHECK_EQ(ok.subgroups.count, 0, "bad subgroups value -> none");
        }
        CHECK(subs != nil, "entry with mixed subgroups parsed");
        if (subs) {
            CHECK_EQ(subs.subgroups.count, 1, "only the well-typed subgroup kept");
            CHECK([subs.subgroups[0].pattern isEqualToString:@"%good%"], "the right one kept");
        }
    }

    // ----------------------------------------------------------- JSON: write
    {
        g_context = "toJSON-round-trip";
        GroupPreset *a = [GroupPreset presetWithName:@"Album"];
        a.headerPattern = @"[$if2(%album artist%,%artist%) - ][%album%]";
        a.headerDisplayType = GroupDisplayTypeFront;
        a.groupColumnPattern = @"[%album%]";
        a.groupColumnDisplayType = GroupDisplayTypeDisc;
        a.sortingPattern = @"%path_sort%";
        a.subgroups = @[
            [SubgroupDefinition subgroupWithPattern:@"[Disc %discnumber%]" displayType:GroupDisplayTypeDisc],
            [SubgroupDefinition subgroupWithPattern:@"%genre%" displayType:GroupDisplayTypeText],
        ];
        GroupPreset *b = [GroupPreset presetWithName:@"Artist"];
        b.headerPattern = @"%artist%";

        NSString *json = [GroupPreset presetsToJSON:@[a, b] activeIndex:1];
        CHECK(json != nil, "serialises");

        NSArray<GroupPreset *> *out = [GroupPreset presetsFromJSON:json];
        CHECK_EQ(out.count, 2, "both come back");
        checkArray(namesOf(out), (@[@"Album", @"Artist"]), "names and order preserved");
        CHECK_EQ([GroupPreset activeIndexFromJSON:json], 1, "active index preserved");

        GroupPreset *ra = out[0];
        CHECK([ra.headerPattern isEqualToString:a.headerPattern], "header pattern preserved");
        CHECK_EQ(ra.headerDisplayType, GroupDisplayTypeFront, "header display preserved");
        CHECK([ra.groupColumnPattern isEqualToString:@"[%album%]"], "group column preserved");
        CHECK_EQ(ra.groupColumnDisplayType, GroupDisplayTypeDisc, "group column display preserved");
        CHECK([ra.sortingPattern isEqualToString:@"%path_sort%"], "sorting preserved");

        // Both subgroups must survive, even though the UI only shows the first.
        CHECK_EQ(ra.subgroups.count, 2, "both subgroups preserved");
        CHECK([ra.subgroups[0].pattern isEqualToString:@"[Disc %discnumber%]"], "subgroup 0 pattern");
        CHECK_EQ(ra.subgroups[0].displayType, GroupDisplayTypeDisc, "subgroup 0 display");
        CHECK([ra.subgroups[1].pattern isEqualToString:@"%genre%"], "subgroup 1 pattern");
    }

    {
        g_context = "toJSON-cleared-subgroup-round-trip";
        // The empty pattern left in element 0 by -setSubgroupPattern:@"" has to
        // survive persistence, or the fix only holds until the next restart.
        GroupPreset *p = [GroupPreset presetWithName:@"P"];
        p.subgroups = @[
            [SubgroupDefinition subgroupWithPattern:@"[Disc %discnumber%]" displayType:GroupDisplayTypeDisc],
            [SubgroupDefinition subgroupWithPattern:@"%genre%" displayType:GroupDisplayTypeText],
        ];
        [p setSubgroupPattern:@""];

        NSString *json = [GroupPreset presetsToJSON:@[p] activeIndex:0];
        GroupPreset *reread = [GroupPreset presetsFromJSON:json][0];
        CHECK_EQ(reread.subgroups.count, 2, "sibling survives the save/load cycle");
        CHECK([[reread subgroupPattern] isEqualToString:@""], "still reads as cleared");
        CHECK([reread.subgroups[1].pattern isEqualToString:@"%genre%"], "sibling content intact");
    }

    {
        g_context = "toJSON-edges";
        NSString *empty = [GroupPreset presetsToJSON:@[] activeIndex:0];
        CHECK(empty != nil, "empty list serialises");
        checkArray([GroupPreset presetsFromJSON:empty], @[], "and reads back empty");

        // Convenience overload pins the active index at 0.
        GroupPreset *p = [GroupPreset presetWithName:@"Only"];
        CHECK_EQ([GroupPreset activeIndexFromJSON:[GroupPreset presetsToJSON:@[p]]], 0,
                 "one-argument overload writes index 0");

        // nil name/pattern would crash the dictionary assignment.
        GroupPreset *nils = [GroupPreset presetWithName:@"X"];
        nils.name = nilString();
        nils.headerPattern = nilString();
        nils.groupColumnPattern = nilString();
        nils.sortingPattern = nilString();
        NSString *json = [GroupPreset presetsToJSON:@[nils] activeIndex:0];
        CHECK(json != nil, "nil fields serialise");
        NSArray<GroupPreset *> *out = [GroupPreset presetsFromJSON:json];
        CHECK_EQ(out.count, 1, "and read back");
        CHECK([out[0].name isEqualToString:@""], "nil name becomes empty");
        CHECK([out[0].headerPattern isEqualToString:@""], "nil header becomes empty");
    }

    // ---------------------------------------------------------------- schema and later fields
    {
        g_context = "schema";
        NSString *json = [GroupPreset presetsToJSON:@[[GroupPreset presetWithName:@"A"]] activeIndex:0];
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK_EQ([root[@"schema"] integerValue], 1, "written");
        CHECK_EQ([GroupPreset presetsFromJSON:json].count, 1, "and read past");
        CHECK_EQ([GroupPreset activeIndexFromJSON:json], 0, "the index too");
    }

    {
        g_context = "1.6.x's document";
        NSString *old = @"{\"presets\":[{\"name\":\"Album\",\"sorting_pattern\":\"%path_sort%\","
                        @"\"header\":{\"pattern\":\"[%album%]\",\"display\":\"text\"},"
                        @"\"group_column\":{\"pattern\":\"[%album%]\",\"display\":\"front\"},"
                        @"\"subgroups\":[{\"pattern\":\"[Disc %discnumber%]\",\"display\":\"text\"}]}],\"active_index\":0}";
        CHECK([GroupPreset isWholePresetsJSON:old], "whole");
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:old];
        NSString *resaved = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:old];
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:[resaved dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        NSDictionary *oldRoot = [NSJSONSerialization JSONObjectWithData:[old dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK([root[@"presets"] isEqual:oldRoot[@"presets"]], "the same presets, field for field");
        CHECK_EQ([root[@"schema"] integerValue], 1, "the schema is what's new");
        CHECK_EQ(root.count, 3, "and nothing else");
    }

    {
        g_context = "fields from later survive a save";
        NSString *later = @"{\"schema\":5,\"later_root\":{\"x\":1},\"active_index\":1,\"presets\":["
                          @"{\"name\":\"A\",\"later_preset\":true,\"sorting_pattern\":\"s\","
                          @"\"header\":{\"pattern\":\"h\",\"display\":\"text\",\"later_header\":7},"
                          @"\"group_column\":{\"pattern\":\"g\",\"display\":\"back\",\"later_column\":8},"
                          @"\"subgroups\":[{\"pattern\":\"p\",\"display\":\"text\",\"later_subgroup\":9}]},"
                          @"{\"name\":\"B\"}]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:later];
        presets[0].headerPattern = @"edited";
        presets[0].subgroups[0].pattern = @"edited too";
        NSString *saved = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:later];
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:[saved dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];

        CHECK_EQ([root[@"schema"] integerValue], 5, "a higher schema stays");
        CHECK([root[@"later_root"] isEqual:@{@"x": @1}], "at the root");
        CHECK_EQ([root[@"active_index"] integerValue], 0, "a known field takes the new value");
        NSDictionary *first = root[@"presets"][0];
        CHECK([first[@"later_preset"] isEqual:@YES], "on a preset");
        CHECK([first[@"header"][@"later_header"] isEqual:@7], "in its header");
        CHECK([first[@"header"][@"pattern"] isEqualToString:@"edited"], "beside the edit");
        CHECK([first[@"group_column"][@"later_column"] isEqual:@8], "in its group column");
        CHECK([first[@"subgroups"][0][@"later_subgroup"] isEqual:@9], "on a subgroup");
        CHECK([first[@"subgroups"][0][@"pattern"] isEqualToString:@"edited too"], "beside the edit");
        CHECK_EQ([root[@"presets"] count], 2, "both presets");

        // And again, from what that wrote.
        NSString *twice = [GroupPreset presetsToJSON:[GroupPreset presetsFromJSON:saved] activeIndex:0 overJSON:saved];
        NSDictionary *secondRoot = [NSJSONSerialization JSONObjectWithData:[twice dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK([secondRoot isEqual:root], "stable");

        // A preset removed is gone, later fields and all, and a new one has none.
        GroupPreset *fresh = [GroupPreset presetWithName:@"New"];
        NSString *replaced = [GroupPreset presetsToJSON:@[fresh] activeIndex:0 overJSON:later];
        NSDictionary *replacedRoot = [NSJSONSerialization JSONObjectWithData:[replaced dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK_EQ([replacedRoot[@"presets"] count], 1, "one");
        CHECK(replacedRoot[@"presets"][0][@"later_preset"] == nil, "nothing carried over");
        CHECK([replacedRoot[@"later_root"] isEqual:@{@"x": @1}], "the root's stays");
    }

    {
        g_context = "what's stored isn't an object";
        for (NSString *stored : @[@"[]", @"{", @"3", @""]) {
            NSString *json = [GroupPreset presetsToJSON:@[[GroupPreset presetWithName:@"A"]] activeIndex:0 overJSON:stored];
            CHECK_EQ([GroupPreset presetsFromJSON:json].count, 1, stored.UTF8String);
        }
        NSString *json = [GroupPreset presetsToJSON:@[[GroupPreset presetWithName:@"A"]] activeIndex:0 overJSON:@"{\"schema\":\"x\",\"header\":3}"];
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK_EQ([root[@"schema"] integerValue], 1, "a schema that isn't a number");
    }

    {
        g_context = "a stored nested field of the wrong type";
        NSString *bad = @"{\"presets\":[{\"name\":\"A\",\"header\":3,\"group_column\":\"x\"}]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:bad];
        NSString *json = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:bad];
        CHECK(json != nil, "writes");
        NSDictionary *root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        CHECK([root[@"presets"][0][@"header"] isKindOfClass:[NSDictionary class]], "replaced by what it should be");
    }

    {
        g_context = "whole or not";
        CHECK([GroupPreset isWholePresetsJSON:[GroupPreset presetsToJSON:@[[GroupPreset presetWithName:@"A"]]]], "what we write");
        for (NSString *bad : @[@"", @"{", @"[]", @"3", @"{}", @"{\"presets\":3}", @"{\"presets\":[]}",
                               @"{\"presets\":[3]}", @"{\"presets\":[{}]}", @"{\"presets\":[{\"name\":3}]}",
                               @"{\"presets\":[{\"name\":\"A\"},3]}"]) {
            CHECK(![GroupPreset isWholePresetsJSON:bad], bad.UTF8String);
        }
        CHECK(![GroupPreset isWholePresetsJSON:nilString()], "nil");
    }

    // ---------------------------------------------------------------- the group pattern (P9-5, P9-D9, N5)
    {
        g_context = "group pattern: defaults";
        GroupPreset *p = [GroupPreset presetWithName:@"A"];
        CHECK([p.groupingPattern isEqualToString:@""], "empty");
        CHECK(!p.groupingPatternEnabled, "off");
        CHECK([p.effectiveGroupingPattern isEqualToString:@""], "nothing in effect");
    }

    {
        g_context = "group pattern: reading";
        NSString *absent = @"{\"presets\":[{\"name\":\"A\",\"header\":{\"pattern\":\"h\"}}]}";
        GroupPreset *none = [GroupPreset presetsFromJSON:absent][0];
        CHECK([none.groupingPattern isEqualToString:@""], "absent keys: empty");
        CHECK(!none.groupingPatternEnabled, "absent keys: off");

        NSString *patternOnly = @"{\"presets\":[{\"name\":\"A\",\"header\":{\"pattern\":\"h\"},\"grouping_pattern\":\"g\"}]}";
        GroupPreset *pr = [GroupPreset presetsFromJSON:patternOnly][0];
        CHECK([pr.groupingPattern isEqualToString:@"g"], "pattern only: the pattern");
        CHECK(pr.groupingPatternEnabled, "pattern only: on, as PR #26's builds wrote it");
        CHECK([pr.effectiveGroupingPattern isEqualToString:@"g"], "pattern only: in effect");

        NSString *flagOff = @"{\"presets\":[{\"name\":\"A\",\"header\":{\"pattern\":\"h\"},\"grouping_pattern\":\"g\","
                            @"\"grouping_pattern_enabled\":false}]}";
        GroupPreset *off = [GroupPreset presetsFromJSON:flagOff][0];
        CHECK(!off.groupingPatternEnabled, "flag false: off");
        CHECK([off.groupingPattern isEqualToString:@"g"], "flag false: the pattern kept");
        CHECK([off.effectiveGroupingPattern isEqualToString:@""], "flag false: nothing in effect");

        NSString *flagOnly = @"{\"presets\":[{\"name\":\"A\",\"grouping_pattern_enabled\":true}]}";
        GroupPreset *flagged = [GroupPreset presetsFromJSON:flagOnly][0];
        CHECK(flagged.groupingPatternEnabled, "a flag with no pattern reads as stored");
        CHECK([flagged.effectiveGroupingPattern isEqualToString:@""], "but nothing is in effect");

        NSString *hostile = @"{\"presets\":[{\"name\":\"A\",\"header\":{\"pattern\":\"h\"},\"grouping_pattern\":3,"
                            @"\"grouping_pattern_enabled\":\"yes\"}]}";
        GroupPreset *bad = [GroupPreset presetsFromJSON:hostile][0];
        CHECK([bad.groupingPattern isEqualToString:@""], "a pattern that isn't a string reads as none");
        CHECK(!bad.groupingPatternEnabled, "a flag that isn't a number reads as missing: off with no pattern");
        NSString *stringFlag = @"{\"presets\":[{\"name\":\"A\",\"grouping_pattern\":\"g\",\"grouping_pattern_enabled\":\"no\"}]}";
        CHECK([GroupPreset presetsFromJSON:stringFlag][0].groupingPatternEnabled, "and on with one");
    }

    {
        g_context = "group pattern: in effect";
        GroupPreset *p = [GroupPreset presetWithName:@"A"];
        p.headerPattern = @"[%album artist% - ][%album%]";
        p.groupingPattern = @"['['%date%']' ][%album%]";
        p.groupingPatternEnabled = YES;
        CHECK([p.effectiveGroupingPattern isEqualToString:@"['['%date%']' ][%album%]"], "ticked, both set and different");
        p.groupingPatternEnabled = NO;
        CHECK([p.effectiveGroupingPattern isEqualToString:@""], "unticked");
        p.groupingPatternEnabled = YES;
        p.headerPattern = @"";
        CHECK([p.effectiveGroupingPattern isEqualToString:@""], "no header pattern: no grouping at all");
        p.headerPattern = p.groupingPattern;
        CHECK([p.effectiveGroupingPattern isEqualToString:@""], "the same as the header: nothing to split");
        p.headerPattern = @"h";
        p.groupingPattern = @"";
        CHECK([p.effectiveGroupingPattern isEqualToString:@""], "an empty pattern");
    }

    {
        g_context = "group pattern: writing";
        GroupPreset *p = [GroupPreset presetWithName:@"A"];
        p.headerPattern = @"h";
        NSDictionary *plain = rootOf([GroupPreset presetsToJSON:@[p] activeIndex:0])[@"presets"][0];
        CHECK(plain[@"grouping_pattern"] == nil, "no pattern: no key");
        CHECK(plain[@"grouping_pattern_enabled"] == nil, "no pattern: no flag");

        p.groupingPatternEnabled = YES;
        NSDictionary *flagOnly = rootOf([GroupPreset presetsToJSON:@[p] activeIndex:0])[@"presets"][0];
        CHECK(flagOnly[@"grouping_pattern_enabled"] == nil, "a flag with no pattern isn't written");

        p.groupingPattern = @"g";
        NSString *onJSON = [GroupPreset presetsToJSON:@[p] activeIndex:0];
        NSDictionary *on = rootOf(onJSON)[@"presets"][0];
        CHECK([on[@"grouping_pattern"] isEqualToString:@"g"], "the pattern");
        CHECK([on[@"grouping_pattern_enabled"] isEqual:@YES], "the flag beside it");
        GroupPreset *back = [GroupPreset presetsFromJSON:onJSON][0];
        CHECK([back.groupingPattern isEqualToString:@"g"] && back.groupingPatternEnabled, "round trip, on");

        p.groupingPatternEnabled = NO;
        NSString *offJSON = [GroupPreset presetsToJSON:@[p] activeIndex:0];
        NSDictionary *off = rootOf(offJSON)[@"presets"][0];
        CHECK([off[@"grouping_pattern"] isEqualToString:@"g"], "unticked keeps the pattern");
        CHECK([off[@"grouping_pattern_enabled"] isEqual:@NO], "with the flag false");
        GroupPreset *offBack = [GroupPreset presetsFromJSON:offJSON][0];
        CHECK([offBack.groupingPattern isEqualToString:@"g"] && !offBack.groupingPatternEnabled, "round trip, off");
    }

    {
        g_context = "group pattern: clear, save, reload (N5)";
        NSString *stored = @"{\"schema\":1,\"active_index\":0,\"presets\":[{\"name\":\"A\",\"header\":{\"pattern\":\"h\"},"
                           @"\"grouping_pattern\":\"g\",\"grouping_pattern_enabled\":true,\"later_preset\":5}]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:stored];
        CHECK(presets[0].groupingPatternEnabled, "on as stored");
        presets[0].groupingPattern = @"";
        NSString *saved = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:stored];
        NSDictionary *first = rootOf(saved)[@"presets"][0];
        CHECK(first[@"grouping_pattern"] == nil, "the stored pattern is gone");
        CHECK(first[@"grouping_pattern_enabled"] == nil, "the stored flag is gone");
        CHECK([first[@"later_preset"] isEqual:@5], "an unknown sibling survives");
        GroupPreset *reloaded = [GroupPreset presetsFromJSON:saved][0];
        CHECK([reloaded.groupingPattern isEqualToString:@""], "reloaded: empty");
        CHECK(!reloaded.groupingPatternEnabled, "reloaded: off");
        // Saved again from the objects that still carry the old storedFields, the keys stay out.
        NSString *again = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:saved];
        CHECK(rootOf(again)[@"presets"][0][@"grouping_pattern"] == nil, "a second save doesn't bring it back");
    }

    {
        g_context = "group pattern: untick, save, reload (N5)";
        NSString *stored = @"{\"presets\":[{\"name\":\"A\",\"header\":{\"pattern\":\"h\"},\"grouping_pattern\":\"g\","
                           @"\"later_preset\":[1,2]}]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:stored];
        presets[0].groupingPatternEnabled = NO;
        NSString *saved = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:stored];
        GroupPreset *reloaded = [GroupPreset presetsFromJSON:saved][0];
        CHECK(!reloaded.groupingPatternEnabled, "reloaded: off");
        CHECK([reloaded.groupingPattern isEqualToString:@"g"], "reloaded: the pattern kept");
        CHECK([rootOf(saved)[@"presets"][0][@"later_preset"] isEqual:(@[@1, @2])], "an unknown sibling survives");
    }

    {
        g_context = "group pattern: the prefill round-trips";
        GroupPreset *p = [GroupPreset presetWithName:@"A"];
        p.headerPattern = @"[%album artist% - ][%album%]";
        p.groupingPattern = @"['['%date%']' ][%album%]";
        p.groupingPatternEnabled = YES;
        GroupPreset *back = [GroupPreset presetsFromJSON:[GroupPreset presetsToJSON:@[p] activeIndex:0]][0];
        CHECK([back.groupingPattern isEqualToString:p.groupingPattern], "the pattern, quotes and brackets and all");
        CHECK([back.effectiveGroupingPattern isEqualToString:p.groupingPattern], "in effect");
    }

    {
        // P9-6: the box's tick fills in PR #26's pattern for a preset with none, and the result round-trips through what's
        // stored; unticking keeps it; ticking again doesn't replace a pattern there is.
        g_context = "group pattern: ticking fills in PR #26's pattern (P9-6)";
        CHECK([GroupPresetDefaultGroupingPattern isEqualToString:@(simplaylist::prefs_text::kGroupPatternPlaceholder)],
              "the same text as the field's placeholder");
        NSString *stored = @"{\"schema\":1,\"active_index\":0,\"presets\":[{\"name\":\"A\",\"header\":"
                           @"{\"pattern\":\"[%album artist% - ][%album%]\"},\"later_preset\":7}]}";
        NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:stored];
        CHECK(!presets[0].groupingPatternEnabled && presets[0].groupingPattern.length == 0, "none stored: off and empty");
        [presets[0] setGroupingPatternTicked:YES];
        CHECK([presets[0].groupingPattern isEqualToString:GroupPresetDefaultGroupingPattern], "ticked: the pattern filled in");
        CHECK(presets[0].groupingPatternEnabled, "and on");
        NSString *saved = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:stored];
        NSDictionary *first = rootOf(saved)[@"presets"][0];
        CHECK([first[@"grouping_pattern"] isEqualToString:GroupPresetDefaultGroupingPattern], "stored: the pattern");
        CHECK([first[@"grouping_pattern_enabled"] isEqual:@YES], "stored: the flag true");
        CHECK([first[@"later_preset"] isEqual:@7], "an unknown sibling survives");
        GroupPreset *reloaded = [GroupPreset presetsFromJSON:saved][0];
        CHECK(reloaded.groupingPatternEnabled, "reloaded: on");
        CHECK([reloaded.groupingPattern isEqualToString:GroupPresetDefaultGroupingPattern], "reloaded: the pattern");
        CHECK([reloaded.effectiveGroupingPattern isEqualToString:GroupPresetDefaultGroupingPattern], "reloaded: in effect");

        [reloaded setGroupingPatternTicked:NO];
        NSString *unticked = [GroupPreset presetsToJSON:@[reloaded] activeIndex:0 overJSON:saved];
        GroupPreset *off = [GroupPreset presetsFromJSON:unticked][0];
        CHECK(!off.groupingPatternEnabled, "unticked, reloaded: off");
        CHECK([off.groupingPattern isEqualToString:GroupPresetDefaultGroupingPattern], "unticked, reloaded: the pattern kept");
        CHECK([rootOf(unticked)[@"presets"][0][@"grouping_pattern_enabled"] isEqual:@NO], "stored with the flag false");

        GroupPreset *own = [GroupPreset presetWithName:@"B"];
        own.headerPattern = @"h";
        own.groupingPattern = @"[%album%]";
        [own setGroupingPatternTicked:YES];
        CHECK([own.groupingPattern isEqualToString:@"[%album%]"], "a pattern there is stays");
        CHECK(own.groupingPatternEnabled, "and is on");
        own.groupingPattern = @"";
        [own setGroupingPatternTicked:NO];
        CHECK(own.groupingPattern.length == 0 && !own.groupingPatternEnabled, "unticking fills nothing in");
    }

    {
        g_context = "the default presets: P8's two unchanged (P9-D9), then the album artist preset (D356)";
        NSString *defaults = defaultPresetsJSONText();
        CHECK(defaults != nil, "found in ConfigHelper.h");
        if (defaults) {
            // The literal's bytes, so any edit to it is seen here: before P11-2 they hashed to 0xa219e68b8fa42706,
            // before D359's group pattern to 0x709853fbc947ed3c, and before D368's to 0x0ef7b5184893e1e8.
            CHECK(fnv1a(defaults) == 0x091ac27dce09580cULL, "byte for byte");
            // P8's two presets as P8 wrote them, frozen here: P9-D9 keeps them as they are.
            NSString *p8 = @"[{\"name\": \"Artist - album / cover\", \"sorting_pattern\": \"%path_sort%\", "
                           @"\"header\": {\"pattern\": \"[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]\", "
                           @"\"display\": \"text\"}, \"group_column\": {\"pattern\": \"[%album%]\", \"display\": "
                           @"\"front\"}, \"subgroups\": [{\"pattern\": \"[Disc %discnumber%]\", \"display\": "
                           @"\"text\"}]}, {\"name\": \"Album\", \"sorting_pattern\": \"%path_sort%\", \"header\": "
                           @"{\"pattern\": \"[%album%]\", \"display\": \"text\"}, \"group_column\": {\"pattern\": "
                           @"\"[%album%]\", \"display\": \"front\"}, \"subgroups\": [{\"pattern\": \"[Disc "
                           @"%discnumber%]\", \"display\": \"text\"}]}]";
            NSArray *frozen = [NSJSONSerialization JSONObjectWithData:[p8 dataUsingEncoding:NSUTF8StringEncoding]
                                                              options:0
                                                                error:nil];
            NSArray *stored = rootOf(defaults)[@"presets"];
            CHECK([frozen isKindOfClass:[NSArray class]] && frozen.count == 2, "the frozen copy reads");
            CHECK(stored.count == 3, "three presets");
            CHECK(stored.count == 3 && [[stored subarrayWithRange:NSMakeRange(0, 2)] isEqual:frozen],
                  "the first two field for field as P8 wrote them, with no group pattern");
            CHECK([rootOf(defaults)[@"active_index"] isEqual:@0], "the first active");
            NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:defaults];
            CHECK_EQ(presets.count, 3, "three read");
            if (presets.count == 3) {
                CHECK([namesOf(presets) isEqualToArray:(@[@"Artist - album / cover", @"Album",
                                                          GroupPresetAlbumArtistName])],
                      "the album artist preset last");
                for (NSUInteger i = 0; i < 2; i++) {
                    CHECK(!presets[i].groupingPatternEnabled && presets[i].groupingPattern.length == 0,
                          presets[i].name.UTF8String);
                }
                CHECK(presets[2].groupingPatternEnabled &&
                          [presets[2].groupingPattern isEqualToString:GroupPresetAlbumFolderGroupingPattern],
                      "its group pattern on (Tests/AlbumArtistPresetTests.mm checks the rest)");
            }
            NSString *saved = [GroupPreset presetsToJSON:presets activeIndex:0 overJSON:defaults];
            CHECK([rootOf(saved)[@"presets"] isEqual:rootOf(defaults)[@"presets"]], "a save writes them field for field");
        }
    }

    }
    TEST_MAIN_END();
}
