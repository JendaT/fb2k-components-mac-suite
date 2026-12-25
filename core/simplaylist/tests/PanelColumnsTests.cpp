//
//  PanelColumnsTests.cpp
//
//  A panel's columns over a stand-in for the header and the list, in the order things happen: what a gesture shows, writes and
//  tells. The component's Tests/SimPlaylistColumnsControllerTests.mm goes through the same with the real ones.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../PanelColumns.h"
#include "ScriptedConfig.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

#include <utility>

using namespace jl;
using namespace jl::simplaylist;
using store_script::host;

namespace {

const char *const kThree =
    R"({"schema":2,"columns":[{"id":"builtin.title","name":"Title","pattern":"%title%","width":200,"alignment":"left"},)"
    R"({"id":"builtin.artist","name":"Artist","pattern":"%artist%","width":150,"alignment":"left","auto_resize":true},)"
    R"({"id":"builtin.duration","name":"Duration","pattern":"%length%","width":60,"alignment":"right"}]})";
const char *const kOldKey = R"({"schema":2,"columns":[{"id":"builtin.key","name":"Key","pattern":"%INITIALKEY%","width":50,"alignment":"left"}]})";
const char *const kWidthKey = "foo_simplaylist_mac.group_column_width";

std::string textOf(const columns::Columns &columns) {
    std::string out;
    for (const columns::ColumnPtr &column : columns) {
        char width[32];
        std::snprintf(width, sizeof width, "%g", column->width);
        out += (out.empty() ? "" : ", ") + column->name + " " + width + (column->stretch ? "*" : "");
    }
    return out.empty() ? "none" : out;
}

struct World {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::unique_ptr<SettingsStore> settings = makeMemorySettings();
    Notices notices;
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    columns::Store store;
    Notices::Token heard;

    explicit World(const char *stored = kThree)
        : store((begin(stored), columns::Store::Host{store_script::scriptedConfig(), [] { return columns::Provided{}; }, guard, [] { return std::string("uuid"); }})) {
        heard = notices.observe(Notice::Kind::Columns, [](const Notice &notice) {
            host().note(std::string("told ") + (notice.columns == Notice::Columns::List ? "list" : notice.columns == Notice::Columns::Rows ? "rows" : "both"));
        });
    }
    static void begin(const char *stored) {
        host() = {};
        host().texts["columns"] = stored;
        host().shown = [](const std::string &json) {
            const columns::Parsed parsed = columns::parse(json);
            return parsed.columns ? textOf(*parsed.columns) : "damaged";
        };
    }
    static bool guard(const char *what, const std::function<void()> &body) {
        try {
            body();
            return true;
        } catch (const std::exception &e) {
            host().note(std::string(what) + ": " + e.what());
        }
        return false;
    }
    long long width() const { return settings->getInt(kWidthKey, 80); }
};

struct Panel final : PanelColumns::Host {
    double room = 600, gutter = 0, x = 0;
    bool rowsStyle = false;
    int redraws = 0, documents = 0;
    double group = -1;
    std::string sorted;
    PanelColumns columns;

    explicit Panel(World &world, bool forced = false, bool attached = true)
        : columns(*this, {world.store, *world.settings, world.notices, *world.executor, world.gate, World::guard}, forced) {
        columns.load();
        if (!attached) return;
        columns.attach();
        columns.refit();
        redraws = 0;
    }

    void columnsSet() override { host().note("set " + textOf(columns.shown())); }
    void columnsChanged() override { host().note("changed"); }
    void rowsColumnsSet() override { host().note("rows " + textOf(*columns.rows())); }
    std::vector<HeaderSortItem> sortItems(const columns::ColumnPtr &column) override {
        SortMark mark;
        mark.madeUndoPoint = true;
        return headerSortItems(column->name, column->id(), true, ColumnSortState::Enabled, mark);
    }
    void sortBy(const columns::ColumnPtr &column, std::optional<bool> descending) override {
        sorted += column->name + (descending ? *descending ? " down " : " up " : " next ");
    }
    void undoSort() override { sorted += "undo "; }
    void editCustomColumns() override { sorted += "edit "; }
    void showColumns() override {}
    void showGroupColumn(double width) override { group = width; }
    bool drawsRows() override { return rowsStyle; }
    double visibleWidth() override { return room; }
    double gutterWidth() override { return gutter; }
    double scale() override { return 2; }
    double scrolledTo() override { return x; }
    void scrollTo(double to) override { x = to; }
    void redrawList() override { redraws++; }
    void redrawHeader() override {}
    void documentMayHaveMoved() override { documents++; }

    std::string drawn() const { return textOf(columns.drawn()); }
    std::string shown() const { return textOf(columns.shown()); }
};

using Lines = std::vector<std::string>;
Lines happened() {
    Lines out;
    for (const std::string &line : std::exchange(host().trace, {})) out.push_back(line.substr(4));
    return out;
}
void checkLines(const Lines &want, const char *what, int line) {
    const Lines got = happened();
    g_checks++;
    if (got == want) return;
    FAIL_AT(__FILE__, line, "%s", what);
    for (const std::string &one : got) printf("    got  %s\n", one.c_str());
    for (const std::string &one : want) printf("    want %s\n", one.c_str());
}
#define HAPPENED(what, ...) checkLines(Lines __VA_ARGS__, what, __LINE__)
void checkText(const std::string &got, const std::string &want, const char *what, int line) {
    g_checks++;
    if (got != want) FAIL_AT(__FILE__, line, "%s: got \"%s\", expected \"%s\"", what, got.c_str(), want.c_str());
}
#define CHECK_TEXT(got, want, what) checkText(got, want, what, __LINE__)

void testLoad() {
    g_context = "load";
    {
        World world;
        Panel early(world, false, false);
        HAPPENED("before the window", {"set Title 200, Artist 150*, Duration 60", "changed"});
        early.columns.refit();
        early.columns.holdWidths();
        CHECK(!early.columns.restoreWidths() && early.redraws + early.documents == 0 && early.group == -1, "nothing of the window is asked");
        early.columns.setGroupHidden(true);
        early.columns.attach();
        CHECK_DOUBLE_EQ(early.group, 0.0, "a column hidden before it shows as 0");
        early.columns.refit();
        CHECK_TEXT(early.shown(), "Title 200, Artist 340*, Duration 60", "fitted to the whole width");
    }
    {
        World world;
        Panel panel(world, true);
        CHECK(panel.columns.locked() == 0u, "forced, the widest left column fills");
        CHECK_TEXT(panel.shown(), "Title 200, Artist 260*, Duration 60", "the stretch column takes what's left");
    }
    {
        World world;
        world.store.load(columns::Set::List, true);  // the move to ids, which would mend it itself
        host().texts["columns"] = kOldKey;
        happened();
        Panel panel(world);
        HAPPENED("a repair is saved once, and nobody told", {"set Key 50", "changed", "columns = Key 50"});
    }
    {
        World world;
        host().unreadable = {"columns"};
        Panel panel(world);
        host().unreadable.clear();
        happened();
        panel.columns.columnResizeEnded();
        HAPPENED("defaults shown for want of an answer aren't saved",
                 {"console: [SimPlaylist] Column layout not saved (panel column layout): the stored one couldn't be read or kept, and this is a fallback", "told list"});
        world.notices.post({.kind = Notice::Kind::Columns});
        CHECK_TEXT(panel.shown(), "Title 200, Artist 260*, Duration 60", "the next notice reads them");
        happened();
        host().unreadable = {"columns"};
        world.notices.post({.kind = Notice::Kind::Columns});
        CHECK_TEXT(panel.shown(), "Title 200, Artist 260*, Duration 60", "a reload that fails changes nothing");
    }
}

void testHeader() {
    g_context = "header";
    World world;
    Panel panel(world), shell(world, true);
    happened();
    panel.columns.columnResized(1, 120);
    panel.columns.columnResized(3, 10);
    panel.columns.columnResized(-1, 10);
    CHECK_EQ(panel.redraws, 1, "drawn at a tick, not for a column that isn't there");
    HAPPENED("a tick writes nothing", {});
    panel.columns.columnResizeEnded();
    HAPPENED("its end saves and tells", {"columns = Title 200, Artist 120, Duration 60", "told list", "set Title 200, Artist 120, Duration 60", "changed"});
    CHECK_TEXT(shell.drawn(), "Title 340, Artist 120, Duration 60", "the other panel has it, its copy the rest");
    shell.columns.columnResized(0, 50);
    CHECK_TEXT(shell.shown(), "Title 200, Artist 120, Duration 60", "the locked column takes no drag");
    shell.columns.columnResized(1, 100);
    CHECK_TEXT(shell.drawn(), "Title 360, Artist 100, Duration 60", "the copy follows another's at once");

    World sorts;
    Panel one(sorts);
    happened();
    one.columns.columnMoved(2, 0);
    HAPPENED("a move", {"set Duration 60, Title 200, Artist 260*", "changed", "columns = Duration 60, Title 200, Artist 260*", "told list"});
    one.columns.columnMoved(1, 1);
    HAPPENED("one that ends where it began is saved as well",
             {"set Duration 60, Title 200, Artist 260*", "changed", "columns = Duration 60, Title 200, Artist 260*", "told list"});
    one.columns.columnMoved(0, 4);
    one.columns.columnMoved(3, 0);
    HAPPENED("nothing for places that aren't there", {});
    one.columns.clicked(1);
    one.columns.clicked(3);
    CHECK_TEXT(one.sorted, "Title next ", "a click sorts");
    one.rowsStyle = true;
    one.redraws = 0;
    one.columns.columnMoved(0, 3);
    CHECK_EQ(one.redraws, 0, "Rows draws none of these");
}

void testMenu() {
    g_context = "menu";
    World world;
    Panel panel(world);
    happened();
    const std::vector<MenuItem> items = panel.columns.menu(1, {});
    CHECK(items.size() > 5 && items[4].id == kStretchColumnId && items[4].checked, "the sorts, then Stretch");
    for (const int id : {kSortAscendingId, kSortDescendingId, kUndoSortId, kEditCustomColumnsId, 0, kColumnChoiceId - 1, kColumnChoiceId + 999}) panel.columns.menuChosen(id);
    CHECK_TEXT(panel.sorted, "Artist up Artist down undo edit ", "each item its own, none for an id that isn't one");
    HAPPENED("which change no column", {});
    panel.columns.menuChosen(kStretchColumnId);
    HAPPENED("the stretch is saved with the set as it is", {"columns = Title 200, Artist 260, Duration 60", "told list"});
    int album = 0, artist = 0;
    for (const MenuItem &item : items) {
        if (item.title == "Album") album = item.id;
        if (item.title == "Artist") artist = item.id;
    }
    panel.columns.menuChosen(album);
    HAPPENED("one taken on goes last", {"set Title 200, Artist 260, Duration 60, Album 150*", "changed",
                                        "columns = Title 200, Artist 260, Duration 60, Album 150*", "told list"});
    panel.columns.menuChosen(artist);
    HAPPENED("one taken off, saved with the widths fitted to the room it leaves", {"set Title 200, Duration 60, Album 150*", "changed",
                              "columns = Title 200, Duration 60, Album 260*", "told list"});
    panel.sorted.clear();
    panel.columns.menuChosen(kSortAscendingId);
    panel.columns.menuChosen(kStretchColumnId);
    CHECK_TEXT(panel.sorted, "", "the column under the menu has gone");
    HAPPENED("so nothing is done to it", {});
}

void testGroupColumn() {
    g_context = "group column";
    World world;
    Panel panel(world), other(world);
    happened();
    panel.columns.groupResized(100);
    CHECK_DOUBLE_EQ(panel.group, 100.0, "shown at each tick");
    world.settings->setInt(kWidthKey, 90);
    panel.columns.showStoredGroupWidth();
    CHECK_DOUBLE_EQ(panel.group, 100.0, "the stored width doesn't move a drag");
    panel.columns.groupResizeEnded();
    CHECK(world.width() == 100 && other.group == 100, "stored at its end, and the other panel follows");

    panel.columns.groupScrolled(110);
    world.executor->advance(Millis(250));
    panel.columns.groupScrolled(120.5);
    world.executor->advance(Millis(299));
    CHECK_EQ(world.width(), 100, "a scroll goes on while its ticks come");
    world.executor->advance(Millis(1));
    CHECK(world.width() == 120 && panel.group == 120.5 && other.group == 120, "and ends when they stop, stored as a whole number");

    panel.columns.groupScrolled(130);
    panel.columns.groupResized(140);
    world.executor->advance(Millis(1000));
    CHECK_EQ(world.width(), 120, "a drag has its own end");
    happened();
    panel.columns.setGroupHidden(true, true);
    CHECK(world.width() == 140 && panel.group == 0 && other.group == 120, "hiding ends it, and is told later");
    HAPPENED("nothing told inside the open", {});
    world.executor->runMain();
    CHECK(other.group == 140, "but a turn after");
    panel.columns.groupScrolled(50);
    panel.columns.groupResizeEnded();
    world.executor->advance(Millis(1000));
    CHECK(world.width() == 140 && panel.group == 0, "hidden, it takes no gesture");
    panel.columns.setGroupHidden(false);
    CHECK_DOUBLE_EQ(panel.group, 140.0, "shown again as stored");

    {
        Panel closed(world);
        closed.columns.groupScrolled(150);
    }
    CHECK(world.width() == 150 && other.group == 150, "a panel that closes during a scroll stores it");
    {
        Panel closed(world);
        closed.columns.groupResized(155);
    }
    CHECK_EQ(world.width(), 150, "not a drag whose end never came");

    panel.columns.groupScrolled(160);
    happened();
    panel.columns.storeGroupGestureForQuit();
    HAPPENED("nobody is told at quit", {});
    CHECK_EQ(world.width(), 160, "which stores what there is");
    panel.columns.groupScrolled(170);
    world.closing.beginShutdown();
    panel.columns.groupResizeEnded();
    world.executor->advance(Millis(1000));
    CHECK_EQ(world.width(), 160, "nothing after it");
}

void testGroupColumnWaits() {
    g_context = "group column, waiting";
    World world;
    Panel panel(world);
    world.executor->setTracking(true);
    panel.columns.groupScrolled(110);
    world.executor->advance(Millis(1000));
    CHECK_EQ(world.width(), 80, "a scroll doesn't end under an open menu");
    world.executor->setTracking(false);
    world.executor->advance(Millis(0));
    CHECK_EQ(world.width(), 110, "but right after it");

    panel.columns.groupResized(120);
    happened();
    panel.columns.setGroupHidden(true, true);
    world.closing.beginShutdown();
    world.executor->runMain();
    HAPPENED("a notice that was to come later isn't told once the quit has begun", {});
    CHECK_EQ(world.width(), 120, "the width was stored before");
}

void testHolds() {
    g_context = "preview";
    World world;
    Panel panel(world);
    panel.room = 500;
    panel.columns.refitIfWidthChanged();
    panel.columns.refitIfWidthChanged();
    CHECK_EQ(panel.redraws, 1, "one fit for a new width");
    CHECK_TEXT(panel.shown(), "Title 200, Artist 160*, Duration 60", "in the new room");
    panel.gutter = 0.5;
    panel.columns.refit();
    CHECK(panel.redraws == 1 && panel.documents == 1, "too little for a redraw, but the document follows");
    panel.gutter = 16;
    panel.columns.refit();
    CHECK_TEXT(panel.shown(), "Title 200, Artist 144*, Duration 60", "the decorations' gutter is no room for columns");
    panel.gutter = 0;
    panel.columns.refit();

    panel.x = 40;
    panel.columns.holdWidths();
    panel.columns.holdScroll();
    panel.columns.setGroupHidden(true);
    panel.x = 0;
    CHECK(!panel.columns.restoreWidths(), "another room keeps its fit");
    panel.columns.setGroupHidden(false);
    panel.columns.columnResized(0, 210);
    CHECK(panel.columns.restoreWidths(), "back at the room, the widths come back");
    CHECK_TEXT(panel.shown(), "Title 200, Artist 160*, Duration 60", "as they were held");
    panel.columns.restoreScroll();
    CHECK_DOUBLE_EQ(panel.x, 40.0, "and the scroll");
    panel.columns.noteStepLanded();
    panel.columns.columnResized(0, 210);
    panel.x = 60;
    panel.columns.holdAgainIfMoved(true);
    panel.columns.columnResized(0, 220);
    panel.x = 0;
    CHECK(panel.columns.restoreWidths() && panel.columns.shown()[0]->width == 210, "what the user moved between two steps is held anew");
    panel.columns.restoreScroll();
    CHECK_DOUBLE_EQ(panel.x, 60.0, "the scroll as well");
    panel.columns.releaseHolds();
    panel.x = 0;
    panel.columns.restoreScroll();
    CHECK(!panel.columns.restoreWidths() && panel.x == 0, "nothing after the release");
}

void testNoticesAndRows() {
    g_context = "notices and Rows";
    World world;
    host().texts["rows_columns"] = kOldKey;
    Panel panel(world);
    happened();
    world.notices.post({.kind = Notice::Kind::Columns, .from = &panel.columns});
    HAPPENED("its own is nothing to it", {"told both"});
    world.settings->setInt(kWidthKey, 100);
    world.notices.post({.kind = Notice::Kind::Columns, .columns = Notice::Columns::Rows});
    HAPPENED("Rows' set isn't read before its first use", {"told rows"});
    CHECK_DOUBLE_EQ(panel.group, 100.0, "but the group column is, whatever a notice is about");

    panel.columns.loadRows(true);
    HAPPENED("a preview writes nothing", {"rows Key 50"});
    panel.columns.loadRows(true);
    panel.columns.loadRows(false);
    panel.columns.loadRows(false);
    HAPPENED("the repair it left is saved once, with the set as it was", {"rows_columns = Key 50"});
    host().texts["rows_columns"] = R"({"schema":2,"columns":[{"id":"builtin.album","name":"Album","pattern":"%album%","width":90,"alignment":"left"}]})";
    world.notices.post({.kind = Notice::Kind::Columns, .columns = Notice::Columns::Rows});
    HAPPENED("another set is shown", {"told rows", "rows Album 90"});
    world.notices.post({.kind = Notice::Kind::Columns, .columns = Notice::Columns::Rows});
    HAPPENED("the same set isn't shown again", {"told rows"});
    host().texts["rows_columns"] = R"({"schema":2,"columns":[{"id":"builtin.album","name":"Album","pattern":"%album%","width":90,"alignment":"right"}]})";
    world.notices.post({.kind = Notice::Kind::Columns, .columns = Notice::Columns::Rows});
    HAPPENED("one aligned otherwise is", {"told rows", "rows Album 90"});
    host().unreadable = {"rows_columns"};
    world.notices.post({.kind = Notice::Kind::Columns, .columns = Notice::Columns::Rows});
    CHECK_TEXT(textOf(*panel.columns.rows()), "Album 90", "a read that fails changes nothing");
    happened();
    panel.columns.stopListening();
    world.notices.post({.kind = Notice::Kind::Columns});
    HAPPENED("nothing once it doesn't listen", {"told both"});
}

}  // namespace

int main() {
    testLoad();
    testHeader();
    testMenu();
    testGroupColumn();
    testGroupColumnWaits();
    testHolds();
    testNoticesAndRows();
    TEST_MAIN_END();
}
