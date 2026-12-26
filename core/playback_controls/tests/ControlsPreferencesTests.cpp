#include "common/tests/Check.h"
#include "playback_controls/ControlsPreferences.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
const PanelKey kMain{"main"}, kPane{"shell.pane"}, kShellBar{"shell.bar"}, kOwn{"id.a"};
const std::string kNew = "foo_jl_playback_controls.";

struct Setup {
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    ArrangementStore store{settings, [n = 0]() mutable { return "id-" + std::to_string(++n); }};
    // "Layout panels=builtin.classic|..."
    std::string uses(bool shell) {
        std::string s;
        for (const PanelUse& u : panelUses(store, shell)) s += (s.empty() ? "" : "|") + u.title + "=" + u.arrangement;
        return s;
    }
};
}

TEST(whichPanelsAreListed) {
    Setup s;
    CHECK_EQ(s.uses(false), "Layout panels=builtin.classic");
    CHECK_EQ(s.uses(true), "Layout panels=builtin.classic|JL Shell: player bar=builtin.player-bar|JL Shell: top band=builtin.player-bar");
    s.settings->setString(kNew + "panel.id.z", kCompactId);        // stored, and shown now
    s.store.forPanel(kPane);
    s.store.forPanel(kOwn);
    CHECK_EQ(s.uses(true), "Layout panels=builtin.classic|Layout panel \"a\"=builtin.classic|Layout panel \"z\"=builtin.compact|"
                           "JL Shell: player bar=builtin.player-bar|JL Shell: top band=builtin.player-bar|JL Shell: pane=builtin.classic");
    const std::vector<PanelUse> uses = panelUses(s.store, true);
    CHECK_EQ(uses.at(0).help, "Used by every panel without an id in its layout line.");
    CHECK_EQ(uses.at(1).help, "");
    CHECK_EQ(uses.at(3).help, "Also used at the bottom of a column.");
}

TEST(whatAPanelUses) {
    Setup s;
    CHECK(static_cast<bool>(s.store.choose(kMain, kCompactId)));
    CHECK_EQ(s.uses(false), "Layout panels=builtin.compact");
    s.settings->setString(kNew + "panel.main", "gone");            // the panel shows its default then
    CHECK_EQ(s.uses(false), "Layout panels=builtin.classic");
    s.settings->setString(kNew + "arrangement.newer", R"({"format":"jl.playback-controls.arrangement","version":2,"name":"From tomorrow"})");
    s.settings->setString(kNew + "panel.main", "newer");
    CHECK_EQ(s.uses(false), "Layout panels=newer");                // it is kept as the choice
}

TEST(whatThePageShowsFirst) {
    Setup s;
    CHECK(static_cast<bool>(s.store.choose(kMain, kCompactId)));
    CHECK_EQ(firstArrangement(s.store), kCompactId);
    s.uses(true);
    CHECK(!s.store.shown(kShellBar));                              // to list it isn't to show it
    CHECK_EQ(firstArrangement(s.store), kCompactId);
    s.store.forPanel(kShellBar);
    CHECK_EQ(firstArrangement(s.store), kPlayerBarId);
}

TEST(whoLosesADeletedOne) {
    Setup s;
    const std::string id = s.store.duplicate(kClassicId, "Mine").value();
    const ArrangementInfo mine{.id = id, .name = "Mine"};
    Prompt prompt = deletePrompt(s.store, mine);
    CHECK_EQ(prompt.title, "Delete \"Mine\"?");
    CHECK_EQ(prompt.message, "No panel uses it.");
    CHECK_EQ(prompt.buttons.at(kDelete), "Delete");
    CHECK_EQ(prompt.buttons.at(static_cast<std::size_t>(prompt.cancel)), "Cancel");
    for (const PanelKey& panel : {kMain, kShellBar}) CHECK(static_cast<bool>(s.store.choose(panel, id)));
    s.store.forPanel(kPane);
    prompt = deletePrompt(s.store, mine);
    CHECK_EQ(prompt.message, "These panels go back to their default:\nLayout panels\nJL Shell: player bar");
    CHECK(prompt.warning);
}

TEST(theSwitches) {
    fakes::ModelSetup s;
    const auto panel = s.panel();
    const std::vector<SettingRow> rows = behaviourRows();
    CHECK_EQ(rows.size(), 2u);
    for (const SettingRow& row : rows) CHECK_EQ(settingValue(row, *s.settings), 1.0);
    CHECK(panel->turnsByWheel() && panel->customizesByHolding());
    CHECK(changeSetting(rows[0], *s.settings, 0));
    CHECK(!panel->turnsByWheel() && panel->customizesByHolding());
    CHECK(changeSetting(rows[1], *s.settings, 0));
    CHECK(!panel->customizesByHolding());
}

TEST(theColourOfTheSliders) {
    fakes::ModelSetup s;
    const auto panel = s.panel();
    const SettingRow colour = sliderColourRow(), own = sliderOwnColourRow();
    CHECK(panel->sliderFill().colour == SliderColour::Accent && !own.visible(*s.settings));
    CHECK(changeSetting(colour, *s.settings, 1));
    CHECK(panel->sliderFill().colour == SliderColour::Grey && !own.visible(*s.settings));
    CHECK(changeSetting(colour, *s.settings, 2));
    CHECK(panel->sliderFill().colour == SliderColour::Own && own.visible(*s.settings));
    CHECK_EQ(panel->sliderFill().own, kFirstOwnColour);
    CHECK_EQ(settingValue(own, *s.settings), double{kFirstOwnColour});
    CHECK(changeSetting(own, *s.settings, 0xFF123456));
    CHECK_EQ(panel->sliderFill().own, 0xFF123456u);
    s.settings->setInt(kSliderColour, 7);                      // of a newer version
    s.settings->setInt(kSliderOwnColour, 0x00123456);
    CHECK(panel->sliderFill().colour == SliderColour::Accent);
    CHECK_EQ(panel->sliderFill().own, 0xFF123456u);            // never see-through
}

TEST(theWidthOfThePreview) {
    CHECK_EQ(previewWidth(0), 180.0);
    CHECK_EQ(previewWidth(2000), 900.0);
    CHECK_EQ(previewWidth(250.4), 250.0);
    CHECK_EQ(previewWidth(299.5), 304.0);
    CHECK_EQ(previewWidth(311), 311.0);
    CHECK_EQ(previewWidth(316), 320.0);
    CHECK_EQ(previewWidth(326), 326.0);
}

TEST(aPreview) {
    fakes::ModelSetup s;
    std::string shows = kCompactId;
    auto made = std::make_unique<fakes::FakePlayer>(s.calls);
    PanelModel preview([&] { return shows; }, PanelShared{s.store, std::make_shared<fakes::Lines>(s.calls), s.updates, s.memory, s.selectors, s.commands, s.settings},
                       std::move(made), s.display);
    CHECK_EQ(preview.arrangement().id, kCompactId);
    CHECK(s.store.panels().empty());                               // it is no panel
    CHECK(preview.contextMenu().items.empty() && !preview.customizesByHolding() && !preview.wishedSize());
    preview.arrangementChanged();
    CHECK_EQ(s.take(), "");
    shows = s.store.duplicate(kPlayerBarId, "Mine").value();
    s.take();
    preview.arrangementChanged();
    CHECK_EQ(preview.arrangement().id, shows);
    CHECK_EQ(s.take(), "arrangement;");
    Arrangement mine = preview.arrangement();
    mine.spacing = 9;
    CHECK(static_cast<bool>(s.store.save(mine)));
    CHECK_EQ(preview.arrangement().spacing, 9.0);
    CHECK_EQ(s.take(), "arrangement;");
    CHECK(static_cast<bool>(s.store.remove(shows)));
    CHECK_EQ(preview.arrangement().id, kClassicId);
}
