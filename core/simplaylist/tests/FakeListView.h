//
//  FakeListView.h
//  foo_simplaylist_mac
//
//  A list 400 wide in a viewport of 100, rows of 10 and headings of 20, for the tests of its input. Everything the input
//  calls goes into heard, in order.
//
//  Ten tracks: a group of three, one of five, and two that aren't detected, with an empty row after the first group.
//

#pragma once

#include "TestHarness.h"
#include "simplaylist/LinkSession.h"
#include "simplaylist/ListGeometry.h"

#include <map>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace fake_list {

using namespace jl::simplaylist;
using BrowserLinks::LinkKind;
using jl::Point;
using jl::Rect;

struct Track final : PressedTrack {
    explicit Track(int64_t n) : number(n) {}
    bool same(const PressedTrack &other) const override { return number == static_cast<const Track &>(other).number; }
    int64_t number;
};

struct View : LinkHost {
    LayoutModel layout;
    SelectionModel selected{layout};
    std::string heard;

    DisplayStyle displayStyle = kDisplayStyleList;
    double groupWidth = 0;
    std::set<std::string> answersNo = {"field", "source", "browser", "locked"};
    int64_t shift = 0;           // the tracks have moved by this many
    bool redrawsHeard = false;

    // The links' and the tags'.
    bool offered = true, browser = true, live = true, covered = false, isDragging = false, buttons = false, queued = false;
    TagEdit::LinkClick clicks = TagEdit::LinkClick::Open;
    double scrolled = 0;         // the document's top is this far over the window's
    Point mouse{-1, -1};
    columns::Columns columnList;
    std::map<std::pair<int64_t, int>, std::string> texts;  // drawn 6 points a byte; "" for the others
    std::map<int64_t, std::vector<std::string>> genres;
    std::map<int64_t, LinkKind> headings;                  // by a group's first track
    bool rechecks = false, watching = false;
    double timer = -1;
    Rect overlay;                                          // a note's paper, over the rows
    std::vector<Rect> marks;
    std::function<void()> whileAsked;                      // runs inside inputQueued

    View() {
        DisplayLayout display;
        display.itemCount = 10;
        display.groupStarts = std::vector<int64_t>{0, 3, 8};
        display.groupHeaders = std::vector<std::string>{"One", "Two", ""};
        display.groupPaddingRows = std::vector<int64_t>{1, 0, 0};
        display.subgroupCountPerGroup = std::vector<int64_t>{0, 0, 0};
        display.detectedGroups = {0, 2};
        take(display);
    }
    void take(const DisplayLayout &display) {
        layout.rowHeight = 10;
        layout.headerHeight = 20;
        layout.setLayout(display);
        layout.rebuildPaddingCache();
        layout.rebuildSubgroupRowCache();
    }
    void flat(int64_t items) {
        DisplayLayout display;
        display.itemCount = (size_t)items;
        take(display);
    }
    void say(const std::string &what) { heard += (heard.empty() ? "" : " ") + what; }
    std::string take() { return std::exchange(heard, {}); }
    bool ask(const std::string &what, const std::string &name) {
        say(what);
        return !answersNo.contains(name);
    }
    std::string selection_() const {
        std::string out = std::to_string(selected.focus) + ":";
        for (int64_t i = 0; i < layout.itemCount; i++) {
            if (selected.selected().contains(i)) out += std::to_string(i);
        }
        return out;
    }
    Point inRow(int64_t index, double x) const { return {x, rowBox(layout.rowForPlaylistIndex(index)).y + 5}; }
    Point inHeading(int64_t group, double x) const { return {x, rowBox(layout.rowForGroupHeader(group)).y + 5}; }

    // --- SelectionHost ---
    const LayoutModel &rows() const override { return layout; }
    PressedTrackPtr trackAt(int64_t index) const override { return std::make_shared<Track>(index + shift); }
    const SelectionModel &selection() const override { return selected; }
    void changeSelection(const std::function<void(SelectionModel &)> &change) override { change(selected); }
    void selectionChanged() override { say("select@" + selection_()); }
    void reveal(const Rect &item) override { say("reveal" + std::to_string((int)item.y)); }
    void redraw() override {
        if (redrawsHeard) say("redraw");
    }
    void redraw(const Rect &area) override { marks.push_back(area); }

    // --- ListHost ---
    DisplayStyle style() const override { return displayStyle; }
    double groupColumn() const override { return groupWidth; }
    double visibleHeight() const override { return 39; }
    int64_t rowAt(Point at) const override { return at.y < 0 || at.y >= layout.totalContentHeight() ? -1 : layout.rowAtY(at.y); }
    Rect rowBox(int64_t row) const override { return {0, layout.yOffsetForRow(row), 400, layout.heightForRow(row)}; }
    void activate(int64_t index) override { say("activate:" + std::to_string(index)); }
    void playPause() override { say("playPause"); }
    void queueSelected() override { say("queue"); }
    void removeSelected() override { say("remove"); }
    bool takesDelete(const jl::KeyInput &) override { return ask("delete?", "locked"); }
    bool showInBrowser(int64_t focus) override { return ask("browser?" + std::to_string(focus), "browser"); }
    bool showSource(int step) override { return ask("source" + std::to_string(step), "source"); }
    bool upToField() override { return ask("field?", "field"); }
    void resizeGroupColumn(double width) override {
        say("width:" + std::to_string((int)width));
        groupWidth = width;
    }

    // --- TextHost: columns of 100 from the group column on ---
    jl::Size documentSize() const override { return {400, layout.totalContentHeight()}; }
    columns::Columns shownColumns() const override { return columnList; }
    int64_t columnAt(Point at, int64_t) const override {
        const double first = groupWidth + (displayStyle == kDisplayStyleRows ? 200 : 0);
        if (at.x < first) return -1;
        const int64_t column = (int64_t)((at.x - first) / 100);
        return column < (int64_t)columnList.size() ? column : -1;
    }
    TextCellPlace textAt(const TextPlace &place) const override {
        const int64_t row = layout.rowForPlaylistIndex(place.index);
        if (row < 0) return {};
        const double first = groupWidth + (displayStyle == kDisplayStyleRows ? 200 : 0);
        TextCellPlace out;
        out.cell = {place.place < 0 ? 0 : first + 100.0 * place.place, rowBox(row).y, place.place < 0 ? 200.0 : 100.0, 10};
        // The two lines of Rows share its height.
        if (place.place == BrowserLinks::kTitleLinePlace || place.place == BrowserLinks::kArtistLinePlace) out.cell.h = 5;
        if (place.place == BrowserLinks::kArtistLinePlace) out.cell.y += 5;
        const auto text = texts.find({place.index, place.place});
        if (text == texts.end()) return out;
        out.value = text->second;
        out.text = {out.cell.x, out.cell.y, 6.0 * (double)text->second.size(), out.cell.h};
        return out;
    }
    void askForTag(const std::string &id, const std::string &pattern, int64_t index, uint64_t serial) override {
        say("tag " + id + " " + pattern + " of " + std::to_string(index));
        lastSerial = serial;
    }
    uint64_t lastSerial = 0;

    // --- LinkHost ---
    bool linksOffered() const override { return offered; }
    bool showsBrowser() const override { return browser; }
    TagEdit::LinkClick linkClick() const override { return clicks; }
    bool dragging() const override { return isDragging; }
    uint64_t generation() const override { return generationNumber; }
    uint64_t generationNumber = 1;
    Point toDocument(Point inWindow) const override { return {inWindow.x, inWindow.y + scrolled}; }
    bool isHitAt(Point) const override { return !covered; }
    Point mouseNow(Point last) const override { return mouse.x < 0 ? last : mouse; }
    std::vector<Rect> partsAt(const TextPlace &place, const std::string &, const std::vector<jl::text::Match> &parts) const override {
        const Rect text = textAt(place).text;
        std::vector<Rect> out;
        for (const jl::text::Match &part : parts) out.push_back({text.x + 6.0 * (double)part.at, text.y, 6.0 * (double)part.length, text.h});
        return out;
    }
    bool isUnderNote(Point at) const override { return overlay.contains(at); }
    Rect headingBox(int64_t group) const override {
        const Rect row = rowBox(layout.rowForGroupHeader(group));
        return {row.x + 10, row.y, 60, row.h};
    }
    bool linksLive() override { return live; }
    std::string linkKey(LinkKind kind, int64_t index) override {
        say("key" + std::to_string(index));
        return kind == LinkKind::Artist ? "artist" : "x";
    }
    std::vector<std::string> linkValues(LinkKind, int64_t index) override {
        say("values" + std::to_string(index));
        return genres[index];
    }
    LinkKind headingLink(IndexRange tracks) override {
        say("heading" + std::to_string(tracks.begin) + "-" + std::to_string(tracks.end));
        return headings[(int64_t)tracks.begin];
    }
    void navigate(const BrowserLinks::Link &link) override {
        say("go " + std::to_string((int)link.kind) + " " + std::to_string(link.index) + (link.value.empty() ? "" : " " + link.value));
    }
    void showHand(bool hand) override { say(hand ? "hand" : "arrow"); }
    void recheckNextTurn() override { rechecks = true; }
    double doubleClickTime() const override { return 0.5; }
    void startTimer(double seconds) override { timer = seconds; }
    void stopTimer() override { timer = -1; }
    void watchInput(bool on) override { watching = on; }
    bool buttonsDown() override { return buttons; }
    bool inputQueued() override {
        if (whileAsked) whileAsked();
        return queued;
    }
};

inline columns::ColumnPtr column(const char *id, const char *pattern) {
    auto out = std::make_shared<columns::Column>(id, pattern, 100, columns::Alignment::Left);
    out->setId(id);
    return out;
}

inline bool heardIs(View &view, const std::string &expected, const char *file, int line) {
    g_checks++;
    const std::string heard = view.take();
    if (heard == expected) return true;
    FAIL_AT(file, line, "heard \"%s\", not \"%s\"", heard.c_str(), expected.c_str());
    return false;
}

}  // namespace fake_list

#define HEARD(view, expected) fake_list::heardIs(view, expected, __FILE__, __LINE__)
