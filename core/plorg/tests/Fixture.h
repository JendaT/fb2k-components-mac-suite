//
//  Fixture.h
//
//  Compares with a file of tests/fixtures that has "<hash> <seed>" for each seed.
//

#pragma once

#include "common/tests/Check.h"
#include "plorg/tests/TreeCases.h"

#include <cstdint>
#include <cstdio>
#include <fstream>
#include <functional>
#include <string>

inline void checkFixture(const std::string &name, uint32_t seeds, const std::function<std::string(uint32_t)> &run) {
    std::ifstream file(std::string(JL_FIXTURES "/") + name, std::ios::binary);
    std::string line;
    int shownCases = 0;
    for (uint32_t seed = 0; seed < seeds; seed++) {
        std::getline(file, line);
        const std::string result = run(seed);
        const std::string got = tree_cases::hashed(result) + ' ' + std::to_string(seed);
        CHECK_EQ(got, line);
        if (got != line && ++shownCases <= 2) std::printf("%u gave\n%s\n", seed, result.c_str());
    }
    CHECK(!std::getline(file, line));
}
