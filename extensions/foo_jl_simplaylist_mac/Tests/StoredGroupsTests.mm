//
//  StoredGroupsTests.mm
//  foo_simplaylist_mac
//
//  What the text of a cached layout and of a preset list reads as, damaged and unusual text included, and what each is
//  written back as: core/simplaylist/tests/fixtures/layout-files.tsv and presets-json.tsv. GroupCacheCodecTests.mm and
//  GroupPresetTests.mm hold the rules; this holds every answer to what was recorded.
//
// TEST_DEPS: src/Core/GroupCacheCodec.mm src/Core/GroupPreset.mm

#import "../src/Core/GroupCacheCodec.h"
#import "../src/Core/GroupPreset.h"
#include "TestHarness.h"
#include "simplaylist/tests/FixtureFile.h"

namespace {

std::string number(double value) {
    char text[40];
    std::snprintf(text, sizeof(text), "%.17g", value);
    return text;
}

std::string bytes(NSData *data) { return std::string((const char *)data.bytes, data.length); }
std::string utf8(NSString *text) { return bytes([text dataUsingEncoding:NSUTF8StringEncoding]); }

// A list of numbers or of texts, each text in quotes.
template <class T>
std::string listed(const SharedList<T> &values) {
    std::string out;
    for (const T &value : values) {
        if (!out.empty()) out += ",";
        if constexpr (std::is_same_v<T, std::string>) out += "\"" + value + "\"";
        else out += number((double)value);
    }
    return out;
}

std::string describe(const simplaylist::GroupLayout &layout) {
    char fingerprint[17];
    std::snprintf(fingerprint, sizeof(fingerprint), "%016llx", (unsigned long long)layout.fingerprint);
    return std::to_string(layout.itemCount) + "|" + fingerprint + "|" + layout.specKey + "|" + listed(layout.groupStarts) + "|" +
           listed(layout.groupHeaders) + "|" + listed(layout.groupDurations) + "|" + listed(layout.subgroupStarts) + "|" +
           listed(layout.subgroupHeaders);
}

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
        g_context = "layout files";
        fixture::checkTable("layout-files.tsv", 1, [](const fixture::Fields &in) {
            NSData *file = [NSData dataWithBytes:in[0].data() length:in[0].size()];
            const simplaylist::GroupLayoutPtr layout = simplaylist::decodeGroupCache(file);
            if (!layout) return fixture::Fields{"none"};
            const std::string again = bytes(simplaylist::encodeGroupCache(*layout));
            return fixture::Fields{describe(*layout), again == in[0] ? "the same" : again};
        });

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
