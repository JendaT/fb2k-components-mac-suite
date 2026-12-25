#include "common/tests/Check.h"
#include "playback_controls/tests/ControlsFakes.h"
#include "playback_controls/tests/FaultySettings.h"

using namespace jl;
using namespace jl::playback_controls;
using namespace jl::playback_controls::fakes;

namespace {
const std::string kTitle = "%artist% - %title%", kTime = "%playback_time% / %length%";

const Item& itemOf(const PanelModel& panel, ItemType type) {
    static Item none;
    const Item* found = nullptr;
    eachItem(panel.arrangement(), [&](const Item& i) { if (!found && i.type == type) found = &i; });
    CHECK(found != nullptr);
    return found ? *found : none;
}
std::string value(const PanelModel& panel, ItemType type) { return panel.look(itemOf(panel, type)).value; }
// "Title|0:01", of the bar's items
std::string texts(const PanelModel& panel) { return value(panel, ItemType::Text) + "|" + value(panel, ItemType::Time); }

void plays(ModelSetup& s, const char* title, const char* time = "0:00") {
    s.player->stateNow = Player::State{.playing = title != nullptr, .canSeek = true};
    s.player->texts.clear();
    if (title) s.player->texts = {{kTitle, title}, {kTime, time}};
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
std::string own(ModelSetup& s, std::vector<Item> items, std::vector<Item> lead = {}) {
    Arrangement a;
    a.id = "mine";
    a.name = "Mine";
    a.lead = std::move(lead);
    a.rows.push_back({.zones = {std::move(items)}});
    CHECK(static_cast<bool>(s.store.save(a)));
    return a.id;
}
std::vector<ItemId> all(const PanelModel& panel) {
    std::vector<ItemId> ids;
    eachItem(panel.arrangement(), [&](const Item& i) { ids.push_back(i.id); });
    return ids;
}
Item group(std::vector<Item> items) { Item i(ItemType::Group); i.children = std::move(items); return i; }
}

TEST(theArrangementOfASlot) {
    ModelSetup s;
    const auto bar = s.panel(kBar), other = s.panel();
    CHECK_EQ(bar->key().text, "shell.bar");
    CHECK_EQ(bar->arrangement().id, kPlayerBarId);
    CHECK(bar->wishedSize() == (Size{238, 52}));
    CHECK_EQ(other->arrangement().id, kClassicId);
    CHECK(!other->wishedSize());
    CHECK_EQ(s.take(), "");                                    // nothing is shown before the view asks
}

TEST(whatPlays) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    CHECK_EQ(texts(*panel), "Not Playing|");
    plays(s, "A", "0:01");
    panel->shown();
    CHECK_EQ(s.take(), "items;volume;items;");
    CHECK_EQ(texts(*panel), "A|0:01");
    CHECK_EQ(panel->look(itemOf(*panel, ItemType::PlayPause)).label, "Pause");
    s.player->texts.erase(kTitle);
    s.player->texts[kTime] = "0:02";
    s.updates.moved();
    s.executor->runMain();
    CHECK_EQ(s.take(), "items;");
    CHECK_EQ(texts(*panel), "A|0:02");                         // without a new text the last one stays
    plays(s, nullptr);
    s.updates.stopped(false);
    s.executor->runMain();
    CHECK_EQ(texts(*panel), "Not Playing|");
}

TEST(theNextTrackOpens) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    FakePlayer* const first = s.player;
    plays(s, "A");
    panel->shown();
    plays(s, nullptr);
    s.updates.stopped(true);
    s.updates.starting();
    s.updates.moved();                                         // whatever reports: the old text stays
    s.executor->runMain();
    CHECK_EQ(texts(*panel), "A|0:00");
    s.executor->advance(Millis(400));
    CHECK_EQ(texts(*panel), "Opening...|");
    CHECK_EQ(panel->look(itemOf(*panel, ItemType::PlayPause)).label, "Pause");
    const auto late = s.panel(kBar);                           // one shown meanwhile says so too
    FakePlayer* const lateOne = std::exchange(s.player, first);
    CHECK_EQ(texts(*late), "Not Playing|");
    late->shown();
    CHECK_EQ(texts(*late), "Opening...|");
    late->hidden();
    CHECK(!lateOne->stateNow->playing);
    plays(s, "B");
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK_EQ(texts(*panel), "B|0:00");

    s.updates.starting();
    s.executor->advance(Millis(400));
    s.player->texts.clear();                                   // it plays, but there is no text yet
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK_EQ(texts(*panel), "Not Playing|");
}

TEST(aTrackThatNeverOpens) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    panel->shown();
    s.updates.starting();
    s.executor->advance(Millis(400));
    CHECK_EQ(texts(*panel), "Opening...|");
    s.executor->advance(Millis(60000));
    CHECK_EQ(texts(*panel), "Opening...|");                    // a slow stream
    s.opens = false;
    s.executor->advance(PlayerUpdates::kLooks);
    CHECK_EQ(texts(*panel), "Not Playing|");
    CHECK_EQ(panel->look(itemOf(*panel, ItemType::PlayPause)).label, "Play");
}

TEST(pausing) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    plays(s, "A");
    panel->shown();
    s.take();
    s.player->stateNow->paused = true;
    s.updates.paused();
    s.executor->runMain();
    CHECK_EQ(s.take(), "items;volume;");
    CHECK_EQ(panel->look(itemOf(*panel, ItemType::PlayPause)).label, "Play");
    CHECK_EQ(texts(*panel), "A|0:00");
}

TEST(everyShownPanelFollows) {
    ModelSetup s;
    auto first = s.panel(kBar);
    const auto second = s.panel();
    first->shown();
    second->shown();
    s.take();
    const auto told = [&] { s.updates.volumeChanged(); s.executor->runMain(); return s.take(); };
    CHECK_EQ(told(), "volume;volume;");
    second->hidden();
    CHECK_EQ(told(), "volume;");
    first.reset();
    CHECK_EQ(told(), "");
    second->refresh();                                         // reads, but doesn't follow
    CHECK_EQ(s.take(), "items;volume;items;");
    CHECK_EQ(told(), "");
}

TEST(aChangeShowsAtOnce) {
    ModelSetup s;
    const auto bar = s.panel(kBar);
    const auto one = s.panel(), two = s.panel();
    plays(s, "A");
    s.player->texts["%codec%"] = "FLAC";
    two->shown();
    s.take();
    Item text(ItemType::Text);
    text.top = "%codec%";
    const std::string id = own(s, {Item(ItemType::Stop), text});
    CHECK_EQ(s.take(), "");
    CHECK(static_cast<bool>(s.store.choose({"main"}, id)));    // both panels, and not the bar
    CHECK_EQ(s.take(), "arrangement;arrangement;");
    CHECK_EQ(one->arrangement().id, "mine");
    CHECK_EQ(value(*two, ItemType::Text), "FLAC");             // the new format's text is there already
    CHECK_EQ(bar->arrangement().id, kPlayerBarId);

    Arrangement edited = one->arrangement();
    edited.spacing = 20;
    CHECK(static_cast<bool>(s.store.save(edited)));
    CHECK_EQ(s.take(), "arrangement;arrangement;");
    CHECK(static_cast<bool>(s.store.rename(id, "Other name")));
    CHECK_EQ(s.take(), "");
    CHECK_EQ(one->nameForNew(), "Other name 2");
    CHECK(static_cast<bool>(s.store.remove(id)));
    CHECK_EQ(s.take(), "arrangement;arrangement;");
    CHECK_EQ(one->arrangement().id, kClassicId);
}

TEST(anArrangementFromTheMenuShowsAtOnce) {
    ModelSetup s;
    const auto one = s.panel(), two = s.panel(), named = s.panel({{"instance_id", "controls-2"}}), bar = s.panel(kBar);
    const auto choose = [&](const char* title) {
        const ArrangementMenu menu = one->contextMenu();
        for (const MenuItem& i : menu.items.at(0).children) {
            if (i.title == title) one->useArrangement(menu.arrangements.at(static_cast<std::size_t>(i.id - MenuFirstArrangement)));
        }
    };
    const auto checked = [&] {
        std::string titles;
        const ArrangementMenu menu = one->contextMenu();
        for (const MenuItem& i : menu.items.at(0).children) if (i.checked) titles += i.title + ";";
        return titles;
    };
    CHECK_EQ(checked(), "Classic;");
    choose("Compact");
    CHECK_EQ(s.take(), "arrangement;arrangement;");
    CHECK_EQ(one->arrangement().id, kCompactId);
    CHECK_EQ(two->arrangement().id, kCompactId);
    CHECK_EQ(named->arrangement().id, kClassicId);
    CHECK_EQ(checked(), "Compact;");
    CHECK_EQ(s.panel()->arrangement().id, kCompactId);         // kept
    one->useArrangement("gone");
    CHECK_EQ(s.take(), "'The arrangement wasn't changed: no such arrangement';");
    CHECK(bar->contextMenu().items.empty());
    CHECK_EQ(one->separateLine(), "playback_controls instance_id=controls-3");
}

TEST(saveAsNew) {
    ModelSetup s;
    const auto panel = s.panel(), other = s.panel({{"instance_id", "a"}});
    CHECK_EQ(panel->nameForNew(), "Classic 2");
    CHECK(static_cast<bool>(panel->saveAsNew("  Mine ")));
    CHECK_EQ(s.take(), "arrangement;");
    CHECK_EQ(panel->arrangement().name, "Mine");
    CHECK(sameContent(panel->arrangement(), *builtIn(kClassicId)));
    CHECK_EQ(other->arrangement().id, kClassicId);
    CHECK_EQ(panel->nameForNew(), "Mine 2");
    CHECK(static_cast<bool>(panel->saveAsNew(" ")));
    CHECK_EQ(panel->arrangement().name, "Mine 2");
}

TEST(saveAsNewForAPanelThatCantSwitch) {
    const auto settings = std::make_shared<FaultySettings>();
    ModelSetup s{.settings = settings};
    const auto panel = s.panel();
    const std::size_t before = s.store.list().size();
    settings->readOnly = {"foo_jl_playback_controls.panel."};
    CHECK(!panel->saveAsNew("Mine"));
    CHECK_EQ(s.store.list().size(), before);                   // no copy is left behind
    CHECK_EQ(panel->arrangement().id, kClassicId);
    settings->readOnly.clear();
    CHECK(static_cast<bool>(panel->saveAsNew("Mine")));
    CHECK_EQ(panel->arrangement().name, "Mine");
}

TEST(aTrackInNoPlaylist) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    plays(s, "A");
    panel->refresh();
    CHECK(!panel->look(itemOf(*panel, ItemType::Text)).enabled);
    s.player->stateNow->inPlaylist = true;
    panel->trackChanged();
    CHECK(panel->look(itemOf(*panel, ItemType::Text)).enabled);
    s.player->stateNow->paused = true;
    s.player->stateNow->inPlaylist = false;                    // removed while paused, which nothing reports
    s.take();
    panel->press(itemOf(*panel, ItemType::Text));
    CHECK_EQ(s.take(), "show;items;");
    CHECK(!panel->look(itemOf(*panel, ItemType::Text)).enabled);
}

TEST(presses) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    panel->refresh();
    s.take();
    for (const ItemType type : {ItemType::Previous, ItemType::Stop, ItemType::PlayPause, ItemType::Next, ItemType::Random, ItemType::JumpBack}) {
        panel->press(Item(type));
    }
    CHECK_EQ(s.take(), "run Previous;run Stop;run Play;run Next;run Random Track;run Back 10 Seconds;");
    panel->press(Item(ItemType::Text));
    panel->press(Item(ItemType::Art));
    CHECK_EQ(s.take(), "show;items;show;items;");
    panel->press(Item(ItemType::StopAfterCurrent));
    CHECK_EQ(s.take(), "run Stop After Current;items;");
    CHECK_EQ(panel->look(Item(ItemType::StopAfterCurrent)).pressed.value_or(false), true);
}

TEST(mute) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    s.player->volumeNow = Player::Volume{.db = -30.0f};
    panel->refresh();
    s.take();
    panel->press(Item(ItemType::Mute));
    CHECK_EQ(s.take(), "set -100;");
    s.player->volumeNow->db = -100;
    panel->volumeChanged();
    CHECK_EQ(panel->look(Item(ItemType::Mute)).label, "Unmute");
    s.take();
    panel->press(Item(ItemType::Mute));
    CHECK_EQ(s.take(), "set -30;");
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100, false};
    panel->volumeChanged();
    CHECK_EQ(s.take(), "volume;'Output device volume: steps, 40 (0 to 100)';");
    panel->press(Item(ItemType::Mute));
    CHECK_EQ(s.take(), "mute device;volume;");
    CHECK_EQ(s.memory.audible(), -30.0f);
}

TEST(aSliderLeftOver) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    s.player->takesDb = false;
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100};
    panel->setVolume(-10);
    CHECK_EQ(s.take(), "set -10;volume;'Output device volume: steps, 40 (0 to 100)';");
    CHECK(panel->volume().stepped);
}

TEST(volumeOfTheOutput) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    panel->setVolume(-30);
    CHECK_EQ(s.take(), "set -30;");
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100};
    panel->volumeChanged();
    s.take();
    s.player->volumeNow->value = 100;
    panel->stepVolume(1);
    CHECK_EQ(s.take(), "step 1;volume;");
    CHECK(panel->volume().value == 100 && panel->volume().canStepDown && !panel->volume().canStepUp);
    s.player->volumeNow.reset();
    panel->stepVolume(-1);
    CHECK_EQ(s.take(), "step -1;");                            // the player failed: what shows stays
    s.player->volumeNow = Player::Volume{.db = -20.0f};
    panel->volumeChanged();
    CHECK_EQ(s.take(), "volume;'Volume: dB slider';");
    CHECK(!panel->volume().stepped && panel->volume().db == -20.0f);
}

TEST(whatTheMemoryHears) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    const auto told = [&](Player::Volume v) { s.player->volumeNow = v; panel->volumeChanged(); return s.memory.audible(); };
    CHECK_EQ(told({.db = -30.0f}), -30.0f);
    CHECK_EQ(told({true, std::nullopt, 40, 0, 100}), -30.0f);  // steps of a device
    CHECK_EQ(told({.db = -25.0f}), -25.0f);
    CHECK_EQ(told({.db = -100.0f}), -25.0f);
}

TEST(theListOfOrders) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    s.player->stateNow->order = "Default";
    panel->refresh();
    s.take();
    CHECK(panel->menuOf(Item(ItemType::Stop)).items.empty());
    const ItemsMenu menu = panel->menuOf(Item(ItemType::Order));
    CHECK_EQ(shown(menu.items), "Default*;Repeat (playlist);Shuffle (tracks);");
    panel->choose(menu.choices.at(static_cast<std::size_t>(menu.items.at(2).id) - 1));
    CHECK_EQ(s.take(), "order 2;items;");
    CHECK_EQ(panel->look(Item(ItemType::Order)).value, "Shuffle (tracks)");
    s.player->orderNames.clear();
    CHECK(panel->menuOf(Item(ItemType::Order)).items.empty());
}

TEST(whatHasNoRoom) {
    ModelSetup s;
    const std::string id = own(s, {Item(ItemType::Stop), group({Item(ItemType::JumpBack), Item(ItemType::StopAfterCurrent)}), Item(ItemType::Order),
                                   Item(ItemType::Mute), Item(ItemType::Volume)}, {Item(ItemType::Next)});
    CHECK(static_cast<bool>(s.store.choose({"main"}, id)));
    const auto panel = s.panel();
    s.player->stateNow->order = "Default";
    s.player->stateNow->stopAfterCurrent = true;
    s.player->volumeNow->db = -100;
    panel->refresh();
    s.take();
    const ItemsMenu menu = panel->overflowMenu(all(*panel));
    CHECK_EQ(shown(menu.items), "Next;Stop;-;Back 10 Seconds!;Stop After Current*;-;"
                                "Playback Order(Default*;Repeat (playlist);Shuffle (tracks););Mute*;Volume Up;Volume Down;Mute*;");
    CHECK_EQ(menu.choices.size(), 11u);
    const auto choose = [&](std::size_t index) {
        panel->choose(menu.choices.at(static_cast<std::size_t>(menu.items.at(index).id) - 1));
        return s.take();
    };
    CHECK_EQ(choose(1), "run Stop;");
    CHECK_EQ(choose(8), "step 1;volume;");
    CHECK_EQ(choose(9), "step -1;volume;");
    CHECK_EQ(choose(10), "set -20;");                          // nothing was heard yet

    // Only the lines that are needed.
    CHECK_EQ(shown(panel->overflowMenu({itemOf(*panel, ItemType::JumpBack).id}).items), "Back 10 Seconds!;");
    CHECK(panel->overflowMenu({}).items.empty());
}

TEST(failures) {
    ModelSetup s;
    const auto panel = s.panel(kBar);
    s.player->stateNow.reset();
    panel->shown();
    CHECK_EQ(s.take(), "");
    s.player->stateNow = Player::State{};
    s.display.fail = [] { throw 5; };
    panel->shown();
    CHECK_EQ(s.take(), "failed to update playback state;failed to update track info;");
    s.player->volumeNow = Player::Volume{true, std::nullopt, 40, 0, 100};
    panel->volumeChanged();
    CHECK_EQ(s.take(), "failed to read the volume;");          // and no line yet of what doesn't show
    CHECK(static_cast<bool>(s.store.choose(panel->key(), kCompactId)));
    CHECK_EQ(s.take(), "failed to show the arrangement;");
    CHECK_EQ(panel->arrangement().id, kCompactId);
    s.display.fail = nullptr;
    panel->shown();
    CHECK_EQ(s.take(), "items;volume;'Output device volume: steps, 40 (0 to 100)';items;");
}
