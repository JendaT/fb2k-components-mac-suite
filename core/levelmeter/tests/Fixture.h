//
//  Fixture.h
//  core/levelmeter
//
//  A recorded table of text lines. With JL_RECORD=1 in the environment it is
//  written anew, after a change that is meant.
//

#pragma once

#include "common/tests/Check.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

inline void checkFixture(const std::vector<std::string> &now, const char *path) {
    if (std::getenv("JL_RECORD")) {
        std::string text;
        for (const std::string &line : now) text += line + "\n";
        std::FILE *f = std::fopen(path, "wb");
        CHECK(f != nullptr);
        if (!f) return;
        CHECK_EQ(std::fwrite(text.data(), 1, text.size(), f), text.size());
        CHECK_EQ(std::fclose(f), 0);
        return;
    }
    std::string text;
    std::FILE *f = std::fopen(path, "rb");
    CHECK(f != nullptr);
    if (!f) return;
    char buffer[4096];
    for (std::size_t n; (n = std::fread(buffer, 1, sizeof buffer, f)) > 0;) text.append(buffer, n);
    std::fclose(f);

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
