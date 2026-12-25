//
//  Fixture.h
//  core/levelmeter
//
//  A recorded table of text lines.
//

#pragma once

#include "common/tests/Check.h"
#include <algorithm>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

// True for one run writes the tables anew, after a change that is meant. Not
// an environment variable: Microsoft's compiler refuses getenv.
inline constexpr bool kRecord = false;

inline void checkFixture(const std::vector<std::string> &now, const char *path) {
    if (kRecord) {
        std::string text;
        for (const std::string &line : now) text += line + "\n";
        std::ofstream file(path, std::ios::binary);
        file << text;
        file.close();
        CHECK(!file.fail());
        return;
    }
    std::ifstream file(path, std::ios::binary);
    CHECK(file.is_open());
    const std::string text{std::istreambuf_iterator<char>(file), {}};

    std::vector<std::string> recorded;
    for (std::size_t at = 0; at < text.size();) {
        const std::size_t end = std::min(text.find('\n', at), text.size());
        recorded.push_back(text.substr(at, end - at));
        at = end + 1;
    }
    CHECK_EQ(now.size(), recorded.size());
    for (std::size_t i = 0; i < std::min(now.size(), recorded.size()); ++i) CHECK_EQ(now[i], recorded[i]);
}

JL_COMPONENT_END
