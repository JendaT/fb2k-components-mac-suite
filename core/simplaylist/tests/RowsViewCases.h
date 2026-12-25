//
//  RowsViewCases.h
//  foo_simplaylist_mac
//
//  What the Rows style draws and asks for, over headers, sizes, scales, widths and columns, as lines for
//  fixtures/rows-view.txt. Whoever answers for a case gives numbers, the lines are written here. No heights of texts: those are
//  the system's fonts'.
//

#pragma once

#include "ListGeometryCases.h"
#include "simplaylist/Columns.h"

namespace rows_cases {

using namespace jl::simplaylist;
using list_cases::text;

constexpr double kViewHeight = 300;

struct Case {
    std::string name;
    SimPlaylistSettings settings;  // styled
    DisplayLayout display;
    columns::Columns columns;      // never Duration alone, whose slot is as wide as its text
    double width = 0, scale = 1;
    bool icons = false;            // a provider of row icons is there
};

struct Across {
    double x = 0, w = 0;
};

struct GroupAnswer {
    double headingLeft = -1;       // -1 with no heading
    std::optional<jl::Rect> wash, washCover;
};

struct DrawAnswer {
    IndexRange prepared;           // the rows whose decorations are asked for
    int64_t texts = 0, firstText = -1;
    int64_t textsBesideCovers = 0; // in a draw no wider than the covers' column
    std::vector<jl::Rect> covers;
    IndexRange wanted, visible;
    jl::Rect redraw, redrawWithColors;
    std::vector<jl::Rect> outside, outsideWithColors;
};

struct Answers {
    virtual ~Answers() = default;
    virtual double contentHeight() = 0;
    virtual int coverPixels() = 0;
    virtual Across title(int64_t index) = 0;
    virtual Across column(int64_t index, size_t column) = 0;   // no width for one that is left out
    virtual int64_t columnAt(int64_t index, double x) = 0;
    virtual GroupAnswer group(int64_t group) = 0;
    virtual DrawAnswer at(double y) = 0;
};

inline std::vector<Case> cases() {
    std::vector<Case> out;
    const GroupLayout whole = list_cases::groups(44, 0, 44), window = list_cases::groups(300, 100, 160), flat = flatLayout(44);
    constexpr double kWidths[] = {520, 340, 230.5, 120}, kScales[] = {1, 2, 1.5};
    size_t n = 0;
    const auto add = [&](const char *name, const GroupLayout &raw, size_t estimated) {
        Case c;
        SimPlaylistSettings s;
        s.displayStyle = kDisplayStyleRows;
        s.displaySize = (int64_t)(n % 3);
        s.rowsGroupHeaders = n % 2 == 0;
        c.display = deriveDisplayLayout(raw, displayPolicy(s), estimated);
        c.settings = styledViewSettings(s);
        c.width = kWidths[n % 4];
        c.scale = kScales[n / 2 % 3];
        c.icons = n % 5 >= 3;
        const size_t count = 1 + n % 3;
        for (size_t i = 0; i < count; i++) {
            const double width = std::array<double, 3>{60, 450, 12.5}[(n + i) % 3];
            c.columns.push_back(std::make_shared<columns::Column>("C", "%c%", width, columns::Alignment::Left));
        }
        c.name = std::string(name) + " " + std::to_string(n) + " size " + std::to_string(s.displaySize) + (s.rowsGroupHeaders ? " headers" : "") +
                 (c.icons ? " icons" : "") + " width " + text(c.width) + " scale " + text(c.scale);
        out.push_back(c);
        n++;
    };
    for (int i = 0; i < 12; i++) add("groups", whole, 0);
    for (int i = 0; i < 4; i++) add("window", window, 8);
    for (int i = 0; i < 2; i++) add("flat", flat, 0);
    return out;
}

inline std::string text(const Across &a) { return a.w > 0 ? text(a.x) + "+" + text(a.w) : "none"; }
inline std::string text(const std::vector<jl::Rect> &rects) {
    std::string out = std::to_string(rects.size());
    if (!rects.empty()) out += " " + text(rects.front());
    if (rects.size() > 1) out += " " + text(rects.back());
    return out;
}

// make gives the case's answers, as a pointer.
template <class Make>
std::vector<std::string> lines(Make make) {
    std::vector<std::string> out;
    for (const Case &c : cases()) {
        const auto answers = make(c);
        const double height = answers->contentHeight();
        out.push_back(c.name + ": " + text(height) + " cover " + std::to_string(answers->coverPixels()));
        std::string line = "  title " + text(answers->title(3)) + " columns";
        for (size_t i = 0; i < c.columns.size(); i++) line += " " + text(answers->column(3, i));
        line += " at";
        for (double x = 0; x < c.width + 10; x += 37.5) line += " " + std::to_string(answers->columnAt(3, x));
        out.push_back(line);
        for (size_t g = 0; g < std::min<size_t>(c.display.groupStarts.size(), 4); g++) {
            const int64_t group = (int64_t)(c.display.detectedGroups.begin + g);  // of a window, the detected ones
            const GroupAnswer a = answers->group(group);
            out.push_back("  " + std::to_string(group) + " heading " + text(a.headingLeft) + " wash " + (a.wash ? text(*a.wash) : "none") +
                          " round " + (a.washCover ? text(*a.washCover) : "none"));
        }
        for (const double share : {0.0, 0.31, 1.0}) {
            const DrawAnswer d = answers->at(share * std::max(height - kViewHeight, 0.0));
            out.push_back("  at " + text(share) + " prepares " + text(d.prepared) + " texts " + std::to_string(d.texts) + " from " +
                          std::to_string(d.firstText) + " beside covers " + std::to_string(d.textsBesideCovers) + " covers " + text(d.covers) +
                          " wanted " + text(d.wanted) + " " + text(d.visible));
            out.push_back("    redraws " + text(d.redraw) + " " + text(d.redrawWithColors) + " outside " + text(d.outside) + " / " +
                          text(d.outsideWithColors));
        }
    }
    return out;
}

}  // namespace rows_cases
