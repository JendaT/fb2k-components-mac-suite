//
//  GridViewCases.h
//  foo_simplaylist_mac
//
//  Long runs of clicks, keys, scrolls, widths, pushes, drags and draws in the Grid style, with what the view shows after
//  each, as lines for fixtures/grid-view.txt. Whoever answers does the steps, the lines are written here.
//

#pragma once

#include "ListGeometryCases.h"
#include "common/Collections.h"
#include "common/Input.h"

namespace grid_cases {

using namespace jl::simplaylist;
using list_cases::text;

constexpr int64_t kItems = 160;
constexpr double kViewHeight = 300, kRowHeight = 22;

struct Case {
    std::string name;
    SimPlaylistSettings settings;  // styled
    DisplayLayout display;
    double width = 0, scale = 1;
};

// Fonts differ from system to system: every case has this line's height for its captions.
constexpr double captionLine(int64_t displaySize) { return displaySize == 0 ? 15 : displaySize == 2 ? 19 : 16; }

struct State {
    double top = 0, height = 0;
    int64_t open = -1, focus = -1, anchor = -1;
    std::vector<jl::IndexSet::Range> selected;
    bool anchored = false;
    int64_t anchorIndex = -1;
    double anchorOffset = 0;
};

struct Draw {
    IndexRange groups, rows;       // whose decorations are asked for, empty for none
    std::vector<jl::Rect> covers;  // without an image, detected ones
    std::vector<int64_t> tracks;   // the open album's rows, or with no groups all of them
    std::vector<jl::Rect> washes;
    IndexRange wanted, visible;    // the groups whose covers are asked for
};

struct Drop {
    int64_t row = -1;
    std::vector<jl::Rect> redraws;
};

struct View {
    virtual ~View() = default;
    virtual void resize(double width) = 0;
    virtual void scroll(double top) = 0;
    virtual void settings(const SimPlaylistSettings &settings) = 0;
    virtual void scrollToItem(int64_t index, double offset) = 0;
    // As a push does it: captures the anchor, takes the groups, applies the anchor. shift: where every track moved to.
    virtual void push(const DisplayLayout &display, int64_t shift) = 0;
    virtual void press(jl::Point at, unsigned modifiers, int clicks) = 0;                 // at in the viewport
    virtual int64_t release(jl::Point at, int clicks) = 0;                                // the track played, -1 for none
    virtual int64_t rightPress(jl::Point at) = 0;                                         // the track of the menu, -1 for none
    virtual void key(jl::Key key, unsigned modifiers) = 0;
    virtual Drop drag(jl::Point at) = 0;
    virtual void dragEnds() = 0;
    virtual Draw draw(const jl::Rect &dirty) = 0;
    virtual State state() = 0;
};

class Random {
public:
    explicit Random(uint32_t seed) : state_(seed) {}
    int upTo(int n) {
        state_ = state_ * 1103515245u + 12345u;
        return (int)((state_ >> 16) % (uint32_t)n);
    }

private:
    uint32_t state_;
};

inline DisplayLayout display(const SimPlaylistSettings &styled, int kind) {
    SimPlaylistSettings s = styled;
    if (kind == 1) return deriveDisplayLayout(list_cases::groups(kItems, 40, 120), displayPolicy(s), 8);
    if (kind == 2) return deriveDisplayLayout(flatLayout(kItems), displayPolicy(s), 0);
    if (kind == 3) {
        std::vector<int64_t> starts;
        std::vector<std::string> headers;
        for (int64_t at = 0; at < kItems; at += 5) {
            starts.push_back(at);
            headers.push_back("Album " + std::to_string(at));
        }
        return deriveDisplayLayout(makeGroupLayout(kItems, kItems, starts, headers, {}, {}), displayPolicy(s), 0);
    }
    return deriveDisplayLayout(list_cases::groups(kItems, 0, kItems), displayPolicy(s), 0);
}

inline std::vector<Case> cases() {
    std::vector<Case> out;
    constexpr int kKinds[] = {0, 3, 1, 0, 3, 2, 1, 3};
    constexpr double kWidths[] = {400, 600, 700, 330.5, 180}, kScales[] = {1, 2, 1.5};
    for (int n = 0; n < 8; n++) {
        Case c;
        SimPlaylistSettings s;
        s.displayStyle = kDisplayStyleGrid;
        s.gridTileSize = n % 3;
        s.displaySize = n / 2 % 3;
        s.rowHeight = kRowHeight;
        s.albumColors = n % 2 == 1;
        c.settings = styledViewSettings(s);
        c.display = display(c.settings, kKinds[n]);
        c.width = kWidths[n % 5];
        c.scale = kScales[n % 3];
        c.name = "case " + std::to_string(n) + " tiles " + std::to_string(s.gridTileSize) + " size " + std::to_string(s.displaySize) +
                 (s.albumColors ? " colours" : "") + " width " + text(c.width) + " scale " + text(c.scale);
        out.push_back(c);
    }
    return out;
}

inline std::string text(const std::vector<jl::IndexSet::Range> &ranges) {
    std::string out;
    for (const auto &r : ranges) out += (out.empty() ? "" : ",") + std::to_string(r.begin) + "-" + std::to_string(r.end);
    return out.empty() ? "none" : out;
}
inline std::string text(const std::vector<jl::Rect> &rects) {
    std::string out = std::to_string(rects.size());
    if (!rects.empty()) out += " " + text(rects.front());
    if (rects.size() > 1) out += " " + text(rects.back());
    return out;
}

// make gives the case's view, as a pointer.
template <class Make>
std::vector<std::string> lines(Make make) {
    using jl::Key;
    constexpr struct {
        const char *name;
        Key key;
        unsigned modifiers;
    } kKeys[] = {{"left", Key::Left, 0},       {"right", Key::Right, 0},          {"up", Key::Up, 0},
                 {"down", Key::Down, 0},       {"page down", Key::PageDown, 0},   {"page up", Key::PageUp, 0},
                 {"home", Key::Home, 0},       {"end", Key::End, 0},              {"escape", Key::Escape, 0},
                 {"close", Key::Up, jl::ModPrimary}, {"open", Key::Down, jl::ModPrimary}, {"open", Key::Down, jl::ModPrimary},
                 {"shift right", Key::Right, jl::ModShift}, {"shift down", Key::Down, jl::ModShift}};
    constexpr double kWidths[] = {400, 600, 700, 330.5, 180, 420};
    std::vector<std::string> out;
    for (const Case &c : cases()) {
        const auto view = make(c);
        SimPlaylistSettings settings = c.settings;
        Random random((uint32_t)out.size() * 7919u + 17u);
        double width = c.width;
        int64_t shift = 0;
        const auto add = [&](const std::string &step) {
            const State s = view->state();
            out.push_back("  " + step + ": top " + text(s.top) + " of " + text(s.height) + " open " + std::to_string(s.open) + " focus " +
                          std::to_string(s.focus) + " from " + std::to_string(s.anchor) + " selected " + text(s.selected) + " anchor " +
                          (s.anchored ? std::to_string(s.anchorIndex) + " " + text(s.anchorOffset) : "none"));
        };
        const auto point = [&] { return jl::Point{(double)random.upTo((int)width), (double)random.upTo((int)kViewHeight)}; };
        const auto at = [](jl::Point p) { return " " + text(p.x) + "," + text(p.y); };
        out.push_back(c.name);
        add("shown");
        for (int step = 0; step < 48; step++) {
            const int what = random.upTo(32);
            if (what < 9) {
                const jl::Point p = point();
                const unsigned modifiers = what < 6 ? 0 : what == 6 ? jl::ModPrimary : jl::ModShift;
                view->press(p, modifiers, 1);
                view->release(p, 1);
                add(std::string(what < 6 ? "click" : what == 6 ? "command click" : "shift click") + at(p));
            } else if (what < 11) {
                const jl::Point p = point();
                for (const int clicks : {1, 2}) {
                    view->press(p, 0, clicks);
                    const int64_t played = view->release(p, clicks);
                    if (clicks == 2) add("double click" + at(p) + " plays " + std::to_string(played));
                }
            } else if (what < 12) {
                const jl::Point p = point(), to = {p.x + 3, p.y + 4};
                view->press(p, 0, 1);
                view->release(to, 1);
                add("drag" + at(p));
            } else if (what < 13) {
                const jl::Point p = point();
                const int64_t track = view->rightPress(p);
                add("right click" + at(p) + " on " + std::to_string(track));
            } else if (what < 21) {
                const auto &key = kKeys[random.upTo((int)std::size(kKeys))];
                view->key(key.key, key.modifiers);
                add(key.name);
            } else if (what < 23) {
                const double y = random.upTo(4000) / 2.0;
                view->scroll(y);
                add("scroll " + text(y));
            } else if (what < 25) {
                width = kWidths[random.upTo((int)std::size(kWidths))];
                view->resize(width);
                add("width " + text(width));
            } else if (what < 26) {
                settings.gridTileSize = random.upTo(3);
                view->settings(settings);
                add("tiles " + std::to_string(settings.gridTileSize));
            } else if (what < 27) {
                const int64_t index = random.upTo((int)kItems);
                const double offset = -random.upTo(90);
                view->scrollToItem(index, offset);
                add("to " + std::to_string(index) + " " + text(offset));
            } else if (what < 28) {
                const int kind = random.upTo(4), by = random.upTo(3) == 0 ? 5 : 0;
                shift += by;
                view->push(display(settings, kind), shift);
                add("groups " + std::to_string(kind) + " shift " + std::to_string(shift));
            } else if (what < 30) {
                std::string line = "    drops";
                for (int i = 0; i < 3; i++) {
                    const Drop d = view->drag(point());
                    line += " " + std::to_string(d.row) + " redraws " + text(d.redraws);
                }
                view->dragEnds();
                out.push_back(line);
            } else {
                const double top = view->state().top + random.upTo(500) - 100;
                const jl::Rect dirty{0, std::max(top, 0.0), width, 20.0 + random.upTo(300)};
                const Draw d = view->draw(dirty);
                out.push_back("    draws " + text(dirty) + " groups " + text(d.groups) + " rows " + text(d.rows) + " covers " + text(d.covers) +
                              " tracks " + (d.tracks.empty() ? "none" : std::to_string(d.tracks.front()) + "-" + std::to_string(d.tracks.back() + 1)) +
                              " washes " + text(d.washes) + " wanted " + text(d.wanted) + " " + text(d.visible));
            }
        }
    }
    return out;
}

}  // namespace grid_cases
