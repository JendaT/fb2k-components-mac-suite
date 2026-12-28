#include "playlist_tabs/TabsModel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include <algorithm>
using namespace jl;
using namespace jl::playlist_tabs;

namespace {

struct FakePlaylists final : Playlists {
    TabList now{{{"a", "Rock"}, {"b", "Jazz"}, {"l", "Locked", false, false}}, "a"};
    std::size_t tracks = 0;
    bool quitting = false;
    std::vector<DeletedPlaylist> bin;
    std::string wrongQuery;
    std::vector<std::string> done;

    std::optional<TabList> list() override { return quitting ? std::nullopt : std::optional(now); }
    std::optional<std::size_t> trackCount(const std::string& id) override {
        const bool known = std::any_of(now.tabs.begin(), now.tabs.end(), [&](const Tab& t) { return t.id == id; });
        return known ? std::optional(tracks) : std::nullopt;
    }
    void activate(const std::string& id) override { done.push_back("activate " + id); }
    void createAndActivate() override { done.push_back("create"); }
    void rename(const std::string& id, const std::string& name) override { done.push_back("rename " + id + " " + name); }
    void duplicate(const std::string& id, const std::string& name) override { done.push_back("duplicate " + id + " " + name); }
    bool addRows(const std::string& id, const DroppedRows& rows) override { done.push_back("rows " + id + " " + std::to_string(rows.rows.size())); return true; }
    bool addTracks(const std::string& id, const std::vector<DroppedTrack>& t) override { done.push_back("tracks " + id + " " + t[0].location); return true; }
    bool addPlaces(const std::string& id, const std::vector<std::string>& places) override { done.push_back("places " + id + " " + places[0]); return true; }
    void reorder(const std::vector<std::size_t>& order) override {
        std::string text = "order";
        for (const std::size_t i : order) text += " " + std::to_string(i);
        done.push_back(text);
    }
    void remove(const std::string& id) override { done.push_back("remove " + id); }
    Status createAutoplaylist(const AutoplaylistSpec& spec) override {
        if (spec.query == wrongQuery) return Error{ErrorKind::Failed, 0, "Bad query"};
        done.push_back("auto " + spec.name + "|" + spec.query + "|" + spec.sort);
        return std::monostate{};
    }
    void showProperties(const std::string& id) override { done.push_back("properties " + id); }
    void load() override { done.push_back("load"); }
    void save(const std::string& id) override { done.push_back("save " + id); }
    std::vector<DeletedPlaylist> deleted() override { return bin; }
    void restore(std::uint32_t id) override { done.push_back("restore " + std::to_string(id)); }
};
struct FakePrompts final : Prompts {
    std::vector<Prompt> asked;
    std::function<void(int)> answer;
    void ask(Prompt p, std::function<void(int)> onMain) override { asked.push_back(std::move(p)); answer = std::move(onMain); }
};
struct FakeDisplay final : TabsDisplay {
    int shows = 0;
    TabList last;
    std::string asked;
    std::function<void(std::string)> named;
    AutoplaylistSpec start;
    std::function<void(AutoplaylistSpec)> made;
    void show(const TabList& list) override { shows++; last = list; }
    void askName(const std::string& current, std::function<void(std::string)> f) override { asked = current; named = std::move(f); }
    void askAutoplaylist(const AutoplaylistSpec& s, std::function<void(AutoplaylistSpec)> f) override { start = s; made = std::move(f); }
};
struct Panel {
    std::shared_ptr<FakePlaylists> playlists = std::make_shared<FakePlaylists>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<FakePrompts> prompts = std::make_shared<FakePrompts>();
    FakeDisplay display;
    std::unique_ptr<TabsModel> model = std::make_unique<TabsModel>(playlists, executor, prompts, display);
    Panel() { model->refresh(); }
    std::vector<std::string>& done() { return playlists->done; }
};
using Done = std::vector<std::string>;

const MenuItem* item(const std::vector<MenuItem>& items, std::string_view title) {
    const auto found = std::find_if(items.begin(), items.end(), [&](const MenuItem& i) { return i.title == title; });
    return found == items.end() ? nullptr : &*found;
}

}  // namespace

TEST(manyChangesMakeOneRefreshAfterTheCallback) {
    Panel p;
    p.playlists->now.active = "b";
    for (int i = 0; i < 5; i++) p.model->playlistsChanged();
    CHECK_EQ(p.display.shows, 1);
    p.executor->runMain();
    CHECK_EQ(p.display.shows, 2);
    CHECK_EQ(p.display.last.active, "b");
    p.model->playlistsChanged();
    p.executor->runMain();
    CHECK_EQ(p.display.shows, 3);
}

TEST(nothingIsShownWhileQuittingOrAfterThePanel) {
    Panel p;
    p.playlists->quitting = true;
    p.model->playlistsChanged();
    p.executor->runMain();
    CHECK_EQ(p.display.shows, 1);
    p.playlists->quitting = false;
    p.model->playlistsChanged();
    p.model.reset();
    p.executor->runMain();
    CHECK_EQ(p.display.shows, 1);
}

TEST(oneClickSwitchesTwoRename) {
    Panel p;
    p.model->click("b", 1);
    p.model->click("b", 2);
    CHECK_EQ(p.display.asked, "Jazz");
    p.display.named("  Be Bop \n");
    p.display.named("   ");
    CHECK(p.done() == (Done{"activate b", "rename b Be Bop"}));
}

TEST(aLockedPlaylistIsNeitherRenamedNorDeleted) {
    Panel p;
    p.model->click("l", 2);
    p.model->choose(MenuRename, "l");
    p.model->choose(MenuDelete, "l");
    CHECK(p.display.asked.empty());
    CHECK(p.done().empty());
    const auto items = p.model->menu("l");
    CHECK(item(items, "New Playlist")->enabled);
    CHECK(!item(items, "Rename…")->enabled && !item(items, "Delete")->enabled);
}

TEST(besideTheTabsTheMenuHasNothingAboutOnePlaylist) {
    Panel p;
    CHECK(item(p.model->menu(""), "New Playlist"));
    CHECK(!item(p.model->menu(""), "Rename…") && !item(p.model->menu(""), "Delete"));
    p.model->choose(MenuNew, "");
    CHECK(p.done() == Done{"create"});
}

TEST(deletingAsksOnlyIfThereAreTracks) {
    Panel p;
    p.model->choose(MenuDelete, "a");
    CHECK(p.prompts->asked.empty());
    p.playlists->tracks = 1;
    p.model->choose(MenuDelete, "b");
    CHECK_EQ(p.prompts->asked.size(), 1u);
    CHECK_EQ(p.prompts->asked[0].message, "It has 1 track. The files are not deleted.");
    p.prompts->answer(1);
    CHECK(p.done() == Done{"remove a"});
    p.prompts->answer(0);
    CHECK(p.done() == (Done{"remove a", "remove b"}));
}

TEST(anAnswerAfterThePanelIsGoneDoesNothing) {
    Panel p;
    p.playlists->tracks = 3;
    p.model->choose(MenuDelete, "b");
    p.model->click("a", 2);
    p.model.reset();
    p.prompts->answer(0);
    p.display.named("Late");
    CHECK(p.done().empty());
}

TEST(aPlaylistThatIsGoneIsLeftAlone) {
    Panel p;
    p.playlists->now.tabs.erase(p.playlists->now.tabs.begin());
    p.model->choose(MenuDelete, "a");
    p.model->choose(MenuRename, "none");
    CHECK(p.done().empty());
    CHECK(p.display.asked.empty());
}

TEST(aDeletedPlaylistIsRestoredAsTheMenuOfferedIt) {
    Panel p;
    CHECK(!item(p.model->menu(""), "Restore Playlist")->enabled);
    p.playlists->bin = {{7, "Old"}, {9, "Older"}};
    const auto items = p.model->menu("a");
    const MenuItem* restore = item(items, "Restore Playlist");
    CHECK(restore->enabled);
    CHECK_EQ(restore->children.size(), 2u);
    CHECK_EQ(restore->children[1].title, "Older");
    p.playlists->bin = {{11, "Newer"}, {7, "Old"}, {9, "Older"}};   // deleted while the menu was open
    p.model->choose(restore->children[1].id, "a");
    p.model->choose(MenuRestore + 2, "a");
    CHECK(p.done() == Done{"restore 9"});
}

TEST(aCopyIsNamedAfterItsPlaylistAlsoALockedOne) {
    Panel p;
    p.model->choose(MenuDuplicate, "l");
    p.model->choose(MenuDuplicate, "none");
    CHECK(item(p.model->menu("l"), "Duplicate")->enabled);
    CHECK(p.done() == Done{"duplicate l Locked copy"});
}

TEST(aWrongQueryIsExplainedAndCanBeEdited) {
    Panel p;
    p.playlists->wrongQuery = "rating IS";
    p.model->choose(MenuNewAutoplaylist, "");
    p.display.made({" Best ", "rating IS", "%date%"});
    CHECK(p.done().empty());
    CHECK_EQ(p.prompts->asked.back().message, "Bad query");
    p.prompts->answer(0);
    CHECK_EQ(p.display.start.name, "Best");
    CHECK_EQ(p.display.start.query, "rating IS");
    p.display.made({"", "%rating% IS 5", "%date%"});
    CHECK(p.done() == Done{"auto New Autoplaylist|%rating% IS 5|%date%"});
}

TEST(onlyAnAutoplaylistHasProperties) {
    Panel p;
    p.playlists->now.tabs[1].hasProperties = true;
    p.model->refresh();
    CHECK(!item(p.model->menu("a"), "Autoplaylist Properties…"));
    CHECK(item(p.model->menu("b"), "Autoplaylist Properties…"));
    p.model->choose(MenuProperties, "b");
    CHECK(p.done() == Done{"properties b"});
}

TEST(loadIsForAllAndSaveForOnePlaylist) {
    Panel p;
    CHECK(item(p.model->menu(""), "Load Playlist…") && !item(p.model->menu(""), "Save Playlist…"));
    p.model->choose(MenuLoad, "");
    p.model->choose(MenuSave, "b");
    CHECK(p.done() == (Done{"load", "save b"}));
}

TEST(aMiddleClickDeletesLikeTheMenu) {
    Panel p;
    p.model->middleClick("l");
    p.model->middleClick("a");
    p.playlists->tracks = 2;
    p.model->middleClick("b");
    CHECK(p.done() == Done{"remove a"});
    CHECK_EQ(p.prompts->asked.size(), 1u);
}

TEST(thePlaylistThatPlaysHasASign) {
    TabList list{{{"a", "Rock"}, {"b", "Jazz"}}, "a", "b"};
    CHECK_EQ(tabText(list.tabs[0], list), "Rock");
    CHECK_EQ(tabText(list.tabs[1], list), "▶ Jazz");
    list.playing.clear();
    CHECK_EQ(tabText(list.tabs[1], list), "Jazz");
}

TEST(aTabIsMovedInFrontOfAnother) {
    Panel p;
    p.model->move("a", 2);
    p.model->move("a", 99);
    p.model->move("l", 0);
    p.model->move("b", 1);                                         // where it is
    p.model->move("b", 2);
    p.model->move("none", 0);
    CHECK(p.done() == (Done{"order 1 0 2", "order 1 2 0", "order 2 0 1"}));
}

TEST(aDragThatPlaylistsHaveOvertakenMovesNothing) {
    Panel p;
    p.playlists->now.tabs.pop_back();
    p.model->move("a", 2);
    CHECK(p.done().empty());
}

TEST(aDropGoesToItsPlaylistByWhatItBrings) {
    Panel p;
    const Drop all{.rows = {.playlist = 1, .rows = {0, 4}}, .tracks = {{"file:///a.mp3", 0}}, .places = {"/a.mp3"}};
    CHECK(p.model->drop("b", all));
    CHECK(p.model->drop("b", {.rows = {.playlist = 1}, .tracks = all.tracks, .places = all.places}));
    CHECK(p.model->drop("b", {.places = all.places}));
    CHECK(!p.model->drop("b", {}));
    CHECK(p.done() == (Done{"rows b 2", "tracks b file:///a.mp3", "places b /a.mp3"}));
}

TEST(anAutoplaylistTakesNoTracks) {
    Panel p;
    p.playlists->now.tabs[1].canAdd = false;
    p.model->refresh();
    CHECK(p.model->canDrop("a") && !p.model->canDrop("b") && !p.model->canDrop("none"));
    CHECK(!p.model->drop("b", {.places = {"/a.mp3"}}));
    CHECK(p.done().empty());
}
