//
//  GridViewModelTests.cpp
//  foo_simplaylist_mac
//
//  The Grid style's state, viewport and input: over fixtures/grid-view.txt, recorded from the Mac view, and what the fixture doesn't tell apart. GridPaintRules.h has its own tests.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "GridViewCases.h"
#include "FixtureFile.h"
#include "simplaylist/ArtSize.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/GridViewModel.h"
#include "simplaylist/ListGeometry.h"

#include <set>

using namespace jl::simplaylist;
using grid_cases::text;
using jl::Key;
using jl::Point;
using jl::Rect;

namespace {

struct Track final : PressedTrack {
    explicit Track(int64_t n) : number(n) {}
    bool same(const PressedTrack &other) const override { return number == static_cast<const Track &>(other).number; }
    int64_t number;
};

// A view with a viewport and List's input around the model, as the Mac's is.
struct FakeView : grid_cases::View, GridHost {
    SimPlaylistSettings styled;
    LayoutModel layout;
    SelectionModel selected{layout};
    GridViewModel model;
    uint64_t generationNumber = 1;
    double clipWidth = 0, scale = 1, top = 0, document = 0, height = grid_cases::kViewHeight;
    int64_t shift = 0, dropRow = -1;
    std::set<int64_t> unknown;  // tracks the owner can't name
    bool inViewport = true, dragging = false;
    Point pressedAt;
    std::vector<Rect> marks;
    int told = 0, taken = 0, redrawn = 0;
    mutable int asked = 0;  // for tracks

    explicit FakeView(const grid_cases::Case &c) : clipWidth(c.width), scale(c.scale) {
        settings(c.settings);
        take(c.display);
    }
    const GridLayout &grid() { return model.layout(*this); }

    // --- GridHost ---
    const LayoutModel &rows() const override { return layout; }
    uint64_t generation() const override { return generationNumber; }
    double width() const override { return clipWidth; }
    GridMetrics metrics() const override {
        return gridMetrics(styled.gridTileSize, layout.rowHeight, grid_cases::captionLine(styled.displaySize));
    }
    std::optional<Viewport> viewport() const override { return inViewport ? std::optional(Viewport{top, height}) : std::nullopt; }
    PressedTrackPtr trackAt(int64_t index) const override {
        asked++;
        return unknown.contains(index) ? nullptr : std::make_shared<Track>(index + shift);
    }
    const SelectionModel &selection() const override { return selected; }
    void changeSelection(const std::function<void(SelectionModel &)> &change) override { change(selected); }
    void selectionChanged() override { told++; }
    void takesPress() override {
        taken++;
        dragging = false;
    }
    void resizeDocument() override {
        document = std::max(model.layout(*this).totalHeight(), height);
        top = clampedTop(top, document, height);
    }
    void scrollTo(double y) override { top = clampedTop(y, document, height); }
    void reveal(const Rect &item) override {
        if (item.y < top) scrollTo(item.y);
        else if (item.bottom() > top + height) scrollTo(item.bottom() - height);
    }
    void redraw() override { redrawn++; }
    void redraw(const Rect &area) override { marks.push_back(area); }

    // --- What the cases do ---
    void take(const DisplayLayout &display) {
        layout.setLayout(display);
        model.rowsChanged(*this);
        layout.rebuildPaddingCache();
        layout.rebuildSubgroupRowCache();
        dropRow = -1;
        generationNumber++;
        resizeDocument();
    }
    void resize(double width) override {
        if (width == clipWidth) return;
        clipWidth = width;
        model.widthWillChange(*this);
        resizeDocument();
        model.widthChanged(*this);
    }
    void scroll(double y) override { scrollTo(y); }
    void settings(const SimPlaylistSettings &settings) override {
        styled = settings;
        setRowMetrics(layout, rowMetrics(settings));
    }
    void scrollToItem(int64_t index, double offset) override {
        if (index >= layout.itemCount) return;
        scrollTo(grid().yOfIndex(index) + offset);
        model.anchorApplied(*this, index, offset);
    }
    void moveTracks(int64_t by) {
        shift = by;
        selected.keepPressIfTrackIsAt([this](int64_t index) { return trackAt(index); });
        model.tracksMayHaveChanged(*this);
    }
    void push(const DisplayLayout &display, int64_t by) override {
        const auto anchor = model.anchor(*this);
        if (by != shift) moveTracks(by);
        take(display);
        if (anchor) scrollToItem(anchor->index, anchor->offset);
    }
    Point inDocument(Point at) const { return {at.x, at.y + top}; }
    int64_t itemAt(Point at) {
        const GridHit hit = grid().hitTest(at.x, at.y + top);
        return hit.kind == GridHit::Tile || hit.kind == GridHit::Track ? hit.index : -1;
    }
    void press(Point at, unsigned modifiers, int clicks) override {
        const int64_t index = itemAt(at);
        const bool taken = model.press(*this, {.at = inDocument(at), .modifiers = modifiers, .clicks = clicks});
        pressedAt = at;
        if (taken) return;
        dragging = false;
        selected.dropPress();
        if (index < 0) return selected.deselectAll();
        selected.press(index, trackAt(index));
        if (modifiers & jl::ModPrimary) {
            selected.toggle(index);
            selected.focus = index;
        } else if ((modifiers & jl::ModShift) && selected.focus >= 0) {
            selected.select(index, true);
        } else if (selected.selected().contains(index) && selected.selected().count() > 1) {
            selected.holdClickOnPress();
        } else {
            selected.select(index, false);
        }
    }
    int64_t release(Point at, int clicks) override {
        model.release(*this, clicks, {at.x - pressedAt.x, at.y - pressedAt.y}, dragging);
        selected.commitHeldClick();
        const int64_t played = clicks == 2 ? selected.pressed() : -1;
        selected.dropPress();
        return played;
    }
    int64_t rightPress(Point at) override {
        if (const auto index = model.menuPress(*this, inDocument(at))) return *index;
        const int64_t index = itemAt(at);
        if (index >= 0 && !selected.selected().contains(index)) selected.select(index, false);
        return grid().hitTest(at.x, at.y + top).index;
    }
    void key(Key key, unsigned modifiers) override {
        if (model.key(*this, {.key = key, .modifiers = modifiers})) return;
        const int64_t page = std::max<int64_t>(1, (int64_t)(height / layout.rowHeight)), all = layout.itemCount;
        const int64_t by = key == Key::Up         ? -1
                           : key == Key::Down     ? 1
                           : key == Key::PageUp   ? -page
                           : key == Key::PageDown ? page
                           : key == Key::Home     ? -all
                           : key == Key::End      ? all
                                                  : 0;
        if (by == 0) return;
        const int64_t row = selected.moveFocusBy(by, (modifiers & jl::ModShift) != 0);
        if (row >= 0) reveal(jlRect(grid().itemRectOfIndex(row)));
    }
    void showDrop(int64_t row) {
        if (row == dropRow) return;
        for (const int64_t at : {dropRow, row}) {
            if (at >= 0 && !model.caret().empty()) marks.push_back(model.caretArea());
        }
        dropRow = row;
    }
    grid_cases::Drop drag(Point at) override {
        marks.clear();
        const int64_t row = model.drag(*this, inDocument(at), scale, dropRow >= 0);
        showDrop(row);
        return {row, marks};
    }
    void dragEnds() override { showDrop(-1); }
    Rect visible() const { return {0, top, clipWidth, height}; }
    grid_cases::Draw draw(const Rect &dirty) override {
        grid_cases::Draw d;
        const GridLayout &grid = this->grid();
        const auto range = [](int64_t begin, int64_t end) { return IndexRange{(size_t)begin, (size_t)end}; };
        const auto rowsOf = [&](RowSpan tracks, RowSpan ahead) {
            for (int64_t r = tracks.first; r <= tracks.last; r++) d.tracks.push_back(r);
            if (ahead.last >= ahead.first) d.rows = range(ahead.first, ahead.last + 1);
        };
        const auto wanted = gridArtWanted(grid, visible(), art::artDecodePixels(gridCoverSide(styled.gridTileSize), scale), styled.albumColors);
        d.wanted = range(wanted->wanted.begin, wanted->wanted.end);
        d.visible = range(wanted->visible.begin, wanted->visible.end);
        if (grid.groupCount() == 0) {
            const ListGeometry list(layout, {});
            const RowSpan rows = list.rowsIn(dirty.y, dirty.bottom());
            rowsOf(rows, list.withOverscan(rows));
            return d;
        }
        const GridDraw draw(grid, scale, dirty);
        const GridGroupRange ahead = draw.albumsAhead();
        if (!ahead.empty()) d.groups = range(ahead.begin, ahead.end);
        for (const GridTile &tile : draw.tiles({.selected = selected.selected(), .anyMatch = {}})) {
            if (tile.drawsCover && !tile.estimated) d.covers.push_back(tile.cover);
        }
        if (const auto block = draw.block()) {
            rowsOf(block->tracks, block->ahead);
            if (styled.albumColors) d.washes.push_back(block->box);
        }
        return d;
    }
    grid_cases::State state() override {
        grid_cases::State s;
        s.top = top;
        s.height = document;
        s.open = grid().openGroup();
        s.focus = selected.focus;
        s.anchor = selected.anchor();
        s.selected.assign(selected.selected().ranges().begin(), selected.selected().ranges().end());
        if (const auto anchor = model.anchor(*this)) {
            s.anchored = true;
            s.anchorIndex = anchor->index;
            s.anchorOffset = anchor->offset;
        }
        return s;
    }

    std::string chosen() const {
        return text(std::vector<jl::IndexSet::Range>(selected.selected().ranges().begin(), selected.selected().ranges().end()));
    }
};

grid_cases::Case caseOf(int kind, double width = 600, double scale = 1) {
    grid_cases::Case c;
    SimPlaylistSettings s;
    s.displayStyle = kDisplayStyleGrid;
    s.gridTileSize = 1;
    s.displaySize = 1;
    s.rowHeight = grid_cases::kRowHeight;
    c.settings = styledViewSettings(s);
    c.display = grid_cases::display(c.settings, kind);
    c.width = width;
    c.scale = scale;
    return c;
}

// Albums of 5 tracks, 3 tiles in a row, 32 in all. A row of tiles is 218 points: 16, a cover of 160, 6 and a caption of 36.
// An open album's block is 154: 32, 5 tracks of 22 and 12.
struct Albums : FakeView {
    Albums() : FakeView(caseOf(3)) {}
    // In the cover of that album.
    Point on(int64_t group) {
        const Point p = jlRect(grid().coverRect(group)).centre();
        return {p.x, p.y - top};
    }
    void click(int64_t group, unsigned modifiers = 0) {
        const Point p = on(group);
        press(p, modifiers, 1);
        release(p, 1);
    }
};

void testSizes() {
    g_context = "sizes";
    CHECK_DOUBLE_EQ(gridCaptionLine(15.2), 16, "a caption's line on whole points");
    CHECK_DOUBLE_EQ(gridCaptionLine(15), 15, "one that is already");
    const GridMetrics m = gridMetrics(1, 22, 16);
    CHECK_DOUBLE_EQ(m.coverSide, 160, "a medium cover");
    CHECK_DOUBLE_EQ(gridMetrics(0, 22, 16).coverSide, 120, "a small one");
    CHECK_DOUBLE_EQ(gridMetrics(2, 22, 16).coverSide, 200, "a large one");
    CHECK_DOUBLE_EQ(m.captionHeight, gridCaptionHeight(16), "two lines");
    CHECK_DOUBLE_EQ(m.coverCaptionGap, 6, "cover to caption");
    CHECK_DOUBLE_EQ(m.minGap, 16, "between tiles");
    CHECK_DOUBLE_EQ(m.margin, 16, "beside them");
    CHECK_DOUBLE_EQ(m.rowHeight, 22, "a track");
    CHECK_DOUBLE_EQ(m.openHeaderHeight, gridOpenHeaderHeight(22), "the open album's heading");
    CHECK_DOUBLE_EQ(m.openPad, 12, "and what is under its tracks");

    // 600 wide: 3 tiles of 8 tracks each a row of tiles.
    const double row = 16 + 160 + 6 + m.captionHeight;
    CHECK_DOUBLE_EQ(gridPointsPerTrack(600, m, 300, 900), row / 24, "a row of tiles among its tracks");
    const auto reach = [&](double viewport, double screen) { return gridPointsPerTrack(9000, m, viewport, screen); };
    CHECK_DOUBLE_EQ(reach(300, 900), 1200.0 / 1024, "no more than 1024 tracks in 1200 points");
    CHECK_DOUBLE_EQ(reach(300, 2048), 2, "or in the screen's height");
    CHECK_DOUBLE_EQ(reach(1536, 2048), 3, "or in two viewports");
}

void testLayout() {
    g_context = "layout";
    Albums v;
    const GridLayout *grid = &v.grid();
    const uint64_t reads = grid->startReads();
    CHECK_EQ(grid->columns(), 3, "three tiles");
    CHECK_EQ(grid->groupCount(), 32, "all albums");
    CHECK_EQ(v.grid().startReads(), reads, "not built again");
    v.generationNumber++;
    v.layout.setLayout(grid_cases::display(v.styled, 0));
    CHECK(v.grid().groupCount() != 32, "new rows");
    v.clipWidth = 180;
    CHECK_EQ(v.grid().columns(), 1, "a new width");
    v.styled.gridTileSize = 2;
    CHECK_DOUBLE_EQ(v.grid().metrics().coverSide, 200, "new metrics");
    v.model.toggle(v, 1);
    CHECK_EQ(v.grid().openGroup(), 1, "an open album");
}

void testOpening() {
    g_context = "opening";
    Albums v;
    CHECK_EQ(v.model.openStart(), -1, "none at first");
    v.click(1);
    CHECK_EQ(v.model.openStart(), 5, "a click opens");
    CHECK_EQ(v.told, 1, "the selection is told once");
    CHECK_DOUBLE_EQ(v.top, 0, "the first row can't go further up, for a block that ends at 372");
    v.click(1);
    CHECK_EQ(v.model.openStart(), -1, "again closes");
    v.scroll(0);

    v.height = 400;
    v.click(0);
    v.model.toggle(v, 3);
    CHECK_EQ(v.model.openStart(), 15, "another one: one at a time");
    CHECK_DOUBLE_EQ(v.top, 190, "scrolled by what the block needs: 436 + 154 - 400");
    v.height = 600;
    v.scroll(700);
    v.model.toggle(v, 9);
    CHECK_DOUBLE_EQ(v.top, 546, "the tile's row stays, as a block of 154 closes above it");

    v.model.otherPlaylist();
    v.resizeDocument();
    v.scroll(100);
    v.model.toggle(v, 0);
    CHECK_DOUBLE_EQ(v.top, 100, "the first row's tile stays too");

    // A block longer than the view: no further than to the tile's row.
    FakeView w(caseOf(0));
    w.model.toggle(w, 4);
    CHECK_DOUBLE_EQ(w.grid().openBlockHeight(), 32 + 20 * 22 + 12, "20 tracks");
    CHECK_DOUBLE_EQ(w.top, 218, "the tile's row at the top");

    FakeView free(caseOf(3));
    free.inViewport = false;
    free.model.toggle(free, 1);
    CHECK_EQ(free.model.openStart(), 5, "without a viewport too");
    CHECK_DOUBLE_EQ(free.top, 0, "and nothing scrolls");
}

void testClicks() {
    g_context = "clicks";
    {
        Albums v;
        v.click(1, jl::ModPrimary);
        CHECK(v.chosen() == "5-10" && v.model.openStart() == -1, "with the primary modifier: added, not opened");
        v.click(3, jl::ModPrimary);
        CHECK(v.chosen() == "5-10,15-20", "another");
        v.click(1, jl::ModPrimary);
        CHECK(v.chosen() == "15-20", "and off again");
        v.click(0);
        v.click(2, jl::ModShift);
        CHECK(v.chosen() == "0-15" && v.model.openStart() == 0, "with shift: as far as there, not opened");
    }
    {
        Albums v;
        v.click(0);
        v.selected.selectAll();
        v.told = 0;
        const Point p = v.on(1);
        v.press(p, 0, 1);
        CHECK(v.chosen() == "0-160" && v.told == 0, "a press in a larger selection leaves it for a drag");
        v.dragging = true;
        v.release(p, 1);
        CHECK(v.chosen() == "0-160" && v.model.openStart() == 0, "a drag began");
        v.press(p, 0, 1);
        CHECK(!v.dragging, "the next press ends it");
        v.release({p.x + 3, p.y + 4}, 1);
        CHECK(v.chosen() == "0-160" && v.model.openStart() == 0, "five points away: a drag");
        v.press(p, 0, 1);
        v.release({p.x + 3, p.y + 3.9}, 1);
        CHECK(v.chosen() == "5-10" && v.model.openStart() == 5 && v.told == 1, "less is a click");
        v.selected.selectAll();
        v.scroll(0);
        v.press(v.on(0), 0, 1);
        CHECK(v.chosen() == "0-160", "on the first album too");
        v.selected.replace({});
        v.selected.add({15, 20});
        v.selected.add({30, 31});
        v.scroll(436);
        v.press(v.on(3), 0, 1);
        CHECK(v.chosen() == "15-20,30-31", "whatever else is selected, and not above the first tracks alone");
    }
    {
        Albums v;
        v.selected.replace({});
        v.selected.add({5, 10});
        v.selected.focus = 7;
        v.press(v.on(1), 0, 1);
        CHECK(v.told == 1 && v.selected.focus == 5, "an album that is all of the selection is selected by the press");
    }
    {
        Albums v;
        v.click(0);
        v.press({40, v.grid().openTracksTop() + 30 - v.top}, 0, 1);
        CHECK(!v.model.focusOnTile(v.grid(), 0), "the focus is on a row");
        v.selected.selectAll();
        v.click(1);
        CHECK(v.model.openStart() == 5 && v.model.focusOnTile(v.grid(), 5), "a click in a larger selection takes it to the tile");
    }
    {
        Albums v;
        const Point p = v.on(1);
        v.press(p, 0, 1);
        v.model.otherPlaylist();
        v.release(p, 1);
        CHECK_EQ(v.model.openStart(), -1, "another playlist came with the button down");
        v.press(p, 0, 1);
        v.moveTracks(5);
        v.release(p, 1);
        CHECK_EQ(v.model.openStart(), -1, "other tracks came");
        v.press(p, 0, 1);
        v.model.letGoOfTracks();
        v.release(p, 1);
        CHECK_EQ(v.model.openStart(), -1, "quit came");
        v.press(p, 0, 1);
        v.push(grid_cases::display(v.styled, 0), v.shift);
        v.release(p, 1);
        CHECK_EQ(v.model.openStart(), -1, "no album starts there now");
        v.press(v.on(0), 0, 1);
        v.moveTracks(v.shift);
        v.release(v.pressedAt, 1);
        CHECK_EQ(v.model.openStart(), 0, "but the same tracks do no harm");
    }
    {
        Albums v;
        const Point p = v.on(1);
        CHECK(!v.model.press(v, {.at = p, .secondary = true}) && v.taken == 0, "the secondary button is List's");
        CHECK(!v.model.press(v, {.at = {4, 4}}) && v.taken == 0, "so is a gap");
        v.click(0);
        const int before = v.taken;
        const double tracks = v.grid().openTracksTop();
        CHECK(!v.model.press(v, {.at = {40, tracks + 30}}) && v.taken == before, "and an open track");
        CHECK(!v.model.focusOnTile(v.grid(), 0), "where the focus goes to rows");
        CHECK(v.model.press(v, {.at = {40, tracks - 5}}) && v.taken == before + 1, "the open album's heading isn't");
        CHECK(v.chosen() == "0-5" && !v.model.focusOnTile(v.grid(), 0), "it selects the album, from its first row");
        v.model.release(v, 1, {}, false);
        CHECK_EQ(v.model.openStart(), 0, "and leaves it open");
        CHECK_EQ(v.selected.pressed(), -1, "with nothing to play");
        v.press(v.on(1), jl::ModPrimary, 1);
        v.model.press(v, {.at = {40, tracks - 5}});
        CHECK_EQ(v.selected.pressed(), -1, "nor from the press before it");
        const int redrawn = v.redrawn;
        v.model.press(v, {.at = v.on(1), .modifiers = jl::ModPrimary});
        CHECK_EQ(v.redrawn, redrawn + 1, "a press draws again");
        v.model.toggle(v, 1);
        CHECK_EQ(v.redrawn, redrawn + 2, "and so does an album that opens");
    }
}

void testDoubleClicks() {
    g_context = "double clicks";
    Albums v;
    const auto twice = [&](int64_t group) {
        const Point p = v.on(group);
        int64_t played = -1;
        for (const int clicks : {1, 2}) {
            v.press(p, 0, clicks);
            played = v.release(p, clicks);
        }
        return played;
    };
    CHECK_EQ(twice(4), 20, "plays the album");
    CHECK_EQ(v.model.openStart(), 20, "and leaves it open");
    CHECK_EQ(twice(4), 20, "an open one plays");
    CHECK_EQ(v.model.openStart(), 20, "and is opened again");
    // Its first click scrolled: the second one goes to the tile, not to what is under the mouse.
    v.model.toggle(v, 4);
    v.scroll(0);
    CHECK_EQ(twice(3), 15, "wherever its tile is by then");

    v.scroll(0);
    CHECK_EQ(twice(0), 0, "the first album plays");
    v.scroll(0);
    CHECK_EQ(twice(0), 0, "open too");
    CHECK_EQ(v.model.openStart(), 0, "and is opened again");
    v.model.toggle(v, 0);
    v.height = 100;
    v.click(4);
    v.press(v.on(0), 0, 2);
    CHECK_EQ(v.selected.pressed(), 20, "a second click that is elsewhere: the first one's tile");
    v.release(v.pressedAt, 2);
    v.height = 300;

    v.model.otherPlaylist();
    v.resizeDocument();
    v.scroll(0);
    const Point p = v.on(1);
    v.press(p, 0, 1);
    v.release(p, 1);
    v.moveTracks(5);
    v.scroll(0);
    const Point q = v.on(0);
    v.press(q, 0, 2);
    CHECK_EQ(v.release(q, 2), 0, "once tracks have changed, what is under the mouse");
    v.press(v.on(1), 0, 1);
    v.release(v.pressedAt, 1);
    v.press(v.on(0), jl::ModPrimary, 2);
    CHECK_EQ(v.selected.pressed(), 5, "a modified one plays the tile too");
    CHECK_EQ(v.model.openStart(), 5, "but opens nothing");
}

void testMenu() {
    g_context = "menu";
    Albums v;
    CHECK(v.model.menuPress(v, v.on(2)) == std::optional<int64_t>(10), "on the album's first track");
    CHECK(v.chosen() == "10-15" && v.told == 1, "which is selected");
    v.selected.selectAll();
    CHECK(v.model.menuPress(v, v.on(1)) == std::optional<int64_t>(5) && v.chosen() == "0-160" && v.told == 1, "a selection stays");
    v.selected.replace({});
    v.selected.add({5, 9});
    v.model.menuPress(v, v.on(1));
    CHECK(v.chosen() == "5-10", "a part of the album isn't it");
    v.model.toggle(v, 1);
    v.model.press(v, {.at = {40, v.grid().openTracksTop() - 5}});
    CHECK(!v.model.focusOnTile(v.grid(), 5), "the focus on its first row");
    v.selected.replace({});
    const int redrawn = v.redrawn;
    v.model.menuPress(v, v.on(1));
    CHECK(v.model.focusOnTile(v.grid(), 5) && v.redrawn == redrawn + 1, "goes to its tile");
    CHECK(!v.model.menuPress(v, {4, 4}), "a gap is List's");
    FakeView flat(caseOf(2));
    CHECK(!flat.model.menuPress(flat, {40, 40}), "and tracks without albums");
}

void testKeys() {
    g_context = "keys";
    Albums v;
    const auto key = [&](Key k, unsigned modifiers = 0) { return v.model.key(v, {.key = k, .modifiers = modifiers}); };
    v.selected.clickGroup({0, 5}, false, false);
    for (const Key k : {Key::Return, Key::Space, Key::Tab, Key::Character, Key::Delete}) CHECK(!key(k), "List's");
    CHECK(key(Key::Escape) && key(Key::Up, jl::ModPrimary), "nothing to close, but no one else's");
    CHECK(v.told == 0 && v.chosen() == "0-5", "and nothing happens");
    key(Key::Right);
    CHECK(v.chosen() == "5-10" && v.selected.focus == 5 && v.told == 1 && v.redrawn == 1, "right");
    key(Key::Down);
    CHECK(v.selected.focus == 20 && v.top == 136, "down, and its whole tile in view");
    key(Key::Down, jl::ModPrimary);
    CHECK(v.model.openStart() == 20 && v.selected.focus == 20 && !v.model.focusOnTile(v.grid(), 20), "opened, on its first track");
    CHECK(v.chosen() == "20-25", "with the selection as it was");
    key(Key::Down);
    CHECK(v.chosen() == "21-22", "down its tracks");
    key(Key::Down, jl::ModShift);
    CHECK(v.chosen() == "21-23", "with shift by tracks");
    key(Key::Escape);
    CHECK(v.model.openStart() == -1 && v.selected.focus == 20 && v.model.focusOnTile(v.grid(), 20), "closed, on its tile");
    CHECK(v.chosen() == "21-23", "the selection stays");
    key(Key::Left);
    CHECK(v.chosen() == "15-20", "left");
    key(Key::Right, jl::ModShift);
    CHECK(v.chosen() == "15-25" && v.selected.anchor() == 15, "with shift by albums");
    key(Key::Up, jl::ModShift);
    CHECK(v.chosen() == "5-20" && v.selected.focus == 5, "the other way too");
    v.selected.setAnchor(-1);
    key(Key::Right, jl::ModShift);
    CHECK(v.chosen() == "10-15", "one album with nothing to start from");
    key(Key::End);
    CHECK_EQ(v.selected.focus, 155, "the last");
    key(Key::Home);
    CHECK_EQ(v.selected.focus, 0, "the first");
    v.selected.setAnchor(160);
    key(Key::Right, jl::ModShift);
    CHECK(v.chosen() == "5-10", "an anchor past the end");
    v.selected.setAnchor(150);
    v.selected.keepAnchorIfTrackIsAt([](int64_t) { return PressedTrackPtr(); });
    v.selected.focus = 5;
    key(Key::Right, jl::ModShift);
    CHECK(v.chosen() == "5-15", "from the focus once an edit took the anchor");
    // Opening and closing with Shift extend nothing: the anchor an edit took is still to be found at the focus they leave.
    const auto extendedAfter = [&](Key k, unsigned modifiers, bool open) {
        v.model.otherPlaylist();
        v.resizeDocument();
        if (open) v.model.toggle(v, 1);
        v.selected.setAnchor(150);
        v.selected.keepAnchorIfTrackIsAt([](int64_t) { return PressedTrackPtr(); });
        v.selected.focus = 8;
        CHECK(key(k, modifiers | jl::ModShift) && v.selected.focus == 5, "goes to the album's first track");
        CHECK_EQ(v.model.openStart(), open ? -1 : 5, "closed or opened");
        v.selected.select(30, true);
        return v.chosen();
    };
    CHECK(extendedAfter(Key::Escape, 0, true) == "5-31", "Shift+Escape leaves the anchor to the next extend");
    CHECK(extendedAfter(Key::Up, jl::ModPrimary, true) == "5-31", "the closing key too");
    CHECK(extendedAfter(Key::Down, jl::ModPrimary, false) == "5-31", "and the opening one");
    v.selected.clickGroup({0, 5}, false, false);
    key(Key::Home);
    const int told = v.told;
    CHECK(key(Key::Left) && v.told == told, "nowhere to go");
    FakeView flat(caseOf(2));
    CHECK(!flat.model.key(flat, {.key = Key::Down}), "List's without albums");
}

void testEstimated() {
    g_context = "estimated albums";
    FakeView v(caseOf(1));
    const auto detected = (int64_t)v.layout.detectedGroups.begin;
    CHECK(detected > 0, "the first are");
    const Point first = jlRect(v.grid().coverRect(0)).centre();
    v.selected.clickGroup({40, 41}, false, false);
    CHECK(v.model.press(v, {.at = first}) && v.taken == 1, "a press isn't List's");
    CHECK(v.chosen() == "40-41" && v.selected.pressed() == -1 && v.told == 0, "and does nothing");
    v.model.release(v, 1, {}, false);
    CHECK_EQ(v.model.openStart(), -1, "nor its release");
    CHECK(!v.model.menuPress(v, first), "no menu of it");
    const int64_t focus = v.selected.focus;
    CHECK(v.model.key(v, {.key = Key::Left}) && v.selected.focus < focus && v.chosen() == "40-41", "a key moves the focus alone");
    CHECK(v.model.key(v, {.key = Key::Left, .modifiers = jl::ModShift}) && v.chosen() == "40-41", "with shift too");
    v.selected.setAnchor(0);
    v.selected.focus = v.grid().groupStart(detected);
    v.model.key(v, {.key = Key::Right, .modifiers = jl::ModShift});
    CHECK(v.chosen() == "40-" + std::to_string(v.grid().groupEnd(detected + 1)), "from an estimated one: from the nearest that isn't");
    const int64_t last = v.grid().detectedEnd() - 1;
    v.selected.setAnchor(159);
    v.selected.focus = v.grid().groupStart(last);
    v.model.key(v, {.key = Key::Left, .modifiers = jl::ModShift});
    CHECK(last < v.grid().groupCount() - 1 &&
              v.chosen() == std::to_string(v.grid().groupStart(last - 1)) + "-" + std::to_string(v.grid().groupEnd(last)),
          "after them too");
}

void testFocus() {
    g_context = "focus";
    Albums v;
    CHECK(v.model.focusOnTile(v.grid(), 0) && v.model.focusOnTile(v.grid(), 7), "on tiles with none open");
    v.click(1);
    CHECK(v.model.focusOnTile(v.grid(), 5), "the open one's tile was clicked");
    CHECK(!v.model.focusOnTile(v.grid(), 6), "its other tracks have rows");
    CHECK(v.model.focusOnTile(v.grid(), 10) && v.model.focusOnTile(v.grid(), -1) && v.model.focusOnTile(v.grid(), 160), "others have none");
}

void testRowsChange() {
    g_context = "new rows";
    Albums v;
    v.click(1);
    v.push(grid_cases::display(v.styled, 3), 0);
    CHECK_EQ(v.model.openStart(), 5, "the same: stays open");
    v.scroll(0);
    v.model.toggle(v, 0);
    v.push(grid_cases::display(v.styled, 3), 0);
    CHECK_EQ(v.model.openStart(), 0, "the first album too");
    v.model.toggle(v, 1);
    v.push(grid_cases::display(v.styled, 0), 0);
    CHECK_EQ(v.model.openStart(), -1, "no album at its track");
    v.push(grid_cases::display(v.styled, 3), 0);
    CHECK_EQ(v.model.openStart(), -1, "and it doesn't come back");
    v.scroll(0);
    v.click(1);
    v.push(grid_cases::display(v.styled, 3), 5);
    CHECK_EQ(v.model.openStart(), -1, "another album is there");
    v.scroll(0);
    v.unknown = {5};
    v.click(1);
    CHECK_EQ(v.model.openStart(), 5, "one of tracks no one knows");
    v.push(grid_cases::display(v.styled, 3), 5);
    CHECK_EQ(v.model.openStart(), -1, "closes at the next change");
    v.unknown = {};
    v.scroll(0);
    v.click(1);
    v.model.letGoOfTracks();
    CHECK_EQ(v.model.openStart(), 5, "at quit it stays");
    v.push(grid_cases::display(v.styled, 3), 5);
    CHECK_EQ(v.model.openStart(), -1, "until the rows change");
    v.scroll(0);
    v.click(1);
    v.model.otherPlaylist();
    CHECK_EQ(v.model.openStart(), -1, "another playlist");
    // An album that is only estimated by now.
    FakeView w(caseOf(0));
    const int64_t start = w.grid().groupStart(2);
    w.model.toggle(w, 2);
    DisplayLayout display = grid_cases::display(w.styled, 0);
    display.detectedGroups = {3, display.detectedGroups.end};
    w.take(display);
    CHECK(start > 0 && w.model.openStart() == -1, "isn't open");
}

// What was let go of isn't asked for again.
void testTracksAsked() {
    g_context = "tracks asked for";
    Albums v;
    v.model.toggle(v, 1);
    v.asked = 0;
    v.model.rowsChanged(v);
    CHECK(v.asked == 1 && v.model.openStart() == 5, "one, to know the open album by");
    v.model.letGoOfTracks();
    v.asked = 0;
    v.model.rowsChanged(v);
    CHECK(v.asked == 0 && v.model.openStart() == -1, "none after quit, and the album closes");

    v.scrollToItem(37, 30);
    v.asked = 0;
    v.model.tracksMayHaveChanged(v);
    CHECK_EQ(v.asked, 1, "one for the anchor");
    v.unknown = {37};
    v.scrollToItem(37, 30);
    v.asked = 0;
    v.model.tracksMayHaveChanged(v);
    CHECK_EQ(v.asked, 0, "none for an anchor whose track no one knew");
}

void testAnchor() {
    g_context = "anchor";
    Albums v;
    const auto anchor = [&] {
        const auto a = v.model.anchor(v);
        return a ? std::to_string(a->index) + " " + text(a->offset) : std::string("none");
    };
    CHECK(anchor() == "0 0", "the top");
    v.scrollToItem(0, 30);
    CHECK(anchor() == "0 30", "the first item");
    v.model.letGoOfTracks();
    v.scroll(100);
    CHECK(anchor() == "15 -118", "the first item that starts in view");
    v.scrollToItem(37, 30);
    CHECK_DOUBLE_EQ(v.top, 466, "30 below its row of tiles");
    CHECK(anchor() == "37 30", "as it was asked for");
    v.height = 900;
    v.model.toggle(v, 9);
    CHECK(anchor() == "37 30", "an album that opens below changes nothing");
    v.model.toggle(v, 0);
    CHECK(anchor() != "37 30", "one above does");
    v.model.otherPlaylist();
    v.resizeDocument();
    v.scrollToItem(37, 30);
    v.model.toggle(v, 9);
    // Without the width calls: the anchor is one of another width while album 10 opens.
    v.clipWidth = 610;
    v.model.toggle(v, 10);
    v.clipWidth = 600;
    CHECK(anchor() == "45 -188", "one that didn't hold isn't taken up again");
    v.height = 300;
    v.model.otherPlaylist();
    v.resizeDocument();
    v.scrollToItem(37, 30);
    v.scroll(467);
    CHECK(anchor() == "45 -187", "a scroll");
    v.scroll(466);
    CHECK(anchor() == "37 30", "and back");
    v.styled.gridTileSize = 0;
    CHECK(anchor() != "37 30", "other tiles");
    v.styled.gridTileSize = 1;
    v.moveTracks(0);
    CHECK(anchor() == "37 30", "a change that leaves its track");
    v.moveTracks(5);
    CHECK(anchor() == "45 -188", "one that doesn't");
    v.scrollToItem(37, 30);
    v.model.letGoOfTracks();
    CHECK(anchor() == "45 -188", "quit");
    v.height = 0;
    CHECK(anchor() == "none", "a view with no height");
    v.height = 300;
    v.inViewport = false;
    CHECK(anchor() == "none", "or no viewport");
    v.model.anchorApplied(v, 3, 0);
    v.inViewport = true;
    v.take(deriveDisplayLayout(flatLayout(0), displayPolicy(v.styled), 0));
    CHECK(anchor() == "none", "or no tracks");
}

void testWidth() {
    g_context = "width";
    Albums v;
    v.scroll(450);
    v.resize(420);
    CHECK_EQ(v.grid().columns(), 2, "two columns now");
    CHECK_DOUBLE_EQ(v.top, 872 - 204, "album 9 was 204 under the top, and still is");
    v.resize(600);
    CHECK_DOUBLE_EQ(v.top, 450, "and back to where it was");

    Albums same;
    same.scrollToItem(37, 30);
    same.resize(610);
    CHECK_DOUBLE_EQ(same.top, 466, "the same columns: no scroll");
    CHECK_EQ(same.model.anchor(same)->index, 37, "and the anchor holds");

    same.scroll(0);
    same.resize(605);
    same.scroll(466);
    CHECK(same.model.anchor(same)->index != 37, "but not one of another place");

    Albums first;
    first.scrollToItem(0, 30);
    first.resize(420);
    CHECK_DOUBLE_EQ(first.model.anchor(first)->offset, 30, "at the first item");

    Albums unbuilt;
    unbuilt.scroll(450);
    unbuilt.generationNumber++;
    unbuilt.resize(420);
    CHECK_DOUBLE_EQ(unbuilt.top, 450, "with other rows by then there is nothing to go by");

    // GridViewModel.h: nothing may ask for the layout between the new width and widthWillChange.
    Albums asked;
    asked.scroll(450);
    asked.clipWidth = 420;
    asked.grid();
    asked.model.widthWillChange(asked);
    asked.resizeDocument();
    asked.model.widthChanged(asked);
    CHECK_DOUBLE_EQ(asked.top, 450, "asked for too early, the place is lost");

    // A scroll bar that comes changes the width inside the change.
    Albums nested;
    nested.scroll(450);
    nested.clipWidth = 420;
    nested.model.widthWillChange(nested);
    CHECK(nested.model.widthChanging(), "under way");
    nested.clipWidth = 405;
    nested.model.widthWillChange(nested);
    nested.resizeDocument();
    nested.model.widthChanged(nested);
    CHECK(nested.model.widthChanging() && nested.top == 450, "the inner one's end scrolls nothing");
    nested.model.widthChanged(nested);
    CHECK(!nested.model.widthChanging() && nested.top == 668, "the outer one's does");
    nested.model.widthChanged(nested);
    CHECK(!nested.model.widthChanging(), "one too many");

    Albums other;
    other.scroll(450);
    other.clipWidth = 420;
    other.model.widthWillChange(other);
    other.model.dropWidthAnchor();
    other.resizeDocument();
    other.model.widthChanged(other);
    CHECK_DOUBLE_EQ(other.top, 450, "another style by then");

    Albums shorter;
    shorter.scroll(450);
    shorter.clipWidth = 420;
    shorter.model.widthWillChange(shorter);
    shorter.take(deriveDisplayLayout(list_cases::groups(44, 0, 44), displayPolicy(shorter.styled), 0));
    const double top = shorter.top;
    shorter.model.widthChanged(shorter);
    CHECK_DOUBLE_EQ(shorter.top, top, "the item has gone meanwhile");
}

void testDrag() {
    g_context = "drag";
    Albums v;
    CHECK(v.model.caret().empty() && v.model.caretArea().empty(), "no caret before");
    const Rect second = jlRect(v.grid().tileRect(1));
    CHECK_EQ(v.model.drag(v, {second.x + 5, 50}, 1, false), 5, "before the album");
    CHECK(v.marks.empty(), "nothing on screen to move");
    const Rect before = v.model.caretArea();
    CHECK(before == v.model.caret().inset(-1, -1), "a point around it");
    CHECK_EQ(v.model.drag(v, {second.x + 6, 60}, 1, true), 5, "the same place");
    CHECK(v.marks.empty(), "again nothing");
    // Before album 3: at the end of its row and at the start of the next.
    const Rect third = jlRect(v.grid().tileRect(2)), fourth = jlRect(v.grid().tileRect(3));
    CHECK_EQ(v.model.drag(v, {third.right() - 5, 50}, 1, true), 15, "after the last of a row");
    CHECK(v.marks.size() == 2 && v.marks[0] == before && v.marks[1] == v.model.caretArea(), "where it was and where it is");
    v.marks.clear();
    CHECK_EQ(v.model.drag(v, {fourth.x + 5, fourth.y + 30}, 1, true), 15, "before the first of the next");
    CHECK_EQ(v.marks.size(), 2, "one row, but another place");
}

}  // namespace

int main() {
    g_context = "fixture";
    fixture::checkLines("grid-view.txt", grid_cases::lines([](const grid_cases::Case &c) { return std::make_unique<FakeView>(c); }));
    testSizes();
    testLayout();
    testOpening();
    testClicks();
    testDoubleClicks();
    testMenu();
    testKeys();
    testEstimated();
    testFocus();
    testRowsChange();
    testTracksAsked();
    testAnchor();
    testWidth();
    testDrag();
    TEST_MAIN_END();
}
