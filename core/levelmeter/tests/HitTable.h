//
//  HitTable.h
//  core/levelmeter
//
//  What a click resets, over whole panels: one letter for every few points.
//  fixtures/hits.txt was recorded from the Mac renderer before its picture
//  came to core.
//

#pragma once

#include "levelmeter/DisplaySettings.h"
#include "levelmeter/MeterDisplay.h"
#include <functional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)
namespace hit_table {

using HitTest = std::function<HitArea(double x, double y)>;
// Draws a panel of that size and gives its hit test.
using Panel = std::function<HitTest(double width, double height, const DisplaySettings &, const Snapshot &)>;

inline std::vector<std::string> table(const Panel &panel) {
    std::vector<std::string> lines;
    const auto add = [&](const std::string &name, double w, double h, const DisplaySettings &s) {
        const HitTest at = panel(w, h, s, Snapshot());
        lines.push_back(name);
        // Whole points, so that the edges of the parts are met exactly.
        for (double y = -2; y <= h + 2; y += 4) {
            std::string line;
            for (double x = -2; x <= w + 2; x += 3) {
                const HitArea a = at(x, y);
                line += a == HitArea::Peaks ? 'P' : a == HitArea::Loudness ? 'L' : '.';
            }
            lines.push_back(line);
        }
    };
    DisplaySettings d;
    add("vertical", 200, 260, d);
    add("horizontal", 560, 104, d);
    add("small", 60, 120, d);
    DisplaySettings bare;
    bare.showReadouts = bare.showLoudness = false;
    bare.textScale = 1.4;
    add("without loudness", 150, 160, bare);
    DisplaySettings a;
    a.style = MeterStyle::Analog;
    add("analog", 90, 60, a);
    add("analog, too small to draw", 40, 20, a);
    return lines;
}

} // namespace hit_table
JL_COMPONENT_END
