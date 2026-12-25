//
//  PresetStoreTests.cpp
//  foo_simplaylist_mac
//
//  What a launch reads and saves of the stored group presets: fixtures/preset-store.txt, which the component's
//  Tests/GroupPresetStoreTests.mm plays too. A saved list is shown with its keys sorted.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../GroupPresets.h"
#include "ScriptedConfig.h"

using namespace jl::simplaylist;
using namespace store_script;

namespace {

std::string sorted(const std::string &json) {
    const jl::Result<jl::Json> root = jl::parseJson(json);
    if (!root) return fixture::escaped(json);
    jl::JsonWriteOptions options;
    options.keys = jl::JsonWriteOptions::Keys::Apple;
    options.escapeSlashes = false;
    return fixture::escaped(writeJson(root.value(), options));
}

}  // namespace

int main() {
    host().shown = sorted;
    std::vector<std::vector<std::string>> traces;
    for (const auto &launch : launches("preset-store.txt")) {
        g_context = launch[0];
        presets::Store store(scriptedConfig());
        std::vector<presets::Preset> list;
        traces.push_back(play(launch, [&](const Words &words) {
            const std::string &what = words[0];
            if (what == "load") {
                list = store.load();
                for (const presets::Preset &preset : list) {
                    host().note("[" + preset.name + "|" + preset.headerPattern + "|" + preset.effectiveGroupingPattern() + "|" +
                                preset.subgroupPattern() + "]");
                }
            } else if (what == "active") {
                host().note(std::to_string(store.loadActiveIndex()));
            } else if (what == "rename") {
                list.at((std::size_t)std::stoi(words[1])).name = words[2];
            } else if (what == "save") {
                host().note("saved " + yes(store.save(list, std::stoi(words[1]))));
            } else if (what == "add-once") {
                static const char *const outcomes[] = {"already added", "in the defaults", "name taken", "appended", "stopped"};
                host().note(outcomes[(int)store.addAlbumArtistPresetOnce()]);
            } else {
                CHECK(false, what.c_str());
            }
        }));
    }
    g_context = "preset-store.txt";
    check("preset-store.txt", traces);
    TEST_MAIN_END();
}
