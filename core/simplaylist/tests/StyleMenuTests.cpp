#include "simplaylist/StyleMenu.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
using namespace jl;
using namespace jl::simplaylist;
using Kind = MenuItem::Kind;

namespace {
const std::string kSections = "[List (Classic SimPlaylist)] | Above tracks | Album art aligned | Inline (no header row) | Under album art | - | "
                              "[Rows (Experimental)] | With Group Headers | Without Group Headers | - | "
                              "[Grid (Prototype)] | Small Tiles | Medium Tiles | Large Tiles | - | Album Colors (Experimental)";
std::string titles(const std::vector<MenuItem>& menu, bool (*wanted)(const MenuItem&) = [](const MenuItem&) { return true; }) {
    std::string out;
    for (const MenuItem& i : menu) {
        if (!wanted(i)) continue;
        if (!out.empty()) out += " | ";
        out += i.kind == Kind::Separator ? "-" : i.kind == Kind::Heading ? "[" + i.title + "]" : i.title;
    }
    return out;
}
std::string checkedOf(const StyleMenuFacts& f) { return titles(styleMenu(f), [](const MenuItem& i) { return i.checked; }); }
std::string enabledOf(const StyleMenuFacts& f) { return titles(styleMenu(f), [](const MenuItem& i) { return i.enabled && i.kind == Kind::Command; }); }
StyleMenuFacts panelFacts() { StyleMenuFacts f; f.settings.emplace(); return f; }

struct Panel final : StyleMenuPreview::Panel {
    std::string log;
    bool fixed = false;
    bool styleFixed() override { return fixed; }
    void beginPreview() override { log += "begin "; }
    void preview(std::int64_t choice) override { log += "preview" + std::to_string(choice) + " "; }
    void revertPreview() override { log += "revert "; }
    void endPreview() override { log += "end "; }
    std::string take() { return std::exchange(log, {}); }
};
struct Open {
    ManualExecutor executor;
    Panel panel;
    StyleMenuPreview preview{panel, [this](Millis delay, Task t) { return executor.after(delay, std::move(t)); }};
    std::string later(int ms) { executor.advance(Millis(ms)); executor.runAll(); return panel.take(); }
};
}

TEST(theItems) {
    const auto menu = styleMenu(panelFacts());
    CHECK_EQ(titles(menu), kSections);
    std::int64_t next = 0;
    for (const MenuItem& i : menu) {
        CHECK(i.kind != Kind::Heading || (!i.enabled && !styleChoiceOf(i.id)));
        if (const auto choice = styleChoiceOf(i.id)) CHECK(*choice == next++ && i.enabled);
    }
    CHECK_EQ(next, static_cast<std::int64_t>(kDisplayStyleChoiceCount));
    CHECK(menu.back().id == kAlbumColorsId && menu.back().enabled && !menu.back().checked);
    CHECK(!styleChoiceOf(kStyleChoiceId - 1) && !styleChoiceOf(kStyleChoiceId + kStyleChoiceSameAsPlaylists + 1) && !styleChoiceOf(0));
}

TEST(theCheckMark) {
    StyleMenuFacts f = panelFacts();
    CHECK_EQ(checkedOf(f), "Above tracks");
    for (const DisplayStyleChoice& c : kDisplayStyleChoices) {
        f.settings = applyChoice(SimPlaylistSettings{}, c);
        CHECK_EQ(checkedOf(f), c.title);
    }
    f = panelFacts();
    f.settings->headerStyle = 4;
    f.settings->albumColors = true;
    CHECK_EQ(checkedOf(f), kStyleMenuAlbumColorsTitle);

    f = {};                                                        // no panel
    CHECK_EQ(titles(styleMenu(f)), kSections);
    CHECK_EQ(checkedOf(f), "");
    CHECK(!styleMenu(f).back().enabled);
}

TEST(aFixedStyle) {
    StyleMenuFacts f = panelFacts();
    f.layoutStyle = layoutStyleOf(kDisplayStyleRows);
    f.settings->displayStyle = kDisplayStyleRows;
    f.settings->rowsGroupHeaders = 0;
    f.kindTitle = "Search view";                                   // the layout wins
    f.kindFollowsPlaylists = true;
    CHECK_EQ(titles(styleMenu(f)), "[Set by the layout] | - | " + kSections);
    CHECK_EQ(enabledOf(f), "With Group Headers | Without Group Headers | Album Colors (Experimental)");
    CHECK_EQ(checkedOf(f), "Without Group Headers");
    CHECK(layoutStyleOf(kDisplayStyleList) == kDisplayStyleList && layoutStyleOf(kDisplayStyleGrid) == kDisplayStyleGrid);
    for (const int none : {-1, 3, 99, -7}) CHECK(!layoutStyleOf(none));
}

TEST(aKind) {
    StyleMenuFacts f = panelFacts();
    f.kindTitle = "Linked playlists";
    CHECK_EQ(titles(styleMenu(f)), "[Linked playlists] | Same as Playlists | - | " + kSections);
    CHECK_EQ(checkedOf(f), "Above tracks");
    CHECK(styleChoiceOf(styleMenu(f)[1].id) == kStyleChoiceSameAsPlaylists);
    f.kindFollowsPlaylists = true;
    CHECK_EQ(checkedOf(f), "Same as Playlists");
    f.kindTitle.clear();
    CHECK_EQ(checkedOf(f), "Above tracks");
}

TEST(thePreviewWaits) {
    Open o;
    o.preview.menuOpened();
    for (const int choice : {4, 6, 7}) o.preview.highlighted(choice);
    CHECK_EQ(o.later(79), "begin ");
    CHECK_EQ(o.later(1), "preview7 ");
    CHECK(!o.preview.flush());
    o.preview.highlighted(-1);
    CHECK(o.preview.flush() && !o.preview.flush());
    CHECK_EQ(o.later(200), "preview-1 ");
}

TEST(theCloseReverts) {
    Open o;
    o.preview.menuOpened();
    o.preview.highlighted(8);
    o.preview.menuClosed();
    CHECK_EQ(o.panel.take(), "begin ");
    CHECK_EQ(o.later(200), "revert ");

    o.preview.menuClosed();
    o.preview.menuReturned();
    o.preview.menuReturned();
    CHECK_EQ(o.later(0), "revert end ");

    o.preview.menuClosed();
    o.preview.menuReturned();
    o.preview.menuOpened();                                        // before the turn: neither
    CHECK_EQ(o.later(200), "begin ");
}

TEST(aChoice) {
    Open o;
    o.preview.highlighted(3);
    o.preview.menuClosed();
    o.preview.choiceTaken();
    o.preview.menuReturned();
    CHECK_EQ(o.later(200), "end ");
    o.preview.highlighted(3);
    o.preview.menuClosed();
    o.preview.albumColorsTaken();
    CHECK_EQ(o.later(200), "revert ");
}

TEST(noPreviewOfAFixedStyle) {
    Open o;
    o.panel.fixed = true;
    o.preview.menuOpened();
    o.preview.highlighted(3);
    CHECK(!o.preview.flush());
    o.preview.menuClosed();
    o.preview.menuReturned();
    CHECK_EQ(o.later(200), "");
}

TEST(theMenuGoes) {
    ManualExecutor executor;
    Panel panel;
    {
        StyleMenuPreview preview(panel, [&](Millis delay, Task t) { return executor.after(delay, std::move(t)); });
        preview.highlighted(1);
        preview.menuReturned();
    }
    executor.advance(Millis(200));
    executor.runAll();
    CHECK_EQ(panel.log, "");
}
