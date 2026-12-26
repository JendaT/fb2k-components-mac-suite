//
//  DesignChoiceTests.cpp
//  foo_wave_seekbar_mac
//
//  What is stored of the GPU designs: read back whatever another release or a
//  hand wrote there, and what the preferences store is what the panel reads.
//

#include "TestSupport.h"
#include "wave_seekbar/DesignChoice.h"
#include "wave_seekbar/SeekbarSettingsPage.h"

#include <algorithm>
#include <cstdint>

using namespace jl;
using namespace jl::wave_seekbar;

namespace {

// By number, as the platform gives them
const std::vector<DesignInfo> &all() {
    static const std::vector<DesignInfo> designs = {
        { .slug = "ripple", .number = 3, .title = "Ripple", .category = "Light" },
        { .slug = "moon", .number = 21, .title = "Moon", .category = "Cosmos",
          .params = { { "tilt", "Tilt", -90, 90, 12.5f }, { "glow", "Glow", 0, 1, 0.1f } } },
        { .slug = "odd", .number = 22, .title = "Odd", .category = "Nowhere" },
        { .slug = "sun", .number = 24, .title = "Sun", .category = "Cosmos" },
    };
    return designs;
}

struct Stored {
    std::unique_ptr<SettingsStore> store = makeMemorySettings();
    void set(const char *key, std::int64_t value) { store->setInt(std::string("foo_wave_seekbar.") + key, value); }
    std::string design() {
        const DesignInfo *d = storedDesign(*store, all());
        return d ? d->slug : "Classic";
    }
};

void testCategories() {
    TEST_CASE("categories");
    CHECK(designCategories() == (std::vector<std::string>{ "Classic", "Light", "Signal", "Matter", "Structure", "Arcade", "Craft", "Cosmos" }),
          "stored by index: only append");
    Stored s;
    CHECK(storedCategory(*s.store) == 0 && s.design() == "Classic", "nothing stored");
    for (const std::int64_t wrong : { std::int64_t{ -1 }, std::int64_t{ 8 }, std::int64_t{ 1 } << 32, (std::int64_t{ 1 } << 32) + 7 }) {
        s.set("render_category", wrong);
        CHECK(storedCategory(*s.store) == 0 && s.design() == "Classic", "none of ours");
    }
    s.set("render_category", 7);
    CHECK(storedCategory(*s.store) == 7, "the last");
}

void testDesigns() {
    TEST_CASE("the design of a category");
    Stored s;
    s.set("render_category", 7);
    CHECK(s.design() == "moon", "its first");
    s.set("render_design_Cosmos", 24);
    CHECK(s.design() == "sun" && storedDesign(*s.store, all()) == &all()[3], "by its number");
    s.set("render_design_Cosmos", 3);
    CHECK(s.design() == "moon", "one of another category is none");
    s.set("render_category", 1);
    CHECK(s.design() == "ripple", "each keeps its own");
    s.set("render_category", 2);
    CHECK(s.design() == "Classic", "a category without designs");
    CHECK(!storedDesign(*s.store, {}), "no designs at all");

    s.set("render_category", 7);
    s.set("render_design_Cosmos", 24);
    const DesignChoice choice = storedChoice(*s.store, all());
    CHECK(choice.categories == designCategories() && choice.category == 7 && choice.designs.size() == 2 && choice.design == 1, "for the page");
    CHECK(choice.chosen() && choice.chosen()->slug == "sun" && !choice.classic(), "the same one");
    s.set("render_category", 0);
    CHECK(storedChoice(*s.store, all()).classic() && storedChoice(*s.store, all()).designs.empty(), "Classic has none");
}

void testParams() {
    TEST_CASE("params");
    Stored s;
    const DesignInfo &moon = all()[1];
    CHECK(storedParams(*s.store, moon) == (std::vector<float>{ 12.5f, 0.1f }), "its defaults");
    s.set("render_param.moon.tilt", -45500000);
    s.set("render_param.moon.glow", 300000);
    CHECK(storedParams(*s.store, moon) == (std::vector<float>{ -45.5f, 0.3f }), "millionths");
    s.set("render_param.moon.tilt", 500000000);
    s.set("render_param.moon.glow", -1);
    CHECK(storedParams(*s.store, moon) == (std::vector<float>{ 90.0f, 0.0f }), "within their ranges");
    CHECK(storedParams(*s.store, all()[3]).empty(), "none");

    TEST_CASE("quality");
    CHECK(!storedReducedQuality(*s.store), "High");
    s.set("render_quality", 1);
    CHECK(storedReducedQuality(*s.store), "Normal");
    s.set("render_quality", 2);
    CHECK(!storedReducedQuality(*s.store), "anything else is High");
}

// Each change on the page, then what the panel makes of it
void testPageAndPanel() {
    TEST_CASE("what the page stores");
    Stored s;
    const auto change = [&](std::string_view id, double value) {
        const std::vector<SettingRow> rows = settingsPage(true, storedChoice(*s.store, all()));
        const auto row = std::ranges::find(rows, id, &SettingRow::id);
        return row != rows.end() && changeSetting(*row, *s.store, value);
    };
    CHECK(change(rowid::kCategory, 7) && s.design() == "moon", "a category");
    CHECK(change("render_param.moon.tilt", 33.25) && change("render_param.moon.glow", 0.7f), "its sliders");
    CHECK(storedParams(*s.store, all()[1]) == (std::vector<float>{ 33.25f, 0.7f }), "the same numbers");
    CHECK(change("render_quality", 1) && storedReducedQuality(*s.store), "the quality");
    CHECK(change(rowid::kDesign, 24) && s.design() == "sun", "another design");
    CHECK(change(rowid::kCategory, 1) && s.design() == "ripple" && change(rowid::kCategory, 7) && s.design() == "sun", "there and back");
    CHECK(change(rowid::kCategory, 0) && s.design() == "Classic", "and Classic");
}

}  // namespace

int main() {
    testCategories();
    testDesigns();
    testParams();
    testPageAndPanel();
    return testsupport::summarize("DesignChoiceTests");
}
