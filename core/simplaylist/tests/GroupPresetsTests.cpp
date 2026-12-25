//
//  GroupPresetsTests.cpp
//  foo_simplaylist_mac
//
//  The group presets' model, their JSON and adding one once. fixtures/presets-json.tsv is the record that the component's
//  Tests/StoredGroupsTests.mm holds its own presets to.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../ConfigDefaults.h"
#include "../GroupPresets.h"
#include "../PrefsText.h"
#include "../StoredJson.h"
#include "FixtureFile.h"

using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::presets;
using simplaylist_config::ConfigRead;

namespace {

std::string describe(const std::vector<Preset> &presets) {
    std::string out;
    for (const Preset &preset : presets) {
        out += "[" + preset.name + "|" + preset.sortingPattern + "|" + preset.headerPattern + "|" + displayText(preset.headerDisplay) +
               "|" + preset.groupingPattern + "|" + (preset.groupingPatternEnabled ? "on" : "off") + "|" +
               preset.effectiveGroupingPattern() + "|" + preset.columnPattern + "|" + displayText(preset.columnDisplay);
        for (const Subgroup &subgroup : preset.subgroups) out += "|" + subgroup.pattern + ":" + displayText(subgroup.display);
        out += "]";
    }
    return out;
}

std::string keysSorted(const std::string &json) {
    JsonWriteOptions options;
    options.pretty = true;
    options.keys = JsonWriteOptions::Keys::Apple;
    return writeJson(parseJson(json).value(), options);
}

std::string asWritten(const char *number) {
    return writeJson(numbersAsWritten(parseJson(std::string("[") + number + "]").value()));
}

struct FakeStore {
    bool flag = false, markWorks = true, saveWorks = true;
    ConfigRead read = ConfigRead::Missing;
    std::string stored, calls;
    std::vector<Preset> saved;
    std::int64_t savedIndex = -1;

    FakeStore() = default;
    explicit FakeStore(std::string json) : read(ConfigRead::Value), stored(std::move(json)) {}

    AdditionIO io() {
        AdditionIO io;
        io.added = [this] {
            calls += "added ";
            return flag;
        };
        io.readStored = [this](std::string &json) {
            calls += "read ";
            json = read == ConfigRead::Value ? stored : std::string();
            return read;
        };
        io.save = [this](const std::vector<Preset> &presets, std::int64_t index) {
            calls += "save ";
            if (!saveWorks) return false;
            stored = write(presets, index, stored);
            saved = presets;
            savedIndex = index;
            read = ConfigRead::Value;
            return true;
        };
        io.markAdded = [this] {
            calls += "mark ";
            if (markWorks) flag = true;
            return markWorks;
        };
        return io;
    }
};

std::string storedList(const std::string &activeIndexJson, const std::vector<std::string> &names) {
    std::string presets;
    for (const std::string &name : names) {
        presets += (presets.empty() ? "" : ", ") + ("{\"name\": \"" + name) +
                   "\", \"header\": {\"pattern\": \"[%album%]\", \"display\": \"text\"}, \"subgroups\": []}";
    }
    return "{\"presets\": [" + presets + "], \"active_index\": " + activeIndexJson + ", \"later_field\": \"kept\"}";
}

}  // namespace

int main() {
    g_context = "presets";
    fixture::checkTable("presets-json.tsv", 1, [](const fixture::Fields &in) {
        const std::vector<Preset> presets = parse(in[0]);
        const std::int64_t active = activeIndex(in[0]);
        return fixture::Fields{describe(presets), std::to_string(active), isWhole(in[0]) ? "whole" : "not whole",
                               keysSorted(write(presets, active, in[0]))};
    });

    g_context = "the default presets";
    const std::string defaults = simplaylist_config::getDefaultGroupPresetsJSON();
    CHECK(isWhole(defaults), "can be read in full");
    const std::vector<Preset> builtIn = parse(defaults);
    CHECK_EQ(builtIn.size(), 3, "three");
    CHECK_EQ(activeIndex(defaults), 0, "the first is active");
    const Preset preset = builtIn.at(2);
    CHECK(preset.name == kAlbumArtistName && preset.effectiveGroupingPattern() == kAlbumFolderGroupingPattern,
          "the last with its group pattern in effect");

    g_context = "key order";
    {
        const std::string stored = "{\"later\": 1, \"active_index\": 0, \"presets\": [{\"subgroups\": [], \"x\": 0.1, \"name\": \"A\"}]}";
        CHECK(write(parse(stored), 0, stored) ==
                  "{\n  \"later\" : 1,\n  \"active_index\" : 0,\n  \"presets\" : [\n    {\n      \"subgroups\" : [\n\n      ],\n"
                  "      \"x\" : 0.10000000000000001,\n      \"name\" : \"A\",\n      \"sorting_pattern\" : \"%path_sort%\",\n"
                  "      \"header\" : {\n        \"pattern\" : \"\",\n        \"display\" : \"text\"\n      },\n"
                  "      \"group_column\" : {\n        \"pattern\" : \"\",\n        \"display\" : \"front\"\n      }\n    }\n  ],\n"
                  "  \"schema\" : 1\n}",
              "stored keys keep their places, new ones go last");
        const std::string once = write(parse(stored), 0, stored);
        CHECK(write(parse(once), 0, once) == once, "a second save changes nothing");
    }

    g_context = "numbers";
    CHECK(asWritten("1.0,-0,-0.0,1e5,2.50") == "[1,0,-0,100000,2.5]", "as Foundation writes doubles");
    CHECK(asWritten("0.1,1e300,123456789012345678901") == "[0.10000000000000001,1.0000000000000001e+300,123456789012345678901]", "with 17 digits");
    CHECK(asWritten("3.14159265358979323846") == "[3.14159265358979323846]", "longer ones as decimals");
    CHECK(asWritten("-62.79486019982384017849e-20,803293593217572790.049288e3") ==
              "[-0.0000000000000000006279486019982384017849,803293593217572790049.288]", "with no exponent");
    CHECK(asWritten("{\"a\":[1.0,true,\"1.0\"]}") == "[{\"a\":[1,true,\"1.0\"]}]", "wherever they are");

    CHECK_EQ(activeIndex("{\"active_index\":18446744073709551616}"), INT64_MAX, "an index past the largest integer is the largest");
    CHECK_EQ(activeIndex("{\"active_index\":1.0000000000000000001}"), 1, "a long decimal goes by its whole part");
    CHECK_EQ(activeIndex("{\"active_index\":0.3e00000000004}"), 3000, "zeros before an exponent's digits say nothing");

    g_context = "bytes that aren't UTF-8";
    CHECK(parse(storedList("0", {"A\xA9"})).empty() && !isWhole(storedList("0", {"A\xA9"})), "a damaged document, which goes aside");

    g_context = "the pattern fields";
    {
        Preset own;
        CHECK(std::string(kDefaultGroupingPattern) == prefs_text::kGroupPatternPlaceholder, "the placeholder is what a tick fills in");
        own.headerPattern = "[%album%]";
        own.tickGroupingPattern(true);
        CHECK(own.groupingPattern == kDefaultGroupingPattern && own.effectiveGroupingPattern() == kDefaultGroupingPattern, "filled in");
        own.groupingPattern = "%date%";
        own.tickGroupingPattern(false);
        CHECK(own.groupingPattern == "%date%" && own.effectiveGroupingPattern().empty(), "unticked, kept");
        own.tickGroupingPattern(true);
        CHECK(own.effectiveGroupingPattern() == "%date%", "ticked again");
        own.headerPattern = "%date%";
        CHECK(own.effectiveGroupingPattern().empty(), "the header's own pattern is no other one");
        own.headerPattern.clear();
        CHECK(own.effectiveGroupingPattern().empty(), "and none without a header");

        own.setSubgroupPattern("");
        CHECK(own.subgroups.empty() && own.subgroupPattern().empty(), "nothing to clear");
        own.setSubgroupPattern("[Disc %discnumber%]");
        CHECK(own.subgroups.size() == 1 && own.subgroupPattern() == "[Disc %discnumber%]", "one made");
        own.subgroups.push_back({"second", Display::Disc, {}});
        own.setSubgroupPattern("");
        CHECK(own.subgroups.size() == 2 && own.subgroupPattern().empty() && own.subgroups[1].pattern == "second", "clearing it loses no other");
    }
    CHECK(displayFromText("FRONT") == Display::Front && displayFromText("cover") == Display::Text, "display types");

    g_context = "adding it once: the flag set";
    {
        FakeStore store(storedList("0", {"Mine"}));
        store.flag = true;
        const std::string before = store.stored;
        CHECK(addOnce(preset, store.io()) == Addition::AlreadyAdded, "already added");
        CHECK(store.calls == "added " && store.stored == before, "nothing else read, nothing written");
    }

    g_context = "adding it once: no stored list";
    {
        FakeStore store;
        CHECK(addOnce(preset, store.io()) == Addition::InDefaults, "the defaults hold it");
        CHECK(store.calls == "added read mark " && store.flag && store.stored.empty(), "the flag only");
        CHECK(addOnce(preset, store.io()) == Addition::AlreadyAdded, "and once");

        FakeStore failing;
        failing.markWorks = false;
        CHECK(addOnce(preset, failing.io()) == Addition::Stopped, "a flag that doesn't take");
        CHECK(!failing.flag, "stays unset, so the next launch goes again");
    }

    g_context = "adding it once: nothing decided on a failed or partial read";
    {
        FakeStore unreadable;
        unreadable.read = ConfigRead::Unreadable;
        CHECK(addOnce(preset, unreadable.io()) == Addition::Stopped, "a store that can't answer");
        CHECK(unreadable.calls == "added read " && !unreadable.flag, "nothing written, the flag unset");
        for (const char *damaged : {"not json", "[1, 2]", "{\"presets\": []}", "{\"presets\": [{\"header\": {}}]}",
                                    "{\"presets\": [{\"name\": \"A\"}, 7]}"}) {
            FakeStore store(damaged);
            CHECK(addOnce(preset, store.io()) == Addition::Stopped, damaged);
            CHECK(store.calls == "added read " && store.stored == damaged && !store.flag, "left alone");
        }
    }

    g_context = "adding it once: appended";
    {
        FakeStore store(storedList("1", {"Artist - album / cover", "Mine"}));
        CHECK(addOnce(preset, store.io()) == Addition::Appended, "appended");
        CHECK(store.calls == "added read save mark ", "saved before the flag is set");
        CHECK(store.saved.size() == 3 && store.saved[0].name == "Artist - album / cover" && store.saved[1].name == "Mine" &&
                  store.saved[2].name == kAlbumArtistName,
              "the stored presets in order, the new one last");
        CHECK_EQ(store.savedIndex, 1, "the active index as it was: the active preset doesn't change");
        const Json root = parseJson(store.stored).value();
        CHECK(*root.find("later_field")->asString() == "kept", "a field this build doesn't know stays");
        CHECK(activeIndex(store.stored) == 1 && root.find("presets")->asArray()->size() == 3, "as stored");
        std::vector<Preset> reloaded = parse(store.stored);
        CHECK(reloaded.at(2).effectiveGroupingPattern() == kAlbumFolderGroupingPattern && reloaded[2].headerPattern == preset.headerPattern,
              "and reads back with its group pattern in effect");

        // The user removes it: it never comes back.
        reloaded.pop_back();
        store.stored = write(reloaded, 1, store.stored);
        const std::string removed = store.stored;
        store.calls.clear();
        CHECK(addOnce(preset, store.io()) == Addition::AlreadyAdded, "removed, not added again");
        CHECK(store.stored == removed && store.calls == "added ", "nothing written");
    }

    g_context = "adding it once: the name taken";
    {
        FakeStore store(storedList("0", {"Mine", kAlbumArtistName}));
        const std::string before = store.stored;
        CHECK(addOnce(preset, store.io()) == Addition::NameTaken, "a preset of that name");
        CHECK(store.calls == "added read mark " && store.stored == before && store.flag, "left as it is, its own patterns kept; the flag set");
    }

    g_context = "adding it once: an active index out of range";
    for (const char *index : {"5", "-1", "\"x\""}) {
        FakeStore store(storedList(index, {"A", "B"}));
        CHECK(addOnce(preset, store.io()) == Addition::Appended, index);
        CHECK_EQ(store.savedIndex, 0, "stored as 0, the one the readers took, not the added one");
    }

    g_context = "adding it once: a failed save, a failed flag";
    {
        FakeStore store(storedList("0", {"A"}));
        store.saveWorks = false;
        const std::string before = store.stored;
        CHECK(addOnce(preset, store.io()) == Addition::Stopped, "the save didn't take");
        CHECK(store.calls == "added read save " && store.stored == before && !store.flag, "no flag without it");

        FakeStore flagless(storedList("0", {"A"}));
        flagless.markWorks = false;
        CHECK(addOnce(preset, flagless.io()) == Addition::Stopped, "saved, the flag didn't take");
        CHECK_EQ(parse(flagless.stored).size(), 2, "the list holds it");
        flagless.markWorks = true;
        CHECK(addOnce(preset, flagless.io()) == Addition::NameTaken, "the next launch finds the name");
        CHECK(parse(flagless.stored).size() == 2 && flagless.flag, "no second copy; the flag set");
    }
    TEST_MAIN_END();
}
