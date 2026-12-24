//
//  FoldCases.h
//
//  What tests/fixtures/folds.txt was recorded from: every code point in several places, and seeded random text.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <random>
#include <string>
#include <vector>

namespace fold_cases {

inline void append(std::string &out, uint32_t c) {
    auto byte = [&](uint32_t b) { out += static_cast<char>(static_cast<unsigned char>(b)); };
    if (c < 0x80) {
        byte(c);
    } else if (c < 0x800) {
        byte(0xC0 | (c >> 6));
        byte(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
        byte(0xE0 | (c >> 12));
        byte(0x80 | ((c >> 6) & 0x3F));
        byte(0x80 | (c & 0x3F));
    } else {
        byte(0xF0 | (c >> 18));
        byte(0x80 | ((c >> 12) & 0x3F));
        byte(0x80 | ((c >> 6) & 0x3F));
        byte(0x80 | (c & 0x3F));
    }
}

// The first code points of the blocks: planes 0 to 3 and 14, the others are private or empty.
inline std::vector<uint32_t> blocks() {
    std::vector<uint32_t> out;
    for (uint32_t c = 0; c < 0x40000; c += 0x100) {
        if (c < 0xD800 || c > 0xDFFF) out.push_back(c);
    }
    for (uint32_t c = 0xE0000; c < 0xE1000; c += 0x100) out.push_back(c);
    return out;
}

inline std::vector<std::string> blockCases(uint32_t block) {
    std::vector<std::string> out;
    for (uint32_t c = block; c < block + 0x100; c++) {
        std::string one, between = "Ax", marked;
        append(one, c);
        append(between, c);
        between += "Yb";
        append(marked, c);
        append(marked, 0x301);
        marked += 'Z';
        out.push_back(one);
        out.push_back(between);
        out.push_back(marked);
    }
    return out;
}

inline constexpr int kGroups = 256;

// Words of Latin, Greek, Cyrillic, Hangul, kana, Devanagari, marks, quotes and spaces; every eighth has a stray byte.
inline std::vector<std::string> randomCases(int group) {
    static const struct { uint32_t first, count; } kRanges[] = {
        {0x20, 0x5F}, {0x41, 26}, {0x61, 26}, {0xA0, 0x60}, {0x100, 0x150}, {0x1E00, 0x100}, {0x300, 0x70},
        {0x370, 0x90}, {0x1F00, 0x100}, {0x400, 0x130}, {0x1100, 0x100}, {0xAC00, 0x400}, {0x3040, 0xC0},
        {0xFF00, 0xF0}, {0x900, 0x80}, {0x2000, 0x70}, {0x590, 0x170}, {0x1F300, 0x100},
    };
    std::mt19937 engine(static_cast<uint32_t>(group) + 1);
    auto below = [&](uint32_t n) { return static_cast<uint32_t>(engine() % n); };
    std::vector<std::string> out;
    for (int i = 0; i < 64; i++) {
        std::string s;
        for (uint32_t left = 1 + below(12); left > 0; left--) {
            const auto &range = kRanges[below(sizeof(kRanges) / sizeof(kRanges[0]))];
            append(s, range.first + below(range.count));
            if (below(3) == 0) append(s, 0x300 + below(0x46));
        }
        if (i % 8 == 7) s.insert(s.begin() + static_cast<std::ptrdiff_t>(below(static_cast<uint32_t>(s.size()))), '\xFF');
        out.push_back(s);
    }
    return out;
}

} // namespace fold_cases
