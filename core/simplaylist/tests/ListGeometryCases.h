//
//  ListGeometryCases.h
//  foo_simplaylist_mac
//
//  Where List puts covers, headings, washes and the viewport, over header styles, spacings, sizes and scales, as lines for
//  fixtures/list-geometry.txt. Whoever answers for a case gives numbers, the lines are written here.
//

#pragma once

#include "common/Geometry.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GroupLayout.h"
#include "simplaylist/SimPlaylistSettings.h"

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <string>
#include <vector>

namespace list_cases {

using namespace jl::simplaylist;

constexpr double kViewWidth = 520, kViewHeight = 300;
constexpr std::array<double, 3> kColumnWidths = {150, 60.5, 90};

struct Case {
    std::string name;
    SimPlaylistSettings settings;
    DisplayLayout display;
    double groupWidth = 0, gutter = 0, scale = 1;
};

struct GroupAnswer {
    double top = 0, height = 0, artBottom = 0;  // the group without what comes under it, and where its cover ends before the move to whole pixels
    double gap = 0;                             // empty rows after it that no wash covers
    jl::Rect art, wash;
    double headingLeft = 0;
    jl::Rect caption;                           // the text under the cover, empty with no room
};

struct ViewAnswer {
    jl::Rect artColumn, artColumnWithColors;    // what a cover's arrival redraws
    IndexRange wanted, visible;                 // the groups whose covers are asked for
    bool anchored = false;
    int64_t anchorIndex = -1;
    double anchorOffset = 0, offsetOfSeven = 0;
    double centred = 0, revealed = 0, applied = 0;  // where the viewport's top is after each, all of track 7
};

struct Answers {
    virtual ~Answers() = default;
    virtual jl::Size content() = 0;
    virtual double coverSide() = 0;
    virtual int coverPixels() = 0;
    virtual GroupAnswer group(int64_t group) = 0;
    virtual ViewAnswer at(double y) = 0;  // with the viewport's top there, or as near as it goes
};

inline GroupLayout groups(size_t itemCount, size_t begin, size_t end) {
    constexpr size_t kSizes[] = {1, 3, 12, 2, 20, 5, 1};
    std::vector<int64_t> starts, discs;
    std::vector<std::string> headers, discNames;
    for (size_t at = begin, g = 0; at < end; g++) {
        const size_t size = std::min(kSizes[g % 7], end - at);
        starts.push_back((int64_t)at);
        headers.push_back("Album " + std::to_string(g));
        if (g % 7 == 2 || g % 7 == 4) {
            for (const size_t disc : {at, at + size / 2}) {
                discs.push_back((int64_t)disc);
                discNames.push_back("Disc");
            }
        }
        at += size;
    }
    GroupLayout raw = makeGroupLayout(itemCount, end, starts, headers, discs, discNames);
    raw.detectedBegin = begin;
    return raw;
}

inline std::vector<Case> cases() {
    std::vector<Case> out;
    const GroupLayout whole = groups(44, 0, 44), window = groups(300, 100, 160), flat = flatLayout(44);
    constexpr double kArt[] = {64, 154, 97.5}, kGroupWidths[] = {80, 0, 166, 40.5, 109.5}, kScales[] = {1, 2, 1.5};
    size_t n = 0;
    const auto add = [&](const char *name, const GroupLayout &raw, int64_t style, int64_t spacing, size_t estimated) {
        Case c;
        SimPlaylistSettings &s = c.settings;
        s.displaySize = (int64_t)(n % 3);
        s.rowHeight = n % 3 == 0 ? 19 : n % 3 == 1 ? 22 : 26;
        s.headerStyle = style;
        s.groupHeaderSpacing = (int64_t)(n / 2 % 3);
        s.headerHeight = groupHeaderHeight(s.rowHeight, style, s.groupHeaderSpacing);
        s.inlineSpacing = spacing;
        s.albumArtSize = kArt[n / 3 % 3];
        c.groupWidth = kGroupWidths[n % 5];
        c.gutter = n % 4 == 3 ? 16 : 0;
        c.scale = kScales[n / 2 % 3];
        c.display = deriveDisplayLayout(raw, displayPolicy(s), estimated);
        c.name = std::string(name) + " " + std::to_string(n) + " style " + std::to_string(style) + " spacing " + std::to_string(spacing);
        out.push_back(c);
        n++;
    };
    for (int round = 0; round < 2; round++) {
        for (int64_t style = 0; style < 4; style++) {
            for (int64_t spacing = 0; spacing < 4; spacing++) add("groups", whole, style, spacing, 0);
        }
    }
    for (int64_t style = 0; style < 4; style++) add("window", window, style, 3, 8);
    add("flat", flat, 0, 3, 0);
    add("flat", flat, 2, 1, 0);
    return out;
}

inline std::string text(double value) {
    char number[40];
    std::snprintf(number, sizeof number, "%.12g", value == 0 ? 0 : value);  // no minus zero
    return number;
}
inline std::string text(const jl::Rect &r) { return "(" + text(r.x) + " " + text(r.y) + " " + text(r.w) + " " + text(r.h) + ")"; }
inline std::string text(const IndexRange &r) { return std::to_string(r.begin) + "-" + std::to_string(r.end); }

// make gives the case's answers, as a pointer.
template <class Make>
std::vector<std::string> lines(Make make) {
    std::vector<std::string> out;
    for (const Case &c : cases()) {
        const auto answers = make(c);
        const jl::Size content = answers->content();
        out.push_back(c.name + ": " + text(content.w) + "x" + text(content.h) + " cover " + text(answers->coverSide()) + " " +
                      std::to_string(answers->coverPixels()));
        const size_t count = c.display.groupStarts.size();
        for (size_t g = 0; g < std::min<size_t>(count, 7); g++) {
            const size_t group = c.display.detectedGroups.begin + g;  // of a window, the detected ones
            const GroupAnswer a = answers->group((int64_t)group);
            out.push_back("  " + std::to_string(group) + " " + text(a.top) + "+" + text(a.height) + " gap " + text(a.gap) + " art " +
                          text(a.art) + " to " + text(a.artBottom) + " wash " + text(a.wash) + " left " + text(a.headingLeft) +
                          " caption " + text(a.caption));
        }
        for (const double share : {0.0, 0.31, 1.0}) {
            const ViewAnswer v = answers->at(share * std::max(content.h - kViewHeight, 0.0));
            out.push_back("  at " + text(share) + " column " + text(v.artColumn) + " " + text(v.artColumnWithColors) + " covers " +
                          text(v.wanted) + " " + text(v.visible) + " anchor " +
                          (v.anchored ? std::to_string(v.anchorIndex) + " " + text(v.anchorOffset) : "none") + " seven " +
                          text(v.offsetOfSeven) + " " + text(v.centred) + " " + text(v.revealed) + " " + text(v.applied));
        }
    }
    return out;
}

}  // namespace list_cases
