#include "common/tests/Check.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl;
using namespace jl::playback_controls;
using namespace jl::playback_controls::fakes;

namespace {
constexpr Uuid kRg{{1}}, kDsp{{2}};

Item selector(const Uuid& id) { Item i(ItemType::Selector); i.source = id; return i; }
// A panel with both
std::unique_ptr<PanelModel> panelOf(ModelSetup& s) {
    s.selectors.lists = {{kRg, {"ReplayGain", {"None", "Track", "Configure..."}, 1}}, {kDsp, {"DSP", {"Configure..."}, std::nullopt}}};
    Arrangement a;
    a.id = a.name = "mine";
    a.rows.push_back({.zones = {std::vector<Item>{selector(kRg), selector(kDsp)}}});
    CHECK(static_cast<bool>(s.store.save(a)));
    CHECK(static_cast<bool>(s.store.choose({"main"}, a.id)));
    return s.panel();
}
std::string shown(const std::vector<MenuItem>& items) {
    std::string s;
    for (const MenuItem& i : items) {
        s += i.kind == MenuItem::Kind::Separator ? "-" : i.title + (i.checked ? "*" : "") + (i.enabled ? "" : "!");
        if (i.kind == MenuItem::Kind::Submenu) s += "(" + shown(i.children) + ")";
        s += ";";
    }
    return s;
}
}

TEST(names) {
    CHECK_EQ(selectorName("Output Switcher", "Output"), "Output");
    CHECK_EQ(selectorName("Stream Selector", "Stream"), "Stream");
    CHECK_EQ(selectorName("ReplayGain Mode", "RG"), "ReplayGain Mode");
    CHECK_EQ(selectorName(" Switcher", "x"), " Switcher");
    CHECK_EQ(selectorName("", "RG"), "RG");
}

TEST(whatIsACommand) {
    SelectorState s{"", {"Configure...", "A", "Configure..."}, 0};
    CHECK(!isCommand(s, 0) && !isCommand(s, 1) && isCommand(s, 2));
    s.selected = 2;                                            // a playlist of that name
    CHECK(!isCommand(s, 2));
    s.values = {"A", "And so on..."};
    s.selected.reset();
    CHECK(!isCommand(s, 1));
}

TEST(theValuesInAMenu) {
    ModelSetup s;
    const auto panel = panelOf(s);
    panel->shown();
    s.take();
    CHECK_EQ(panel->look(selector(kRg)).value, "Track");
    const ItemsMenu menu = panel->menuOf(selector(kRg));
    CHECK_EQ(s.take(), "opens;");
    CHECK_EQ(shown(menu.items), "None;Track*;-;Configure...;");
    CHECK_EQ(shown(panel->menuOf(selector(kDsp)).items), "Configure...;");
    CHECK(panel->menuOf(selector(Uuid{{9}})).items.empty());
    s.take();
    const auto choose = [&](std::size_t entry) {
        panel->choose(menu.choices.at(static_cast<std::size_t>(menu.items.at(entry).id) - 1));
        return s.take();
    };
    CHECK_EQ(choose(0), "select 0;");
    s.executor->advance(Selectors::kWait);
    CHECK_EQ(s.take(), "items;");
    CHECK_EQ(panel->look(selector(kRg)).value, "None");
    CHECK_EQ(choose(3), "select 2;");
    s.executor->advance(Selectors::kWait);
    CHECK_EQ(panel->look(selector(kRg)).value, "None");        // no state
    s.take();

    s.selectors.lists[kRg].values = {"Track", "None"};         // changed while the menu was open
    CHECK_EQ(choose(0), "");
    s.selectors.lists.erase(kRg);
    CHECK_EQ(choose(0), "");
}

TEST(valuesWithoutRoom) {
    ModelSetup s;
    const auto panel = panelOf(s);
    s.selectors.lists.erase(kDsp);
    panel->shown();
    std::vector<ItemId> ids;
    eachItem(panel->arrangement(), [&](const Item& i) { ids.push_back(i.id); });
    CHECK_EQ(shown(panel->overflowMenu(ids).items), "ReplayGain(None;Track*;-;Configure...;);Selector!;");
}

TEST(aBurstCostsOneLook) {
    ModelSetup s;
    const auto panel = panelOf(s);
    panel->refresh();
    CHECK_EQ(panel->look(selector(kRg)).value, "Track");
    s.take();
    s.selectors.bundle.report();
    s.executor->advance(Selectors::kWait);
    CHECK_EQ(s.take(), "");                                    // not on show yet
    panel->shown();
    s.take();
    const int before = s.selectors.reads;
    s.selectors.lists[kRg].selected = 0;
    for (int i = 0; i < 20; i++) s.selectors.bundle.report();
    CHECK_EQ(s.take(), "");
    s.executor->advance(Selectors::kWait);
    CHECK_EQ(s.take(), "items;");
    CHECK_EQ(s.selectors.reads, before + 2);                   // one for each list
    CHECK_EQ(panel->look(selector(kRg)).value, "None");
    s.updates.moved();                                         // nor each second
    s.executor->runMain();
    CHECK_EQ(s.selectors.reads, before + 2);
    s.selectors.bundle.report();
    s.selectors.bundle.drop();
    s.executor->advance(Selectors::kWait);
    CHECK_EQ(s.selectors.reads, before + 2);
    panel->hidden();
    s.selectors.bundle.report();
    s.executor->advance(Selectors::kWait);
    CHECK_EQ(s.selectors.reads, before + 2);
}

TEST(aSelectorThatComesWithAnotherArrangement) {
    ModelSetup s;
    const auto panel = panelOf(s);
    CHECK(static_cast<bool>(s.store.choose({"main"}, kClassicId)));
    panel->shown();
    CHECK(!panel->look(selector(kRg)).enabled);
    CHECK(static_cast<bool>(s.store.choose({"main"}, "mine")));
    CHECK_EQ(panel->look(selector(kRg)).value, "Track");
}
