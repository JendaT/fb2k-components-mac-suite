//
//  PlayerBarFramesTests.cpp
//  foo_jl_playback_controls_ext
//
//  The built-in Player Bar puts its items where the stacked view had them: line
//  by line against Tests/fixtures/stacked-frames.txt, for views of at least
//  238 x 52. Only a time with less than 30 pt is hidden now.
//

#include "TestHarness.h"
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/BuiltIns.h"

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <string>
#include <vector>

using namespace jl;
using namespace jl::playback_controls;

static int g_compared = 0;

// "28", "W" or "W-80"
static double valueOf(const std::string &text, double width) {
    if (text[0] != 'W') return atof(text.c_str());
    return text.size() > 1 ? width - atof(text.c_str() + 2) : width;
}

// "0,36 Wx16 | 0,2 28x28 | ..."
static std::vector<Rect> framesFrom(const std::string &line, double width) {
    std::vector<Rect> frames;
    for (size_t at = 0; at != std::string::npos;) {
        const size_t end = line.find(" | ", at);
        const std::string s = line.substr(at, end == std::string::npos ? end : end - at);
        const size_t comma = s.find(','), space = s.find(' '), cross = s.find('x');
        frames.push_back({valueOf(s.substr(0, comma), width), atof(s.c_str() + comma + 1),
                          valueOf(s.substr(space + 1, cross - space - 1), width), atof(s.c_str() + cross + 1)});
        at = end == std::string::npos ? end : end + 3;
    }
    return frames;
}

static void compare(const std::string &line, Size view, double timeWidth, double scale) {
    const Arrangement &bar = *builtIn(kPlayerBarId);
    const Solved solved = solve(bar, [&](const Item &i) { return measureOf(i, {timeWidth, 14}); }, view, scale);
    const std::vector<Rect> expected = framesFrom(line, view.w);
    const auto &buttons = bar.rows[1].zones[0];
    const ItemId ids[] = {bar.rows[0].zones[0][0].id, buttons[0].id, buttons[1].id, buttons[2].id, buttons[3].id,
                          buttons[5].id, bar.rows[1].zones[2][0].id};
    CHECK_EQ(expected.size(), std::size(ids), "seven items in a line");
    for (size_t i = 0; i < std::size(ids) && i < expected.size(); i++) {
        const Placed *placed = nullptr;
        for (const Placed &p : solved.items) {
            if (p.id == ids[i]) placed = &p;
        }
        g_checks++;
        g_compared++;
        const bool scrap = i == 5 && timeWidth > 0 && expected[i].w < 30;
        if (scrap ? !placed : placed && placed->frame == expected[i]) continue;
        g_failures++;
        printf("FAIL item %zu at %g x %g, scale %g: '%s'\n", i, view.w, view.h, scale, line.c_str());
    }
    CHECK(!solved.overflowButton, "nothing leaves the bar");
}

int main() {
    std::string path = __FILE__;
    std::ifstream in(path.substr(0, path.rfind('/')) + "/fixtures/stacked-frames.txt");
    std::vector<std::string> lines;
    for (std::string line; std::getline(in, line);) lines.push_back(line);

    double scale = 0, time = 0, height = 0;
    for (size_t i = 0; i < lines.size(); i++) {
        const std::string &line = lines[i];
        if (sscanf(line.c_str(), "scale %lf", &scale) == 1) continue;
        if (const size_t at = line.find("time, height "); at != std::string::npos) {
            time = line.starts_with("long") ? 2000 : 0;
            height = atof(line.c_str() + at + 13);
            continue;
        }
        const std::string frames = line.substr(line.find(": ") + 2);
        if (int from = 0; sscanf(line.c_str(), "  from %d:", &from) == 1) {
            int to = 1000, next = 0;                           // the line holds up to the next one
            if (i + 1 < lines.size() && sscanf(lines[i + 1].c_str(), "  from %d:", &next) == 1) to = next - 1;
            for (int width = from; width <= to; width++) compare(frames, {static_cast<double>(width), height}, time, scale);
        } else {                                               // "320x51: ..."
            const double w = atof(line.substr(0, line.find('x')).c_str()), h = atof(line.c_str() + line.find('x') + 1);
            if (w >= 238 && h >= 52) compare(frames, {w, h}, 0, scale);
        }
    }
    CHECK_EQ(g_compared, 2 * 7 * (6 * 763 + 5), "every width, height and scale");
    TEST_MAIN_END();
}
