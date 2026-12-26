#pragma once
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include "common/tests/Check.h"
// Text of a test against a recorded file, line by line. The last bits of a number differ between processors, so words
// that are numbers may differ a little.
namespace record {
inline std::vector<std::string> linesOf(std::istream& in) {
    std::vector<std::string> lines;
    for (std::string line; std::getline(in, line);) lines.push_back(line);
    return lines;
}

inline bool isNear(const std::string& a, const std::string& b, double tolerance = 0.002) {
    std::istringstream left(a), right(b);
    std::string x, y;
    while (left >> x) {
        if (!(right >> y)) return false;
        if (x == y) continue;
        char *endX, *endY;
        const double dx = std::strtod(x.c_str(), &endX), dy = std::strtod(y.c_str(), &endY);
        if (*endX || *endY || !(std::fabs(dx - dy) <= tolerance)) return false;
    }
    return !(right >> y);
}

// A line that starts with "scene " names what follows it. Compiled with -DJL_RECORD the file is written first: only for a
// change that is meant to show. `asExpected` leaves out what the code under test doesn't tell.
inline void compareWithFile(const std::string& path, const std::string& text, std::string (*asExpected)(std::string line) = [](std::string line) { return line; }) {
#ifdef JL_RECORD
    std::ofstream(path, std::ios::binary) << text;
#endif
    std::ifstream file(path, std::ios::binary);
    CHECK(file.good());
    std::vector<std::string> expected = linesOf(file);
    for (std::string& line : expected) line = asExpected(std::move(line));
    std::istringstream stream(text);
    const std::vector<std::string> got = linesOf(stream);
    CHECK(!expected.empty());
    CHECK_EQ(got.size(), expected.size());
    std::string scene;
    int printed = 0;
    for (std::size_t i = 0; i < got.size() && i < expected.size(); ++i) {
        if (got[i].starts_with("scene ")) scene = got[i].substr(6);
        const bool same = isNear(got[i], expected[i]);
        CHECK(same);
        if (!same && ++printed <= 5)
            std::printf("  line %d, %s\n  got      %s\n  recorded %s\n", static_cast<int>(i + 1), scene.c_str(), got[i].c_str(), expected[i].c_str());
    }
}
}
