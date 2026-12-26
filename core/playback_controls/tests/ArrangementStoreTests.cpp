#include "common/tests/Check.h"
#include "playback_controls/ArrangementStore.h"
#include "playback_controls/tests/FaultySettings.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
const std::string kNew = "foo_jl_playback_controls.", kOld = "foo_playback_controls.";
const PanelKey kMain{"main"}, kPane{"shell.pane"}, kBar{"shell.bar"}, kTop{"shell.top"}, kOwn{"id.a"};

struct Setup {
    std::shared_ptr<FaultySettings> settings = std::make_shared<FaultySettings>();
    std::shared_ptr<int> ids = std::make_shared<int>(0);
    std::unique_ptr<ArrangementStore> store = open();
    std::unique_ptr<ArrangementStore> open() {
        return std::make_unique<ArrangementStore>(settings, [n = ids] { return "id-" + std::to_string(++*n); });
    }
    void restart() { store = open(); }
    std::string text(const std::string& key) { return settings->getString(kNew + key, "-"); }
    std::vector<std::string> arrangements() { return settings->keys(kNew + "arrangement."); }
};
std::string names(const ArrangementStore& store) {
    std::string s;
    for (const ArrangementInfo& i : store.list()) if (!i.builtIn) s += (s.empty() ? "" : "|") + i.name + (i.readable ? "" : "!");
    return s;
}
ErrorKind kind(const Status& s) { return s ? ErrorKind::None : s.error().kind; }
const char* const kNewer = R"({"format":"jl.playback-controls.arrangement","version":2,"name":"From tomorrow"})";
}

TEST(panelKeys) {
    const auto key = [](const HostParameters& p) { return PanelKey::of(p).text; };
    CHECK_EQ(key({}), "main");
    CHECK_EQ(key({{"instance_id", ""}}), "main");
    CHECK_EQ(key({{"instance_id", "top bar"}}), "id.top bar");
    CHECK_EQ(key({{"instance_id", "main"}}), "id.main");
    CHECK_EQ(key({{"jl_slot", "bar"}}), "main");
    CHECK_EQ(key({{"jl_host", "shell"}, {"jl_slot", "BAR"}, {"instance_id", "x"}}), "shell.bar");
    CHECK_EQ(key({{"jl_host", "shell"}, {"jl_slot", "header"}}), "shell.other");
    CHECK_EQ(key({{"jl_host", "shell"}}), "shell.other");
    for (const char* slot : {"bar", "top", "pane", "page", "sidebar", "inspector", "drawer"}) {
        const PanelKey k = PanelKey::of({{"jl_host", "shell"}, {"jl_slot", slot}});
        CHECK_EQ(k.text, std::string("shell.") + slot);
        CHECK_EQ(k.slot(), hostSlot({{"jl_host", "shell"}, {"jl_slot", slot}}));
        CHECK(!k.instance());
    }
    CHECK_EQ(kMain.slot(), HostSlot::Classic);
    CHECK_EQ(PanelKey{"id.shell.bar"}.slot(), HostSlot::Classic);
    CHECK_EQ(PanelKey{"id.shell.bar"}.instance().value_or("-"), "shell.bar");

    CHECK_EQ(kMain.title(), "Layout panels");
    CHECK_EQ(kOwn.title(), "Layout panel \"a\"");
    CHECK_EQ(kBar.title(), "JL Shell: player bar");
    CHECK_EQ(kTop.title(), "JL Shell: top band");
    CHECK_EQ(kPane.title(), "JL Shell: pane");
}

TEST(untouchedSettingsGiveTheBuiltIns) {
    Setup s;
    CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);
    CHECK_EQ(s.store->forPanel(kPane).id, kClassicId);
    CHECK_EQ(s.store->forPanel(kBar).id, kPlayerBarId);
    CHECK_EQ(s.store->forPanel(kOwn).id, kClassicId);
    CHECK(s.arrangements().empty());
    CHECK_EQ(s.text("panel.main"), kClassicId);
    CHECK_EQ(s.text("panel.shell.bar"), kPlayerBarId);
    CHECK_EQ(s.text("imported.classic"), kClassicId);
    CHECK_EQ(s.text("imported.player-bar"), kPlayerBarId);
}

TEST(importOnce) {
    Setup s;
    s.settings->setString(kOld + "button_order", "[3,0,1,2,4,5]");
    s.settings->setString(kOld + "top_row_format", "%title%");
    s.settings->written.clear();
    const Arrangement a = s.store->forPanel(kMain);
    CHECK_EQ(a.name, "My Controls");
    CHECK_EQ(a.id, "id-1");
    CHECK_EQ(a.rows[0].zones[0][0].type, ItemType::Next);
    const std::vector<std::string> order = {kNew + "arrangement.id-1", kNew + "imported.classic", kNew + "panel.main"};
    CHECK(s.settings->written == order);                       // and none of the old keys

    // main and the shell's panes shared the settings and go on sharing, also after an edit.
    Arrangement edited = a;
    edited.spacing = 9;
    CHECK(static_cast<bool>(s.store->save(edited)));
    s.restart();
    CHECK_EQ(s.store->choice(kPane), "id-1");
    CHECK_EQ(s.store->forPanel(kPane).spacing, 9.0);
    CHECK_EQ(s.arrangements().size(), 1u);

    CHECK_EQ(s.store->forPanel(kBar).name, "My Player Bar");
    CHECK_EQ(s.store->choice(kTop), s.store->choice(kBar));
    CHECK_EQ(s.arrangements().size(), 2u);
}

TEST(anInstanceHasItsOwn) {
    Setup s;
    s.settings->setString(kOld + "a.button_order", "[5,4,3,2,1,0]");
    s.settings->setInt(kOld + "display_mode", 1);
    CHECK_EQ(s.store->forPanel(kOwn).name, "My Controls (a)");
    CHECK_EQ(s.text("imported.classic"), "-");
    CHECK_EQ(s.store->choice(kMain), kCompactId);
    CHECK_EQ(s.store->choice({"id.b"}), kClassicId);
}

TEST(aTakenNameGetsANumber) {
    Setup s;
    CHECK_EQ(s.store->duplicate(kClassicId, "my controls").value(), "id-1");
    CHECK_EQ(s.store->duplicate(kClassicId, "My Controls").value(), "id-2");
    s.settings->setString(kOld + "button_order", "[3,0,1,2,4,5]");
    CHECK_EQ(s.store->forPanel(kMain).name, "My Controls 3");
}

TEST(aDeletedOneStaysDeleted) {
    Setup s;
    s.settings->setString(kOld + "button_order", "[3,0,1,2,4,5]");
    s.settings->setString(kOld + "top_row_format", "%title%");
    s.settings->setString(kOld + "a.button_order", "[3,0,1,2,4,5]");
    for (const PanelKey& panel : {kMain, kOwn, kBar}) CHECK(static_cast<bool>(s.store->remove(s.store->choice(panel))));
    CHECK(s.arrangements().empty());
    for (int start = 0; start < 2; start++) {
        CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);
        CHECK_EQ(s.store->forPanel(kOwn).id, kClassicId);
        CHECK_EQ(s.store->forPanel(kBar).id, kPlayerBarId);
        CHECK_EQ(s.store->forPanel(kPane).id, kClassicId);     // first shown after the delete
        CHECK_EQ(s.store->choice(kPane), kClassicId);
        CHECK_EQ(s.store->forPanel(kTop).id, kPlayerBarId);
        CHECK(s.arrangements().empty());
        s.restart();
    }
}

TEST(panelsHearChanges) {
    Setup s;
    std::vector<std::string> heard;
    const auto token = s.store->changed().add([&](const std::string& id) { heard.push_back(id + ":" + std::to_string(s.store->forPanel(kMain).rows[0].zones[0].size())); });
    const std::string id = s.store->duplicate(kClassicId, "Mine").value();
    CHECK(static_cast<bool>(s.store->choose(kMain, id)));
    CHECK(static_cast<bool>(s.store->choose(kPane, id)));
    Arrangement a = *s.store->find(id);
    a.rows[0].zones[0].pop_back();
    CHECK(static_cast<bool>(s.store->save(a)));
    CHECK_EQ(s.store->forPanel(kPane).rows[0].zones[0].size(), 5u);
    CHECK(static_cast<bool>(s.store->remove(id)));
    CHECK_EQ(s.store->choice(kPane), kClassicId);
    const std::vector<std::string> expected = {id + ":6", id + ":6", id + ":6", id + ":5", id + ":6"};
    CHECK(heard == expected);
}

TEST(listAndNames) {
    Setup s;
    for (const char* name : {"b", "Mix 10", "mix 9", "A"}) CHECK(static_cast<bool>(s.store->duplicate(kCompactId, name)));
    CHECK_EQ(names(*s.store), "A|b|mix 9|Mix 10");
    CHECK_EQ(s.store->list()[0].id, kClassicId);
    CHECK(s.store->list()[5].builtIn);
    CHECK_EQ(s.store->list().size(), 10u);
    CHECK_EQ(s.store->find(s.store->duplicate(kCompactId, "Classic").value())->name, "Classic 2");

    CHECK(static_cast<bool>(s.store->rename("id-1", "  C ")));
    CHECK_EQ(s.store->find("id-1")->name, "C");
    CHECK(static_cast<bool>(s.store->rename("id-1", "c")));    // its own name in another case
    CHECK_EQ(kind(s.store->rename("id-1", "a")), ErrorKind::Exists);
    CHECK_EQ(kind(s.store->rename("id-1", "Compact")), ErrorKind::Exists);
    CHECK_EQ(kind(s.store->rename("id-1", " ")), ErrorKind::Malformed);
    CHECK_EQ(kind(s.store->rename("none", "x")), ErrorKind::NotFound);
    CHECK_EQ(s.store->find("id-1")->name, "c");
}

TEST(whatIsRefused) {
    Setup s;
    CHECK_EQ(kind(s.store->save(*builtIn(kClassicId))), ErrorKind::Denied);
    CHECK_EQ(kind(s.store->rename(kClassicId, "x")), ErrorKind::Denied);
    CHECK_EQ(kind(s.store->remove(kClassicId)), ErrorKind::Denied);
    CHECK_EQ(kind(s.store->remove("none")), ErrorKind::NotFound);
    CHECK_EQ(kind(s.store->remove("")), ErrorKind::NotFound);
    CHECK_EQ(kind(s.store->choose(kMain, "none")), ErrorKind::NotFound);
    CHECK_EQ(kind(s.store->choose(kMain, "")), ErrorKind::NotFound);
    CHECK(!s.store->duplicate("none", "x"));
    Arrangement a = *builtIn(kClassicId);
    a.id = "x";
    a.rows.resize(4);
    CHECK_EQ(kind(s.store->save(a)), ErrorKind::TooLarge);
    a.rows.resize(1);
    a.rows[0].zones[0].assign(65, Item(ItemType::Stop));
    CHECK_EQ(kind(s.store->save(a)), ErrorKind::TooLarge);
    CHECK(s.settings->written.empty());
}

TEST(whatCantBeReadIsKept) {
    Setup s;
    s.settings->setString(kNew + "arrangement.n", kNewer);
    s.settings->setString(kNew + "arrangement.x", "damaged");
    s.settings->setString(kNew + "panel.main", "n");
    s.settings->setString(kNew + "panel.shell.bar", "gone");
    s.settings->setString(kOld + "button_order", "[3,0,1,2,4,5]");
    CHECK_EQ(names(*s.store), "From tomorrow!|x!");
    CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);
    CHECK_EQ(s.store->choice(kMain), "n");
    CHECK_EQ(s.store->forPanel(kBar).id, kPlayerBarId);        // no import either
    CHECK_EQ(s.arrangements().size(), 2u);
    Arrangement a = *builtIn(kClassicId);
    a.id = "n";
    CHECK_EQ(kind(s.store->save(a)), ErrorKind::Denied);
    CHECK_EQ(kind(s.store->rename("n", "y")), ErrorKind::NotFound);
    CHECK_EQ(s.text("arrangement.n"), kNewer);

    CHECK(static_cast<bool>(s.store->remove("n")));            // but it can be deleted
    CHECK_EQ(s.text("panel.main"), kClassicId);
}

TEST(theKeyIsTheId) {
    Setup s;
    Arrangement a = *builtIn(kCompactId);
    a.id = "other";
    s.settings->setString(kNew + "arrangement.k", writeArrangement(a));
    CHECK_EQ(s.store->find("k")->id, "k");
}

TEST(anUnreadableStore) {
    for (const std::string& key : {kNew + "panel.main", kNew + "imported.classic", kOld + "button_order", kOld + "top_row_format"}) {
        Setup s;
        s.settings->setString(kOld + "button_order", "[3,0,1,2,4,5]");
        s.settings->written.clear();
        s.settings->unreadable = {key};
        CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);
        s.settings->unreadable.clear();
        CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);     // until the next start
        CHECK(s.settings->written.empty());
        s.restart();
        CHECK_EQ(s.store->forPanel(kMain).name, "My Controls");
    }
    Setup s;                                                   // the recorded one can't be read right now
    s.settings->setString(kNew + "imported.classic", "k");
    s.settings->written.clear();
    s.settings->unreadable = {kNew + "arrangement.k"};
    CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);
    CHECK(s.settings->written.empty());
}

TEST(failedWrites) {
    for (const std::string& key : {std::string("arrangement."), std::string("imported."), std::string("panel.")}) {
        Setup s;
        s.settings->setString(kOld + "button_order", "[3,0,1,2,4,5]");
        s.settings->readOnly = {kNew + key};
        CHECK_EQ(s.store->forPanel(kMain).id, kClassicId);
        s.settings->readOnly.clear();
        s.restart();
        CHECK_EQ(s.store->forPanel(kMain).name, "My Controls");
        CHECK_EQ(s.arrangements().size(), 1u);
    }
    Setup s;
    s.settings->setString(kOld + "a.button_order", "[3,0,1,2,4,5]");
    s.settings->readOnly = {kNew + "panel."};
    CHECK_EQ(s.store->forPanel(kOwn).id, kClassicId);
    CHECK(s.arrangements().empty());

    s.settings->readOnly.clear();
    const std::string id = s.store->duplicate(kClassicId, "Mine").value();
    int heard = 0;
    const auto token = s.store->changed().add([&](const std::string&) { heard++; });
    s.settings->readOnly = {kNew};
    Arrangement a = *s.store->find(id);
    a.spacing = 9;
    CHECK_EQ(kind(s.store->save(a)), ErrorKind::Failed);
    CHECK_EQ(kind(s.store->choose(kMain, id)), ErrorKind::Failed);
    CHECK(!s.store->duplicate(id, "More"));
    CHECK_EQ(heard, 0);
    CHECK_EQ(kind(s.store->remove(id)), ErrorKind::Failed);
    CHECK_EQ(s.store->find(id)->spacing, 4.0);
}

TEST(aDeleteThatStopsHalfwayIsTold) {
    Setup s;
    const std::string id = s.store->duplicate(kCompactId, "Mine").value();
    for (const PanelKey& panel : {kMain, kPane}) CHECK(static_cast<bool>(s.store->choose(panel, id)));
    std::vector<std::string> heard;
    const auto token = s.store->changed().add([&](const std::string& changed) { heard.push_back(changed + ":" + s.store->forPanel(kMain).id); });
    s.settings->readOnly = {kNew + "panel.shell.pane"};
    CHECK_EQ(kind(s.store->remove(id)), ErrorKind::Failed);
    CHECK(heard == std::vector<std::string>{id + ":" + kClassicId});
    CHECK_EQ(s.store->forPanel(kPane).id, id);
}

TEST(aChoiceEndsTheDefaultOfAFailedImport) {
    Setup s;
    s.settings->unreadable = {kOld};
    CHECK_EQ(s.store->choice(kMain), kClassicId);
    CHECK(static_cast<bool>(s.store->choose(kMain, kCompactId)));
    CHECK_EQ(s.store->choice(kMain), kCompactId);
}

TEST(anIdInUseIsNotTakenAgain) {
    Setup s;
    s.settings->setString(kNew + "arrangement.id-1", kNewer);
    CHECK(!s.store->duplicate(kClassicId, "Mine"));
    CHECK_EQ(s.text("arrangement.id-1"), kNewer);
}

TEST(storedAndLivePanels) {
    Setup s;
    s.settings->setString(kNew + "panel.id.stored", kCompactId);
    s.settings->unreadable = {kNew + "panel.main"};
    s.store->forPanel(kMain);
    s.store->forPanel(kBar);
    const std::vector<PanelKey> expected = {{"id.stored"}, kMain, kBar};
    CHECK(s.store->panels() == expected);
}
