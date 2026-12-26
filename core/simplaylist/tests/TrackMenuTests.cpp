#include "simplaylist/TrackMenu.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::simplaylist;
using Kind = MenuItem::Kind;

namespace {
std::string titles(const std::vector<MenuItem>& menu) {
    std::string out;
    for (const MenuItem& i : menu) {
        if (!out.empty()) out += " | ";
        out += i.kind == Kind::Separator ? "-" : i.id == static_cast<int>(TrackCommand::HostCommands) ? "<host>" : i.title;
        if (!i.enabled) out += " (off)";
    }
    return out;
}
const MenuItem* find(const std::vector<MenuItem>& menu, TrackCommand id) {
    for (const MenuItem& i : menu) if (i.id == static_cast<int>(id)) return &i;
    return nullptr;
}
const std::string kPlain = "Reload Info | Remove | - | Sort | - | <host> | - | Focus Playing Now";
TrackMenuFacts one() { TrackMenuFacts f; f.tracks = 1; return f; }
}

TEST(thePlainMenu) {
    CHECK_EQ(titles(trackMenu(one())), kPlain);
    TrackMenuFacts f = one();
    f.styles.emplace();
    f.styles->push_back({.id = 0x300, .title = "Large"});
    f.reloads = {"Reloading: 0 / 4"};
    f.showInBrowser = true;
    CHECK_EQ(titles(trackMenu(f)), "Show in Browser | - | Reload Info | Remove | Reloading: 0 / 4 (off) | - | Sort | Display Style | - | <host> | - | Focus Playing Now");
    const auto menu = trackMenu(f);
    const MenuItem* style = find(menu, TrackCommand::StyleMenu);
    CHECK(style && style->kind == Kind::Submenu && style->children.size() == 1);
    f = one();
    f.sort = SortMenuState::Hidden;
    f.remove = false;
    CHECK_EQ(titles(trackMenu(f)), "Reload Info | - | <host> | - | Focus Playing Now");
    f.styles.emplace();
    CHECK_EQ(titles(trackMenu(f)), "Reload Info | - | Display Style | - | <host> | - | Focus Playing Now");
}

TEST(addNote) {
    TrackMenuFacts f = one();
    f.styles.emplace();
    f.notes.emplace();
    f.notes->push_back({.id = static_cast<int>(TrackCommand::NoteAtEnd), .title = "At End of Playlist..."});
    const auto menu = trackMenu(f);
    CHECK_EQ(titles(menu), "Reload Info | Remove | - | Sort | Display Style | Add Note | - | <host> | - | Focus Playing Now");
    const MenuItem* add = find(menu, TrackCommand::NoteMenu);
    CHECK(add && add->kind == Kind::Submenu && titles(add->children) == "At End of Playlist...");
    f.styles.reset();
    f.sort = SortMenuState::Hidden;
    CHECK_EQ(titles(trackMenu(f)), "Reload Info | Remove | - | Add Note | - | <host> | - | Focus Playing Now");
}

TEST(goTo) {
    using SourceRelations::Relation;
    using BrowserLinks::LinkKind;
    TrackMenuFacts f = one();
    f.album = "Album A";
    f.artist = "Artist B";
    f.sources = {{"Radio", "{G}", Relation::Radio, false}, {"Artist B there", "{G}", Relation::Artist}, {"Album A there", "{G}", Relation::Album}};
    f.tags = {{"Year 2001", LinkKind::Year, ""}, {"128 BPM", LinkKind::Bpm, ""}, {"House", LinkKind::Genre, "House"}, {"Dub", LinkKind::Genre, "Dub"}};
    auto menu = trackMenu(f);
    CHECK_EQ(titles(menu), "Album A | Album A there | Artist B | Artist B there | Go to | Radio (off) | - | " + kPlain);
    CHECK(menu[1].id == kSourceItemId + 2 && menu[3].id == kSourceItemId + 1 && menu[5].id == kSourceItemId);
    CHECK_EQ(titles(menu[4].children), "Year 2001 | 128 BPM | - | House | Dub");
    CHECK(menu[4].children[0].id == kGoToTagId && menu[4].children[4].id == kGoToTagId + 3);

    f.tracks = 2;                                                  // no radio for two
    CHECK_EQ(titles(trackMenu(f)).substr(0, 72), "Album A | Album A there | Artist B | Artist B there | Go to | - | Reload");
    f = one();
    f.tags = {{"House", LinkKind::Genre, "House"}};
    menu = trackMenu(f);
    CHECK_EQ(titles(menu), "Go to | - | " + kPlain);
    CHECK_EQ(titles(menu[0].children), "House");

    f.tags.assign(0x5001, {"x", LinkKind::Genre, "x"});
    CHECK_EQ(trackMenu(f)[0].children.back().id, kTrackMenuIdEnd - 1);
}

TEST(sorting) {
    TrackMenuFacts f = one();
    f.sort = SortMenuState::Disabled;
    auto menu = trackMenu(f);
    const MenuItem* sort = find(menu, TrackCommand::SortMenu);
    CHECK(sort && sort->enabled && sort->title == "Sort" && sort->children.size() == sortEntries().size());
    if (sort) for (const MenuItem& i : sort->children) CHECK(!i.enabled);

    for (const std::size_t tracks : {0u, 1u, 2u}) {
        f = one();
        f.tracks = tracks;
        menu = trackMenu(f);
        sort = find(menu, TrackCommand::SortMenu);
        CHECK(sort && sort->title == (tracks > 1 ? "Sort Selection" : "Sort"));
        if (!sort) continue;
        for (std::size_t i = 0; i < sort->children.size(); ++i) {
            const auto choice = sortChoice(sort->children[i].id);
            CHECK(choice && choice->entry == &sortEntries()[i] && choice->selectionOnly == (tracks > 1) && sort->children[i].title == choice->entry->title && sort->children[i].enabled);
        }
    }
    CHECK_EQ(sortEntries().size(), 9u);
    CHECK_EQ(std::string(sortEntries()[0].pattern), "$num(%discnumber%,3)$num(%tracknumber%,4)");
    for (const SortEntry& e : sortEntries()) CHECK((e.action == SortAction::Pattern) == (e.pattern != nullptr));
    for (const int id : {0, 10, 0x3f, 0x49, 0x5f, 0x69, kSourceItemId, kGoToTagId}) CHECK(!sortChoice(id));
}

TEST(reloads) {
    ReloadRows rows;
    CHECK(rows.titles().empty());
    const auto a = rows.begin(4), b = rows.begin(2);
    CHECK((rows.titles() == std::vector<std::string>{"Reloading: 0 / 4", "Reloading: 0 / 2"}));
    rows.end(a);
    rows.end(99);
    CHECK((rows.titles() == std::vector<std::string>{"Reloading: 0 / 2"}));
    CHECK(rows.begin(1) != b);
    rows.end(b);
    CHECK((rows.titles() == std::vector<std::string>{"Reloading: 0 / 1"}));
}
