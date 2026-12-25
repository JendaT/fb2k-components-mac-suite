#pragma once
#include "common/tests/Check.h"
#include <algorithm>
#include <fstream>
#include <iterator>

JL_COMPONENT_BEGIN(spectrogram)

inline std::vector<std::string> linesOf(const std::string& text) {
    std::vector<std::string> lines;
    for (std::size_t at = 0; at < text.size();) {
        const std::size_t end = std::min(text.find('\n', at), text.size());
        lines.push_back(text.substr(at, end - at));
        at = end + 1;
    }
    return lines;
}

// Compares line by line with a recorded file. With JL_RECORD set it writes the file first: only for an intended change.
inline void checkRecorded(const std::string& path, const std::string& text) {
    if (std::getenv("JL_RECORD")) std::ofstream(path, std::ios::binary) << text;
    std::ifstream file(path, std::ios::binary);
    const std::string recorded((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    const std::vector<std::string> want = linesOf(recorded), got = linesOf(text);
    CHECK(!want.empty());
    CHECK_EQ(got.size(), want.size());
    for (std::size_t i = 0; i < std::min(got.size(), want.size()); ++i) CHECK_EQ(got[i], want[i]);
}
// The path from the test file's folder.
inline void checkRecorded(const std::string& testFile, const std::string& path, const std::string& text) {
    checkRecorded(testFile.substr(0, testFile.rfind('/')) + path, text);
}

JL_COMPONENT_END
