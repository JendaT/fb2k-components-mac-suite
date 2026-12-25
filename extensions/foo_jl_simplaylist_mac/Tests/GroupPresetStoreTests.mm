//
//  GroupPresetStoreTests.mm
//  foo_simplaylist_mac
//
//  What a launch reads and saves of the stored group presets, through the config keys and the console:
//  core/simplaylist/tests/fixtures/preset-store.txt, played over the stand-ins of Tests/FakeStoreSdk. A saved list is
//  shown with its keys sorted, as their stored order says nothing.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeStoreSdk -I@PROJECT@/Tests/FakeStoreSdk/foobar2000
// TEST_DEPS: src/Core/GroupPreset.mm ../../core/simplaylist/fb2k/ConfigStore.cpp

#import "../src/Core/GroupPresetStore.h"
#include "StoreScriptRunner.h"

using namespace store_script;

namespace {

NSArray<GroupPreset *> *g_presets = @[];

std::string sorted(const std::string &json) {
    NSData *data = [NSData dataWithBytes:json.data() length:json.size()];
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (!root) return fixture::escaped(json);
    data = [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:nil];
    return fixture::escaped(std::string((const char *)data.bytes, data.length));
}

void perform(const Words &words) {
    const std::string &what = words[0];
    if (what == "load") {
        g_presets = [GroupPreset defaultPresets];
        for (GroupPreset *preset in g_presets) {
            host().note(std::string("[") + preset.name.UTF8String + "|" + preset.headerPattern.UTF8String + "|" +
                        preset.effectiveGroupingPattern.UTF8String + "|" + preset.subgroupPattern.UTF8String + "]");
        }
    } else if (what == "active") {
        host().note(std::to_string([GroupPreset defaultActivePresetIndex]));
    } else if (what == "rename") {
        g_presets[(NSUInteger)std::stoi(words[1])].name = @(words[2].c_str());
    } else if (what == "save") {
        host().note("saved " + yes([GroupPreset savePresets:g_presets activeIndex:std::stoi(words[1])]));
    } else if (what == "add-once") {
        static const char *const outcomes[] = {"already added", "in the defaults", "name taken", "appended", "stopped"};
        host().note(outcomes[(int)[GroupPreset addAlbumArtistPresetOnce]]);
    } else {
        CHECK(false, what.c_str());
    }
}

// Half an emoji, which UTF-8 can't have. A save says no, and what's stored stays.
void checkLoneSurrogates() {
    g_context = "a text that can't be stored";
    NSString *lone = [NSString stringWithFormat:@"a%Cb", (unichar)0xD83D];
    auto preset = [] {
        GroupPreset *made = [GroupPreset presetWithName:@"A"];
        made.subgroups = @[[SubgroupDefinition subgroupWithPattern:@"%disc%" displayType:GroupDisplayTypeText]];
        return made;
    };
    const char *const fields[] = {"name", "sortingPattern", "headerPattern", "groupingPattern", "groupColumnPattern", "subgroup"};
    for (const char *field : fields) {
        host() = Host();
        GroupPreset *broken = preset();
        if (strcmp(field, "subgroup") == 0) broken.subgroups[0].pattern = lone;
        else [broken setValue:lone forKey:@(field)];
        CHECK(([GroupPreset presetsToJSON:@[preset(), broken] activeIndex:0] == nil), field);
        CHECK((![GroupPreset savePresets:@[preset(), broken] activeIndex:0]), field);
        CHECK(host().texts.empty() && host().trace.empty(), field);
    }
    GroupPreset *whole = preset();
    whole.name = @"a\uFFFD\U0001F3B5";
    CHECK([GroupPreset savePresets:@[whole] activeIndex:0], "a real U+FFFD and a whole emoji can");
    CHECK([[GroupPreset defaultPresets].firstObject.name isEqualToString:whole.name], "and read as they were");
}

}  // namespace

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 1) checkLoneSurrogates();
        host().shown = sorted;
        return runLaunches("preset-store.txt", argc, argv, perform);
    }
}
