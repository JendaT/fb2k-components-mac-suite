//
//  StoredGroupsTests.mm
//  foo_simplaylist_mac
//
//  What the text of a preset list reads as, damaged and unusual text included, and what it's written back as:
//  core/simplaylist/tests/fixtures/presets-json.tsv. GroupPresetTests.mm has the rules; this holds every answer to what was
//  recorded. Of a cached layout's file, core's LayoutFileTests does the same.
//
// TEST_DEPS: src/Core/GroupPreset.mm

#import "../src/Core/GroupPreset.h"
#include "TestHarness.h"
#include "simplaylist/tests/FixtureFile.h"

namespace {

std::string bytes(NSData *data) { return std::string((const char *)data.bytes, data.length); }
std::string utf8(NSString *text) { return bytes([text dataUsingEncoding:NSUTF8StringEncoding]); }

std::string describe(NSArray<GroupPreset *> *presets) {
    std::string out;
    for (GroupPreset *preset in presets) {
        out += "[" + utf8(preset.name) + "|" + utf8(preset.sortingPattern) + "|" + utf8(preset.headerPattern) + "|" +
               utf8([GroupPreset stringFromDisplayType:preset.headerDisplayType]) + "|" + utf8(preset.groupingPattern) + "|" +
               (preset.groupingPatternEnabled ? "on" : "off") + "|" + utf8(preset.effectiveGroupingPattern) + "|" +
               utf8(preset.groupColumnPattern) + "|" + utf8([GroupPreset stringFromDisplayType:preset.groupColumnDisplayType]);
        for (SubgroupDefinition *subgroup in preset.subgroups) {
            out += "|" + utf8(subgroup.pattern) + ":" + utf8([GroupPreset stringFromDisplayType:subgroup.displayType]);
        }
        out += "]";
    }
    return out;
}

// With its keys sorted, as the order they're stored in says nothing. Everything else is as it was written.
std::string keysSorted(NSString *json) {
    id root = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    return bytes([NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil]);
}

}  // namespace

int main() {
    @autoreleasepool {
        g_context = "presets";
        fixture::checkTable("presets-json.tsv", 1, [](const fixture::Fields &in) {
            // As the store hands it over: stringWithUTF8String:, so nil for what isn't UTF-8.
            NSString *stored = [NSString stringWithUTF8String:in[0].c_str()];
            NSArray<GroupPreset *> *presets = [GroupPreset presetsFromJSON:stored];
            const NSInteger active = [GroupPreset activeIndexFromJSON:stored];
            return fixture::Fields{describe(presets), std::to_string(active), [GroupPreset isWholePresetsJSON:stored] ? "whole" : "not whole",
                                   keysSorted([GroupPreset presetsToJSON:presets activeIndex:active overJSON:stored])};
        });
    }
    TEST_MAIN_END();
}
