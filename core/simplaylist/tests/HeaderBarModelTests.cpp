#include "simplaylist/HeaderBarModel.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
using namespace jl;
using namespace jl::simplaylist;

namespace {
struct Heard final : HeaderEvents {
    std::vector<std::string> log; int redraws = 0; std::function<void()> onEnd;
    void add(const char* what, int a, double b = 0) { log.push_back(std::string(what) + ' ' + std::to_string(a) + ' ' + std::to_string(static_cast<int>(b))); }
    void groupResized(double w) override { add("group", 0, w); }
    void groupResizeEnded(double w) override { add("groupEnd", 0, w); }
    void columnResized(int c, double w) override { add("width", c, w); }
    void columnResizeEnded(int c) override { add("widthEnd", c); if (onEnd) onEnd(); }
    void columnMoved(int from, int before) override { add("move", from, before); }
    void clicked(int c) override { add("click", c); }
    void menuWanted(int c, Point at) override { add("menu", c, at.x); }
    void redraw() override { ++redraws; }
    void cursor(Cursor c) override { log.push_back(c == Cursor::ResizeColumn ? "resize" : "arrow"); }
    void toolTip(std::string t) override { log.push_back("tip " + t); }
    std::vector<std::string> take() { return std::exchange(log, {}); }
};
using Log = std::vector<std::string>;
// The group column ends at 80, the columns at 180, 330 and 410.
HeaderState three() { return {.columns = {{"a", "Artist", "", 100}, {"b", "Bitrate", "kbps", 150}, {"", "Custom", "", 80}}}; }
struct Bar {
    Heard heard; HeaderBarModel model{{.height = 28, .chevron = {8, 5}}, heard};
    explicit Bar(HeaderState s = three()) { model.setState(std::move(s)); heard.redraws = 0; }
    void press(double x, double y = 10) { model.press({{x, y}}); }
    void drag(double x, double y = 10) { model.drag({{x, y}}); }
    void release(double x, double y = 10, int clicks = 1) { model.release({{x, y}, 0, clicks}); }
    HeaderPlan plan(double scale = 2) { FixedTextMeasurer text(7, 15); return model.plan({500, 28}, scale, {0, 0, 500, 28}, text); }
};
}

TEST(whereThingsAre) {
    Bar b;
    CHECK_EQ(b.model.columnAt(79.9), -1);
    CHECK_EQ(b.model.columnAt(80), 0);
    CHECK_EQ(b.model.columnAt(180), 1);
    CHECK_EQ(b.model.columnAt(410), -1);
    struct Row { double x; int handle; };
    for (const Row& r : {Row{76.9, -1}, {77, -2}, {83, -2}, {83.1, -1}, {177, 0}, {183, 0}, {327, 1}, {333, 1}, {407, 2}, {413, 2}, {413.1, -1}}) CHECK_EQ(b.model.handleAt(r.x), r.handle);
    HeaderState s = three();
    s.gutter = 20;
    s.scroll = 30;
    b.model.setState(s);
    CHECK_EQ(b.model.handleAt(50), -2);                            // the group's edge is before the gutter
    CHECK_EQ(b.model.columnAt(69), -1);
    CHECK((b.model.rectOf(0) == Rect{70, 0, 100, 28}));
    CHECK(b.model.rectOf(3) == Rect{} && b.model.rectOf(-1) == Rect{});
    s = three();
    s.groupWidth = 0;
    b.model.setState(s);
    CHECK_EQ(b.model.handleAt(0), -1);
}

// Each handle is 6 wide around its edge. The locked column keeps its own, which moves the next one; as the last it has none.
TEST(theHandles) {
    struct Row { double x; int handle; };
    struct Case { const char* what; double groupWidth, gutter, scroll; int locked; std::vector<Row> rows; };
    const Case cases[] = {
        {"plain", 80, 0, 0, -1, {{0, -1}, {76.9, -1}, {77, -2}, {80, -2}, {83, -2}, {83.1, -1}, {120, -1}, {176.9, -1}, {177, 0}, {180, 0}, {183, 0}, {183.1, -1},
                                 {326.9, -1}, {327, 1}, {330, 1}, {333, 1}, {333.1, -1}, {407, 2}, {410, 2}, {413, 2}, {413.1, -1}, {499, -1}}},
        {"scrolled", 80, 0, 20, -1, {{56.9, -1}, {57, -2}, {63, -2}, {63.1, -1}, {157, 0}, {163, 0}, {307, 1}, {393, 2}, {393.1, -1}}},
        {"gutter", 80, 10, 0, -1, {{80, -2}, {86, -1}, {187, 0}, {190, 0}, {193, 0}, {183, -1}, {340, 1}, {420, 2}, {423.1, -1}}},
        {"no group column", 0, 0, 0, -1, {{0, -1}, {3, -1}, {97, 0}, {103, 0}, {247, 1}, {327, 2}, {333.1, -1}}},
        {"locked 1", 80, 0, 0, 1, {{326.9, -1}, {327, 1}, {330, 1}, {333, 1}, {333.1, -1}, {176.9, -1}, {177, 0}, {180, 0}, {183, 0}, {183.1, -1}, {406.9, -1},
                                   {407, 2}, {410, 2}, {413, 2}, {413.1, -1}, {76.9, -1}, {77, -2}, {80, -2}, {83, -2}, {83.1, -1}}},
        {"locked 0", 80, 0, 0, 0, {{177, 0}, {180, 0}, {183, 0}, {77, -2}, {83, -2}, {327, 1}, {333, 1}, {407, 2}, {413, 2}}},
        {"locked 2, the last", 80, 0, 0, 2, {{407, -1}, {410, -1}, {413, -1}, {80, -2}, {180, 0}, {327, 1}, {330, 1}, {333, 1}}},
        {"locked 1, scrolled", 80, 0, 20, 1, {{306.9, -1}, {307, 1}, {310, 1}, {313, 1}, {57, -2}, {63, -2}, {157, 0}, {163, 0}, {387, 2}, {393, 2}}},
    };
    for (const Case& c : cases) {
        HeaderState s = three();
        s.groupWidth = c.groupWidth;
        s.gutter = c.gutter;
        s.scroll = c.scroll;
        s.locked = c.locked;
        const Bar b(s);
        for (const Row& r : c.rows) CHECK_EQ(std::string(c.what) + ' ' + std::to_string(b.model.handleAt(r.x)), std::string(c.what) + ' ' + std::to_string(r.handle));
    }
}

TEST(resizing) {
    Bar b;
    b.press(180);
    b.drag(200);
    b.drag(20);
    CHECK((b.heard.take() == Log{"resize", "width 0 120", "width 0 40"}));
    HeaderState s = three();
    s.columns[0].width = 120;                                      // the host answers in the middle of it
    b.model.setState(s);
    b.drag(210);
    b.release(210);
    CHECK((b.heard.take() == Log{"width 0 130", "arrow", "widthEnd 0 0"}));

    Bar g;
    g.press(80);
    g.drag(20);
    g.drag(900);
    s = three();
    std::swap(s.columns[0], s.columns[1]);
    g.model.setState(s);                                           // doesn't end this one
    g.drag(90);
    g.release(80);
    CHECK((g.heard.take() == Log{"resize", "group 0 40", "group 0 300", "group 0 90", "groupEnd 0 80"}));
}

TEST(theLockedColumn) {
    HeaderState s = three();
    s.locked = 1;
    Bar b(s);
    b.press(330);
    b.drag(320);
    b.release(320);
    CHECK((b.heard.take() == Log{"resize", "width 2 90", "arrow", "widthEnd 2 0"}));
    s.locked = 2;
    b.model.setState(s);
    CHECK_EQ(b.model.handleAt(410), -1);
}

TEST(otherColumnsEndTheGesture) {
    HeaderState other = three();
    other.columns.pop_back();
    Bar b;
    b.press(410);
    b.model.setState(other);
    b.drag(300);
    b.release(300);
    CHECK((b.heard.take() == Log{"resize", "arrow"}));
    b.press(100);
    b.drag(300);
    CHECK(b.plan().dragged.has_value());
    b.model.setState(three());
    CHECK(!b.plan().dragged && !b.plan().dropMark);
    b.release(300);
    CHECK(b.heard.take().empty());
    // From the call that says a resize ended.
    b.heard.onEnd = [&] { b.model.setState(other); };
    b.press(180);
    b.release(180);
    CHECK((b.heard.take() == Log{"resize", "widthEnd 0 0"}));
}

TEST(aPressWithoutARelease) {
    Bar b;
    const auto cancelled = [&](double from, double to) {
        b.press(from);
        b.drag(to);
        b.heard.take();
        b.model.cancel();
        const Log log = b.heard.take();
        b.drag(to + 20);                                           // nothing goes on after it
        b.release(to + 20);
        b.model.cancel();
        CHECK(b.heard.take().empty());
        return log;
    };
    CHECK((cancelled(180, 200) == Log{"arrow", "widthEnd 0 0"}));
    CHECK((cancelled(80, 120) == Log{"arrow", "groupEnd 0 80"}));
    b.press(100);
    b.drag(300);
    const int before = b.heard.redraws;
    b.model.cancel();
    CHECK(b.heard.redraws == before + 1 && !b.plan().dragged && !b.plan().dropMark);
    CHECK(cancelled(100, 300).empty());                            // not moved
    CHECK(cancelled(100, 100).empty());                            // nor clicked
    b.model.hover(Point{180, 10});
    CHECK((b.heard.take() == Log{"resize", "tip Bitrate"}));       // the pointer is followed again
}

TEST(theSameColumnsSetAnew) {
    for (double from : {180.0, 100.0, 80.0}) {                     // a column's edge, a column, the group column's edge
        Bar b;
        b.model.hover(Point{from, 10});
        b.press(from);
        b.heard.take();
        b.model.setState(three());
        b.model.columnsReplaced();
        b.drag(200);
        b.release(200);
        const Log log = b.heard.take();
        if (from == 80) CHECK((log == Log{"tip ", "group 0 200", "arrow", "groupEnd 0 80"}));
        if (from == 100) CHECK((log == Log{"tip "}));
        if (from == 180) CHECK((log == Log{"arrow", "tip "}));
    }
}

TEST(theCursorAskedFor) {
    Bar b;
    for (int i = 0; i < 2; ++i) b.model.cursorWanted({180, 5});
    b.model.cursorWanted({100, 5});
    b.model.hover(Point{101, 5});
    CHECK((b.heard.take() == Log{"resize", "resize", "arrow", "tip Artist"}));
    b.press(180);
    b.heard.take();
    b.model.cursorWanted({100, 5});                                // a resize keeps its own
    CHECK(b.heard.take().empty());
}

TEST(clicks) {
    Bar b;
    const auto after = [&](auto f) { b.heard.take(); f(); return b.heard.take(); };
    CHECK((after([&] { b.press(100); b.release(100); }) == Log{"click 0 0"}));
    CHECK((after([&] { b.press(100); b.drag(103); b.release(100); }) == Log{"click 0 0"}));
    CHECK(after([&] { b.press(100); b.drag(104); b.release(100); }).empty());
    CHECK(after([&] { b.press(100, 10); b.release(100, 15); }).empty());
    CHECK((after([&] { b.press(100); b.drag(350); b.release(100); }) == Log{"move 0 2"}));   // to where the last drag was
    CHECK(after([&] { b.press(100); b.drag(300); b.drag(101); b.release(101); }).empty());
    CHECK(after([&] { b.press(100); b.release(100, 10, 2); }).empty());
    CHECK(after([&] { b.press(450); b.release(450); }).empty());
    CHECK((after([&] { b.model.press({{200, 5}, ModMacControl, 1, true}); b.release(200); }) == Log{"menu 1 200"}));
    CHECK((after([&] { b.model.press({{450, 5}, 0, 1, true}); }) == Log{"menu -1 450"}));
}

TEST(movingAColumn) {
    struct Case { double from, to; const char* result; };
    for (const Case& c : {Case{100, 350, "move 0 2"}, {100, 200, ""}, {100, 460, "move 0 3"}, {350, 10, "move 2 0"}, {350, 460, ""}, {200, 100, "move 1 0"}}) {
        Bar b;
        b.press(c.from);
        b.drag(c.to);
        b.release(c.to);
        CHECK(b.heard.take() == (*c.result ? Log{c.result} : Log{}));
    }
}

TEST(hovering) {
    Bar b;
    b.model.hover(Point{100, 5});
    b.model.hover(Point{101, 5});
    CHECK((b.heard.take() == Log{"arrow", "tip Artist"}));
    CHECK_EQ(b.heard.redraws, 1);
    CHECK(b.plan().cells[0].highlighted && !b.plan().cells[1].highlighted);
    b.model.hover(Point{179, 5});
    b.model.hover(Point{200, 5});
    b.model.hover(std::nullopt);
    CHECK((b.heard.take() == Log{"resize", "arrow", "tip Bitrate", "tip "}));
    b.model.hover(Point{450, 5});
    CHECK((b.heard.take() == Log{"arrow"}));                       // whatever it was outside
    const int before = b.heard.redraws;
    b.model.setState(three());
    CHECK_EQ(b.heard.redraws, before);
}

TEST(thePlan) {
    Bar b;
    HeaderPlan p = b.plan();
    CHECK((p.background == Rect{0, 0, 500, 28}));
    CHECK((p.bottomLine == Rect{0, 27.5, 500, 0.5}));
    CHECK((p.groupDivider == Rect{79.5, 5, 0.5, 18}));
    CHECK((p.dividers == std::vector<Rect>{{179.5, 5, 0.5, 18}, {329.5, 5, 0.5, 18}, {409.5, 5, 0.5, 18}}));
    CHECK((b.plan(0).bottomLine == Rect{0, 27, 500, 1}));
    CHECK_EQ(p.cells.size(), 3u);
    CHECK((p.cells[0].titleBox == Rect{84, 6.5, 42, 15}));

    b.press(200);
    b.drag(300);
    p = b.plan();
    CHECK(p.cells.size() == 2 && p.dividers.size() == 3);
    CHECK((p.dropMark == Rect{179, 0, 3, 28}));
    CHECK(p.dragged && p.dragged->column == 1 && p.dragged->highlighted && (p.dragged->box == Rect{300, 0, 150, 28}));
    CHECK((p.draggedBorder == Rect{300.5, 0.5, 149, 27}));

    HeaderState s = three();
    s.scroll = 180;                                                // the first column touches the edge from outside
    Bar scrolled(s);
    CHECK_EQ(scrolled.plan().cells.size(), 2u);
    CHECK_EQ(scrolled.plan().firstDivider, 1);
    FixedTextMeasurer text(7, 15);
    CHECK_EQ(b.model.plan({500, 28}, 2, {340, 0, 10, 28}, text).cells.size(), 1u);
}

TEST(titles) {
    HeaderState s = three();
    s.columns[0].align = Align::Right;                             // 42 wide in 92
    s.columns[1].align = Align::Centre;                            // 49 in 142
    s.sortId = "name:Custom";
    s.sortDescending = true;
    Bar b(s);
    auto cells = b.plan().cells;
    CHECK((cells[0].titleBox == Rect{134, 6.5, 42, 15}));
    CHECK((cells[1].titleBox == Rect{230, 6.5, 49, 15}));
    CHECK((cells[2].chevron == Rect{398, 11, 8, 5}) && cells[2].chevronDown);
    CHECK(!cells[0].chevron);
    s.columns[1].width = 50;
    s.columns[2].width = 60;                                       // 40 for a title of 42
    b.model.setState(s);
    cells = b.plan().cells;
    CHECK_EQ(cells[1].title, "kbps");
    CHECK(cells[2].title == "Custom" && cells[2].titleBox.w == 40);
    s.columns[1].shortHeading = "Bitrates";                        // not shorter
    s.columns[2].width = 20;
    b.model.setState(s);
    cells = b.plan().cells;
    CHECK_EQ(cells[1].title, "Bitrate");
    CHECK(cells[2].title.empty() && cells[2].chevron);
}
