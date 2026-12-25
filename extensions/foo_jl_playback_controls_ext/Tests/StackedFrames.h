//
//  StackedFrames.h
//  foo_jl_playback_controls_ext
//
//  Reads Tests/fixtures/stacked-frames.txt: where the stacked view had its items.
//

#pragma once

#include "common/Geometry.h"

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <string>
#include <vector>

namespace stacked_frames {

struct Record {
    std::vector<jl::Rect> frames;  // title, Previous, Stop, Play, Next, time, volume
    jl::Size view;
    double scale = 0;
    bool longTime = false;         // more than fits; else there is no text
    std::string line;
};

// "28", "W" or "W-80"
inline double valueOf(const std::string &text, double width) {
    if (text[0] != 'W') return atof(text.c_str());
    return text.size() > 1 ? width - atof(text.c_str() + 2) : width;
}

// "0,36 Wx16 | 0,2 28x28 | ..."
inline std::vector<jl::Rect> framesFrom(const std::string &line, double width) {
    std::vector<jl::Rect> frames;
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

// Every width, height and scale in the file, for views of at least 238 x 52. That many there are:
constexpr int kRecords = 2 * (6 * 763 + 5);

inline void each(const std::function<void(const Record &)> &compare) {
    const std::string here = __FILE__;
    std::ifstream in(here.substr(0, here.rfind('/')) + "/fixtures/stacked-frames.txt");
    std::vector<std::string> lines;
    for (std::string line; std::getline(in, line);) lines.push_back(line);

    double scale = 0, height = 0;
    bool longTime = false;
    for (size_t i = 0; i < lines.size(); i++) {
        const std::string &line = lines[i];
        if (sscanf(line.c_str(), "scale %lf", &scale) == 1) continue;
        if (const size_t at = line.find("time, height "); at != std::string::npos) {
            longTime = line.starts_with("long");
            height = atof(line.c_str() + at + 13);
            continue;
        }
        const std::string frames = line.substr(line.find(": ") + 2);
        if (int from = 0; sscanf(line.c_str(), "  from %d:", &from) == 1) {
            int to = 1000, next = 0;  // the line holds up to the next one
            if (i + 1 < lines.size() && sscanf(lines[i + 1].c_str(), "  from %d:", &next) == 1) to = next - 1;
            for (int width = from; width <= to; width++) {
                compare({framesFrom(frames, width), {static_cast<double>(width), height}, scale, longTime, line});
            }
        } else {                      // "320x51: ..."
            const double w = atof(line.substr(0, line.find('x')).c_str()), h = atof(line.c_str() + line.find('x') + 1);
            if (w >= 238 && h >= 52) compare({framesFrom(frames, w), {w, h}, scale, false, line});
        }
    }
}

}  // namespace stacked_frames
