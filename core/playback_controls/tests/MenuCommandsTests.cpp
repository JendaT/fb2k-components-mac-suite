#include "common/tests/Check.h"
#include "playback_controls/tests/ControlsFakes.h"

using namespace jl;
using namespace jl::playback_controls;
using namespace jl::playback_controls::fakes;

namespace {
constexpr CommandState kOn{.available = true, .enabled = true, .checked = true}, kPlain{.available = true, .enabled = true};

Item command(std::uint8_t id, bool context = false, bool selection = false) {
    Item i(ItemType::Command);
    i.command = Uuid{{id}};
    i.context = context;
    i.selection = selection;
    i.path = "Menu/Command " + std::to_string(id);
    return i;
}
const Item kMain = command(1), kPlaying = command(2, true), kSelected = command(3, true, true);
CommandRef ref(const Item& item) { return refOf(item).value(); }

void use(ModelSetup& s, const char* id, std::vector<Item> items) {
    Arrangement a;
    a.id = a.name = id;
    a.rows.push_back({.zones = {std::move(items)}});
    CHECK(static_cast<bool>(s.store.save(a)));
    CHECK(static_cast<bool>(s.store.choose({"main"}, a.id)));
}
// A panel with the three, which foobar2000 has
std::unique_ptr<PanelModel> panelOf(ModelSetup& s) {
    s.menus.states = {{ref(kMain), kOn}, {ref(kPlaying), kPlain}, {ref(kSelected), kOn}};
    use(s, "mine", {kMain, kPlaying, kSelected});
    return s.panel();
}
// "+" pressed, "-" not, "." can't be, "!" dimmed, "?" not there
std::string looks(const PanelModel& panel) {
    std::string all;
    for (const Item& item : {kMain, kPlaying, kSelected}) {
        const ItemLook look = panel.look(item);
        all += look.tooltip.starts_with("Not available: ") ? "?" : !look.enabled ? "!" : !look.pressed ? "." : *look.pressed ? "+" : "-";
    }
    return all;
}
}

TEST(theCommandOfAnItem) {
    CHECK(!refOf(Item(ItemType::Command)));
    CHECK(!refOf(Item(ItemType::Stop)));
    Item item = command(1, false, true);
    item.sub = Uuid{{7}};
    CHECK(ref(item) == (CommandRef{.command = Uuid{{1}}, .sub = Uuid{{7}}}));   // the main menu has no tracks
    CHECK(ref(kSelected).selection && ref(kSelected).context);
}

TEST(theItemOfAnEntry) {
    const CommandEntry one{{.context = true, .command = Uuid{{1}}, .sub = Uuid{{7}}}, "Playback/Play/Pause", "Play/Pause", ""};
    const Item item = itemFor(one);
    CHECK(ref(item) == one.ref && item.path == one.path);
    CHECK_EQ(lookOf(item, {}).label, "Play/Pause");
    CHECK(!itemFor({{.command = Uuid{{1}}}, "View/Console", "Console", ""}).sub);
}

TEST(search) {
    const auto entry = [](const char* path, const char* name) { return CommandEntry{{}, path, name, ""}; };
    const std::vector<CommandEntry> all = {entry("Playback/Order/Default", "Default"), entry("View/Console", "Console"),
                                           entry("View/Playback Order", "Playback Order"), entry("Playback/Play/Pause", "Play/Pause"),
                                           entry("Library/B\xC3\xA9la", "B\xC3\xA9la")};
    const auto found = [&](const char* text) {
        std::string s;
        for (const std::size_t i : searchCommands(all, text)) s += std::to_string(i);
        return s;
    };
    CHECK_EQ(found(""), "01234");
    CHECK_EQ(found("order playback"), "20");                   // in the name first
    CHECK_EQ(found(" CONS  view "), "1");
    CHECK_EQ(found("playback/order"), "20");
    CHECK_EQ(found("play/pause"), "3");
    CHECK_EQ(found("bela"), "4");
    CHECK_EQ(found("nothing"), "");
}

TEST(states) {
    ModelSetup s;
    const auto panel = panelOf(s);
    panel->shown();
    CHECK_EQ(looks(*panel), "+!!");                            // nothing plays, nothing is selected
    s.menus.playing = 1;
    s.menus.selected = 2;
    s.menus.states[ref(kMain)] = {.available = true, .enabled = true, .checked = false};
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK_EQ(looks(*panel), "-.+");
    s.menus.states[ref(kMain)].enabled = false;
    s.updates.paused();
    s.executor->runMain();
    CHECK_EQ(looks(*panel), "!.+");
    s.menus.playing = 0;
    s.updates.stopped(false);
    s.executor->runMain();
    CHECK_EQ(looks(*panel), "!!+");
}

TEST(aCommandThatIsGone) {
    ModelSetup s;
    const auto panel = panelOf(s);
    s.menus.states.clear();
    panel->shown();
    CHECK_EQ(looks(*panel), "???");
    CHECK_EQ(panel->look(kMain).tooltip, "Not available: Menu/Command 1");
    s.take();
    panel->press(kMain);
    s.executor->runMain();
    CHECK_EQ(s.take(), "items;");                              // nothing is run
}

TEST(whenTheyAreRead) {
    ModelSetup s;
    s.menus.playing = s.menus.selected = 1;
    const auto panel = panelOf(s);
    CHECK_EQ(s.menus.reads, 0);
    CHECK(s.menus.watched.empty());
    panel->shown();
    CHECK_EQ(s.menus.reads, 3);
    CHECK_EQ(s.menus.watched.size(), 3u);
    for (int second = 0; second < 5; second++) {
        s.updates.moved();
        s.updates.infoChanged();
        s.updates.volumeChanged();
        s.executor->advance(Millis(1000));
    }
    CHECK_EQ(s.menus.reads, 3);
    s.updates.trackStarted();
    s.executor->runMain();
    CHECK_EQ(s.menus.reads, 6);

    const auto second = s.panel();
    second->shown();
    CHECK_EQ(s.menus.watched.size(), 3u);                      // each once
    panel->hidden();
    CHECK_EQ(s.menus.watched.size(), 3u);
    s.menus.reads = 0;
    s.commands.changed();
    s.executor->advance(CommandBoard::kWait);
    CHECK_EQ(s.menus.reads, 3);                                // only for the one on show
    use(s, "other", {kMain, kMain});
    CHECK_EQ(s.menus.watched.size(), 1u);
    CHECK_EQ(s.menus.reads, 4);
    second->hidden();
    CHECK(s.menus.watched.empty());
}

TEST(running) {
    ModelSetup s;
    const auto panel = panelOf(s);
    panel->shown();
    s.take();
    panel->press(kMain);
    CHECK_EQ(s.take(), "");                                    // not inside the click
    s.executor->runMain();
    CHECK_EQ(s.take(), "command 1;items;");
    CHECK_EQ(looks(*panel), "-!!");
    panel->press(kPlaying);                                    // dimmed: from a menu that was open
    s.executor->runMain();
    CHECK_EQ(s.take(), "items;");

    std::vector<ItemId> ids;
    eachItem(panel->arrangement(), [&](const Item& i) { ids.push_back(i.id); });
    s.menus.playing = 1;
    panel->commandsChanged();
    const ItemsMenu menu = panel->overflowMenu(ids);
    CHECK_EQ(menu.items.size(), 3u);
    CHECK(!menu.items[0].checked && menu.items[1].enabled && !menu.items[2].enabled);
    s.take();
    panel->choose(menu.choices.at(1));
    s.executor->runMain();
    CHECK_EQ(s.take(), "command 2;items;");
}

TEST(selectingIsBundled) {
    ModelSetup s;
    const auto panel = panelOf(s);
    panel->shown();
    s.take();
    s.menus.reads = 0;
    for (std::size_t i = 1; i <= 400; i++) {
        s.menus.selected = i;
        s.commands.changed();
    }
    CHECK_EQ(s.take(), "");
    s.executor->advance(CommandBoard::kWait);
    CHECK_EQ(s.take(), "items;");
    CHECK_EQ(s.menus.reads, 2);                                // the main one and that of the selection
    CHECK_EQ(looks(*panel), "+!+");
}

TEST(manySelected) {
    ModelSetup s;
    const auto panel = panelOf(s);
    s.menus.selected = CommandBoard::kMostTracks;
    panel->shown();
    CHECK_EQ(looks(*panel), "+!+");
    s.menus.reads = 0;
    s.menus.selected = 100000;
    panel->commandsChanged();
    CHECK_EQ(looks(*panel), "+!.");                            // enabled, without a check mark
    CHECK_EQ(s.menus.reads, 1);                                // only the main one
    s.take();
    panel->press(kSelected);
    s.executor->runMain();
    CHECK_EQ(s.take(), "command 3;items;");
    s.menus.states.erase(ref(kSelected));
    panel->commandsChanged();
    CHECK_EQ(looks(*panel), "+!?");
}

TEST(quitting) {
    ModelSetup s;
    const auto panel = panelOf(s);
    panel->shown();
    s.take();
    s.commands.changed();
    panel->press(kMain);
    s.menus.entries = {{ref(kMain), "Menu/Command 1", "Command 1", ""}};
    CHECK_EQ(panel->menuCommands().size(), 1u);
    s.commands.quit();
    CHECK(panel->menuCommands().empty());
    CHECK(s.menus.watched.empty());
    s.menus.reads = 0;
    s.executor->advance(Millis(1000));
    panel->hidden();
    panel->shown();
    CHECK_EQ(s.menus.reads, 0);
    CHECK(s.menus.watched.empty());
    CHECK_EQ(s.take(), "items;volume;items;");
}

TEST(aPanelThatGoesWhileTheyAreTold) {
    ModelSetup s;
    struct Follower final : CommandListener {
        std::function<void()> told;
        void commandsChanged() override { told(); }
    } first, second;
    int calls = 0;
    first.told = [&] { calls++; s.commands.leave(second); };
    second.told = [&] { calls += 10; };
    s.commands.follow(first, {ref(kMain)});
    s.commands.follow(second, {ref(kMain)});
    s.commands.changed();
    s.executor->advance(CommandBoard::kWait);
    CHECK_EQ(calls, 1);
}
